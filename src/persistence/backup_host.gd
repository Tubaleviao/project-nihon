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

## A last snapshot stamped at most this far ahead of the clock still counts for the schedule: the clock runs a little
## behind. One further ahead was stamped by a clock that was wrong, and says nothing (#1017).
const SCHEDULE_SLACK_SECS := 3600

## Whether a snapshot may be taken at `now` given the last one taken (0 = never).
static func due(last_unix: int, now: int, gap: int) -> bool:
	return last_unix <= 0 or now - last_unix >= gap or last_unix - now > SCHEDULE_SLACK_SECS

## One run: snapshot `save_dir` now, then prune. `{ "err": int, "stamp": String, "pruned": Array, "cap_too_small": bool }`.
##
## #930: the new snapshot is staged and promoted BEFORE anything is pruned, so a copy that fails (a journal appeared, a
## commit ran mid-copy, a disk error) never costs an old snapshot. Once it is in place, prune keeps the policy's picks
## and thins them to fit the cap (`BackupRules.over_cap`); the new one is never dropped. A cap smaller than one snapshot of
## the save can never be met: that run refuses before copying (ERR_OUT_OF_MEMORY with `cap_too_small`), prunes nothing
## and leaves every existing snapshot in place.
static func run(save_dir: String, backups_dir: String, journals: Array, policy: Dictionary, now: int, mid_copy: Callable = Callable()) -> Dictionary:
	var stamp := BackupRules.stamp_for(now)
	var out := { "err": OK, "stamp": stamp, "pruned": [], "cap_too_small": false }
	var max_bytes := int(policy.get("max_bytes", BackupRules.DEFAULT_MAX_BYTES))
	if BackupStore.need_bytes(save_dir) > max_bytes:
		out["err"] = ERR_OUT_OF_MEMORY
		out["cap_too_small"] = true
		return out
	var err := BackupStore.stage(save_dir, backups_dir, stamp, journals, mid_copy)
	if err == OK:
		err = BackupStore.promote(backups_dir, stamp)
	else:
		BackupStore.discard_staged(backups_dir, stamp)
	out["err"] = err
	if err == OK:
		out["pruned"] = BackupStore.prune(backups_dir, policy, now)
	return out

## Whether a failed run's error is transient: a save was writing (a journal appeared, or a commit ran during the copy).
## The host retries such a run at the next save instead of waiting out `RETRY_GAP_SECS`, and does not log it as an error.
static func transient(err: int) -> bool:
	return err == ERR_BUSY

## The log line of a finished run (`run`'s result). Errors name the cause; a too-small cap says so and names the flag.
static func result_line(r: Dictionary) -> String:
	var err := int(r.get("err", OK))
	if err == OK:
		return "[Backup] snapshot %s taken, %d pruned" % [r["stamp"], (r.get("pruned", []) as Array).size()]
	if bool(r.get("cap_too_small", false)):
		return "[Backup] snapshot %s skipped — the save is larger than the disk cap; raise it with %s=h,d,w,<bytes>" % [r["stamp"], POLICY_ARG]
	if transient(err):
		return "[Backup] snapshot %s deferred — a save was writing; retried after the next save" % r["stamp"]
	return "[Backup] snapshot %s failed — %s" % [r["stamp"], error_string(err)]

## The time the automatic schedule counts from at process start (#930): the newest snapshot on disk that is not stamped
## more than `SCHEDULE_SLACK_SECS` later than `now` (a stamp from a clock that was wrong says nothing about when the last one was taken). A process that
## restarts every few minutes then keeps its last good hourly snapshot instead of replacing it with one taken right
## after each boot.
static func seed_last(backups_dir: String, now: int) -> int:
	return BackupStore.newest_unix(backups_dir, now + SCHEDULE_SLACK_SECS)

## Whether `--restore-backup <stamp>` names a snapshot that exists under `backups_dir`.
static func known_stamp(backups_dir: String, stamp: String) -> bool:
	return BackupStore.list(backups_dir).has(stamp)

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
		if str(p.get("later", "")) != "":
			line += ". Snapshot %s holds it too and is stamped later than this machine's clock: if the clock is behind, restore that one" % p["later"]
		out.append(line)
	return out
