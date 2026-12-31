extends "res://src/tests/test_support.gd"
## Phase 386 — a disconnect saves the newest state, on both sides: a save job collected before a disconnect never lands
## over the disconnect's write, a job's players and world are one transaction, and a departure after a hand-over saves
## everybody it touched.

const PersistenceWiringScript := preload("res://src/persistence/persistence_wiring.gd")
const GameRootScript := preload("res://src/core/game_root.gd")
const SaveTxnScript := preload("res://src/persistence/save_txn.gd")
const A := "player_1_1_a386"
const B := "player_2_1_b386"
const ITEM := "wolf_fang"

func register() -> void:
	_run_test("disconnect save: an autosave collected earlier and written later does not replace it", _test_order)
	_run_test("disconnect save: a friend write, a delete and a cleared table keep the order", _test_order_other_writes)
	_run_test("disconnect save: a job's players and world land together or not at all, at every step", _test_one_transaction)
	_run_test("disconnect save: an interrupted job is rolled back on both records at the next boot", _test_interrupted)
	_run_test("disconnect save: after a hand-over both sides are on disk; without one only the player's record", _test_handover)
	_run_test("disconnect save: a trade, a chest move and a market deal are hand-overs; a failed save keeps them", _test_what_counts)
	_run_test("disconnect save: a hand-over departure inside the rate-limit window waits for one whole save", _test_departing_rate_limit)
	_run_test("disconnect save: a waiting record gives way to every newer write of its player", _test_held_order)

func _store(name: String) -> PersistenceSlice:
	var s := PersistenceSlice.new()
	add_child(s)
	s.server_save_dir = "user://saves/test_386_%s/" % name
	_wipe_dir(s.server_save_dir)
	return s

func _rec(n: int) -> Dictionary:
	return { "inventory": { ITEM: n } }

func _ore(s: PersistenceSlice, pid: String) -> int:
	return int(s.load_player(pid).get("inventory", {}).get(ITEM, -1))

func _test_order() -> void:
	var s := _store("order")
	var job := { "world": { "chests": { "ore": 0 } }, "incremental": false, "players": { A: _rec(10), B: _rec(0) }, "gen": s.next_player_gen() }
	# A hands its ore over and leaves while the worker still holds the job.
	assert_eq(s.save_player(A, _rec(0)), OK, "the disconnect save lands")
	assert_eq(s.write_job(job), OK, "then the older job is written")
	assert_eq(_ore(s, A), 0, "and the disconnect's record stands")
	assert_eq(_ore(s, B), 0, "while the players it did not outdate are saved")
	assert_eq(s.write_job({ "world": {}, "players": { A: _rec(3) }, "gen": s.next_player_gen() }), OK, "a job collected after it")
	assert_eq(_ore(s, A), 3, "replaces it")
	s.free()

func _test_order_other_writes() -> void:
	var s := _store("others")
	var gen := s.next_player_gen()
	assert_eq(s.save_players_together({ A: _rec(1), B: _rec(2) }), OK, "a friend write lands")
	s.write_job({ "world": {}, "players": { A: _rec(9), B: _rec(9) }, "gen": gen })
	assert_eq([_ore(s, A), _ore(s, B)], [1, 2], "an older job does not replace either side")
	gen = s.next_player_gen()
	assert_eq(s.delete_player(A), OK, "a character is deleted")
	s.write_job({ "world": { "x": 1 }, "incremental": false, "players": { A: _rec(9) }, "gen": gen })
	assert_true(s.load_player(A).is_empty(), "and an older job does not bring it back")
	s.forget_player_gens()
	assert_true(s._player_written.is_empty(), "the table is dropped once no job is in flight")
	s.free()

func _test_one_transaction() -> void:
	var s := _store("txn")
	assert_eq(s.write_job({ "world": { "chests": { "ore": 0 } }, "incremental": false, "players": { A: _rec(10), B: _rec(0) } }), OK, "the first save")
	# A failed step rolls the world back, and the players are then written alone, as before: the save reports it, and
	# the commit itself never leaves a mix.
	for step in ["journal", "backup", "player_rename", "world_rename"]:
		s.fault = func(at: String) -> bool: return at == step
		var landed := {}
		var err := s._write_world_payload({ "chests": { "ore": 6 } }, false, { A: _rec(0), B: _rec(4) }, s.next_player_gen(), landed)
		s.fault = Callable()
		assert_true(err != OK and landed.is_empty(), "a fault at %s fails the whole save" % step)
		assert_eq([_ore(s, A), _ore(s, B), int(s.load_world()["chests"]["ore"])], [10, 0, 0], "and every record is as it was (%s)" % step)
	assert_eq(s.write_job({ "world": { "chests": { "ore": 6 } }, "incremental": false, "players": { A: _rec(0), B: _rec(4) } }), OK, "without a fault")
	assert_eq([_ore(s, A), _ore(s, B), int(s.load_world()["chests"]["ore"])], [0, 4, 6], "all three change")
	s.free()

func _test_interrupted() -> void:
	var s := _store("cut")
	s.write_job({ "world": { "chests": { "ore": 0 } }, "incremental": false, "players": { A: _rec(10), B: _rec(0) } })
	# The disk as a SIGTERM leaves it after A's file was swapped and before B's: the journal is live.
	var pa := s.player_path(A)
	DirAccess.rename_absolute(pa, pa + SaveTxnScript.BAK_EXT)
	SaveTxnScript.write_bytes(pa, JSON.stringify(_rec(0)).to_utf8_buffer())
	SaveTxnScript.write_bytes(s.journal_path(), JSON.stringify({ "targets": [{ "path": pa, "had": true }, { "path": s.player_path(B), "had": true }] }).to_utf8_buffer())
	var boot := PersistenceSlice.new()
	add_child(boot)
	boot.server_save_dir = s.server_save_dir
	boot.load_world()
	assert_eq([_ore(boot, A), _ore(boot, B)], [10, 0], "the next boot puts both sides back")
	boot.free()
	s.free()

## The wiring with the slice collection replaced by the two records and one chest: which save a departure makes is the
## subject, and the real collection needs a whole world.
class Wiring extends PersistenceWiringScript:
	var chest := 0
	var full := 0
	var online := [A, B]
	func save_everything(_incremental: bool) -> void:
		full += 1
		var players := {}
		for pid in [A, B]:
			players[pid] = root._registry.get_player_data(pid)
			if not online.has(pid):
				players.erase(pid)
		var err: int = root._persistence.write_job(departures_into({ "world": { "chests": { "ore": chest } }, "incremental": false, "players": players, "gen": root._persistence.next_player_gen() }))
		if err != OK:
			_handovers["*"] = true
			root._persistence.write_held()
		else:
			root._persistence.settle_held(int(root._save_summary["gen"]))
	func flush_save() -> void:
		pass

func _rig(name: String) -> Dictionary:
	var root := GameRootScript.new()   # never in the tree: only its fields are read
	var reg := PlayerRegistry.new()
	add_child(reg)
	reg.set_local_player("host")
	for pid in [A, B]:
		reg.ensure_player(pid)
	reg.get_inventory(A).add_item(ITEM, 10)
	root._registry = reg
	root._persistence = _store(name)
	var w := Wiring.new()
	w.root = root
	w.save_everything(true)
	return { "root": root, "reg": reg, "s": root._persistence, "w": w }

func _drop_rig(r: Dictionary) -> void:
	r["s"].free()
	r["reg"].free()
	r["root"].free()

func _test_handover() -> void:
	var r := _rig("handover")
	var w: Wiring = r["w"]
	var s: PersistenceSlice = r["s"]
	r["reg"].get_inventory(A).consume_items({ ITEM: 4 })
	r["reg"].get_inventory(B).add_item(ITEM, 4)
	w._on_trade_completed({ "parties": [A, B] })
	w.save_departing(B)   # and then the process is killed: only the disk counts
	assert_eq([_ore(s, A), _ore(s, B)], [6, 4], "the trade is on both records, 10 ore in all")
	assert_eq(w.full, 2, "by one whole save")
	w.save_departing(A)
	assert_eq(w.full, 2, "a departure with nothing handed over since writes only its own record")
	r["reg"].get_inventory(A).consume_items({ ITEM: 6 })
	w.chest = 6
	w._on_chest_resolved(A, "put", true, "")
	w._last_departing_save_ms = -1   # past the rate-limit window
	w.save_departing(A)
	assert_eq([_ore(s, A) if s.load_player(A)["inventory"].has(ITEM) else 0, int(s.load_world()["chests"]["ore"])], [0, 6], "a chest is saved with the pack that filled it")
	_drop_rig(r)

func _test_departing_rate_limit() -> void:
	var r := _rig("ratelimit")
	var w: Wiring = r["w"]
	w._on_trade_completed({ "parties": [A, B] })
	w.save_departing(A)
	assert_eq(w.full, 2, "a first hand-over departure saves everything")
	var s: PersistenceSlice = r["s"]
	r["reg"].get_inventory(A).consume_items({ ITEM: 4 })
	r["reg"].get_inventory(B).add_item(ITEM, 4)
	w._on_trade_completed({ "parties": [A, B] })
	w.save_departing(B)
	w.online = [A]
	assert_eq(w.full, 2, "a second one inside the window saves nothing yet")
	var boot := PersistenceSlice.new()   # what a crash now would leave
	add_child(boot)
	boot.server_save_dir = s.server_save_dir
	assert_eq([_ore(boot, A), maxi(_ore(boot, B), 0)], [10, 0], "a crash here takes the trade back from both sides")
	assert_eq(_ore(s, B), 4, "while a reconnect reads the record that waits")
	assert_true(B in s.list_player_records() and s.has_player_record(B), "and it counts as the player's record")
	w._tick_departing_save(w._last_departing_save_ms + w.DEPARTING_SAVE_MIN_MS - 1)
	assert_eq(w.full, 2, "nothing before the window ends")
	w._tick_departing_save(w._last_departing_save_ms + w.DEPARTING_SAVE_MIN_MS)
	assert_eq([_ore(boot, A), _ore(boot, B)], [6, 4], "then both sides land together, the player who left included")
	assert_true(s._held.is_empty(), "and nothing waits any more")
	w._tick_departing_save(w._last_departing_save_ms + w.DEPARTING_SAVE_MIN_MS * 9)
	assert_eq(w.full, 3, "one save, not one per tick")
	# A save that fails writes the waiting record alone: a copy of the leaving player beats none.
	w._last_departing_save_ms = Time.get_ticks_msec()
	r["reg"].get_inventory(B).add_item(ITEM, 3)
	w.note_handover(B)
	w.save_departing(B)
	s.fault = func(at: String) -> bool: return at == "world_rename"
	w._tick_departing_save(w._last_departing_save_ms + w.DEPARTING_SAVE_MIN_MS)
	s.fault = Callable()
	assert_eq(_ore(boot, B), 7, "a failed save still writes the player who left")
	assert_true(s._held.is_empty() and w._handovers.has("*"), "and the next save is known to be owed")
	boot.free()
	_drop_rig(r)

## A held record gives way to every newer write of its player, and to none that is older.
func _test_held_order() -> void:
	var s := _store("held")
	s.save_player(A, _rec(1))
	s.hold_player(A, _rec(2))
	var gen := s.next_player_gen()
	s.hold_player(B, _rec(5))
	assert_eq(s.write_job({ "world": {}, "players": { A: _rec(2) }, "gen": gen }), OK, "a job collected between two departures")
	s.settle_held(gen)
	assert_eq([_ore(s, A), _ore(s, B), s._held.keys()], [2, 5, [B]], "settles only what it carried")
	s.save_player(B, _rec(6))
	assert_true(s._held.is_empty() and _ore(s, B) == 6, "the player's own later save replaces it")
	s.hold_player(A, _rec(9))
	s.delete_player(A)
	assert_true(s.load_player(A).is_empty() and not s.has_player_record(A), "a deleted character is not kept waiting")
	s.hold_player(A, _rec(3))
	s.save_players_together({ A: _rec(4) })
	assert_true(s._held.is_empty() and _ore(s, A) == 4, "a friend write replaces it too")
	assert_false(s.hold_player("../x", _rec(1)), "an id that is no file name is refused")
	s.free()

func _test_what_counts() -> void:
	var r := _rig("counts")
	var w: Wiring = r["w"]
	w._on_chest_resolved(A, "use", true, "")
	w._on_chest_resolved(A, "put", false, "full")
	assert_true(w._handovers.is_empty(), "looking in a chest and a refused put move nothing")
	w._on_chest_resolved(A, "take", true, "")
	w._on_trade_completed({ "parties": [B, "host"] })
	assert_true(w._handovers.has(A) and w._handovers.has(B), "a take and a trade mark their players")
	w._connect_all()
	GameBus.market_listing_expired.emit("l1")
	assert_true(w._handovers.has("*"), "a refund that names nobody marks everyone")
	w.unwire()
	r["s"].fault = func(at: String) -> bool: return at == "world_rename"
	w._last_departing_save_ms = -1
	w.save_departing(A)
	r["s"].fault = Callable()
	assert_true(w._handovers.has("*"), "a failed save leaves the next departure to save everything")
	assert_eq(_ore(r["s"], A), 10, "and the leaving player's own record is written")
	_drop_rig(r)
