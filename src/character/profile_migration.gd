extends RefCounted
## Phase 364 — characters made before profiles become profiles, once.
##
## Before Phase 364 a character lived only in a world: the local account's roster in each local world's record. On the
## first start after it, every CREATED character of each local world's local account becomes a client profile
## (`user://characters/<profile id>/profile.json`: id, name, gender, hair, hairColor, created, last_played), and that
## world's roster maps the profile to the character (`CharacterRoster.map_profile`), so entering the world with the
## profile binds the same character. Characters with one name in several local worlds are one profile (the player's own
## worlds share progress from now on). A character's existing delta folder is kept and named the profile's origin
## (`origins.json`), so a join with the profile still presents the deltas other hosts signed for it.
## A marker file (`migrated_364`) makes it run once; the menu calls `run_once` at startup.

const CharacterRoster := preload("res://src/character/character_roster.gd")
const CreationRules := preload("res://src/character/creation_rules.gd")
const LocalWorlds := preload("res://src/menu/local_worlds.gd")
const PersistenceSlice := preload("res://src/persistence/persistence_slice.gd")
const ProfileStore := preload("res://src/character/profile_store.gd")

const PROFILES_ROOT := ProfileStore.ROOT
const MARKER := "migrated_364"
const ORIGINS := "origins.json"

## Migrate every local world under `worlds_base` (and the pre-menu save in `legacy_dir`) once: the profiles written,
## [] when the marker in `root` says it ran before.
static func run_once(worlds_base: String = LocalWorlds.DEFAULT_BASE, legacy_dir: String = PersistenceSlice.DEFAULT_SERVER_SAVE_DIR,
		root: String = PROFILES_ROOT) -> Array:
	var marker := root.path_join(MARKER)
	if FileAccess.file_exists(marker):
		return []
	var out: Array = []
	var by_name := {}
	if DirAccess.dir_exists_absolute(worlds_base) or (legacy_dir != "" and FileAccess.file_exists(legacy_dir.path_join("world.json"))):
		for w: Dictionary in LocalWorlds.list(worlds_base, legacy_dir):
			out.append_array(migrate_world(str(w["dir"]), root, by_name))
	DirAccess.make_dir_recursive_absolute(root)
	var f := FileAccess.open(marker, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({ "phase": 364, "profiles": out.size() }))
		f.close()
	return out

## One world: each created character of its local account that no profile maps becomes a profile (or joins the one
## `by_name` already made for its name: skeleton → profile), written to `root`, and the world record's roster maps it.
## Returns the profiles made for this world (not those reused). `now` is unix seconds (-1: the clock).
static func migrate_world(world_dir: String, root: String = PROFILES_ROOT, by_name: Dictionary = {}, now: int = -1) -> Array:
	if now < 0:
		now = int(Time.get_unix_time_from_system())
	var path := world_dir.path_join("world.json")
	var record := _read(path)
	var account := str(record.get("local_player_id", ""))
	if record.is_empty() or account == "":
		return []
	var roster: Dictionary = record.get("roster", {}) if record.get("roster", {}) is Dictionary else {}
	if not (roster.get(account, null) is Dictionary):
		# A record from before characters: the account is its own first character (`CharacterRoster.adopt_legacy`).
		roster[account] = { "characters": [account], "last": account, "played": {} }
	var entry: Dictionary = roster[account]
	var chars: Array = entry.get("characters", []) if entry.get("characters", []) is Array else []
	var profiles: Dictionary = entry.get("profiles", {}) if entry.get("profiles", {}) is Dictionary else {}
	var played: Dictionary = entry.get("played", {}) if entry.get("played", {}) is Dictionary else {}
	var made: Array = []
	var changed := false
	for c: Variant in chars:
		if not (c is String) or profiles.values().has(c) or profiles.size() >= CharacterRoster.MAX_PROFILES:
			continue
		var state := CreationRules.sanitize_state(_read(world_dir.path_join(_player_file(c))).get("creation", {}))
		if not CreationRules.is_created(state):
			continue
		var skel := CreationRules.skeleton(str(state["name"]))
		var profile: Dictionary = by_name.get(skel, {})
		if profile.is_empty() or profiles.has(str(profile["id"])):
			var last := int(played.get(c, 0)) if (played.get(c, 0) is int or played.get(c, 0) is float) else 0
			profile = { "id": ProfileStore.mint_id(), "name": str(state["name"]),
				"gender": str(state["gender"]), "hair": str(state["hair"]), "hairColor": int(state["hairColor"]),
				"skinColor": int(state["skinColor"]), "eyeColor": int(state["eyeColor"]), "eyes": str(state["eyes"]),
				"created": now, "last_played": last if last > 0 else now }
			if not _write_profile(root, profile, c):
				continue
			by_name[skel] = profile
			made.append(profile)
		else:
			_add_origin(root, str(profile["id"]), c)
		profiles[str(profile["id"])] = c
		changed = true
	if changed:
		entry["profiles"] = profiles
		roster[account] = entry
		record["roster"] = roster
		_write(path, record)
	return made

## A character's record file name in its world folder (the fabric's `playerFilePrefix`, as PersistenceSlice names it).
static func _player_file(character_id: String) -> String:
	var prefix := PersistenceSlice.DEFAULT_PLAYER_PREFIX
	var res: Resource = GameData.WORLD_SYSTEMS.get("PersistenceSystem", null)
	if res != null and str(res.get("playerFilePrefix")) != "":
		prefix = str(res.get("playerFilePrefix"))
	return prefix + PersistenceSlice.sanitize_player_id(character_id) + PersistenceSlice.SAVE_EXT

static func _write_profile(root: String, profile: Dictionary, character_id: String) -> bool:
	if not ProfileStore.save(profile, root):
		return false
	_add_origin(root, str(profile["id"]), character_id)
	return true

## The character's own delta folder (Phase 230), when it has one, becomes an origin of the profile's.
static func _add_origin(root: String, profile_id: String, character_id: String) -> void:
	if not DirAccess.dir_exists_absolute(root.path_join(character_id)):
		return
	var path := root.path_join(profile_id).path_join(ORIGINS)
	var list: Array = []
	if FileAccess.file_exists(path):
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if data is Array:
			list = data
	if character_id in list:
		return
	list.append(character_id)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(list))
		f.close()

static func _read(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return data if data is Dictionary else {}

## The record written back whole, numbers at full precision (a parsed record holds every number as a float), through a
## temporary file renamed into place.
static func _write(path: String, record: Dictionary) -> void:
	var tmp := path + ".364.tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(record, "\t", false, true))
	f.close()
	DirAccess.rename_absolute(tmp, path)
