extends "res://src/tests/test_support.gd"
## Issue #930 — follow-ups from the PR #929 review of world backups (Phase 347): a commit during the copy, pruning only
## after the new snapshot is safe, a too-small cap, the schedule seeded from disk, transient ERR_BUSY, the restore
## stamp check and same-second aside folders, and the boot integrity check (known names, after recovery, on a worker).

const BackupRules := preload("res://src/persistence/backup_rules.gd")
const BackupStore := preload("res://src/persistence/backup_store.gd")
const BackupHost := preload("res://src/persistence/backup_host.gd")
const SaveTxnScript := preload("res://src/persistence/save_txn.gd")

const NOW := 1766232000


func register() -> void:
	_run_test("backups #930: a commit during the copy makes the snapshot refuse itself, leaving nothing", _test_commit_mid_copy)
	_run_test("backups #930: SaveTxn counts each commit at its start and at its end", _test_commit_counter)
	_run_test("backups #930: a failed copy at the cap prunes nothing; a cap under two snapshots still rolls over", _test_stage_before_prune)
	_run_test("backups #930: a cap smaller than the save refuses up front and keeps every snapshot", _test_cap_too_small)
	_run_test("backups #930: the schedule counts from the newest snapshot on disk", _test_seed_last)
	_run_test("backups #930: result lines and the transient ERR_BUSY", _test_result_lines)
	_run_test("backups #930: a restore needs a listed stamp; a second restore in one second gets its own aside", _test_restore_stamp)
	_run_test("backups #930: the boot check reads only the save's known file names", _test_integrity_known_names)
	_run_test("backups #930: wiring seeds the schedule from disk and treats ERR_BUSY as transient", _test_wiring_schedule)
	_run_test("backups #930: wiring runs the boot check on a worker, and skips it while a journal is in place", _test_wiring_integrity)


func _fresh_dir() -> String:
	var d := "user://test_backup930_%d_%d" % [Time.get_ticks_usec(), randi()]
	DirAccess.make_dir_recursive_absolute(d.path_join("save/regions"))
	return d


func _put(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func _read(path: String) -> String:
	return FileAccess.get_file_as_string(path)


func _fill(root: String) -> void:
	_put(root.path_join("save/world.json"), '{"seed":1}')
	_put(root.path_join("save/player_a.json"), '{"id":"a","friends":[]}')
	_put(root.path_join("save/player_b.json"), '{"id":"b","friends":[]}')
	_put(root.path_join("save/regions/r.0.0.json"), '{"version":2,"chunks":{}}')


## A friend pair written the way `PersistenceSlice.save_players_together` writes it: both records staged as `.tmp`,
## then one `SaveTxnScript.commit` under `players.journal`.
func _commit_friend_pair(save: String) -> int:
	var ops: Array = []
	for pid in ["a", "b"]:
		var path := save.path_join("player_%s.json" % pid)
		var tmp := path + SaveTxnScript.TMP_EXT
		_put(tmp, '{"id":"%s","friends":["%s"]}' % [pid, "b" if pid == "a" else "a"])
		ops.append({ "path": path, "tmp": tmp, "kind": "player" })
	return SaveTxnScript.commit(ops, save.path_join("players.journal"))


func _partials(back: String) -> Array:
	var out: Array = []
	if not DirAccess.dir_exists_absolute(back):
		return out
	for d in DirAccess.get_directories_at(back):
		if d.ends_with(BackupStore.STAGING_SUFFIX):
			out.append(d)
	return out


func _test_commit_mid_copy() -> void:
	var root := _fresh_dir()
	_fill(root)
	var save := root.path_join("save")
	var back := root.path_join("backups")
	var journals := [save.path_join("save.journal"), save.path_join("players.journal")]
	# The friend pair lands after the copy read the first file (player_a) and before it reads player_b.
	var committed := [-1]
	var hook := func() -> void: committed[0] = _commit_friend_pair(save)
	var err := BackupStore.stage(save, back, "20261220-100000", journals, hook)
	assert_eq(committed[0], OK, "the friend pair committed during the copy")
	assert_eq(err, ERR_BUSY, "the snapshot refuses itself")
	assert_eq(_partials(back), [], "its staging folder is gone")
	assert_eq(BackupStore.list(back), [], "no snapshot was made")
	assert_true(_read(save.path_join("player_a.json")).contains('"b"'), "the commit itself landed")
	# The same pair, now settled: the next copy is whole and both sides agree.
	assert_eq(BackupStore.snapshot(save, back, "20261220-100000", journals), OK, "the retry snapshots")
	var a: Dictionary = JSON.parse_string(_read(back.path_join("20261220-100000/player_a.json")))
	var b: Dictionary = JSON.parse_string(_read(back.path_join("20261220-100000/player_b.json")))
	assert_eq(a["friends"], ["b"], "A lists B in the snapshot")
	assert_eq(b["friends"], ["a"], "and B lists A")
	# A journal that appears mid-copy (a commit still in flight when the copy ends) is refused the same way.
	var journal_hook := func() -> void: _put(save.path_join("players.journal"), "{}")
	assert_eq(BackupStore.stage(save, back, "20261220-110000", journals, journal_hook), ERR_BUSY, "a journal at the end of the copy refuses")
	assert_eq(_partials(back), [], "and leaves no staging folder")
	DirAccess.remove_absolute(save.path_join("players.journal"))
	# A hook that commits nothing leaves the copy whole.
	assert_eq(BackupStore.stage(save, back, "20261220-120000", journals, func() -> void: pass), OK, "a quiet copy stages")
	assert_eq(BackupStore.promote(back, "20261220-120000"), OK, "and promotes")
	assert_true(BackupStore.verify(back, "20261220-120000"), "into a verified snapshot")
	assert_eq(BackupStore.promote(back, "20261220-130000"), ERR_DOES_NOT_EXIST, "nothing staged, nothing promoted")
	BackupStore._remove_tree(root)


func _test_commit_counter() -> void:
	var root := _fresh_dir()
	_fill(root)
	var save := root.path_join("save")
	var before := SaveTxnScript.commits
	assert_eq(SaveTxnScript.commit([], save.path_join("players.journal")), OK, "an empty commit is a no-op")
	assert_eq(SaveTxnScript.commits, before, "and counts nothing")
	assert_eq(_commit_friend_pair(save), OK, "a pair commits")
	assert_eq(SaveTxnScript.commits, before + 2, "a commit counts at its start and at its end")
	# A refused commit (another transaction's journal holds a `.bak`) still moved the count: a reader must re-check.
	_put(save.path_join("save.journal"), "{}")
	_put(save.path_join("player_a.json.bak"), "{}")
	var path := save.path_join("player_a.json")
	_put(path + SaveTxnScript.TMP_EXT, "{}")
	var mid := SaveTxnScript.commits
	var err := SaveTxnScript.commit([{ "path": path, "tmp": path + SaveTxnScript.TMP_EXT, "kind": "player" }], save.path_join("players.journal"), Callable(), [save.path_join("save.journal")])
	assert_eq(err, ERR_BUSY, "a commit under a foreign journal is deferred")
	assert_eq(SaveTxnScript.commits, mid + 2, "and still counted")
	BackupStore._remove_tree(root)


func _test_stage_before_prune() -> void:
	var root := _fresh_dir()
	_fill(root)
	var save := root.path_join("save")
	var back := root.path_join("backups")
	var need := BackupStore.need_bytes(save)
	var journals := [save.path_join("players.journal")]
	var policy := BackupRules.parse_policy("6,7,4,%d" % (need * 2))
	assert_eq(BackupHost.run(save, back, journals, policy, NOW - 7200)["err"], OK, "first")
	assert_eq(BackupHost.run(save, back, journals, policy, NOW - 3600)["err"], OK, "second: the store is at its cap")
	var before := BackupStore.list(back)
	assert_eq(before.size(), 2, "two snapshots on disk")
	# The third copy fails mid-way: under the old order the oldest was already pruned to make room.
	var hook := func() -> void: _put(save.path_join("players.journal"), "{}")
	var r := BackupHost.run(save, back, journals, policy, NOW, hook)
	assert_eq(r["err"], ERR_BUSY, "the failed copy reports busy")
	assert_eq(r["pruned"], [], "nothing was pruned")
	assert_eq(BackupStore.list(back), before, "every old snapshot is still there")
	assert_eq(_partials(back), [], "and no staging folder")
	DirAccess.remove_absolute(save.path_join("players.journal"))
	var ok := BackupHost.run(save, back, journals, policy, NOW)
	assert_eq(ok["err"], OK, "the retry succeeds")
	assert_eq(ok["pruned"], [BackupRules.stamp_for(NOW - 7200)], "and only then drops the oldest")
	assert_true(BackupStore.stored_bytes(back) <= need * 2, "the store fits its cap again")
	# A cap between one and two snapshots: the old flow could never drop the newest old one, so every retry failed and
	# the only snapshot went stale. Staged first, the new one is the newest and the old one goes.
	var root2 := _fresh_dir()
	_fill(root2)
	var save2 := root2.path_join("save")
	var back2 := root2.path_join("backups")
	var tight := BackupRules.parse_policy("6,7,4,%d" % (need + need / 2))
	assert_eq(BackupHost.run(save2, back2, [], tight, NOW - 7200)["err"], OK, "one snapshot under a tight cap")
	_put(save2.path_join("world.json"), '{"seed":7}')
	var rolled := BackupHost.run(save2, back2, [], tight, NOW)
	assert_eq(rolled["err"], OK, "the next one is taken")
	assert_eq(BackupStore.list(back2), [BackupRules.stamp_for(NOW)], "it replaced the old one")
	assert_eq(_read(back2.path_join(BackupRules.stamp_for(NOW)).path_join("world.json")), '{"seed":7}', "with the newer save")
	BackupStore._remove_tree(root)
	BackupStore._remove_tree(root2)


func _test_cap_too_small() -> void:
	var root := _fresh_dir()
	_fill(root)
	var save := root.path_join("save")
	var back := root.path_join("backups")
	var need := BackupStore.need_bytes(save)
	assert_eq(BackupHost.run(save, back, [], BackupRules.parse_policy(""), NOW - 3600)["err"], OK, "a snapshot under the default cap")
	var r := BackupHost.run(save, back, [], BackupRules.parse_policy("6,7,4,%d" % (need - 1)), NOW)
	assert_eq(r["err"], ERR_OUT_OF_MEMORY, "a cap under the save's size refuses")
	assert_true(r["cap_too_small"], "and says why")
	assert_eq(r["pruned"], [], "nothing is pruned for it")
	assert_eq(BackupStore.list(back), [BackupRules.stamp_for(NOW - 3600)], "the existing snapshot stays")
	assert_eq(_partials(back), [], "no copy was started")
	assert_true(BackupHost.result_line(r).contains(BackupHost.POLICY_ARG), "the log line names the flag to raise it")
	var fits := BackupHost.run(save, back, [], BackupRules.parse_policy("6,7,4,%d" % need), NOW)
	assert_eq(fits["err"], OK, "a cap of exactly one snapshot works")
	assert_false(fits["cap_too_small"], "and is not flagged")
	assert_eq(BackupStore.list(back), [BackupRules.stamp_for(NOW)], "the new one replaced the old")
	BackupStore._remove_tree(root)


func _test_seed_last() -> void:
	var root := _fresh_dir()
	_fill(root)
	var save := root.path_join("save")
	var back := root.path_join("backups")
	assert_eq(BackupStore.newest_unix(back, NOW), 0, "no store, no newest")
	assert_eq(BackupHost.seed_last(back, NOW), 0, "a fresh world counts from never")
	BackupStore.snapshot(save, back, BackupRules.stamp_for(NOW - 7200))
	BackupStore.snapshot(save, back, BackupRules.stamp_for(NOW - 600))
	DirAccess.make_dir_recursive_absolute(back.path_join(BackupRules.stamp_for(NOW + 5) + BackupStore.STAGING_SUFFIX))
	DirAccess.make_dir_recursive_absolute(back.path_join("not-a-stamp"))
	assert_eq(BackupStore.newest_unix(back, NOW), NOW - 600, "the newest finished snapshot, partials and strays ignored")
	assert_eq(BackupHost.seed_last(back, NOW), NOW - 600, "seeds the schedule")
	assert_false(BackupHost.due(BackupHost.seed_last(back, NOW), NOW, BackupHost.AUTO_GAP_SECS), "so a reboot ten minutes later is not due")
	assert_true(BackupHost.due(BackupHost.seed_last(back, NOW), NOW + 3000, BackupHost.AUTO_GAP_SECS), "an hour after it is")
	BackupStore.snapshot(save, back, BackupRules.stamp_for(NOW + 86400))
	assert_eq(BackupHost.seed_last(back, NOW), NOW - 600, "a stamp from a clock ahead is not counted from")
	BackupStore.snapshot(save, back, BackupRules.stamp_for(NOW + 240))
	assert_false(BackupHost.due(BackupHost.seed_last(back, NOW), NOW, BackupHost.AUTO_GAP_SECS), "but a clock a few minutes behind takes no extra snapshot at boot (#1017)")
	BackupStore._remove_tree(root)


func _test_result_lines() -> void:
	assert_true(BackupHost.transient(ERR_BUSY), "busy is transient")
	for e in [OK, ERR_OUT_OF_MEMORY, ERR_FILE_CANT_WRITE, ERR_ALREADY_EXISTS]:
		assert_false(BackupHost.transient(e), "%s is not" % error_string(e))
	var stamp := "20261220-120000"
	assert_true(BackupHost.result_line({ "err": OK, "stamp": stamp, "pruned": ["a", "b"] }).contains("2 pruned"), "a success counts its prunes")
	assert_true(BackupHost.result_line({ "err": ERR_BUSY, "stamp": stamp }).contains("deferred"), "busy reads as deferred")
	assert_true(BackupHost.result_line({ "err": ERR_FILE_CANT_WRITE, "stamp": stamp }).contains("failed"), "a disk error reads as failed")
	assert_true(BackupHost.result_line({ "err": ERR_OUT_OF_MEMORY, "stamp": stamp, "cap_too_small": false }).contains("failed"), "a plain cap error is a failure")
	for line in [BackupHost.result_line({ "err": OK, "stamp": stamp }), BackupHost.result_line({ "err": ERR_BUSY, "stamp": stamp })]:
		assert_true(str(line).begins_with("[Backup] snapshot " + stamp), "every line names its snapshot")


func _test_restore_stamp() -> void:
	var root := _fresh_dir()
	_fill(root)
	var save := root.path_join("save")
	var back := root.path_join("backups")
	var stamp := "20261220-100000"
	BackupStore.snapshot(save, back, stamp)
	_put(save.path_join("world.json"), '{"seed":2}')
	assert_true(BackupHost.known_stamp(back, stamp), "a listed stamp is known")
	for bad in ["", "20261220-100001", "../save", stamp + BackupStore.STAGING_SUFFIX, stamp + "/..", "manifest.json"]:
		assert_false(BackupHost.known_stamp(back, bad), "'%s' is not a snapshot" % bad)
		assert_eq(BackupStore.restore(back, bad, save, 100), ERR_DOES_NOT_EXIST, "a restore of '%s' is refused" % bad)
	assert_eq(_read(save.path_join("world.json")), '{"seed":2}', "a refused restore changes nothing")
	assert_false(DirAccess.dir_exists_absolute(root.path_join("save.before-restore-100")), "and moves nothing aside")
	# Two restores in the same second: the second's aside must not merge into the first's.
	assert_eq(BackupStore.restore(back, stamp, save, 100), OK, "the first restore")
	_put(save.path_join("world.json"), '{"seed":3}')
	assert_eq(BackupStore.aside_dir(save, 100), root.path_join("save.before-restore-100-2"), "the next free aside name")
	assert_eq(BackupStore.restore(back, stamp, save, 100), OK, "a second restore in the same second")
	assert_eq(_read(root.path_join("save.before-restore-100/world.json")), '{"seed":2}', "the first aside keeps its save")
	assert_eq(_read(root.path_join("save.before-restore-100-2/world.json")), '{"seed":3}', "the second has its own")
	assert_eq(BackupStore.aside_dir(save, 100), root.path_join("save.before-restore-100-3"), "a third would go further")
	assert_eq(BackupStore.aside_dir(save, 101), root.path_join("save.before-restore-101"), "another second starts over")
	assert_eq(_read(save.path_join("world.json")), '{"seed":1}', "the save is the snapshot's")
	BackupStore._remove_tree(root)
	BackupStore._remove_tree(root.path_join("save.before-restore-100"))
	BackupStore._remove_tree(root.path_join("save.before-restore-100-2"))


func _test_integrity_known_names() -> void:
	assert_eq(BackupStore.checked_kind("world.json"), "record", "the world record is checked")
	assert_eq(BackupStore.checked_kind("player_abc.json"), "record", "so is a player's")
	assert_eq(BackupStore.checked_kind("regions/r.0.0.json"), "region", "and a region file")
	assert_eq(BackupStore.checked_kind("regions/r.-3.12.json"), "region", "with negative coordinates")
	for other in ["player_.json", "notes.json", "regions/r.x.0.json", "regions/stray.json", "regions/sub/r.0.0.json", "sub/player_a.json", "player_a.json.tmp"]:
		assert_eq(BackupStore.checked_kind(other), "", "'%s' is not read" % other)
	var root := _fresh_dir()
	_fill(root)
	var save := root.path_join("save")
	var back := root.path_join("backups")
	_put(save.path_join("notes.json"), "{")
	_put(save.path_join("regions/stray.json"), "{")
	assert_eq(BackupStore.integrity_check(save, back), [], "broken files of unknown names are not reported")
	_put(save.path_join("world.json"), "{")
	var report := BackupStore.integrity_check(save, back)
	assert_eq(report.size(), 1, "a broken world record is")
	assert_eq(report[0]["path"], "world.json", "by its name")
	BackupStore._remove_tree(root)


## A GameRoot with just the persistence slice the backup wiring reads (the suite builds roots without `_ready`).
func _backup_root(save: String) -> Node:
	var gr: Node = load("res://src/core/game_root.gd").new()
	gr._persistence = PersistenceSlice.new()
	gr._persistence.server_save_dir = save + "/"
	gr._persistence_wiring.root = gr
	gr._is_server = true
	return gr


func _free_backup_root(gr: Node) -> void:
	gr._persistence_wiring.finish_backup()
	gr._persistence_wiring.finish_integrity_check()
	gr._persistence.free()
	gr.free()


func _test_wiring_schedule() -> void:
	var root := _fresh_dir()
	_fill(root)
	var save := root.path_join("save")
	var back := BackupHost.backups_dir_for(save + "/")
	var now := int(Time.get_unix_time_from_system())
	# A snapshot ten minutes old is on disk: a fresh process must not take another one after its first save.
	var recent := BackupRules.stamp_for(now - 600)
	assert_eq(BackupStore.snapshot(save, back, recent), OK, "an earlier process's snapshot")
	var gr := _backup_root(save)
	var w = gr._persistence_wiring
	w._on_world_saved_backup()
	assert_false(w.backup_running(), "the first save after boot does not snapshot")
	assert_eq(w._backup_last, now - 600, "the schedule counts from the snapshot on disk")
	assert_eq(BackupStore.list(back), [recent], "and the good snapshot stays the newest")
	# ERR_BUSY is transient: it does not use up the retry wait, and is not booked as a snapshot.
	w._backup_attempt = now
	w.note_backup_result({ "err": ERR_BUSY, "stamp": BackupRules.stamp_for(now), "pruned": [] })
	assert_eq(w._backup_attempt, 0, "a busy run leaves the retry wait unused")
	assert_eq(w._backup_last, now - 600, "and is not a snapshot")
	w._backup_attempt = now
	w.note_backup_result({ "err": ERR_FILE_CANT_WRITE, "stamp": BackupRules.stamp_for(now), "pruned": [] })
	assert_eq(w._backup_attempt, now, "a hard failure waits out the retry gap")
	assert_false(BackupHost.due(w._backup_attempt, now + 10, BackupHost.RETRY_GAP_SECS), "before the next try")
	w._backup_attempt = now
	w.note_backup_result({ "err": OK, "stamp": BackupRules.stamp_for(now), "pruned": [] })
	assert_eq(w._backup_last, now, "a success books its time")
	_free_backup_root(gr)
	# A world without snapshots: its first completed save starts one on a worker, and the chunk-record flush waits.
	var root2 := _fresh_dir()
	_fill(root2)
	var save2 := root2.path_join("save")
	var gr2 := _backup_root(save2)
	var w2 = gr2._persistence_wiring
	w2._on_world_saved_backup()
	assert_true(w2.backup_running(), "a world with no snapshot backs up after its first save")
	w2.finish_backup()
	assert_false(w2.backup_running(), "joined")
	assert_eq(BackupStore.list(BackupHost.backups_dir_for(save2 + "/")).size(), 1, "one snapshot taken")
	assert_true(w2._backup_last > 0, "and booked")
	assert_eq(w2._backup_attempt, 0, "with no retry wait left over")
	_free_backup_root(gr2)
	BackupStore._remove_tree(root)
	BackupStore._remove_tree(back.trim_suffix("/"))
	BackupStore._remove_tree(root2)
	BackupStore._remove_tree(BackupHost.backups_dir_for(save2 + "/").trim_suffix("/"))


func _test_wiring_integrity() -> void:
	var root := _fresh_dir()
	_fill(root)
	var save := root.path_join("save")
	var gr := _backup_root(save)
	var w = gr._persistence_wiring
	assert_true(w.start_integrity_check(), "the boot check starts on a worker")
	assert_false(w.start_integrity_check(), "one at a time")
	assert_true(w.integrity_running(), "the chunk-record flush sees it running")
	assert_eq(w.finish_integrity_check(), [], "a sound save reports nothing")
	assert_false(w.integrity_running(), "and no longer once joined")
	assert_eq(w.finish_integrity_check(), [], "a second join is a no-op")
	_put(save.path_join("player_a.json"), '{"id":')
	assert_true(w.start_integrity_check(), "a second boot's check")
	var found: Array = w.finish_integrity_check()
	assert_eq(found.size(), 1, "finds the truncated player")
	assert_eq(found[0]["path"], "player_a.json", "by name")
	# A journal still in place (a rollback that did not finish): the files are knowingly mid-write, so no check.
	_put(save.path_join("save.journal"), "{}")
	assert_false(w.start_integrity_check(), "skipped while a journal is there")
	assert_eq(w.finish_integrity_check(), [], "and nothing is reported")
	DirAccess.remove_absolute(save.path_join("save.journal"))
	# The boot runs it after recovery: a save rolled back by `recover_interrupted_save` is whole again.
	var path := save.path_join("player_a.json")
	_put(path + SaveTxnScript.BAK_EXT, '{"id":"a","friends":[]}')
	_put(save.path_join("save.journal"), JSON.stringify({ "targets": [{ "path": path, "had": true }] }))
	gr._persistence.recover_interrupted_save()
	assert_false(FileAccess.file_exists(save.path_join("save.journal")), "recovery settled the journal")
	assert_true(w.start_integrity_check(), "then the check runs")
	assert_eq(w.finish_integrity_check(), [], "and finds the rolled-back save sound")
	_free_backup_root(gr)
	BackupStore._remove_tree(root)
