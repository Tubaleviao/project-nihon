extends RefCounted
## Phase 336 — friendships kept on the host's player records (`friends`, `last_seen`; record schema 2, see
## `RecordSanitize.migrate_record`). Same methods as `FriendStore`.
##
## A loaded record (an online player, or one the registry still holds) is read from the registry; any other from disk,
## once, into a bounded least-recently-used index of { friends, blocked, last_seen } (never the whole record). A pair
## is written as one `PersistenceSlice.save_players_together` transaction, so both characters change or neither does. `before_write` runs first: it joins the threaded autosave, whose worker writes
## the same player files from a snapshot taken before this change.

const RecordSanitize := preload("res://src/persistence/record_sanitize.gd")

## Most offline players kept in the read index; past it the least recently used one goes.
const MAX_CACHED := 4096

var registry: Node = null
var persistence: Node = null
var before_write: Callable = Callable()
var _disk: Dictionary = {}   # player id -> { friends, blocked, last_seen } read from disk, least recently used first

func _init(p_registry: Node = null, p_persistence: Node = null, p_before_write: Callable = Callable()) -> void:
	registry = p_registry
	persistence = p_persistence
	before_write = p_before_write

func friends_of(party: String) -> Array:
	if party == "":
		return []
	if _loaded(party):
		return RecordSanitize.sanitize_friends(registry.get_record(party).get("friends", []), party)
	return (_from_disk(party)["friends"] as Array).duplicate()

func write_pair(a: String, la: Array, b: String, lb: Array) -> bool:
	if a == b:
		return false
	return write_fields({ a: { "friends": la }, b: { "friends": lb } })

## Phase 345 — the ids `party` blocks; read like `friends_of`.
func blocked_of(party: String) -> Array:
	if party == "":
		return []
	if _loaded(party):
		return RecordSanitize.sanitize_friends(registry.get_record(party).get("blocked", []), party)
	return (_from_disk(party)["blocked"] as Array).duplicate()

## Phase 345 — the mailbox. Never indexed: it is read only to add a letter or to deliver.
func letters_of(party: String) -> Array:
	if party == "":
		return []
	if _loaded(party):
		return RecordSanitize.sanitize_letters(registry.get_record(party).get("letters", []))
	if persistence == null or not is_instance_valid(persistence):
		return []
	return RecordSanitize.sanitize_letters(persistence.load_player(party).get("letters", []))

## Phase 336/345 — set `friends`, `blocked` or `letters` on several records as one transaction.
func write_fields(changes: Dictionary) -> bool:
	if not _valid() or changes.is_empty():
		return false
	if before_write.is_valid():
		before_write.call()
	var records := {}
	for pid: String in changes:
		var data := _record_to_write(pid) if pid != "" else {}
		if data.is_empty():
			return false
		var fields: Dictionary = changes[pid]
		for k: String in fields:
			data[k] = RecordSanitize.sanitize_letters(fields[k]) if k == "letters" else RecordSanitize.sanitize_friends(fields[k], pid)
		records[pid] = data
	if int(persistence.save_players_together(records)) != OK:
		return false
	for pid: String in records:
		if registry.has_player(pid):
			for k: String in changes[pid]:
				registry.get_record(pid)[k] = (records[pid][k] as Array).duplicate(true)
		_remember(pid, { "friends": (records[pid]["friends"] as Array).duplicate(),
				"blocked": (records[pid]["blocked"] as Array).duplicate(),
				"last_seen": float(records[pid].get("last_seen", 0.0)) })
	return true

func is_loaded(party: String) -> bool:
	return _loaded(party)

## The character still exists: its record is loaded or on disk (a stat, never the index: a character deleted since
## it was indexed must read as gone).
func has_record(party: String) -> bool:
	if party == "":
		return false
	if _loaded(party):
		return true
	return persistence != null and is_instance_valid(persistence) and FileAccess.file_exists(persistence.player_path(party))

func last_seen(party: String) -> float:
	if party == "" or is_online(party):
		return 0.0
	if _loaded(party):
		return float(registry.get_record(party).get("last_seen", 0.0))
	return float(_from_disk(party)["last_seen"])

func is_online(party: String) -> bool:
	return registry != null and is_instance_valid(registry) and party != "" and bool(registry.is_online(party))

## A party joined (its record is the registry's now: the index entry goes) or left (its record was just written: the
## index takes its list and last-seen from the registry, or forgets it so the next read goes to disk).
func note_online(party: String, online: bool, _unix: float = -1.0) -> void:
	_disk.erase(party)
	if not online and _loaded(party):
		var rec: Dictionary = registry.get_record(party)
		_remember(party, { "friends": RecordSanitize.sanitize_friends(rec.get("friends", []), party),
				"blocked": RecordSanitize.sanitize_friends(rec.get("blocked", []), party),
				"last_seen": float(rec.get("last_seen", 0.0)) })

func _valid() -> bool:
	return registry != null and is_instance_valid(registry) and persistence != null and is_instance_valid(persistence)

func _loaded(party: String) -> bool:
	return registry != null and is_instance_valid(registry) and bool(registry.has_player(party))

## The full record to rewrite: an online player's live state, else the record on disk (an offline player's live copy,
## if the registry still holds one, may lack its inventory), else the registry's copy. {} when there is none.
func _record_to_write(pid: String) -> Dictionary:
	if registry.is_online(pid) and registry.has_player(pid):
		return RecordSanitize.migrate_record(registry.get_player_data(pid))
	var disk: Dictionary = persistence.load_player(pid)
	if not disk.is_empty():
		return RecordSanitize.migrate_record(disk)
	if registry.has_player(pid):
		return RecordSanitize.migrate_record(registry.get_player_data(pid))
	return {}

func _from_disk(pid: String) -> Dictionary:
	if _disk.has(pid):
		var hit: Dictionary = _disk[pid]
		_disk.erase(pid)   # re-inserted last: the Dictionary's order is the recency order
		_disk[pid] = hit
		return hit
	var entry := { "friends": [], "blocked": [], "last_seen": 0.0 }
	if persistence != null and is_instance_valid(persistence):
		var rec: Dictionary = persistence.load_player(pid)
		if not rec.is_empty():
			var m := RecordSanitize.migrate_record(rec)
			entry = { "friends": m["friends"], "blocked": m["blocked"], "last_seen": float(m["last_seen"]) }
	_remember(pid, entry)
	return entry

func _remember(pid: String, entry: Dictionary) -> void:
	_disk.erase(pid)
	while _disk.size() >= MAX_CACHED:
		_disk.erase(_disk.keys()[0])
	_disk[pid] = entry
