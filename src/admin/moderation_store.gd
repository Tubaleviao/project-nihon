extends RefCounted
## Phase 344 — the host's ban and mute lists (`moderation.json`) and its audit log (`moderation.log`, one JSON object a
## line), both in the save folder and both bounded. The lists are written on every change, before the admin is told it
## is done; expired entries go on load. A list file that cannot be read is kept aside, never overwritten.
##
## An entry: { key, account, name, handle, until, reason, by, at }. `until` 0 is permanent.

const Rules := preload("res://src/admin/moderation_rules.gd")
const SaveTxn := preload("res://src/persistence/save_txn.gd")
const Diag := preload("res://src/core/diag.gd")
const FILE := "moderation.json"
const LOG_FILE := "moderation.log"
const KINDS := { "bans": "maxBans", "mutes": "maxMutes" }

## `() -> String` the save folder, asked at the first use (a menu world picks its folder late); "" keeps all in memory.
var dir_of: Callable = func() -> String: return ""
## `() -> float` unix seconds.
var clock: Callable = Time.get_unix_time_from_system

var _lists: Dictionary = { "bans": [], "mutes": [] }
var _log: Array = []
var _dir := ""
var _loaded := false

func entries(kind: String) -> Array:
	_load()
	_drop_expired()
	return _lists[kind]

## The active entry naming this player, or {}. `accounts` are the account ids the connection or player may be known by.
func find(kind: String, fingerprint: String, accounts: Array) -> Dictionary:
	for e: Dictionary in entries(kind):
		if Rules.names(e, fingerprint, accounts):
			return e
	return {}

## Add an entry, replacing one for the same player. "" or a refusal key; a refusal changes nothing.
func add(kind: String, entry: Dictionary) -> String:
	var list: Array = entries(kind)
	var kept := list.filter(func(e: Dictionary) -> bool: return not Rules.names(e, str(entry["key"]), [entry["account"]]))
	if kept.size() >= Rules.bound(KINDS[kind]):
		return "moderation.err.full"
	kept.append(entry)
	return _replace(kind, kept)

func remove(kind: String, entry: Dictionary) -> String:
	return _replace(kind, entries(kind).filter(func(e: Dictionary) -> bool: return not is_same(e, entry)))

## The entry an admin names by the player's name or handle as it was, or by the start of the key; {} when none or when
## the start of a key fits more than one.
func named(kind: String, typed: String) -> Dictionary:
	var want := typed.to_lower()
	var by_key: Array = []
	for e: Dictionary in entries(kind):
		if str(e["name"]).to_lower() == want or str(e["handle"]).to_lower() == want:
			return e
		if want.length() >= 8 and str(e["key"]).get_slice(":", 1).begins_with(want):
			by_key.append(e)
	return by_key[0] if by_key.size() == 1 else {}

## A player banned before their account had a key has now shown one: the entry holds the key from here on.
func learn_key(entry: Dictionary, fingerprint: String) -> void:
	if str(entry["key"]) == "" and fingerprint != "":
		entry["key"] = fingerprint
		_save(_lists)

func audit(actor: String, action: String, target: String, duration: String, reason: String) -> void:
	_load()
	var line := JSON.stringify({ "time": Time.get_datetime_string_from_unix_time(int(clock.call())) + "Z", "actor": actor,
		"action": action, "target": target, "duration": duration, "reason": reason })
	_log.append(line)
	var over := _log.size() - Rules.bound("maxAuditLines")
	if over > 0:
		_log = _log.slice(over)
	if _dir != "" and SaveTxn.replace_text(_dir.path_join(LOG_FILE), "\n".join(PackedStringArray(_log)) + "\n") != OK:
		Diag.error("[Moderation] the audit log could not be written")

func audit_lines() -> Array:
	_load()
	return _log.duplicate()

func _replace(kind: String, list: Array) -> String:
	var next := _lists.duplicate()
	next[kind] = list
	if not _save(next):
		return "moderation.err.not_saved"
	_lists = next
	return ""

func _save(lists: Dictionary) -> bool:
	if _dir == "":
		return true
	return SaveTxn.replace_text(_dir.path_join(FILE), JSON.stringify(lists, "\t")) == OK

func _drop_expired() -> void:
	var now: float = clock.call()
	for kind: String in KINDS:
		_lists[kind] = (_lists[kind] as Array).filter(func(e: Dictionary) -> bool: return Rules.is_active(e, now))

func _load() -> void:
	if _loaded:
		return
	_loaded = true
	_dir = str(dir_of.call())
	if _dir == "":
		return
	DirAccess.make_dir_recursive_absolute(_dir)
	var path := _dir.path_join(FILE)
	if FileAccess.file_exists(path):
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if data is Dictionary and data.get("bans") is Array and data.get("mutes") is Array:
			for kind: String in KINDS:
				for raw: Variant in data[kind]:
					var e := _clean(raw)
					if not e.is_empty() and (_lists[kind] as Array).size() < Rules.bound(KINDS[kind]):
						_lists[kind].append(e)
		else:
			var aside := "%s.unreadable-%d" % [path, int(clock.call())]
			DirAccess.rename_absolute(path, aside)
			Diag.error("[Moderation] %s cannot be read: NO BAN OR MUTE IS IN FORCE. It is kept as %s" % [path, aside])
	var log_path := _dir.path_join(LOG_FILE)
	if FileAccess.file_exists(log_path):
		_log = Array(FileAccess.get_file_as_string(log_path).split("\n", false)).slice(-Rules.bound("maxAuditLines"))
	_drop_expired()

static func _clean(raw: Variant) -> Dictionary:
	if not raw is Dictionary or not (raw.get("until") is float or raw.get("until") is int):
		return {}
	var out := { "until": float(raw["until"]), "at": float(raw["at"]) if raw.get("at") is float else 0.0 }
	for k: String in ["key", "account", "name", "handle", "reason", "by"]:
		out[k] = str(raw.get(k, "")).left(200)
	return out if out["key"] != "" or out["account"] != "" else {}
