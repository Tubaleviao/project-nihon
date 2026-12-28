extends RefCounted
## Moderation store (Phase 344) — the host's ban and mute lists and its audit log, in the world's save folder:
## `moderation.json` and `moderation.log` (JSON lines). Both are written the moment they change, through `SaveTxn`, so a
## crash after a ban does not lose it. The lists and the log are bounded by the fabric's `Moderation.bounds`; entries
## that ended are dropped on load and before each write.

const Rules := preload("res://src/admin/moderation_rules.gd")
const SaveTxn := preload("res://src/persistence/save_txn.gd")
const Diag := preload("res://src/core/diag.gd")

const FILE := "moderation.json"
const LOG := "moderation.log"
const BROKEN_EXT := ".broken"

## () -> String: the save folder, ending in "/". Read at each use, since a boot may pick the folder after this is made
## (`--save-dir`, a menu world); unset or "" keeps everything in memory (a test rig).
var dir_source: Callable = Callable()
## () -> int: unix seconds (tests drive it); unset reads the system clock.
var now_unix: Callable = Callable()
## Test hook, see `SaveTxn`.
var fault: Callable = Callable()

var _bans: Dictionary = {}    # identity -> entry
var _mutes: Dictionary = {}
var _loaded_dir: String = ""
## The log of a store with no folder.
var _memory_log: PackedStringArray = []

func now() -> int:
	return int(now_unix.call()) if now_unix.is_valid() else int(Time.get_unix_time_from_system())

func _dir() -> String:
	return str(dir_source.call()) if dir_source.is_valid() else ""

func bans() -> Dictionary:
	_ensure_loaded()
	return _bans

func mutes() -> Dictionary:
	_ensure_loaded()
	return _mutes

func _ensure_loaded() -> void:
	var dir := _dir()
	if dir == _loaded_dir:
		return
	_loaded_dir = dir
	_bans = {}
	_mutes = {}
	var path := dir + FILE
	if dir == "" or not FileAccess.file_exists(path):
		return
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK or not (json.data is Dictionary):
		# Kept beside it for the operator: the next write would otherwise replace every ban with an empty list.
		DirAccess.rename_absolute(path, path + BROKEN_EXT)
		Diag.error("Moderation: %s cannot be read, so no ban or mute is in force; it was moved to %s" % [path, path + BROKEN_EXT])
		return
	_bans = Rules.clean_entries(json.data.get("bans", null), now(), Rules.bound("maxBans"))
	_mutes = Rules.clean_entries(json.data.get("mutes", null), now(), Rules.bound("maxMutes"))
	var lost := Rules.lost_entries(json.data.get("bans", null), now(), Rules.bound("maxBans")) \
		+ Rules.lost_entries(json.data.get("mutes", null), now(), Rules.bound("maxMutes"))
	if lost > 0:
		# The next write leaves them out, so the operator keeps a copy to correct.
		DirAccess.copy_absolute(path, path + BROKEN_EXT)
		Diag.error("Moderation: %d entries of %s are not valid and are not in force; the file was copied to %s" % [lost, path, path + BROKEN_EXT])

## Put `entry` for `id` into `entries` (`bans()` or `mutes()`). False, with nothing changed, when the list is full of
## entries that still hold: an old ban is never dropped to make room.
func put(entries: Dictionary, id: String, entry: Dictionary, cap: int) -> bool:
	_drop_ended(entries)
	if not entries.has(id) and entries.size() >= cap:
		return false
	entries[id] = entry
	return true

func _drop_ended(entries: Dictionary) -> void:
	for id in entries.keys():
		if not Rules.active(entries[id], now()):
			entries.erase(id)

## Write both lists. False when the disk refused them (they still hold in memory).
func save() -> bool:
	_drop_ended(_bans)
	_drop_ended(_mutes)
	if _loaded_dir == "":
		return true
	DirAccess.make_dir_recursive_absolute(_loaded_dir)
	return SaveTxn.replace_text(_loaded_dir + FILE, JSON.stringify({ "version": 1, "bans": _bans, "mutes": _mutes }, "\t"), fault) == OK

## Every line of the audit log, oldest first.
func log_lines() -> PackedStringArray:
	var path := _dir() + LOG
	if _dir() == "":
		return _memory_log
	return FileAccess.get_file_as_string(path).split("\n", false) if FileAccess.file_exists(path) else PackedStringArray()

## Append one action to the audit log; past `maxLogLines` the oldest lines go. False when it could not be written.
func log_action(record: Dictionary) -> bool:
	var lines := log_lines()
	lines.append(JSON.stringify(record))
	var cap := Rules.bound("maxLogLines")
	if lines.size() > cap:
		lines = lines.slice(lines.size() - cap)
	var dir := _dir()
	if dir == "":
		_memory_log = lines
		return true
	DirAccess.make_dir_recursive_absolute(dir)
	return SaveTxn.replace_text(dir + LOG, "\n".join(lines) + "\n", fault) == OK
