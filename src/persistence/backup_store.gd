extends RefCounted
## Phase 347 — world snapshots on disk (host). A snapshot copies the save's player, account, settlement and region
## files into `<backups_dir>/<stamp>/` with a `manifest.json` of every file's size and SHA-256.
##
## Never during a `SaveTxn`: `snapshot` refuses (ERR_BUSY) while any of `journals` exists, and also when a commit ran
## while the files were being copied (`SaveTxn.commits` moved, or a journal appeared): the copy could hold one side of a
## two-file write. Pure file work on paths, so the region copies may run on a worker thread.
##
## A snapshot is written in two steps: `stage` copies into `<stamp>.partial/` and `promote` renames it into place. The
## host stages first and prunes only after the new snapshot is safely on disk (#930), so a failed copy never costs an
## old snapshot.
const BackupRules := preload("res://src/persistence/backup_rules.gd")
const SaveTxn := preload("res://src/persistence/save_txn.gd")
const RegionStore := preload("res://src/persistence/region_store.gd")

const MANIFEST := "manifest.json"
const ASIDE_FORMAT := "%s.before-restore-%d"
## A second restore in the same second gets `-2`, `-3`, … after the aside name, so it never merges into the first's.
const ASIDE_SUFFIX_FORMAT := "%s-%d"
const STAGING_SUFFIX := ".partial"
## The save's own record files the boot check reads (#930): the world record and each player's record. Region files are
## known by `RegionStore.region_from_file_name`. Anything else in the save dir is copied by a snapshot but not checked.
const WORLD_FILE := "world.json"
const PLAYER_PREFIX := "player_"
## Phase 344 — a restore keeps the live copy of these when there is one: going back to an older world must not lift the
## bans and mutes made since. A save folder that lost
## the file, or whose copy does not parse, gets the snapshot's.
const KEPT_ON_RESTORE := ["moderation.json"]
## Files copied: every top-level `.json` of the save dir (world, player_*, accounts, settlements) and `regions/*.json`.
const REGIONS_SUBDIR := "regions/"

## Relative paths (forward slashes) of the files a snapshot of `save_dir` holds.
static func save_files(save_dir: String) -> Array:
	var out: Array = []
	for f in DirAccess.get_files_at(save_dir):
		if f.ends_with(".json") and f != MANIFEST:
			out.append(f)
	for f in DirAccess.get_files_at(save_dir.path_join(REGIONS_SUBDIR.trim_suffix("/"))):
		if f.ends_with(".json"):
			out.append(REGIONS_SUBDIR + f)
	out.sort()
	return out

## Bytes a snapshot of `save_dir` would take.
static func need_bytes(save_dir: String) -> int:
	var need := 0
	for rel in save_files(save_dir):
		var f := FileAccess.open(save_dir.path_join(rel), FileAccess.READ)
		if f != null:
			need += f.get_length()
	return need

static func _journal_live(journals: Array) -> bool:
	for j in journals:
		if str(j) != "" and FileAccess.file_exists(str(j)):
			return true
	return false

## Take a snapshot named `stamp`. OK, ERR_BUSY (a save journal is in flight, or a commit ran during the copy),
## ERR_OUT_OF_MEMORY (it would pass the cap), ERR_ALREADY_EXISTS or a file error. Nothing is left behind on a failure.
static func snapshot(save_dir: String, backups_dir: String, stamp: String, journals: Array = [], max_bytes: int = BackupRules.DEFAULT_MAX_BYTES) -> int:
	if _journal_live(journals):
		return ERR_BUSY
	if DirAccess.dir_exists_absolute(backups_dir.path_join(stamp)):
		return ERR_ALREADY_EXISTS
	if stored_bytes(backups_dir) + need_bytes(save_dir) > max_bytes:
		return ERR_OUT_OF_MEMORY
	var err := stage(save_dir, backups_dir, stamp, journals)
	if err != OK:
		return err
	return promote(backups_dir, stamp)

## Bytes all finished snapshots under `backups_dir` take (from their manifests).
static func stored_bytes(backups_dir: String) -> int:
	var have := 0
	for s in list(backups_dir):
		have += int(size_of(backups_dir, s))
	return have

## The staging folder of `stamp`.
static func staging_dir(backups_dir: String, stamp: String) -> String:
	return backups_dir.path_join(stamp + STAGING_SUFFIX)

## Copy the save into `<stamp>.partial/` with its manifest; `promote` makes it a snapshot. No cap check here: the caller
## decides what may be pruned once the copy is safe. ERR_BUSY when a journal is live before the copy, or when a commit
## started or ended during it (the staging folder is removed then). `mid_copy` is a test hook called after the first
## file is copied, to drive a commit into the copy window.
static func stage(save_dir: String, backups_dir: String, stamp: String, journals: Array = [], mid_copy: Callable = Callable()) -> int:
	if _journal_live(journals):
		return ERR_BUSY
	if DirAccess.dir_exists_absolute(backups_dir.path_join(stamp)):
		return ERR_ALREADY_EXISTS
	var commits_before := SaveTxn.commits
	var staging := staging_dir(backups_dir, stamp)
	_remove_tree(staging)
	DirAccess.make_dir_recursive_absolute(staging)
	var manifest := {}
	for rel in save_files(save_dir):
		var bytes := FileAccess.get_file_as_bytes(save_dir.path_join(rel))
		if bytes.is_empty() and FileAccess.get_open_error() != OK:
			var rerr := FileAccess.get_open_error()
			_remove_tree(staging)
			# A file listed a moment ago and gone now was renamed by a commit (`.bak` then `.tmp` into place): busy, not broken.
			return ERR_BUSY if not FileAccess.file_exists(save_dir.path_join(rel)) else rerr
		var target := staging.path_join(rel)
		DirAccess.make_dir_recursive_absolute(target.get_base_dir())
		var err := SaveTxn.write_bytes(target, bytes)   # Phase 383: a short copy is not a snapshot
		if err != OK:
			_remove_tree(staging)
			return err
		manifest[rel] = { "size": bytes.size(), "sha256": _sha(bytes) }
		if mid_copy.is_valid():
			mid_copy.call()
			mid_copy = Callable()
	# #930: a commit that ran during the copy (a friend pair's `players.journal`, written on the main thread) may have
	# landed one of its files before the copy read it and the other after: the snapshot would hold half a write.
	if SaveTxn.commits != commits_before or _journal_live(journals):
		_remove_tree(staging)
		return ERR_BUSY
	var seq := 1 + int(sequence(backups_dir).values().reduce(func(a: int, b: int) -> int: return maxi(a, b), 0))
	var merr := SaveTxn.write_bytes(staging.path_join(MANIFEST), JSON.stringify({ "version": 1, "seq": seq, "files": manifest }).to_utf8_buffer())
	if merr != OK:
		_remove_tree(staging)
	return merr

## Rename a staged snapshot into place. ERR_DOES_NOT_EXIST when nothing is staged under `stamp`.
static func promote(backups_dir: String, stamp: String) -> int:
	var staging := staging_dir(backups_dir, stamp)
	if not DirAccess.dir_exists_absolute(staging):
		return ERR_DOES_NOT_EXIST
	var err := DirAccess.rename_absolute(staging, backups_dir.path_join(stamp))
	if err != OK:
		_remove_tree(staging)
	return err

## Drop a staged snapshot that will not be promoted.
static func discard_staged(backups_dir: String, stamp: String) -> void:
	_remove_tree(staging_dir(backups_dir, stamp))

static func _sha(bytes: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	return ctx.finish().hex_encode()

## The snapshot stamps under `backups_dir`, oldest first (only valid stamps; partial folders are ignored).
static func list(backups_dir: String) -> Array:
	var out: Array = []
	if not DirAccess.dir_exists_absolute(backups_dir):
		return out
	for d in DirAccess.get_directories_at(backups_dir):
		if BackupRules.unix_for(d) >= 0:
			out.append(d)
	out.sort()
	return out

## #1017 — {stamp: the number of its capture} for the snapshots under `backups_dir`, 0 for one from before the numbers.
## The clock may go back or ahead between two snapshots; the number only grows.
static func sequence(backups_dir: String) -> Dictionary:
	var out := {}
	for s in list(backups_dir):
		var n: Variant = _read_manifest(backups_dir.path_join(s)).get("seq", 0)
		out[s] = int(clampf(float(n), 0.0, MAX_SEQ)) if (n is int or n is float) and is_finite(float(n)) else 0
	return out
const MAX_SEQ := 1.0e15   # exact as a JSON number

## The unix time of the newest snapshot under `backups_dir` stamped no later than `now`, or 0 when there is none.
static func newest_unix(backups_dir: String, now: int) -> int:
	var all := list(backups_dir)
	all.reverse()
	for s in all:
		var t := BackupRules.unix_for(str(s))
		if t <= now:
			return maxi(t, 0)
	return 0

## Total bytes of the files in a snapshot (from its manifest; 0 when unreadable).
static func size_of(backups_dir: String, stamp: String) -> int:
	var m := _read_manifest(backups_dir.path_join(stamp))
	var total := 0
	for rel in m.get("files", {}):
		total += int(m["files"][rel].get("size", 0))
	return total

static func _read_manifest(dir: String) -> Dictionary:
	var f := FileAccess.open(dir.path_join(MANIFEST), FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary and parsed.get("files") is Dictionary else {}

## Whether every file in the snapshot's manifest exists with its recorded size and hash, and no other file is there.
static func verify(backups_dir: String, stamp: String) -> bool:
	return verify_file_list(backups_dir, stamp) == []

## The relative paths of `stamp` that fail verification (`[MANIFEST]` when the manifest itself is missing or bad).
static func verify_file_list(backups_dir: String, stamp: String) -> Array:
	var dir := backups_dir.path_join(stamp)
	var m := _read_manifest(dir)
	if m.is_empty():
		return [MANIFEST]
	var bad: Array = []
	for rel in m["files"]:
		var p := dir.path_join(rel)
		if not FileAccess.file_exists(p):
			bad.append(rel)
			continue
		var bytes := FileAccess.get_file_as_bytes(p)
		var e: Dictionary = m["files"][rel]
		if bytes.size() != int(e.get("size", -1)) or _sha(bytes) != str(e.get("sha256", "")):
			bad.append(rel)
	for rel in save_files(dir):
		if not m["files"].has(rel):
			bad.append(rel)
	return bad

## Delete the snapshots `keep` does not list, and any over the disk cap (`over_cap` picks which). The deleted stamps.
static func prune(backups_dir: String, policy: Dictionary, now: int) -> Array:
	if DirAccess.dir_exists_absolute(backups_dir):   # a crashed snapshot's staging folder (prune runs on the snapshot's own thread, never beside one)
		for d in DirAccess.get_directories_at(backups_dir):
			if d.ends_with(STAGING_SUFFIX):
				_remove_tree(backups_dir.path_join(d))
	var all := list(backups_dir)
	var seqs := sequence(backups_dir)
	var kept := BackupRules.keep(all, policy, now, seqs)
	var gone: Array = []
	for s in all:
		if not kept.has(s):
			_remove_tree(backups_dir.path_join(s))
			gone.append(s)
	var sizes := {}
	for s in kept:
		sizes[s] = size_of(backups_dir, s)
	for s in BackupRules.over_cap(sizes, int(policy.get("max_bytes", BackupRules.DEFAULT_MAX_BYTES)), now, seqs):
		_remove_tree(backups_dir.path_join(s))
		gone.append(s)
	return gone

## Restore `stamp` into `save_dir`: verify first (a mismatch returns ERR_FILE_CORRUPT and changes nothing), move the
## current save's files aside to `<save_dir>.before-restore-<unix>` (backups are not touched), copy the snapshot in. The live
## `KEPT_ON_RESTORE` files stay.
##
## #930: `stamp` must name a snapshot `list` returns (ERR_DOES_NOT_EXIST otherwise): a typo, a `.partial` folder or a
## path such as `../x` never reaches the file work. A second restore in the same second moves aside to a fresh folder.
static func restore(backups_dir: String, stamp: String, save_dir: String, now: int) -> int:
	if not list(backups_dir).has(stamp):
		return ERR_DOES_NOT_EXIST
	if not verify(backups_dir, stamp):
		return ERR_FILE_CORRUPT
	var aside := aside_dir(save_dir, now)
	var moved: Array = []
	var kept := KEPT_ON_RESTORE.filter(func(f: String) -> bool: return FileAccess.file_exists(save_dir.path_join(f)) and _file_problem(save_dir.path_join(f), false) == "")
	for rel in _live_files(save_dir).filter(func(f: String) -> bool: return not kept.has(f)):   # the json files AND the journals / `.bak` / `.tmp` leftovers: a stale journal would roll them over the restore at boot
		var to := aside.path_join(rel)
		DirAccess.make_dir_recursive_absolute(to.get_base_dir())
		var err := DirAccess.rename_absolute(save_dir.path_join(rel), to)
		if err != OK:
			_put_back(save_dir, aside, moved)
			return err
		moved.append(rel)
	var copied: Array = []
	for rel in save_files(backups_dir.path_join(stamp)).filter(func(f: String) -> bool: return not kept.has(f)):
		var dst := save_dir.path_join(rel)
		DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
		var err2 := DirAccess.copy_absolute(backups_dir.path_join(stamp).path_join(rel), dst)
		copied.append(rel)
		if err2 != OK:
			for c in copied:
				DirAccess.remove_absolute(save_dir.path_join(c))
			_put_back(save_dir, aside, moved)
			return err2
	return OK

## Where a restore at `now` moves the current save: `<save_dir>.before-restore-<now>`, or the first free
## `…-<now>-2`, `…-<now>-3` when an earlier restore in the same second took that name.
static func aside_dir(save_dir: String, now: int) -> String:
	var base := ASIDE_FORMAT % [save_dir.trim_suffix("/"), now]
	var aside := base
	var n := 2
	while DirAccess.dir_exists_absolute(aside) or FileAccess.file_exists(aside):
		aside = ASIDE_SUFFIX_FORMAT % [base, n]
		n += 1
	return aside

## Every file a restore must move aside: the snapshot set plus journals, `.bak` and `.tmp` files of the save dir.
static func _live_files(save_dir: String) -> Array:
	var out := save_files(save_dir)
	for sub in ["", REGIONS_SUBDIR]:
		var dir := save_dir if sub == "" else save_dir.path_join(REGIONS_SUBDIR.trim_suffix("/"))
		for f in DirAccess.get_files_at(dir):
			if f.ends_with(".json"):
				continue
			if f.ends_with(".journal") or f.ends_with(".bak") or f.ends_with(".tmp") or f.ends_with(SaveTxn.PREV_EXT):
				out.append(sub + f)
	return out

static func _put_back(save_dir: String, aside: String, moved: Array) -> void:
	for rel in moved:
		DirAccess.rename_absolute(aside.path_join(rel), save_dir.path_join(rel))

## Boot integrity: `[{ "path": rel, "why": "unparsable" | "bad_header", "restore_from": stamp or "", "later": stamp or "" }]` for each broken
## world/player record (must parse as a JSON object) and region file (must carry `version` and `chunks`). `restore_from`
## is the newest verified snapshot holding the same file whose copy is itself sound; one stamped more than
## `BackupRules.CLOCK_SLACK` later than `now` (the clock was once wrong; `now` < 0 = the system clock) is named only when
## no other holds it. `later` is then the newest sound one stamped that late, when `restore_from` is another: the clock may
## be the one that is behind, and only the operator can tell. Never repairs.
##
## #930: only the save's known file names are read (`checked_kind`), and a file that is gone by the time it is read
## (moved aside by a commit) is skipped, not reported. The server runs this on a worker thread after crash recovery.
static func integrity_check(save_dir: String, backups_dir: String, now: int = -1) -> Array:
	if now < 0:
		now = int(Time.get_unix_time_from_system())
	var problems: Array = []
	var verified := {}   # stamp -> bool: each snapshot is hashed at most once per check
	for rel in save_files(save_dir):
		var kind := checked_kind(rel)
		if kind == "":
			continue
		var path := save_dir.path_join(rel)
		var why := _file_problem(path, kind == "region")
		if why == "" or not FileAccess.file_exists(path):
			continue
		var stamps := list(backups_dir)
		stamps.reverse()
		var later := func(s: String) -> bool: return BackupRules.unix_for(s) > now + BackupRules.CLOCK_SLACK
		var from := _first_sound(backups_dir, stamps.filter(func(s: String) -> bool: return not later.call(s)), rel, verified)
		var ahead := _first_sound(backups_dir, stamps.filter(later), rel, verified)
		problems.append({ "path": rel, "why": why, "restore_from": from if from != "" else ahead, "later": ahead if from != "" else "" })
	return problems

## The first of `stamps` whose snapshot verifies and holds a sound `rel`, or "". `verified` keeps what was hashed.
static func _first_sound(backups_dir: String, stamps: Array, rel: String, verified: Dictionary) -> String:
	for s: String in stamps:
		if not FileAccess.file_exists(backups_dir.path_join(s).path_join(rel)):
			continue
		if not verified.has(s):
			verified[s] = verify(backups_dir, s)
		if verified[s] and _file_problem(backups_dir.path_join(s).path_join(rel), rel.begins_with(REGIONS_SUBDIR)) == "":
			return s
	return ""

## What the boot check reads `rel` as: "region" for `regions/r.<x>.<z>.json`, "record" for the world record and
## `player_*.json`, "" for anything else (not checked).
static func checked_kind(rel: String) -> String:
	if rel.begins_with(REGIONS_SUBDIR):
		var name := rel.trim_prefix(REGIONS_SUBDIR)
		return "region" if not name.contains("/") and bool(RegionStore.region_from_file_name(name)["ok"]) else ""
	if rel.contains("/"):
		return ""
	if rel == WORLD_FILE or (rel.begins_with(PLAYER_PREFIX) and rel.ends_with(".json") and rel.length() > PLAYER_PREFIX.length() + 5):
		return "record"
	return ""

static func _file_problem(path: String, is_region: bool) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return "unparsable"
	var json := JSON.new()
	if json.parse(f.get_as_text()) != OK or not json.data is Dictionary:   # `parse`, not `parse_string`: no engine error line
		return "unparsable"
	var parsed: Dictionary = json.data
	if is_region and (not parsed.has("version") or not parsed.get("chunks") is Dictionary):
		return "bad_header"
	return ""

static func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for f in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(f))
	for d in DirAccess.get_directories_at(path):
		_remove_tree(path.path_join(d))
	DirAccess.remove_absolute(path)
