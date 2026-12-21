extends RefCounted
## Phase 347 — the host's side of world backups: where they live, the policy flag, the rate limit and one snapshot
## run (snapshot, then prune). Pure over paths and times so the suite drives it without a world.
const BackupRules := preload("res://src/persistence/backup_rules.gd")
const BackupStore := preload("res://src/persistence/backup_store.gd")

## A world's snapshots live beside its save dir (`user://saves/server/` -> `user://saves/server.backups/`), so two worlds
## or two `--save-dir`s never share, prune or restore each other's snapshots.
const BACKUPS_SUFFIX := ".backups/"
const POLICY_ARG := "--backup-policy"
## An automatic snapshot waits this long after the last one; `/backup` waits `MANUAL_GAP_SECS`.
const AUTO_GAP_SECS := 3600
const MANUAL_GAP_SECS := 60
## After a failed snapshot the next automatic try waits this long.
const RETRY_GAP_SECS := 300

static func backups_dir_for(save_dir: String) -> String:
	return save_dir.trim_suffix("/") + BACKUPS_SUFFIX

## The policy from user args (`--backup-policy=6,7,4,2147483648`), defaults when absent.
static func policy_from_args(args: Array) -> Dictionary:
	for a in args:
		if str(a).begins_with(POLICY_ARG + "="):
			return BackupRules.parse_policy(str(a).trim_prefix(POLICY_ARG + "="))
	return BackupRules.parse_policy("")

## Whether a snapshot may be taken at `now` given the last one taken (0 = never).
static func due(last_unix: int, now: int, gap: int) -> bool:
	return last_unix <= 0 or now - last_unix >= gap

## One run: snapshot `save_dir` now, then prune. `{ "err": int, "stamp": String, "pruned": Array }`.
static func run(save_dir: String, backups_dir: String, journals: Array, policy: Dictionary, now: int) -> Dictionary:
	var stamp := BackupRules.stamp_for(now)
	var max_bytes := int(policy.get("max_bytes", BackupRules.DEFAULT_MAX_BYTES))
	var err := BackupStore.snapshot(save_dir, backups_dir, stamp, journals, max_bytes)
	var pruned: Array = []
	if err == ERR_OUT_OF_MEMORY:
		# At the cap: free room by pruning (retention, then oldest first) for the room this snapshot needs, then retry once.
		var room := maxi(max_bytes - BackupStore.need_bytes(save_dir), 0)
		var tight := policy.duplicate()
		tight["max_bytes"] = room
		pruned = BackupStore.prune(backups_dir, tight, now)
		err = BackupStore.snapshot(save_dir, backups_dir, stamp, journals, max_bytes)
	if err == OK:
		pruned.append_array(BackupStore.prune(backups_dir, policy, now))
	return { "err": err, "stamp": stamp, "pruned": pruned }

## `--list-backups` text: one line per snapshot, `stamp  bytes  ok|BAD`.
static func list_lines(backups_dir: String) -> Array:
	var out: Array = []
	for s in BackupStore.list(backups_dir):
		out.append("%s  %d bytes  %s" % [s, BackupStore.size_of(backups_dir, s), "ok" if BackupStore.verify(backups_dir, s) else "BAD"])
	return out

## The log lines of a boot integrity check (`BackupStore.integrity_check` problems), naming the restore command.
static func integrity_lines(problems: Array) -> Array:
	var out: Array = []
	for p in problems:
		var line := "[Backup] broken save file %s (%s)" % [p["path"], p["why"]]
		if str(p["restore_from"]) != "":
			line += " — verified snapshot %s holds it: run with --server -- --restore-backup %s" % [p["restore_from"], p["restore_from"]]
		out.append(line)
	return out
