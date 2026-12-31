extends "res://src/tests/test_support.gd"
## Phase 385 — the host's own checks of where a peer says it is and what it edits: a jump stands only at a place the
## host knows, the first report is judged from where the join put the body, a climb is held to the host's ground, and an
## edit's normal is a unit vector whose shifted tile is within reach.

const GameRootScript := preload("res://src/core/game_root.gd")
const AttributeRules := preload("res://src/character/attribute_rules.gd")
const NetPackets := NetworkingSlice.NetPackets
const MotionGuard := NetPackets.MotionGuard
const PEER := 5
const CAP := 6.0
const GROUND := 2.0

func register() -> void:
	_run_test("motion guard: a forged 500 m jump is held and pulled back, one to a known place stands once", _test_jump)
	_run_test("motion guard: a forged first report is judged from the join position", _test_first_report)
	_run_test("motion guard: an over-speed report cannot carry a forged height", _test_fast_and_high)
	_run_test("motion guard: a report before a player is bound is dropped, a new join starts over", _test_before_join)
	_run_test("motion guard: a respawn just past the budget stands, a refused one raises no height", _test_short_respawn)
	_run_test("motion guard: a client reports no position before the join snapshot placed it", _test_reports_wait)
	_run_test("motion guard: a forged altitude is refused; a fall, a jump and /fly stand", _test_height)
	_run_test("motion guard: a body that hangs in the air is put on the ground, a falling one is not", _test_hang)
	_run_test("motion guard: a respawn or a host teleport does not keep the old height", _test_arrival_height)
	_run_test("motion guard: a reconnect or a repeated join gains no height and no way back", _test_rejoin)
	_run_test("motion guard: a leaving peer's records are dropped, the load test's host knows every place", _test_forget)
	_run_test("motion guard: an edit normal off unit length is refused and the shifted tile must be in reach", _test_normal)
	_run_test("motion guard: a hit carries the host's HP, so client and host see the same death", _test_hp_sync)
	_run_test("motion guard: reconnecting is no way to hang in the air", _test_hang_over_reconnects)
	_run_test("motion guard: a new death's respawn does not wait for the last one's pause", _test_second_death)
	_run_test("motion guard: the join position is an arrival for the first report only", _test_join_arrival_once)
	_run_test("motion guard: a work whose tile is past the reach is refused at its start", _test_work_start_reach)
	_run_test("motion guard: a full body stays full when its maximum grows, and a hurt one is not healed", _test_full_hp_grows)
	_run_test("motion guard: the real host wires a bed, a spawn, its ground height and the join position", _test_wired)

func _host() -> Node:
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.HOST
	n.set_transport(MemoryTransport.new([PEER]))
	n.peer_speed_cap = func(_peer: int) -> float: return CAP
	n._m2.motion.height_limit = func(_peer: int, _pos: Vector3) -> float: return GROUND + MotionGuard.RISE_M
	_key_peer(n, PEER)
	n.set_player_id(PEER, "player_5_1_cafe")
	return n

func assert_near(got: float, want: float, what: String) -> void:
	assert_true(absf(got - want) < 0.05, "%s (got %f, want %f)" % [what, got, want])

func _open_work_gate(n: Node) -> void:
	var host = preload("res://src/core/work_host.gd").new()
	host.enforce = false
	n.set_meta("work_host", host)

func _say(n: Node, x: float, y: float, z: float) -> Vector3:
	n._route_c2h(PEER, { "type": "player_moved", "position": [x, y, z] })
	return n.get_last_known_state(PEER)

func _test_jump() -> void:
	var n := _host()
	_say(n, 0.0, GROUND, 0.0)
	n._m2.motion.places_of = func(_peer: int) -> Array: return [Vector3(0.0, GROUND, 900.0)]
	assert_true(_say(n, 500.0, GROUND, 0.0).x <= CAP * MotionGuard.SPEED_BUDGET_SECONDS + 0.5, "a 500 m jump to nowhere the host knows is held")
	assert_true(n._m2.motion.teleport_arrivals.has(PEER), "and the peer is teleported back")
	assert_near(_say(n, 3.0, GROUND, 900.0).z, 900.0, "a jump to the peer's own bed stands")
	assert_true(_say(n, 0.0, GROUND, 0.0).z > 800.0, "but not the jump away from it")
	n.free()

func _test_first_report() -> void:
	var n := _host()
	n._m2.motion.note_joined(PEER, Vector3(100.0, GROUND, 100.0))
	var got := _say(n, 600.0, GROUND, 100.0)
	assert_true(got.x < 100.0 + CAP * MotionGuard.SPEED_STALL_SECONDS + 0.5, "a forged first report is held near the join position (got %s)" % got)
	assert_true(bool(n._m2.motion.teleport_arrivals[PEER]["pullback"]), "and pulled back")
	n.free()
	n = _host()
	n._m2.motion.note_joined(PEER, Vector3(100.0, GROUND, 100.0))
	assert_near(_say(n, 102.0, GROUND, 100.0).x, 102.0, "an honest first report stands")
	n.free()
	n = _host()
	n._m2.motion.note_joined(PEER, Vector3(100.0, GROUND, 100.0))
	assert_near(_say(n, 100.0, 500.0, 100.0).y, GROUND, "a first report 500 m up is held at the join height")
	n.free()

func _test_fast_and_high() -> void:
	var n := _host()
	_say(n, 0.0, GROUND, 0.0)
	var got := _say(n, 500.0, 400.0, 0.0)
	assert_near(got.y, GROUND, "the capped position keeps the last height, not the forged one")
	assert_true(got.x <= CAP * MotionGuard.SPEED_BUDGET_SECONDS + 0.5, "and is capped (got %s)" % got)
	n.free()

func _test_before_join() -> void:
	var n := _host()
	n.forget_player_id(PEER)
	_say(n, 600.0, GROUND, 100.0)
	assert_false(n.has_last_known_state(PEER), "a connection with no player reports nothing")
	n.set_player_id(PEER, "player_5_1_cafe")
	_say(n, 0.0, GROUND, 0.0)
	n._m2.motion.note_joined(PEER, Vector3(100.0, GROUND, 100.0))
	assert_near(_say(n, 101.0, GROUND, 100.0).x, 101.0, "another character's first report is judged from its own join")
	n.free()

func _test_short_respawn() -> void:
	var n := _host()
	_say(n, 0.0, GROUND, 0.0)
	n._m2.motion.places_of = func(_peer: int) -> Array: return [Vector3(25.0, 50.0, 0.0), Vector3(0.0, 90.0, 0.0)]
	assert_near(_say(n, 25.0, GROUND, 0.0).x, 25.0, "a respawn 25 m away stands")
	assert_true(_say(n, 0.0, GROUND, 0.0).x > 1.0, "a second one inside the pause is held")
	assert_true(float(n._m2.motion._ceiling[PEER]) < 90.0, "and raises no height")
	n._m2.motion.places_of = func(_peer: int) -> Array: return [Vector3(900.0, GROUND, 0.0)]
	assert_near(_say(n, 900.0, GROUND, 0.0).x, 900.0, "a short one does not use up a long respawn")
	n.free()
	# A death push teleports the dead body, which never reports from there: the respawn drops that arrival.
	n = _host()
	_say(n, 0.0, GROUND, 0.0)
	n._m2.motion.note_teleport(PEER, WorldPos.from_world(60.0, GROUND, 0.0))
	n._m2.motion.places_of = func(_peer: int) -> Array: return [Vector3(900.0, GROUND, 0.0)]
	assert_near(_say(n, 900.0, GROUND, 0.0).x, 900.0, "the respawn stands")
	assert_true(absf(_say(n, 60.0, GROUND, 0.0).x - 60.0) > 1.0, "and there is no jump back to where the body was thrown")
	n.free()

func _test_reports_wait() -> void:
	var n := _host()
	var waiting := [true]
	n._m1.reports_held = func() -> bool: return waiting[0]
	GameBus.player_state_sync_requested.emit({ "position": Vector3(16.0, 12.0, 16.0) })
	assert_true(n._m1._last_report.is_empty(), "a client whose snapshot has not placed it reports nothing")
	waiting[0] = false
	GameBus.player_state_sync_requested.emit({ "position": Vector3(700.0, 12.0, 16.0) })
	assert_false(n._m1._last_report.is_empty(), "and reports once it has")
	n.free()

func _test_height() -> void:
	var n := _host()
	_say(n, 0.0, GROUND, 0.0)
	assert_near(_say(n, 0.0, GROUND + 1.5, 0.0).y, GROUND + 1.5, "a jump stands")
	assert_near(_say(n, 0.0, 400.0, 0.0).y, GROUND + 1.5, "a forged altitude is refused whole")
	assert_true(n._m2.motion.teleport_arrivals.has(PEER), "and the peer is teleported back")
	# Climbing in small steps gains nothing: the limit is the ground's, not the last report's.
	var y := GROUND
	for i in 40:
		y = _say(n, 0.0, y + 1.0, 0.0).y
	assert_true(y <= GROUND + MotionGuard.RISE_M + 0.01, "a climb through the air stops at the limit (got %f)" % y)
	n.free()
	# A walk off a cliff: high ground at x < 1, low ground past it. The fall's heights stand, a climb back in the air does not.
	n = _host()
	n._m2.motion.height_limit = func(_peer: int, pos: Vector3) -> float: return (100.0 if pos.x < 1.0 else GROUND) + MotionGuard.RISE_M
	_say(n, 0.0, 100.0, 0.0)
	for fall in [100.0, 80.0, 40.0, 10.0]:
		assert_near(_say(n, 1.5, fall, 0.0).y, fall, "the fall at %d m stands" % int(fall))
	assert_near(_say(n, 1.5, 60.0, 0.0).y, 10.0, "going back up through the air does not")
	n._m2.motion.height_limit = func(_peer: int, _pos: Vector3) -> float: return INF
	assert_near(_say(n, 1.5, 300.0, 0.0).y, 300.0, "a peer nothing bounds (/fly) stands at any height")
	n.free()

## Age the last gravity sample, as if `HANG_MSEC` had passed.
func _tick(n: Node) -> void:
	n._m2.motion._hang[PEER]["msec"] -= MotionGuard.HANG_MSEC

func _test_hang() -> void:
	var n := _host()
	var high := [100.0]
	n._m2.motion.height_limit = func(_peer: int, pos: Vector3) -> float: return (high[0] if pos.x < 1.0 else GROUND) + MotionGuard.RISE_M
	_say(n, 0.0, 100.0, 0.0)
	assert_near(_say(n, 1.5, 100.0, 0.0).y, 100.0, "a step off the cliff stands")
	_tick(n)
	assert_near(_say(n, 1.5, 100.0, 0.0).y, 100.0, "the first sample in the air only marks it")
	_tick(n)
	assert_near(_say(n, 1.5, 70.0, 0.0).y, 70.0, "a fall stands")
	_tick(n)
	assert_near(_say(n, 1.5, 70.0, 0.0).y, GROUND, "a body that stopped coming down is put on the ground")
	assert_near(_say(n, 1.5, 70.0, 0.0).y, GROUND, "and cannot go back up")
	n.free()

## One connection of `player_5_1_cafe` that reports `y` over low ground and leaves after the host has seen `age_ms` of it.
func _hanging_visit(n: Node, y: float, age_ms: int) -> float:
	n.set_player_id(PEER, "player_5_1_cafe")
	n._m2.motion.note_joined(PEER, Vector3(0.0, y, 0.0), "player_5_1_cafe")
	var got := _say(n, 0.0, y, 0.0).y
	n._m2.motion._hang[PEER]["msec"] -= age_ms
	n.forget_player_id(PEER)
	return got

func _test_hang_over_reconnects() -> void:
	var n := _host()
	n.forget_player_id(PEER)
	n._m2.motion.height_limit = func(_peer: int, _pos: Vector3) -> float: return GROUND + MotionGuard.RISE_M
	assert_near(_hanging_visit(n, 100.0, 1600), 100.0, "a player who left in the air comes back there")
	assert_near(_hanging_visit(n, 100.0, 1600), 100.0, "the host has seen 1.6 s of it by the second visit")
	assert_near(_hanging_visit(n, 100.0, 0), GROUND, "3.2 s over three visits is a hover: the body is put on the ground")
	n.free()
	n = _host()
	n.forget_player_id(PEER)
	n._m2.motion.height_limit = func(_peer: int, _pos: Vector3) -> float: return GROUND + MotionGuard.RISE_M
	_hanging_visit(n, 100.0, MotionGuard.HANG_MSEC + 100)
	assert_near(_hanging_visit(n, 80.0, 0), 80.0, "a body that came down between two visits falls on")
	_hanging_visit(n, GROUND, MotionGuard.HANG_MSEC + 100)
	assert_near(_hanging_visit(n, GROUND, 0), GROUND, "and lands")
	assert_true(n._m2.motion._left_aloft.is_empty(), "a player who left on the ground leaves no sample")
	for i in MotionGuard.MAX_LEFT_ALOFT + 20:
		n._m2.motion._hang[PEER] = { "msec": 0, "y": 50.0, "aloft": true }
		n._m2.motion.forget(PEER, "player_%d" % i)
	assert_eq(n._m2.motion._left_aloft.size(), MotionGuard.MAX_LEFT_ALOFT, "the samples kept are bounded")
	assert_false(n._m2.motion._left_aloft.has("player_0"), "the oldest goes first")
	n.free()

func _test_second_death() -> void:
	var n := _host()
	_say(n, 0.0, GROUND, 0.0)
	var owed := [true]
	n._m2.motion.places_of = func(_peer: int) -> Array: return [Vector3(900.0, GROUND, 0.0)] if owed[0] else []
	n._m2.motion.place_used = func(_peer: int) -> void: owed[0] = false
	n._m2.motion.respawn_owed = func(_peer: int) -> bool: return owed[0]
	assert_near(_say(n, 900.0, GROUND, 0.0).x, 900.0, "the first respawn stands")
	n._m2.motion.note_teleport(PEER, WorldPos.from_world(0.0, GROUND, 0.0))
	_say(n, 0.0, GROUND, 0.0)
	assert_true(_say(n, 900.0, GROUND, 0.0).x < 100.0, "with no new death there is no second one")
	owed[0] = true
	assert_near(_say(n, 900.0, GROUND, 0.0).x, 900.0, "a second death inside the pause has its own respawn")
	n.free()

func _test_join_arrival_once() -> void:
	var n := _host()
	n._m2.motion.note_joined(PEER, Vector3(100.0, GROUND, 100.0))
	var step: float = n.TELEPORT_ARRIVED_M + 0.5
	assert_near(_say(n, 100.0 + step, GROUND, 100.0).x, 100.0 + step, "a first report a step away is travel")
	assert_false(n._m2.motion.teleport_arrivals.has(PEER), "and the join position is no longer an arrival")
	n._m2.motion.note_teleport(PEER, WorldPos.from_world(500.0, GROUND, 100.0))
	_say(n, 100.0 + step, GROUND, 100.0)
	assert_true(n._m2.motion.teleport_arrivals.has(PEER), "a host teleport still waits for its own arrival")
	n.free()

func _test_work_start_reach() -> void:
	var n := _host()
	var wire := MemoryTransport.new([PEER])
	n.set_transport(wire)
	_say(n, 0.0, GROUND, 0.0)
	n.set_meta("work_host", preload("res://src/core/work_host.gd").new())
	var edge: float = n.MAX_EDIT_REACH - 0.05
	var refused := func(normal: Array) -> bool:
		wire.outbox.clear()
		n._route_c2h(PEER, { "type": "work_start_intent", "work": "block", "position": [edge, 2.0, 0.0], "normal": normal })
		return JSON.stringify(wire.outbox).contains("out_of_reach")
	assert_true(refused.call([-1.0, 0.0, 0.0]), "the tile behind the clicked face is past the reach, so no bar starts")
	assert_false(refused.call([1.0, 0.0, 0.0]), "the tile behind the far face is in reach")
	n.free()

func _test_full_hp_grows() -> void:
	var body := PlayerSlice.new()
	body.render_visuals = false
	add_child(body)
	body.set_attributes({})
	var strong := {}
	for id: String in AttributeRules.sanitize({}):
		strong[id] = 40
	var base := body.max_hp
	body.set_attributes(strong)
	assert_true(body.max_hp > base, "the maximum grew (%f to %f)" % [base, body.max_hp])
	assert_eq(body.get_hp(), body.max_hp, "a full body is still full")
	body.set_attributes({})
	body.set_hp(base * 0.5)
	body.set_attributes(strong)
	assert_eq(body.get_hp(), base * 0.5, "a hurt one is not healed")
	body.set_attributes({})
	body.set_hp(0.0)
	body.set_attributes(strong)
	assert_eq(body.get_hp(), 0.0, "nor is a dead one stood up")
	body.free()
	# The host's record of that player moves the same way.
	var reg := PlayerRegistry.new()
	add_child(reg)
	reg.set_local_player("host")
	for hurt: bool in [false, true]:
		var pid := "player_%d_1_cafe" % int(hurt)
		reg.ensure_player(pid)
		var top: float = reg.max_hp_of(pid)
		reg.record_simulated_hp(pid, top - (10.0 if hurt else 0.0))
		for i in 400:
			reg.grant_skill_xp(pid, "Mining", 100)
		assert_true(reg.max_hp_of(pid) > top, "work raised the host's maximum too")
		assert_eq(reg.get_hp(pid), top - 10.0 if hurt else reg.max_hp_of(pid), "hurt %s: the record is %s" % [hurt, "kept" if hurt else "full"])
	reg.free()

func _test_arrival_height() -> void:
	var n := _host()
	n._m2.motion.height_limit = func(_peer: int, pos: Vector3) -> float: return (500.0 if pos.x < 100.0 else GROUND) + MotionGuard.RISE_M
	_say(n, 0.0, 500.0, 0.0)
	n._m2.motion.places_of = func(_peer: int) -> Array: return [Vector3(900.0, GROUND, 0.0)]
	assert_true(_say(n, 900.0, 500.0, 0.0).x < 1.0, "a respawn that keeps the old height is refused")
	n._m2.motion._relocated_msec.erase(PEER)
	assert_near(_say(n, 900.0, GROUND, 0.0).y, GROUND, "the honest respawn stands")
	n._m2.motion.note_teleport(PEER, WorldPos.from_world(1200.0, GROUND, 0.0))
	_say(n, 1200.0, GROUND, 0.0)
	assert_near(_say(n, 1200.0, 500.0, 0.0).y, GROUND, "nor does a host teleport")
	n.free()

func _test_rejoin() -> void:
	var n := _host()
	var high := GROUND + MotionGuard.RISE_M
	n._m2.motion.note_joined(PEER, Vector3(0.0, high, 0.0))
	assert_near(_say(n, 0.0, high, 0.0).y, high, "the saved height stands")
	assert_near(_say(n, 0.0, high + MotionGuard.RISE_M, 0.0).y, high, "but a reconnect climbs no further")
	n._m2.motion.forget(PEER)
	n.forget_player_id(PEER)
	n.set_player_id(PEER, "player_5_1_cafe")
	n._m2.motion.note_joined(PEER, Vector3(0.0, GROUND, 0.0))
	_say(n, 0.0, GROUND, 0.0)
	n._m2.motion._hang[PEER] = { "msec": 0, "y": GROUND, "aloft": false }
	n._m2.motion.note_joined(PEER, Vector3(900.0, GROUND, 0.0))
	assert_true(n._m2.motion._hang.has(PEER), "a repeated join keeps the gravity sample")
	assert_true(_say(n, 900.0, GROUND, 0.0).x < 100.0, "and offers no jump to the stored position")
	var used := [0]
	n._m2.motion.place_used = func(_peer: int) -> void: used[0] += 1
	n._m2.motion.places_of = func(_peer: int) -> Array: return [Vector3(0.0, GROUND, 900.0)]
	_say(n, 0.0, GROUND, 900.0)
	assert_eq(used[0], 1, "an accepted jump to a known place is reported as spent")
	n.free()

func _test_forget() -> void:
	var n := _host()
	n._m2.motion.note_joined(PEER, Vector3.ZERO)
	_say(n, 1.0, GROUND, 0.0)
	n._m2.motion.forget(PEER)
	for d: Dictionary in [n._m2.motion.joined_at, n._m2.motion._ceiling, n._m2.motion.speed_ledger, n._m2.motion.teleport_arrivals, n._m2.motion._hang]:
		assert_false(d.has(PEER), "a leaving peer leaves nothing behind")
	n._m2.motion.load_test = true
	assert_near(_say(n, 700.0, 300.0, 0.0).x, 700.0, "a load test's bot may appear on its pattern")
	n.free()

func _test_normal() -> void:
	assert_eq(NetPackets.edit_normal({ "normal": [0, 1, 0] }), Vector3.UP, "a unit normal stands")
	assert_eq(NetPackets.edit_normal({}), Vector3.UP, "a missing one is up, as before")
	for bad: Variant in [[4000.0, 0.0, 0.0], [0, 0, 0], [0.5, 0.0, 0.0], [NAN, 0.0, 0.0], "up", [1.0]]:
		assert_eq(NetPackets.edit_normal({ "normal": bad }), Vector3.ZERO, "%s is no direction" % str(bad))
	assert_true(NetPackets.edited_point("place", Vector3.ZERO, Vector3.RIGHT).x > 0.0, "a side face places outwards")
	assert_true(NetPackets.edited_point("mine", Vector3.ZERO, Vector3.RIGHT).x < 0.0, "and mines inwards")
	assert_true(NetPackets.edited_point("pave", Vector3.ZERO, Vector3.RIGHT).x > 0.0, "a road tile steps as a placement")
	var n := _host()
	_open_work_gate(n)
	_say(n, 0.0, GROUND, 0.0)
	var seen: Array = []
	var on_mine := func(_p: Vector3, normal: Vector3, _who: String, _e: Dictionary) -> void: seen.append(normal)
	var on_place := func(_p: Vector3, normal: Vector3, _who: String, _m: String, _e: Dictionary) -> void: seen.append(normal)
	GameBus.block_mine_requested.connect(on_mine)
	GameBus.block_place_requested.connect(on_place)
	n._route_c2h(PEER, { "type": "block_edit_intent", "action": "mine", "position": [1.0, 2.0, 1.0], "normal": [4000.0, 0.0, 0.0] })
	assert_eq(seen.size(), 0, "an edit with a 4000-length normal is refused")
	var edge: float = n.MAX_EDIT_REACH - 0.05
	n._route_c2h(PEER, { "type": "block_edit_intent", "action": "place", "position": [edge, 2.0, 0.0], "normal": [1.0, 0.0, 0.0], "material": "Stone" })
	assert_eq(seen.size(), 0, "an edit whose shifted tile is past the reach is refused")
	n._route_c2h(PEER, { "type": "block_edit_intent", "action": "mine", "position": [1.0, 2.0, 1.0], "normal": [0, 1, 0] })
	assert_eq(seen.size(), 1, "an honest one goes through")
	GameBus.block_mine_requested.disconnect(on_mine)
	GameBus.block_place_requested.disconnect(on_place)
	n.free()

## Time passes until the respawn of the player's last death is due.
func _make_due(reg: Node, pid: String) -> void:
	reg.get_record(pid)["respawn_owed_until"] = Time.get_unix_time_from_system() + PlayerRegistry.RESPAWN_OWED_GRACE - 0.5

func _test_wired() -> void:
	var n := _host()
	var reg := PlayerRegistry.new()
	add_child(reg)
	reg.set_local_player("host")
	var pid := "player_5_1_cafe"
	reg.ensure_player(pid)
	n.set_player_id(PEER, pid)
	var root := GameRootScript.new()   # never in the tree: only its fields are read
	var v := _make_voxel()
	root._networking = n
	root._registry = reg
	root._voxel = v
	root._mount_wiring.root = root
	root._carcass_wiring.root = root
	root._vehicle_wiring.root = root
	var wiring: RefCounted = root._motion_wiring
	wiring.root = root
	wiring._connect_all()
	assert_eq(n._m2.motion.places_of, wiring.places_of, "the wiring gives the guard the host's places")
	n._m2.motion.note_joined(PEER, Vector3(7.0, 2.0, 7.0))
	assert_eq(wiring.places_of(PEER), [], "a living player has nowhere to jump to")
	reg.record_simulated_hp(pid, 0.0)
	assert_eq(wiring.places_of(PEER), [], "nor has a dead one before its respawn is due")
	_make_due(reg, pid)
	assert_eq(wiring.places_of(PEER), [Vector3(7.0, 2.0, 7.0)], "after a death the host resolved, where it joined")
	# A hit that leaves the float dust of a health reads as down on the host, so the client is told 0 (#1018).
	reg.record_simulated_hp(pid, 50.0)
	reg._peer_ids[PEER] = pid
	root._combat_wiring.root = root
	var wire := MemoryTransport.new([PEER])
	n.set_transport(wire)
	root._combat_wiring.on_player_damaged(50.0 - PlayerRegistry.HP_EPSILON * 0.5, "", pid)
	var hits := wire.outbox.filter(func(m: Variant) -> bool: return JSON.stringify(m).contains("player_damaged"))
	assert_eq(hits.size(), 1, "the hit goes to its player")
	assert_true(JSON.stringify(hits).contains('"hp":0.0'), "with a health of exactly 0 (%s)" % JSON.stringify(hits))
	assert_true(PlayerRegistry.is_downed(reg.get_hp(pid)), "and the host's record is down")
	var other := PlayerRegistry.new()
	add_child(other)
	other.apply_player_data(pid, reg.get_player_data(pid))
	assert_true(float(other.get_record(pid).get("respawn_owed_until", 0.0)) > Time.get_unix_time_from_system(), "the owed respawn survives a save")
	other.free()
	wiring.place_used(PEER)
	assert_eq(wiring.places_of(PEER), [], "one death is one jump")
	reg.record_simulated_hp(pid, 0.0)
	reg.get_record(pid)["respawn_owed_until"] = Time.get_unix_time_from_system() - 1.0
	assert_eq(wiring.places_of(PEER), [], "an unspent jump lapses, it is not saved up")
	assert_eq(n._m2.motion.walked, wiring.walked, "the wiring hears of walked reports")
	assert_eq(n._m2.motion.respawn_owed, wiring.respawn_owed, "and knows of an owed respawn")
	reg.get_record(pid)["respawn_deadline"] = 0.0
	reg.record_simulated_hp(pid, 0.0)
	wiring.walked(PEER, Vector3(7.0, 2.0, 7.0))
	_make_due(reg, pid)
	assert_false(wiring.places_of(PEER).is_empty(), "a report from before the respawn is due keeps the jump")
	wiring.walked(PEER, Vector3(60.0, 2.0, 7.0))
	assert_false(wiring.places_of(PEER).is_empty(), "so does one from a body whose fatal hit is still on the way")
	wiring.walked(PEER, Vector3(8.0, 2.0, 7.0))
	assert_eq(wiring.places_of(PEER), [], "a respawned body that only walked keeps none")
	reg.get_record(pid)["respawn_deadline"] = 0.0
	reg.record_simulated_hp(pid, 0.0)
	_make_due(reg, pid)
	reg.record_spawn(pid, Vector3(40.0, 2.0, 8.0))
	reg.get_record(pid)["bed"] = WorldPos.pos_to_wire(WorldPos.from_world(70.0, 2.0, 9.0))
	assert_eq(wiring.places_of(PEER), [Vector3(70.0, 2.0, 9.0), Vector3(40.0, 2.0, 8.0)], "else its bed and its spawn")
	var top := float(v.get_voxel_height_at(Vector2(16.0, 16.0)))
	var limit: float = wiring.height_limit(PEER, Vector3(16.0, 300.0, 16.0))
	assert_true(limit >= top + MotionGuard.RISE_M and limit < 300.0, "the height limit is the host's ground plus the slack (got %f)" % limit)
	# A one-tile pillar beside and diagonal to the tile under the body's centre still holds it.
	v.apply_edits({ "40,40": [{ "op": "add", "bottom": top, "top": top + 40.0, "material": "Stone" }] })
	assert_true(wiring.height_limit(PEER, Vector3(20.7, 300.0, 20.7)) >= top + 40.0, "a narrow pillar's edge bounds the height")
	v.free()
	root.free()
	reg.free()
	n.free()

## A client whose HP fell behind the host's (a raised max HP it was never healed to) would die while the host saw it
## alive, and its bed respawn would be refused.
func _test_hp_sync() -> void:
	var host := NetworkingSlice.new()
	add_child(host)
	host.emulate_network = true
	host._role = NetworkingSlice.Role.HOST
	host.send_player_damaged(5, 40.0, "boar", 70.0)
	var packet: Dictionary = JSON.parse_string(host._pending[0]["payload"])
	var client := NetworkingSlice.new()
	add_child(client)
	client._role = NetworkingSlice.Role.CLIENT
	var body := PlayerSlice.new()
	body.render_visuals = false
	add_child(body)
	body.max_hp = 150.0
	body._hp = 100.0
	var adopt := func(hp: float) -> void:
		preload("res://src/battle/combat_wiring.gd").adopt_host_hp(body, hp)   # what a client's wiring does with it
	GameBus.player_hp_synced.connect(adopt)
	client._route_h2c(packet)
	assert_eq(body.get_hp(), 70.0, "the client holds what the host holds after the hit")
	body._alive = false
	body._hp = 0.0
	client._route_h2c(packet)
	assert_eq(body.get_hp(), 0.0, "a dead body is not stood up")
	GameBus.player_hp_synced.disconnect(adopt)
	body.free()
	client.free()
	host.free()
