class_name ProfileStore
extends RefCounted
## Phase 364 — the player's character profiles, kept on this machine and chosen before a world.
##
## `user://characters/<id>/profile.json` is `{id, name, gender, hair, hairColor, skinColor, eyeColor, eyes, created, last_played}`; `id` is 32
## random lowercase hex characters minted here. The same folder holds the Phase 230 progress deltas
## (`DeltaStore`: `deltas.json`, `origins.json`, and `current.json` at the root), so a folder without a valid
## `profile.json` is not a profile and is left alone.
##
## A profile is the player's own text read back as untrusted input: an id that is not 32 hex, a name or look the
## creation rules refuse, or a file that does not parse is not listed. A host never trusts it either: it re-checks
## what a join carries (Phase 364, host side).

const CreationRules := preload("res://src/character/creation_rules.gd")
const DeltaStore := preload("res://src/networking/delta_store.gd")

const ROOT := "user://characters/"
const FILE := "profile.json"
const ID_LEN := 32
## Profiles listed at most (a hand-filled folder cannot make the menu build thousands of rows).
const MAX_PROFILES := 64
## Tests keep their profiles elsewhere.
static var root_override := ""

static func mint_id() -> String:
	return Crypto.new().generate_random_bytes(ID_LEN / 2).hex_encode()

## Exactly 32 lowercase hex characters.
static func valid_id(id: String) -> bool:
	if id.length() != ID_LEN:
		return false
	for c in id:
		if not ((c >= "0" and c <= "9") or (c >= "a" and c <= "f")):
			return false
	return true

## A new profile for a creation choice ({name, gender, hair, hairColor, skinColor, eyeColor, eyes}), or {} when the rules refuse it.
static func make(c: Dictionary, now: int = -1) -> Dictionary:
	if CreationRules.creation_refusal(c) != "":
		return {}
	var t := now if now >= 0 else int(Time.get_unix_time_from_system())
	var look := CreationRules.with_later(c)
	return { "id": mint_id(), "name": CreationRules.normalize_name(str(c["name"])), "gender": str(c["gender"]),
		"hair": str(c["hair"]), "hairColor": int(c["hairColor"]), "skinColor": int(look["skinColor"]), "eyeColor": int(look["eyeColor"]),
		"eyes": str(look["eyes"]), "created": t, "last_played": 0 }

## The profiles, most recently played first (then newest created, then by name).
static func list(root: String = "") -> Array:
	var base := _root(root)
	var out: Array = []
	if not DirAccess.dir_exists_absolute(base):
		return out
	for sub in DirAccess.get_directories_at(base):
		if not valid_id(sub):
			continue
		var p := load_profile(sub, root)
		if not p.is_empty():
			out.append(p)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["last_played"]) != int(b["last_played"]):
			return int(a["last_played"]) > int(b["last_played"])
		if int(a["created"]) != int(b["created"]):
			return int(a["created"]) > int(b["created"])
		return str(a["name"]) < str(b["name"]))
	return out.slice(0, MAX_PROFILES)

## One profile by id, {} when there is none or it does not pass the rules.
static func load_profile(id: String, root: String = "") -> Dictionary:
	if not valid_id(id):
		return {}
	var path := _root(root).path_join(id).path_join(FILE)
	if not FileAccess.file_exists(path):
		return {}
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK or not (json.data is Dictionary):
		return {}
	return sanitize(json.data, id)

## A profile read from disk, checked: {} when its id is not `id` or its name or look is refused.
static func sanitize(raw: Dictionary, id: String) -> Dictionary:
	if str(raw.get("id", "")) != id:
		return {}
	var c := CreationRules.intent_fields(raw)
	if CreationRules.creation_refusal(c) != "":
		return {}
	return { "id": id, "name": str(c["name"]), "gender": str(c["gender"]), "hair": str(c["hair"]),
		"hairColor": int(c["hairColor"]), "skinColor": int(c["skinColor"]), "eyeColor": int(c["eyeColor"]), "eyes": str(c["eyes"]),
		"created": _whole(raw.get("created", 0)), "last_played": _whole(raw.get("last_played", 0)) }

## Write `profile` to its folder. False when its id or look is refused or the write fails.
static func save(profile: Dictionary, root: String = "") -> bool:
	var id := str(profile.get("id", ""))
	var clean := sanitize(profile, id) if valid_id(id) else {}
	if clean.is_empty():
		return false
	var dir := _root(root).path_join(id)
	DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open(dir.path_join(FILE), FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(clean))
	f.close()
	return true

## Phase 364 review — another local profile already has `name` (or one that looks like it: the creation rules'
## uniqueness key, after `normalize_name`). The menu refuses it (`R_NAME_PROFILE`): hosts map a profile to a character
## by its name, so two profiles of one name would fight over one character.
static func name_in_use(name: String, root: String = "", except_id: String = "") -> bool:
	var sk := CreationRules.skeleton(CreationRules.normalize_name(name))
	if sk == "":
		return false
	for p: Dictionary in list(root):
		if str(p["id"]) != except_id and CreationRules.skeleton(str(p["name"])) == sk:
			return true
	return false

const R_NAME_PROFILE := "name_profile"

## Delete a profile's folder and everything in it (its deltas too). False when there is no such profile.
static func remove(id: String, root: String = "") -> bool:
	if load_profile(id, root).is_empty():
		return false
	_remove_tree(_root(root).path_join(id))
	return true

## Mark a profile as played now (or at `now`).
static func touch(id: String, root: String = "", now: int = -1) -> bool:
	var p := load_profile(id, root)
	if p.is_empty():
		return false
	p["last_played"] = now if now >= 0 else int(Time.get_unix_time_from_system())
	return save(p, root)

## What the menu choice carries: {id, name, gender, hair, hairColor, skinColor, eyeColor, eyes}.
static func choice_of(profile: Dictionary) -> Dictionary:
	if profile.is_empty():
		return {}
	var look := CreationRules.with_later(profile)
	return { "id": str(profile["id"]), "name": str(profile["name"]), "gender": str(profile["gender"]),
		"hair": str(profile["hair"]), "hairColor": int(profile["hairColor"]), "skinColor": int(look["skinColor"]), "eyeColor": int(look["eyeColor"]),
		"eyes": str(look["eyes"]) }

## The level the characters page shows: the skill total of the profile's stored deltas.
static func level_of(id: String, root: String = "") -> int:
	if not valid_id(id):
		return 0
	var total := 0
	for d in DeltaStore.load_for(id, root if root != "" else root_override):   # "" → DeltaStore's own root
		var xp: Variant = d.get("skillXp", {})
		if xp is Dictionary:
			for k in xp:
				total += maxi(0, _whole(xp[k]))
	return total

static func _whole(v: Variant) -> int:
	return int(v) if (v is int or v is float) and is_finite(float(v)) and float(v) >= 0.0 else 0

static func _root(r: String) -> String:
	return r if r != "" else (root_override if root_override != "" else ROOT)

static func _remove_tree(dir: String) -> void:
	for sub in DirAccess.get_directories_at(dir):
		_remove_tree(dir.path_join(sub))
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	DirAccess.remove_absolute(dir)
