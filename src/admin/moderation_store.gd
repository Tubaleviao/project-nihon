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
## Called when a file that could not be read is read at last: its bans were not in force until now.
var on_late_read: Callable = Callable()
## Test hook, see `SaveTxn`.
var fault: Callable = Callable()

var _bans: Dictionary = {}    # identity -> entry
var _mutes: Dictionary = {}
var _loaded_dir: String = ""
## True while the file is there but could not be opened or moved aside: it is tried again at each use and never written over.
var _held := false
## Test hook: the read of `moderation.json` fails while it is set, as when another program locks it.
var fail_open := false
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

## Read the lists now, at host boot, so a file that cannot be opened is known before anyone joins. False while it cannot be.
func load_now() -> bool:
	_ensure_loaded()
	return not _held

func _ensure_loaded() -> void:
	var was_held := _held
	_read_file()
	if was_held and not _held and on_late_read.is_valid():
		on_late_read.call()

func _read_file() -> void:
	var dir := _dir()
	if dir == _loaded_dir and not _held:
		return
	if dir != _loaded_dir:
		_loaded_dir = dir
		_bans = {}
		_mutes = {}
		_held = false
	var path := dir + FILE
	if dir == "" or not FileAccess.file_exists(path):
		_held = false
		return
	var file: FileAccess = FileAccess.open(path, FileAccess.READ) if not fail_open else null
	if file == null:
		_hold("Moderation: %s cannot be opened (%s), so its bans and mutes are not in force; it is left as it is" % [path, error_string(FileAccess.get_open_error())])
		return
	var text := file.get_as_text()
	file.close()
	var json := JSON.new()
	if json.parse(text) != OK or not (json.data is Dictionary):
		# Kept beside it for the operator: the next write would otherwise replace every ban with an empty list.
		var aside := _broken_path(path, text)
		var err := DirAccess.rename_absolute(path, aside)
		if err != OK:
			_hold("Moderation: %s is not valid, so its bans and mutes are not in force, and it could not be moved to %s (%s)" % [path, aside, error_string(err)])
			return
		_held = false
		Diag.error("Moderation: %s is not valid, so no ban or mute is in force; it was moved to %s" % [path, aside])
		return
	_held = false
	# Merged in place: an entry made while the file was held stays, and wins.
	_bans.merge(Rules.clean_entries(json.data.get("bans", null), now(), Rules.bound("maxBans")))
	_mutes.merge(Rules.clean_entries(json.data.get("mutes", null), now(), Rules.bound("maxMutes")))
	var lost := Rules.lost_entries(json.data.get("bans", null), now(), Rules.bound("maxBans")) \
		+ Rules.lost_entries(json.data.get("mutes", null), now(), Rules.bound("maxMutes"))
	if lost > 0:
		# The next write leaves them out, so the operator keeps a copy to correct.
		var copy := _broken_path(path, text)
		var err := DirAccess.copy_absolute(path, copy)
		Diag.error("Moderation: %d entries of %s are not valid and are not in force; %s" % [lost, path,
			"the file was copied to %s" % copy if err == OK else "it could not be copied to %s (%s)" % [copy, error_string(err)]])

func _hold(why: String) -> void:
	if not _held:
		Diag.error(why)
	_held = true

## Where a bad file holding `text` is kept: `<path>.broken`, or `.broken-2`, `.broken-3`… when an earlier, different one
## has the name. The same text kept twice (a restart before the operator repaired it) is one file.
static func _broken_path(path: String, text: String) -> String:
	var out := path + BROKEN_EXT
	var n := 2
	while FileAccess.file_exists(out) and FileAccess.get_file_as_string(out) != text:
		out = "%s%s-%d" % [path, BROKEN_EXT, n]
		n += 1
	return out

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

## Write both lists. False when the disk refused them, or the file there could not be read (they still hold in memory).
func save() -> bool:
	_ensure_loaded()
	if _held:
		return false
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

## Append one action to the audit log; past `maxLogLines` the oldest lines go. False when it could not be written, or
## when the log there cannot be read: writing would replace it with this one line.
func log_action(record: Dictionary) -> bool:
	var path := _dir() + LOG
	if _dir() != "" and FileAccess.file_exists(path) and FileAccess.open(path, FileAccess.READ) == null:
		Diag.error("Moderation: %s cannot be opened (%s), so the action was not logged" % [path, error_string(FileAccess.get_open_error())])
		return false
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
