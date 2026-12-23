extends "res://src/tests/test_support.gd"
## Phase 383 — a world that cannot be read is never overwritten, and a failed write never replaces a good file.

const SaveTxnScript := preload("res://src/persistence/save_txn.gd")
const BootWiringScript := preload("res://src/core/boot_wiring.gd")
const BackupStoreScript := preload("res://src/persistence/backup_store.gd")

const GameRootScript := preload("res://src/core/game_root.gd")

const DIR := "user://saves/test_383/"
const PLAYER := "player_1_1_383"


func register() -> void:
	_run_test("unreadable world: a truncated world.json is not a fresh world and no save changes its bytes", _test_truncated_kept)
	_run_test("unreadable world: a missing record is still a fresh world", _test_missing_is_fresh)
	_run_test("unreadable world: the boot stops, back to the menu for a world opened there", _test_boot_refuses)
	_run_test("unreadable world: the log names the verified snapshot and the previous record", _test_help_lines)
	_run_test("failed write: a write cut short leaves every previous file in place", _test_short_write)
	_run_test("failed write: the world the last save replaced is kept until the next good one", _test_prev_kept)


func _slice() -> PersistenceSlice:
	BackupStoreScript._remove_tree(DIR.trim_suffix("/"))
	var s := PersistenceSlice.new()
	add_child(s)
	s.server_save_dir = DIR
	return s

func _world(seed_v: int, height: float) -> Dictionary:
	return { "seed": seed_v, "stations": [], "chunks": { "0,0": { "edits": { "0,0": height } } } }

## Cut the world record in half on disk, as a full disk or a power cut leaves it. Returns the bytes left.
func _truncate(s: PersistenceSlice) -> PackedByteArray:
	var bytes := FileAccess.get_file_as_bytes(s.world_path())
	var half := bytes.slice(0, bytes.size() / 2)
	var f := FileAccess.open(s.world_path(), FileAccess.WRITE)
	f.store_buffer(half)
	f.close()
	return half

func _bytes(path: String) -> PackedByteArray:
	return FileAccess.get_file_as_bytes(path)


func _test_truncated_kept() -> void:
	for atomic: bool in [true, false]:
		var s := _slice()
		assert_eq(s.save_world(_world(7, 2.0), false), OK, "a world is saved")
		assert_eq(s.save_player(PLAYER, { "hp": 50 }), OK, "and a player")
		s.atomic_writes = atomic
		var broken := _truncate(s)
		var region := _bytes(s.region_store.path_of(Vector2i.ZERO))
		var player := _bytes(s.player_path(PLAYER))
		assert_true(region.size() > 0 and player.size() > 0, "the fixture has a region and a player on disk")
		assert_eq(s.load_world_record(), {}, "nothing is read")
		assert_true(s.world_unreadable, "and it is reported as unreadable, not missing")
		for incremental: bool in [true, false]:
			assert_eq(s.save_world(_world(9, 5.0), incremental), ERR_FILE_CORRUPT, "a save is refused (incremental %s)" % incremental)
			assert_eq(s.write_job({ "world": _world(9, 5.0), "incremental": incremental, "players": { PLAYER: { "hp": 1 } } }), ERR_FILE_CORRUPT, "and a save job")
		assert_eq(_bytes(s.world_path()), broken, "the broken record's bytes are unchanged (atomic %s)" % atomic)
		assert_eq(_bytes(s.region_store.path_of(Vector2i.ZERO)), region, "so are the region's")
		assert_eq(_bytes(s.player_path(PLAYER)), player, "and the player's")
		# A save that never loaded first is refused too: the check is the file's, not the boot's.
		var fresh := PersistenceSlice.new()
		add_child(fresh)
		fresh.server_save_dir = DIR
		assert_eq(fresh.save_world(_world(9, 5.0), false), ERR_FILE_CORRUPT, "a first full save checks the file")
		fresh.free()
		var f := FileAccess.open(s.world_path(), FileAccess.WRITE)
		f.store_string('{"seed":7}')
		f.close()
		assert_eq(s.save_world(_world(7, 3.0), true), OK, "once the record is repaired, saving works again")
		s.free()


func _test_missing_is_fresh() -> void:
	var s := _slice()
	assert_eq(s.load_world_record(), {}, "no record")
	assert_false(s.world_unreadable, "is not an unreadable one")
	assert_eq(s.save_world(_world(7, 2.0), false), OK, "and a fresh world is saved")
	for text in ["", "{}", "[]", "null"]:
		var f := FileAccess.open(s.world_path(), FileAccess.WRITE)
		f.store_string(text)
		f.close()
		s.load_world_record()
		assert_true(s.world_unreadable, "a record of '%s' is unreadable: no save ever writes one" % text)
	s.free()


func _test_boot_refuses() -> void:
	var s := _slice()
	s.save_world(_world(7, 2.0), false)
	var root := GameRootScript.new()   # never in the tree: only its fields are read
	root._persistence = s
	root._menu_wiring.world = { "dir": DIR }
	var asked: Array = []
	root.menu_return_requested.connect(func(key: String, _args: Array) -> void: asked.append(key))
	var boot := BootWiringScript.new()
	boot.root = root
	assert_false(boot.refuse_unreadable_world(), "a sound world boots")
	var broken := _truncate(s)
	assert_true(boot.refuse_unreadable_world(), "a truncated one stops the boot")
	assert_eq(asked, ["menu.world.unreadable"], "and the menu says why")
	assert_true(I18nScript.t("menu.world.unreadable") != "menu.world.unreadable", "in words")
	assert_eq(_bytes(s.world_path()), broken, "the file is unchanged")
	root._is_client = true
	assert_false(boot.refuse_unreadable_world(), "a client has no world of its own to refuse")
	var src := FileAccess.get_file_as_string("res://src/core/game_root.gd")
	var check := src.find("_boot_wiring.refuse_unreadable_world()")
	assert_true(check > 0 and check < src.find("bake_boot.gd\").new(self).warm()") and check < src.find("\t_boot_world()\n"), "the check comes before the bake and the world boot")
	root.free()
	s.free()


func _test_help_lines() -> void:
	var s := _slice()
	s.save_world(_world(7, 2.0), false)
	s.save_world(_world(7, 3.0), false)
	var backups := "user://saves/test_383_backups"
	BackupStoreScript._remove_tree(backups)
	var stamp: String = load("res://src/persistence/backup_rules.gd").stamp_for(1790000000)
	assert_eq(BackupStoreScript.snapshot(DIR, backups, stamp, [], 1 << 30), OK, "a snapshot is taken")
	_truncate(s)
	var lines := "\n".join(BootWiringScript.unreadable_world_help(s.world_path(), backups))
	assert_true(lines.contains("--restore-backup %s" % stamp), "the snapshot is named")
	assert_true(lines.contains(s.world_path() + SaveTxnScript.PREV_EXT), "and the previous record")
	BackupStoreScript._remove_tree(backups)
	s.free()


func _test_short_write() -> void:
	var s := _slice()
	s.save_world(_world(7, 2.0), false)
	s.save_player(PLAYER, { "hp": 50 })
	var paths := [s.world_path(), s.region_store.path_of(Vector2i.ZERO), s.player_path(PLAYER)]
	var before := paths.map(_bytes)
	for nth in [1, 2]:   # the region's write, then the world record's
		var n := [0]
		s.fault = func(step: String) -> bool:
			n[0] += int(step == "store")
			return step == "store" and n[0] == nth
		assert_true(s.save_world(_world(8, 5.0), false) != OK, "write %d cut short fails the save" % nth)
		assert_eq(paths.map(_bytes), before, "and every file is as it was")
	s.fault = func(step: String) -> bool: return step == "store"
	assert_eq(s.save_player(PLAYER, { "hp": 1 }), ERR_FILE_CANT_WRITE, "a player record cut short is an error")
	assert_eq(s.save_players_together({ PLAYER: { "hp": 1 } }), ERR_FILE_CANT_WRITE, "alone or in a transaction")
	assert_eq(paths.map(_bytes), before, "the record is as it was")
	assert_false(FileAccess.file_exists(s.player_path(PLAYER) + ".tmp"), "and the short temporary is gone")
	s.fault = Callable()
	assert_eq(s.save_world(_world(8, 5.0), false), OK, "the retry lands")
	s.free()
	assert_eq(SaveTxnScript.write_bytes("user://saves/test_383/none/x", PackedByteArray([1])), ERR_FILE_NOT_FOUND, "a path that cannot be opened is an error")


func _test_prev_kept() -> void:
	var s := _slice()
	var prev := s.world_path() + SaveTxnScript.PREV_EXT
	s.save_world(_world(1, 2.0), false)
	assert_false(FileAccess.file_exists(prev), "a first save replaced nothing")
	s.save_world(_world(2, 2.0), false)
	var seed_in := func(path: String) -> int: return int((JSON.parse_string(FileAccess.get_file_as_string(path)) as Dictionary)["seed"])
	assert_eq(seed_in.call(prev), 1, "the replaced record is kept")
	s.fault = func(step: String) -> bool: return step == "world_rename"
	assert_true(s.save_world(_world(3, 2.0), false) != OK, "a failed save")
	assert_eq([seed_in.call(s.world_path()), seed_in.call(prev)], [2, 1], "moves neither copy")
	s.fault = Callable()
	var reborn := PersistenceSlice.new()
	add_child(reborn)
	reborn.server_save_dir = DIR
	reborn.load_world_record()
	assert_true(FileAccess.file_exists(prev), "a restart's sweep keeps it")
	assert_eq(reborn.save_world(_world(3, 2.0), true), OK, "the next good save")
	assert_eq(seed_in.call(prev), 2, "replaces it")
	reborn.free()
	s.free()
