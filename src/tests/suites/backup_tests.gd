extends "res://src/tests/test_support.gd"
## Phase 347 — world backups: the retention rules, snapshots, restore and the boot integrity check.

const BackupRules := preload("res://src/persistence/backup_rules.gd")
const BackupStore := preload("res://src/persistence/backup_store.gd")
const BackupHost := preload("res://src/persistence/backup_host.gd")


func register() -> void:
	_run_test("backups: the policy keeps its hourly, daily and weekly picks and never the newest's loss", _test_rules_keep)
	_run_test("backups 384: ten days of hourly snapshots hold hourly, daily and weekly generations", _test_rules_generations_384)
	_run_test("backups 384: an outage keeps the snapshots from before it", _test_rules_gap_384)
	_run_test("backups 384: the disk cap keeps generations and never drops the new snapshot", _test_cap_384)
	_run_test("backups 1017: a snapshot stamped ahead of time costs no real one", _test_clock_ahead_1017)
	_run_test("backups 1017: a clock that falls behind never costs the history from before it", _test_clock_behind_1017)
	_run_test("backups 1017: /backup after damage keeps the snapshot before it", _test_backup_after_damage_1017)
	_run_test("backups 1017: snapshots are numbered as they are taken", _test_sequence_1017)
	_run_test("backups: stamps round-trip and bad ones are refused", _test_stamps)
	_run_test("backups: a snapshot copies every save file and verifies; a live journal refuses it", _test_snapshot)
	_run_test("backups: pruning respects the policy and the disk cap", _test_prune)
	_run_test("backups: a restore is byte-identical and moves the save aside; an altered byte refuses", _test_restore)
	_run_test("backups: the host's policy flag, rate limit, listing and log lines", _test_host)
	_run_test("backups: /backup is an admin command with its keys in both languages", _test_command_catalog)
	_run_test("backups: a full store prunes to make room; stale journals do not survive a restore; partials are swept", _test_review_fixes)
	_run_test("backups: the boot check reports a truncated player and a bad region header and names a snapshot", _test_integrity)


func _test_host() -> void:
	assert_eq(BackupHost.policy_from_args(["--server", "--backup-policy=1,2,3"])["daily"], 2, "the flag sets the policy")
	assert_eq(BackupHost.policy_from_args([])["hourly"], BackupRules.DEFAULT_HOURLY, "defaults without it")
	assert_true(BackupHost.due(0, 5, 60), "the first snapshot is always due")
	assert_false(BackupHost.due(100, 150, 60), "a second within the gap is not")
	assert_true(BackupHost.due(100, 160, 60), "one a gap later is")
	var root := _fresh_dir()
	_fill(root)
	var save := root.path_join("save")
	var back := root.path_join("backups")
	assert_eq(BackupHost.list_lines(back), [], "an empty store lists nothing")
	var r := BackupHost.run(save, back, [], BackupRules.parse_policy(""), 1766232000)
	assert_eq(r["err"], OK, "a run snapshots")
	var lines := BackupHost.list_lines(back)
	assert_eq(lines.size(), 1, "one snapshot listed")
	assert_true(str(lines[0]).ends_with("ok"), "and it verifies")
	_put(save.path_join("player_a.json"), "{")
	var text := "\n".join(BackupHost.integrity_lines(BackupStore.integrity_check(save, back)))
	assert_true(text.contains("--restore-backup " + r["stamp"]), "the log names the restore command")
	BackupStore._remove_tree(root)


func _test_command_catalog() -> void:
	assert_true(ChatCommands.ADMIN_COMMANDS.has("backup"), "/backup is an admin command")
	assert_true(ChatCommands.USAGE.has("backup"), "with a usage line")
	for key in ["chat.usage.backup", "chat.backup_started", "chat.backup_done", "chat.backup_busy", "chat.backup_wait", "chat.backup_failed"]:
		assert_true(I18nScript.has_key(key), "%s is in the catalog" % key)


func _fresh_dir() -> String:
	var d := "user://test_backup_%d_%d" % [Time.get_ticks_usec(), randi()]
	DirAccess.make_dir_recursive_absolute(d.path_join("save/regions"))
	return d


func _put(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func _read(path: String) -> String:
	return FileAccess.get_file_as_string(path)


func _fill(root: String) -> void:
	_put(root.path_join("save/world.json"), '{"seed":1}')
	_put(root.path_join("save/player_a.json"), '{"id":"a"}')
	_put(root.path_join("save/regions/r.0.0.json"), '{"version":2,"chunks":{}}')


## Take a snapshot every hour from `from` to `to` and prune after each, as the host does. The stamps left.
func _hourly(have: Array, from: int, to: int, policy: Dictionary) -> Array:
	for t in range(from, to + 1, 3600):
		have = BackupRules.keep(have + [BackupRules.stamp_for(t)], policy, t)
	return have


## Phase 384 — generations by calendar slot, over a simulated clock.
func _test_rules_generations_384() -> void:
	var policy := BackupRules.parse_policy("")
	var start := BackupRules.unix_for("20261201-003000")   # a Tuesday
	var end := start + 10 * 86400
	var kept := _hourly([], start, end, policy)
	var want: Array = []
	for h in 6:
		want.append(BackupRules.stamp_for(end - h * 3600))   # 2026-12-11 00:30 back to 2026-12-10 19:30
	for day in ["10", "09", "08", "07", "06", "05"]:
		var last: String = "202612%s-233000" % day
		if not want.has(last):
			want.append(last)
	assert_eq(kept, want, "after 10 days: six hours, the last snapshot of each of the last seven days (and of last week, the 6th)")
	kept = _hourly(kept, end + 3600, start + 40 * 86400, policy)
	var weeks := {}
	for s in kept:
		weeks[floori(float(BackupRules.unix_for(s) - BackupRules.WEEK_START) / BackupRules.WEEK)] = true
	assert_eq(weeks.size(), 4, "after 40 days four weeks are held")
	assert_true(kept.has("20261220-233000"), "a past week by its last snapshot, Sunday's")
	assert_true(kept.size() <= 6 + 7 + 4, "within the policy's count")
	assert_eq(BackupRules.keep(kept, policy, start + 40 * 86400), kept, "pruning again drops nothing")


## Phase 384 — the server was off: the first snapshot after it must not cost the ones before it.
func _test_rules_gap_384() -> void:
	var policy := BackupRules.parse_policy("")
	var start := BackupRules.unix_for("20261201-003000")
	var before := _hourly([], start, start + 10 * 86400, policy)
	for gap_hours in [7, 20, 24 * 30]:
		var now: int = start + 10 * 86400 + gap_hours * 3600
		var kept := BackupRules.keep(before + [BackupRules.stamp_for(now)], policy, now)
		var old := kept.filter(func(s: String) -> bool: return before.has(s))
		assert_eq(old.slice(0, 5), before.slice(0, 5), "after %d h off the newest five from before are kept" % gap_hours)
		assert_true(old.size() >= before.size() - 3, "and only what the new one replaces in each generation goes (%d of %d)" % [old.size(), before.size()])
	# The clock was a year ahead for a while: those snapshots must not push the real ones out.
	var now := start + 11 * 86400
	var ahead: Array = []
	for d in 40:
		ahead.append(BackupRules.stamp_for(now + (365 + d) * 86400))
	var mixed := BackupRules.keep(before + ahead + [BackupRules.stamp_for(now)], policy, now)
	assert_true(mixed.has(BackupRules.stamp_for(now)) and mixed.has(before[0]), "the real snapshots stay")
	assert_true(mixed.filter(func(s: String) -> bool: return ahead.has(s)).size() <= 6 + 7 + 4, "and the future ones are pruned by the same policy")


## Phase 384 — what the disk cap drops: the new snapshot never, the daily and weekly generations last.
func _test_cap_384() -> void:
	var now := BackupRules.unix_for("20261220-120000")
	var sizes := {}
	for h in 4:
		sizes[BackupRules.stamp_for(now - h * 3600)] = 10
	for d in [1, 2, 8]:
		sizes[BackupRules.stamp_for(now - d * 86400)] = 10
	var left := sizes.keys().filter(func(s: String) -> bool: return not BackupRules.over_cap(sizes, 40, now).has(s))
	left.sort()
	assert_eq(left, ["20261212-120000", "20261219-120000", "20261220-110000", "20261220-120000"], "the older hours of today go before the days")
	left = sizes.keys().filter(func(s: String) -> bool: return not BackupRules.over_cap(sizes, 20, now).has(s))
	left.sort()
	assert_eq(left, ["20261220-110000", "20261220-120000"], "the previous snapshot outlives every generation")
	left = sizes.keys().filter(func(s: String) -> bool: return not BackupRules.over_cap(sizes, 30, now).has(s))
	left.sort()
	assert_eq(left, ["20261212-120000", "20261220-110000", "20261220-120000"], "then the older days of a week: last week stays")
	# Hourly runs under a tight cap: the snapshot before the new one is always there to go back to.
	var held := {}
	for h in 24 * 20:
		var t0: int = now + h * 3600
		held[BackupRules.stamp_for(t0)] = 10
		for s in BackupRules.over_cap(held, 40, t0):
			held.erase(s)
		if h > 0 and not held.has(BackupRules.stamp_for(t0 - 3600)):
			assert_true(false, "the previous snapshot was dropped at hour %d" % h)
			break
	assert_eq(held.size(), 4, "and the cap holds")
	# The clock was a year ahead: those stamps sort last, but the new one stays and the two sides share the cap.
	var mixed := { BackupRules.stamp_for(now): 10, BackupRules.stamp_for(now - 3600): 10 }
	for h in 6:
		mixed[BackupRules.stamp_for(now + 365 * 86400 + h * 3600)] = 10
	var drop := BackupRules.over_cap(mixed, 40, now)
	assert_false(drop.has(BackupRules.stamp_for(now)) or drop.has(BackupRules.stamp_for(now - 3600)), "future stamps do not push real ones out")
	assert_eq(drop.size(), 4, "down to the cap")
	assert_eq(BackupRules.over_cap(mixed, 1, now).size(), 7, "a tiny cap leaves one")
	assert_false(BackupRules.over_cap(mixed, 1, now).has(BackupRules.stamp_for(now)), "the new one")
	# Through `prune`, on disk.
	var root := _fresh_dir()
	_fill(root)
	var back := root.path_join("backups")
	var save := root.path_join("save")
	for t in [now + 365 * 86400, now + 366 * 86400, now]:
		assert_eq(BackupStore.snapshot(save, back, BackupRules.stamp_for(t)), OK, "taken")
	var one := BackupStore.size_of(back, BackupRules.stamp_for(now))
	BackupStore.prune(back, { "hourly": 6, "daily": 7, "weekly": 4, "max_bytes": one }, now)
	assert_eq(BackupStore.list(back), [BackupRules.stamp_for(now)], "the snapshot just taken survives the cap")
	BackupStore._remove_tree(root)
	# The boot check names a real snapshot before one stamped in the future.
	root = _fresh_dir()
	_fill(root)
	back = root.path_join("backups")
	save = root.path_join("save")
	for t in [now - 86400, now + 365 * 86400]:
		assert_eq(BackupStore.snapshot(save, back, BackupRules.stamp_for(t)), OK, "taken")
	_put(save.path_join("world.json"), "{broken")
	var report := BackupStore.integrity_check(save, back, now)
	assert_eq(report[0]["restore_from"], BackupRules.stamp_for(now - 86400), "not the future one")
	assert_eq(report[0]["later"], BackupRules.stamp_for(now + 365 * 86400), "which is named beside it (#1017)")
	assert_true(str(BackupHost.integrity_lines(report)[0]).contains("if the clock is behind"), "and the log says why")
	# A boot clock a little behind the newest snapshot does not send the operator to an older one.
	report = BackupStore.integrity_check(save, back, now + 365 * 86400 - 600)
	assert_eq(report[0]["restore_from"], BackupRules.stamp_for(now + 365 * 86400), "ten minutes ahead is still the newest")
	assert_eq(report[0]["later"], "", "and there is no other to name")
	BackupStore._remove_tree(root)


func _test_rules_keep() -> void:
	var now := BackupRules.unix_for("20261220-120000")
	var stamps: Array = []
	for h in 30:   # one per hour for 30 hours
		stamps.append(BackupRules.stamp_for(now - h * 3600))
	for d in range(2, 40):   # then one per day
		stamps.append(BackupRules.stamp_for(now - d * 86400))
	var policy := { "hourly": 3, "daily": 4, "weekly": 2 }
	var kept := BackupRules.keep(stamps, policy, now)
	assert_true(kept.has(stamps[0]) and kept.has(stamps[1]) and kept.has(stamps[2]), "the last three hours are kept")
	assert_false(kept.has(stamps[5]), "an hour past the hourly picks and not the newest of its day is dropped")
	assert_true(kept.size() <= 3 + 4 + 2 + 1, "never more than the policy plus the newest")
	assert_eq(kept[0], stamps[0], "newest first")
	var none := BackupRules.keep(stamps, { "hourly": 0, "daily": 0, "weekly": 0 }, now)
	assert_eq(none, [stamps[0], stamps[1]], "an empty policy still keeps the two newest snapshots (#1017)")
	assert_eq(BackupRules.keep([], policy, now), [], "nothing in, nothing out")
	assert_eq(BackupRules.over_cap({ "20261220-100000": 10, "20261220-110000": 10, "20261220-120000": 10 }, 15), ["20261220-100000", "20261220-110000"], "oldest go first")
	assert_eq(BackupRules.over_cap({ "20261220-100000": 99 }, 1), [], "the newest stays even over the cap")
	assert_eq(BackupRules.parse_policy("2,3")["weekly"], BackupRules.DEFAULT_WEEKLY, "a missing field falls back")
	assert_eq(BackupRules.parse_policy("x,-1,5")["hourly"], BackupRules.DEFAULT_HOURLY, "a bad field falls back")
	assert_eq(BackupRules.parse_policy("x,-1,5")["weekly"], 5, "a good field applies")


## #1017 — a clock that was ahead: its snapshot does not crowd out the previous real one under a small cap, and does not
## take a real one's slot when the calendar reaches it.
func _test_clock_ahead_1017() -> void:
	var now := BackupRules.unix_for("20261220-120000")
	var bogus := BackupRules.stamp_for(now + 30 * 86400 + 2400)
	var held := { bogus: 10 }
	var seqs := { bogus: 1 }
	for h in 5:
		var t: int = now + h * 3600
		held[BackupRules.stamp_for(t)] = 10
		seqs[BackupRules.stamp_for(t)] = 2 + h
		for s in BackupRules.over_cap(held, 20, t, seqs):
			held.erase(s)
		if h > 0:
			assert_eq(held.keys(), [BackupRules.stamp_for(t - 3600), BackupRules.stamp_for(t)], "hour %d: the last two real snapshots fill the cap" % h)
	# From before the numbers, too.
	var old := { BackupRules.stamp_for(now - 3600): 10, BackupRules.stamp_for(now): 10, bogus: 10 }
	assert_eq(BackupRules.over_cap(old, 20, now), [bogus], "with no numbers the one stamped ahead goes first")
	# A month later the calendar reaches it: a real snapshot of that hour was taken after it.
	var real := BackupRules.stamp_for(now + 30 * 86400 + 600)
	var later: int = now + 32 * 86400
	var newest := [BackupRules.stamp_for(later - 3600), BackupRules.stamp_for(later)]
	var all := [real, bogus] + newest
	var policy := { "hourly": 6, "daily": 7, "weekly": 4 }
	var kept := BackupRules.keep(all, policy, later, { bogus: 1, real: 700, newest[0]: 760, newest[1]: 761 })
	assert_true(kept.has(real), "the real snapshot keeps its hour, day and week")
	assert_false(kept.has(bogus), "and the one stamped ahead of time goes")

## #1017 — a clock that is behind: everything from before it looks like the future, and is the world's real history.
func _test_clock_behind_1017() -> void:
	var real_now := BackupRules.unix_for("20261220-120000")
	var held := {}
	var seqs := {}
	for d in 3:
		held[BackupRules.stamp_for(real_now - (2 - d) * 86400)] = 10
		seqs[BackupRules.stamp_for(real_now - (2 - d) * 86400)] = d + 1
	var policy := BackupRules.parse_policy("")
	var behind := BackupRules.unix_for("20200101-000000")
	for h in 24 * 60:
		var t: int = behind + h * 3600
		held[BackupRules.stamp_for(t)] = 10
		seqs[BackupRules.stamp_for(t)] = 10 + h
		var kept := BackupRules.keep(held.keys(), policy, t, seqs)
		for s in held.keys():
			if not kept.has(s):
				held.erase(s)
		for s in BackupRules.over_cap(held, 30, t, seqs):
			held.erase(s)
	assert_true(held.has(BackupRules.stamp_for(real_now)), "60 days of a wrong clock and a cap of three: the last snapshot from before it is still there")
	assert_eq(held.size(), 3, "within the cap")
	assert_true(held.has(BackupRules.stamp_for(behind + (24 * 60 - 1) * 3600)) and held.has(BackupRules.stamp_for(behind + (24 * 60 - 2) * 3600)), "beside the last two taken")

## #1017 — `/backup` after damage must not cost the clean automatic snapshot of the same hour.
func _test_backup_after_damage_1017() -> void:
	var clean := "20261220-100500"
	var damaged := "20261220-104000"
	var kept := BackupRules.keep([clean, damaged], { "hourly": 6, "daily": 7, "weekly": 4 }, BackupRules.unix_for(damaged), { clean: 1, damaged: 2 })
	assert_eq(kept, [damaged, clean], "both stay")

## #1017 — the numbers live in the manifests, grow whatever the clock does, and leave the names a restore takes alone.
func _test_sequence_1017() -> void:
	var root := _fresh_dir()
	_fill(root)
	var back := root.path_join("backups")
	var save := root.path_join("save")
	var now := BackupRules.unix_for("20261220-120000")
	var policy := BackupRules.parse_policy("")
	for t in [now, now + 90 * 86400, now + 3600]:
		assert_eq(BackupHost.run(save, back, [], policy, t)["err"], OK, "taken")
	assert_eq(BackupStore.sequence(back), { BackupRules.stamp_for(now): 1, BackupRules.stamp_for(now + 3600): 3, BackupRules.stamp_for(now + 90 * 86400): 2 },
		"numbered in the order they were taken")
	assert_true(BackupStore.list(back).all(func(s: String) -> bool: return BackupStore.verify(back, s)), "each verifies")
	assert_eq(BackupStore.restore(back, BackupRules.stamp_for(now + 90 * 86400), save, now), OK, "and the one stamped ahead restores by its name")
	var manifest := back.path_join(BackupRules.stamp_for(now)).path_join(BackupStore.MANIFEST)
	var m: Dictionary = JSON.parse_string(_read(manifest))
	for bad: Variant in ["x", -4, null, 1e300]:
		m["seq"] = bad
		_put(manifest, JSON.stringify(m))
		var n := int(BackupStore.sequence(back)[BackupRules.stamp_for(now)])
		assert_true(n >= 0 and n <= int(BackupStore.MAX_SEQ), "a hand-edited number (%s) is bounded" % str(bad))
	BackupStore._remove_tree(root)
	# The schedule: a clock a few minutes behind still counts from the newest snapshot, one far ahead does not stop it.
	assert_false(BackupHost.due(now + 300, now, BackupHost.AUTO_GAP_SECS), "five minutes ahead of the clock: not due")
	assert_true(BackupHost.due(now + 86400, now, BackupHost.AUTO_GAP_SECS), "a day ahead, after the clock was set back: due")

func _test_stamps() -> void:
	var t := 1766232000
	assert_eq(BackupRules.unix_for(BackupRules.stamp_for(t)), t, "a stamp round-trips")
	for bad in ["", "2026", "20261320-120000", "20261220_120000", "2026122a-120000", "20261220-250000", "+0261220-221500", "-0261220-221500", "20260231-000000", "20260431-000000"]:
		assert_eq(BackupRules.unix_for(bad), -1, "'%s' is not a stamp" % bad)


func _test_snapshot() -> void:
	var root := _fresh_dir()
	_fill(root)
	var save := root.path_join("save")
	var back := root.path_join("backups")
	var journal := save.path_join("save.journal")
	_put(journal, "{}")
	assert_eq(BackupStore.snapshot(save, back, "20261220-100000", [journal]), ERR_BUSY, "no snapshot while a journal is in flight")
	assert_eq(BackupStore.list(back), [], "and nothing was left behind")
	DirAccess.remove_absolute(journal)
	assert_eq(BackupStore.snapshot(save, back, "20261220-100000", [journal]), OK, "a snapshot is taken once it settles")
	assert_eq(BackupStore.list(back), ["20261220-100000"], "listed")
	assert_true(BackupStore.verify(back, "20261220-100000"), "its manifest verifies")
	assert_eq(BackupStore.save_files(back.path_join("20261220-100000")), BackupStore.save_files(save), "every save file is in it")
	assert_eq(BackupStore.snapshot(save, back, "20261220-100000"), ERR_ALREADY_EXISTS, "the same stamp is not overwritten")
	assert_eq(BackupStore.snapshot(save, back, "20261220-110000", [], 5), ERR_OUT_OF_MEMORY, "a snapshot past the cap is refused")
	assert_false(DirAccess.dir_exists_absolute(back.path_join("20261220-110000")), "and leaves nothing")
	BackupStore._remove_tree(root)


func _test_prune() -> void:
	var root := _fresh_dir()
	_fill(root)
	var save := root.path_join("save")
	var back := root.path_join("backups")
	var now := BackupRules.unix_for("20261220-120000")
	for h in [4, 3, 2, 1, 0]:   # in the order a host takes them
		assert_eq(BackupStore.snapshot(save, back, BackupRules.stamp_for(now - h * 3600)), OK, "snapshot %d" % h)
	var gone := BackupStore.prune(back, { "hourly": 2, "daily": 0, "weekly": 0 }, now)
	assert_eq(BackupStore.list(back).size(), 2, "two hourly picks remain")
	assert_eq(gone.size(), 3, "three pruned")
	var one := BackupStore.size_of(back, BackupStore.list(back)[0])
	var gone2 := BackupStore.prune(back, { "hourly": 2, "daily": 0, "weekly": 0, "max_bytes": one }, now)
	assert_eq(gone2.size(), 1, "the disk cap drops the oldest")
	assert_eq(BackupStore.list(back).size(), 1, "the newest stays")
	BackupStore._remove_tree(root)


func _test_restore() -> void:
	var root := _fresh_dir()
	_fill(root)
	var save := root.path_join("save")
	var back := root.path_join("backups")
	BackupStore.snapshot(save, back, "20261220-100000")
	_put(save.path_join("world.json"), '{"seed":2}')
	_put(save.path_join("player_b.json"), '{"id":"b"}')
	# One altered byte: the restore refuses and changes nothing.
	var victim := back.path_join("20261220-100000/player_a.json")
	_put(victim, '{"id":"X"}')
	assert_false(BackupStore.verify(back, "20261220-100000"), "an altered byte fails verification")
	assert_eq(BackupStore.restore(back, "20261220-100000", save, 100), ERR_FILE_CORRUPT, "the restore refuses")
	assert_eq(_read(save.path_join("world.json")), '{"seed":2}', "and the save is untouched")
	_put(victim, '{"id":"a"}')
	assert_true(BackupStore.verify(back, "20261220-100000"), "verifies again once the byte is back")
	assert_eq(BackupStore.restore(back, "20261220-100000", save, 100), OK, "the restore runs")
	assert_eq(_read(save.path_join("world.json")), '{"seed":1}', "the world is byte-identical")
	assert_eq(_read(save.path_join("regions/r.0.0.json")), '{"version":2,"chunks":{}}', "so is the region")
	assert_false(FileAccess.file_exists(save.path_join("player_b.json")), "a file the snapshot lacks is gone")
	assert_eq(_read(root.path_join("save.before-restore-100/world.json")), '{"seed":2}', "the old save is aside")
	assert_eq(_read(root.path_join("save.before-restore-100/player_b.json")), '{"id":"b"}', "with its extra file")
	BackupStore._remove_tree(root)


func _test_review_fixes() -> void:
	assert_eq(BackupHost.backups_dir_for("user://saves/a/"), "user://saves/a.backups/", "snapshots live beside their save dir")
	assert_true(BackupHost.backups_dir_for("user://saves/a/") != BackupHost.backups_dir_for("user://saves/b/"), "worlds never share")
	var root := _fresh_dir()
	_fill(root)
	var save := root.path_join("save")
	var back := root.path_join("backups")
	var need := BackupStore.need_bytes(save)
	assert_true(need > 0, "the save has a size")
	# Cap fits two snapshots; with two on disk a third must prune the oldest instead of failing for good.
	var policy := BackupRules.parse_policy("6,7,4,%d" % (need * 2))
	var now := 1766232000
	assert_eq(BackupHost.run(save, back, [], policy, now - 7200)["err"], OK, "first")
	assert_eq(BackupHost.run(save, back, [], policy, now - 3600)["err"], OK, "second")
	var r := BackupHost.run(save, back, [], policy, now)
	assert_eq(r["err"], OK, "a third at the cap prunes and succeeds")
	assert_false(BackupStore.list(back).has(BackupRules.stamp_for(now - 7200)), "the oldest went")
	assert_true(BackupStore.list(back).has(BackupRules.stamp_for(now)), "the new one is there")
	# A crashed staging folder is swept by prune.
	DirAccess.make_dir_recursive_absolute(back.path_join("20260101-000000.partial"))
	BackupStore.prune(back, policy, now)
	assert_false(DirAccess.dir_exists_absolute(back.path_join("20260101-000000.partial")), "the partial folder is swept")
	# A restore moves stale journals and .bak files aside too.
	var stamp := BackupRules.stamp_for(now)
	_put(save.path_join("save.journal"), "x")
	_put(save.path_join("regions/r.0.0.json.bak"), "old")
	assert_eq(BackupStore.restore(back, stamp, save, 5), OK, "restore runs")
	assert_false(FileAccess.file_exists(save.path_join("save.journal")), "no stale journal stays")
	assert_false(FileAccess.file_exists(save.path_join("regions/r.0.0.json.bak")), "no stale .bak stays")
	assert_true(FileAccess.file_exists(root.path_join("save.before-restore-5/save.journal")), "they are aside")
	BackupStore._remove_tree(root)


func _test_integrity() -> void:
	var root := _fresh_dir()
	_fill(root)
	var save := root.path_join("save")
	var back := root.path_join("backups")
	assert_eq(BackupStore.integrity_check(save, back), [], "a sound save reports nothing")
	BackupStore.snapshot(save, back, "20261220-100000")
	BackupStore.snapshot(save, back, "20261220-110000")
	BackupStore.snapshot(save, back, "20261220-120000")
	_put(back.path_join("20261220-120000/regions/r.0.0.json"), "{")   # the newest snapshot fails verification
	_put(save.path_join("player_a.json"), '{"id":')
	_put(save.path_join("regions/r.0.0.json"), '{"chunks":{}}')
	var report := BackupStore.integrity_check(save, back)
	assert_eq(report.size(), 2, "both broken files are reported")
	var by_path := {}
	for p in report:
		by_path[p["path"]] = p
	assert_eq(by_path["player_a.json"]["why"], "unparsable", "a truncated player file")
	assert_eq(by_path["player_a.json"]["restore_from"], "20261220-110000", "names the newest verified snapshot holding it")
	assert_true(by_path["player_a.json"]["restore_from"] != "20261220-120000", "never the unverified one")
	assert_eq(by_path["regions/r.0.0.json"]["why"], "bad_header", "a region without a version")
	assert_eq(by_path["regions/r.0.0.json"]["restore_from"], "20261220-110000", "skips the newest snapshot, which fails verification")
	BackupStore._remove_tree(root)
