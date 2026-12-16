extends "res://src/tests/test_support.gd"
## A remote player's melee swing: the client forwards it as `attack_intent` instead of resolving it, the host
## binds the attacker to the connection, checks the swing against its own records and resolves the round.
## Before this, a client's swing never left the client: the host's creature kept its HP and kept hitting back.

const GameRoot := preload("res://src/core/game_root.gd")
const CombatWiring := preload("res://src/battle/combat_wiring.gd")

func register() -> void:
	_run_test("combat net: a client's battle slice forwards its own swing and resolves nothing", _test_client_forwards_swing)
	_run_test("combat net: the host binds a forwarded swing to the sending connection", _test_host_binds_attacker)
	_run_test("combat net: the host resolves a peer's swing in reach and refuses the rest", _test_host_checks_swing)
	_run_test("combat net: a crowd of 8 attackers stays inside the swing rate limit, each on its own clock (#759)", _test_crowd_rate_limit)
	_run_test("combat net: the host answers an aim at a creature to the asking peer only (Phase 321)", _test_host_answers_aim)
	_run_test("combat net: the latest aim inside the rate window is answered once it passes, and dropped on disconnect (#846)", _test_pending_aim)
	_run_test("combat net: a target behind a solid block gets no aim answer and no swing (#846)", _test_line_of_sight)
	_run_test("combat net: a peer's kill reaches only that peer's tutorial", _test_peer_kill_reaches_tutorial)
	_run_test("combat net: the boot round counter skips a creature's own swing", _test_boot_counter_skips_creature_rounds)

func _test_client_forwards_swing() -> void:
	var b := BattleSlice.new()
	add_child(b)
	b.is_authoritative = false
	var intents: Array = []
	var resolved: Array = []
	var on_intent := func(iid: String, pid: String) -> void: intents.append([iid, pid])
	var on_resolved := func(r: Dictionary) -> void: resolved.append(r)
	GameBus.attack_intent.connect(on_intent)
	GameBus.combat_round_resolved.connect(on_resolved)
	GameBus.combat_round_requested.emit("player", "c_0_0_ForestBoar_0")
	GameBus.combat_round_requested.emit("ForestBoar", "player")   # a creature's round is never the client's
	GameBus.combat_round_requested.emit("player", "player")
	GameBus.attack_intent.disconnect(on_intent)
	GameBus.combat_round_resolved.disconnect(on_resolved)
	assert_eq(intents, [["c_0_0_ForestBoar_0", ""]], "only the local body's swing at a creature goes out, unnamed")
	assert_true(resolved.is_empty(), "and the client resolves no round of its own")
	assert_true(b._hp_state.is_empty(), "nor tracks any creature HP")
	b.free()

func _test_host_binds_attacker() -> void:
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.HOST
	n._player_ids[5] = "p5"
	var got: Array = []
	var on_intent := func(iid: String, pid: String) -> void: got.append([iid, pid])
	GameBus.attack_intent.connect(on_intent)
	n._route_c2h(5, { "type": "attack_intent", "instance_id": "boar_1", "player_id": "victim" })
	var was_quiet := Diag.quiet
	Diag.quiet = true
	n._route_c2h(6, { "type": "attack_intent", "instance_id": "boar_1" })   # no handshake: dropped
	Diag.quiet = was_quiet
	n._route_c2h(5, { "type": "attack_intent", "instance_id": 42 })          # not a string: dropped
	n._route_c2h(5, { "type": "attack_intent", "instance_id": "x".repeat(500) })
	GameBus.attack_intent.disconnect(on_intent)
	assert_eq(got.size(), 2, "two well-formed swings from the bound peer pass")
	assert_eq(got[0], ["boar_1", "p5"], "the attacker is the connection's player, not the payload's name")
	assert_eq((got[1][0] as String).length(), 64, "an over-long id is cut")
	n.free()

## A host root with a registry (p5 on peer 5), networking (p5 last seen at `at`), a creature slice with one
## chunk's population and the combat wiring.
## Phase 321 — the host answers an aim at a creature to the asking peer alone: the share for a live creature in reach,
## nothing for an unknown, dead, tamed or distant one, and a flood is dropped.
func _test_host_answers_aim() -> void:
	var r := _host_rig()
	var c: CreatureSlice = r["c"]
	var w: CombatWiring = r["w"]
	var n: NetworkingSlice = r["n"]
	n.set_transport(MemoryTransport.new([5, 6]))
	var b := BattleSlice.new()
	add_child(b)
	b.creature_slice = c
	r["root"]._battle = b
	var ids: Array = c._instances.keys()
	var iid: String = ids[0]
	var aim := func() -> Array:
		var sent: Array = n.memory_transport().outbox.filter(func(o): return o["payload"].get("type") == "aim_share")
		n.memory_transport().outbox.clear()
		return sent
	_stand_by(r, iid, Vector3(1.0, 0.0, 0.0))
	assert_true(w.on_aim_target_intent(iid, "p5"), "an aim at a creature in reach is answered")
	var sent: Array = aim.call()
	assert_eq(sent.size(), 1, "one packet went out")
	assert_eq(int(sent[0]["peer_id"]), 5, "to the asking peer only")
	assert_eq(float(sent[0]["payload"]["h"]), 1.0, "an unhurt creature is at full share")
	b._hp_state[iid] = 5.0
	b._max_hp_state[iid] = 20.0
	w._last_aim_ms.clear()
	w.on_aim_target_intent(iid, "p5")
	assert_eq(float(aim.call()[0]["payload"]["h"]), 0.25, "a hurt creature's share is what it has left")
	assert_false(w.on_aim_target_intent(iid, "p5"), "a second intent inside the rate gap is dropped")
	assert_eq(aim.call().size(), 0, "and sends nothing")
	w._last_aim_ms.clear()
	assert_false(w.on_aim_target_intent("no_such_creature", "p5"), "an unknown target gets no answer")
	_stand_by(r, iid, Vector3(PlayerSlice.ATTACK_RANGE + CombatWiring.ATTACK_REACH_SLACK_M + 1.0, 0.0, 0.0))
	assert_false(w.on_aim_target_intent(iid, "p5"), "a creature out of reach gets no answer")
	_stand_by(r, iid, Vector3(1.0, 0.0, 0.0))
	w._last_aim_ms.clear()
	c._instances[iid]["state"] = "dead"
	assert_false(w.on_aim_target_intent(iid, "p5"), "a dead creature gets no answer")
	c._instances[iid]["state"] = "idle"
	w._last_aim_ms.clear()
	assert_false(w.on_aim_target_intent(iid, "p6"), "a player with no connection gets none")
	assert_false(w.on_aim_target_intent(iid, "player"), "nor the local body")
	assert_eq(aim.call().size(), 0, "nothing was sent for any refused one")
	b.free()
	r["root"]._battle = null
	_free_host_rig(r)

func _aim_rig() -> Dictionary:
	var r := _host_rig()
	r["n"].set_transport(MemoryTransport.new([5, 6]))
	var b := BattleSlice.new()
	add_child(b)
	b.creature_slice = r["c"]
	r["root"]._battle = b
	r["b"] = b
	r["iid"] = (r["c"]._instances.keys() as Array)[0]
	return r

func _free_aim_rig(r: Dictionary) -> void:
	r["b"].free()
	r["root"]._battle = null
	_free_host_rig(r)

func _test_pending_aim() -> void:
	var r := _aim_rig()
	var w: CombatWiring = r["w"]
	var iid: String = r["iid"]
	_stand_by(r, iid, Vector3(1.0, 0.0, 0.0))
	assert_true(w.on_aim_target_intent(iid, "p5"), "the first aim is answered")
	r["n"].memory_transport().outbox.clear()
	assert_false(w.on_aim_target_intent(iid, "p5"), "a second one inside the window is not answered at once")
	assert_eq(w._pending_aim.size(), 1, "but it is held (one slot per peer)")
	w.on_aim_target_intent("other", "p5")
	assert_eq(w._pending_aim["p5"], "other", "a newer intent replaces the held one")
	w.on_aim_target_intent(iid, "p5")
	w.tick(0.0)
	assert_eq(w._pending_aim.size(), 1, "still held while the window is open")
	w._last_aim_ms["p5"] = Time.get_ticks_msec() - CombatWiring.AIM_MIN_INTERVAL_MS - 1
	w.tick(0.0)
	var sent: Array = r["n"].memory_transport().outbox.filter(func(o): return o["payload"].get("type") == "aim_share")
	assert_eq(sent.size(), 1, "the latest aim is answered once the window has passed")
	assert_true(w._pending_aim.is_empty(), "and nothing stays held")
	w.on_aim_target_intent(iid, "p5")
	assert_false(w._pending_aim.is_empty(), "a new intent is held again")
	w.forget_swinger("p5")
	assert_true(w._pending_aim.is_empty(), "a disconnect drops the held aim")
	_free_aim_rig(r)

func _test_line_of_sight() -> void:
	var flat := func(_xz: Vector2) -> Array: return [{ "bottom": 0.0, "top": 2.0 }]
	var wall := func(xz: Vector2) -> Array: return [{ "bottom": 0.0, "top": 5.0 }] if absf(xz.x - 2.0) < 0.3 else [{ "bottom": 0.0, "top": 2.0 }]
	var a := Vector3(0.0, 3.0, 0.0)
	var b := Vector3(4.0, 3.0, 0.0)
	assert_true(CombatWiring.line_clear(flat, a, b), "a clear line above the ground passes")
	assert_false(CombatWiring.line_clear(wall, a, b), "a solid column between the ends blocks")
	assert_true(CombatWiring.line_clear(wall, a, a), "a zero-length line is clear")
	var r := _aim_rig()
	var w: CombatWiring = r["w"]
	var iid: String = r["iid"]
	var v := _make_voxel()
	r["root"]._voxel = v
	var ground := 2.0   # the flat chunk's surface
	r["c"].set_instance_pos(iid, WorldPos.from_world(17.5, ground, 17.5), false)   # on the ground, not under it
	_stand_by(r, iid, Vector3(2.0, 0.0, 0.0))
	assert_true(w.on_aim_target_intent(iid, "p5"), "open ground: the aim is answered")
	assert_true(w.on_attack_intent(iid, "p5"), "open ground: the swing is accepted")
	w._last_aim_ms.clear()
	w._last_swing_ms.clear()
	var hm: Array = []
	hm.resize(64 * 64)
	hm.fill(ground)
	for z in 64:
		hm[z * 64 + 37] = 5.0   # a ridge one tile wide (x 18.5..19.0) between the two bodies
	v.build_chunk(Vector2i(0, 0), hm)
	var vis := w.host_has_line_of_sight(5, iid)
	assert_false(vis, "the wall hides the creature")
	assert_false(w.on_aim_target_intent(iid, "p5"), "behind a wall the aim gets no answer")
	assert_false(w.on_attack_intent(iid, "p5"), "behind a wall the swing is refused")
	r["root"]._voxel = null
	v.free()
	_free_aim_rig(r)

func _host_rig() -> Dictionary:
	var root: GameRoot = GameRoot.new()
	root._is_client = false
	var reg := PlayerRegistry.new()
	reg.is_authoritative = true
	add_child(reg)
	reg.set_local_player("host")
	reg.ensure_player("p5")
	reg._peer_ids[5] = "p5"
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.HOST
	var c := CreatureSlice.new()
	add_child(c)
	c.spawn_for_chunk(Vector2i(0, 0))
	root._registry = reg
	root._networking = n
	root._creature = c
	var w: CombatWiring = root._combat_wiring
	w.root = root
	root._peer_wiring.root = root
	return { "root": root, "reg": reg, "n": n, "c": c, "w": w }

func _free_host_rig(r: Dictionary) -> void:
	r["c"].free()
	r["n"].free()
	r["reg"].free()
	r["root"].free()

func _stand_by(r: Dictionary, iid: String, offset: Vector3) -> void:
	var p: Vector3 = r["c"].get_instance_position(iid) + offset
	r["n"].remember_player_state(5, p)

## #759 (#726) — swing and impact are two `combat_hit` packets per swing, so the host's per-attacker gap is what bounds
## a crowded fight: 8 attackers hammering the same creature get at most `1000 / ATTACK_MIN_INTERVAL_MS` swings each in
## a second, one attacker's swing never spends another's clock, and the packets that follow stay within 2 per swing.
func _test_crowd_rate_limit() -> void:
	var r := _host_rig()
	var c: CreatureSlice = r["c"]
	var w: CombatWiring = r["w"]
	var ids: Array = c._instances.keys()
	assert_true(not ids.is_empty(), "the rig has a creature")
	if ids.is_empty():
		_free_host_rig(r)
		return
	var iid: String = ids[0]
	var crowd := 8
	for i in crowd:
		var pid := "crowd%d" % i
		r["reg"].ensure_player(pid)
		r["reg"]._peer_ids[20 + i] = pid
		r["n"].remember_player_state(20 + i, c.get_instance_position(iid) + Vector3(1.0, 0.0, 0.0))
	var rounds: Array = []
	var on_round := func(a: String, d: String) -> void: rounds.append([a, d])
	GameBus.combat_round_requested.connect(on_round)
	var per_second := 1000 / CombatWiring.ATTACK_MIN_INTERVAL_MS
	var accepted := {}
	for tick in per_second:   # one second in gap-sized steps: each step every attacker clicks four times
		for i in crowd:
			for click in 4:
				if w.on_attack_intent(iid, "crowd%d" % i):
					accepted["crowd%d" % i] = int(accepted.get("crowd%d" % i, 0)) + 1
		for k in w._last_swing_ms.keys():
			w._last_swing_ms[k] = int(w._last_swing_ms[k]) - CombatWiring.ATTACK_MIN_INTERVAL_MS   # the gap passes
	GameBus.combat_round_requested.disconnect(on_round)
	for i in crowd:
		assert_eq(int(accepted.get("crowd%d" % i, 0)), per_second, "attacker %d lands one swing per gap, no more (%d a second)" % [i, per_second])
	assert_eq(rounds.size(), crowd * per_second, "the crowd's rounds are the sum of its own clocks")
	# #841: the swing and impact packets are sent by the networking slice (not wired in this rig, and `net_harness.sh`
	# covers the real wire); the sum of the crowd's own rounds above is the bound, a second assert would only restate it.
	_free_host_rig(r)

func _test_host_checks_swing() -> void:
	var r := _host_rig()
	var c: CreatureSlice = r["c"]
	var w: CombatWiring = r["w"]
	var ids: Array = c._instances.keys()
	assert_true(ids.size() >= 2, "the rig has creatures to swing at")
	if ids.size() < 2:
		_free_host_rig(r)
		return
	var iid: String = ids[0]
	var rounds: Array = []
	var on_round := func(a: String, d: String) -> void: rounds.append([a, d])
	GameBus.combat_round_requested.connect(on_round)

	assert_false(w.on_attack_intent(iid, "p5"), "a peer the host has never seen move is refused")
	_stand_by(r, iid, Vector3(1.0, 0.0, 0.0))
	assert_true(w.on_attack_intent(iid, "p5"), "a swing in reach is resolved")
	assert_eq(rounds, [["p5", iid]], "as a round with the peer's player id as the attacker")
	assert_false(w.on_attack_intent(iid, "p5"), "a second swing inside the minimum gap is refused")
	w._last_swing_ms.clear()

	_stand_by(r, iid, Vector3(PlayerSlice.ATTACK_RANGE + CombatWiring.ATTACK_REACH_SLACK_M + 1.0, 0.0, 0.0))
	assert_false(w.on_attack_intent(iid, "p5"), "a swing from out of reach (the host's record) is refused")
	_stand_by(r, iid, Vector3(1.0, 0.0, 0.0))
	assert_false(w.on_attack_intent("no_such_creature", "p5"), "an unknown target is refused")
	assert_false(w.on_attack_intent(iid, "p6"), "a player with no connection is refused")
	assert_false(w.on_attack_intent(iid, "player"), "the local body's id is not a peer's swing")
	assert_false(w.on_attack_intent(iid, ""), "nor is a nameless one")

	var tamed: String = ids[1]
	c.mark_tamed(tamed, "p5")
	_stand_by(r, tamed, Vector3(1.0, 0.0, 0.0))
	assert_false(w.on_attack_intent(tamed, "p5"), "a tamed companion is refused")

	_stand_by(r, iid, Vector3(1.0, 0.0, 0.0))
	c._instances[iid]["state"] = "dead"
	assert_false(w.on_attack_intent(iid, "p5"), "a dead creature is refused")
	c._instances[iid]["state"] = "idle"

	r["reg"].record_simulated_hp("p5", 0.0)
	assert_false(w.on_attack_intent(iid, "p5"), "a downed player cannot swing")
	r["reg"].record_simulated_hp("p5", r["reg"].max_hp_of("p5"))

	r["root"]._is_client = true
	assert_false(w.on_attack_intent(iid, "p5"), "a client never resolves a swing")
	r["root"]._is_client = false

	assert_true(w.on_attack_intent(iid, "p5"), "the same swing passes once every check does")
	w.forget_swinger("p5")
	assert_false(w._last_swing_ms.has("p5"), "a departed player's swing clock is dropped")
	GameBus.combat_round_requested.disconnect(on_round)
	assert_eq(rounds.size(), 2, "only the two accepted swings became rounds")
	_free_host_rig(r)

## A client resolves no rounds, so its tutorial never sees `creature_died`: the host tells the killer, and only it.
func _test_peer_kill_reaches_tutorial() -> void:
	var r := _host_rig()
	var c: CreatureSlice = r["c"]
	var w: CombatWiring = r["w"]
	var wire := MemoryTransport.new([5, 6])
	r["n"].set_transport(wire)
	var ids: Array = c._instances.keys()
	assert_true(ids.size() >= 1, "the rig has a creature to kill")
	if ids.is_empty():
		_free_host_rig(r)
		return
	var iid: String = ids[0]
	var species := c.get_instance_creature_id(iid)
	assert_eq(w.on_creature_died(iid, Vector3.ZERO, "p5", Vector3.ZERO), 5, "the killer's peer is told")
	var sent: Array = wire.outbox.filter(func(o): return str(o["payload"].get("type", "")) == "creature_killed")
	assert_eq(sent.size(), 1, "one notice")
	if sent.size() == 1:
		assert_eq(int(sent[0]["peer_id"]), 5, "to the killer only")
		assert_eq(str(sent[0]["payload"]["creature"]), species, "naming the species, not the instance")
	wire.outbox.clear()
	assert_eq(w.on_creature_died(iid, Vector3.ZERO, "player", Vector3.ZERO), 0, "the host's own kill is local")
	assert_eq(w.on_creature_died(iid, Vector3.ZERO, "host", Vector3.ZERO), 0, "under either of its ids")
	assert_eq(w.on_creature_died(iid, Vector3.ZERO, "p6", Vector3.ZERO), 0, "a player with no connection gets nothing")
	assert_eq(w.on_creature_died(iid, Vector3.ZERO, "", Vector3.ZERO), 0, "nor does a nameless kill")
	assert_eq(wire.outbox.size(), 0, "nothing else was sent")
	_free_host_rig(r)
	# The client side: the notice becomes the tutorial's kill; an unknown species is blanked.
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.CLIENT
	var got: Array = []
	var on_event := func(kind: String, params: Dictionary) -> void: got.append([kind, params])
	GameBus.tutorial_event.connect(on_event)
	n._route_h2c({ "type": "creature_killed", "creature": species })
	n._route_h2c({ "type": "creature_killed", "creature": "no_such_species" })
	GameBus.tutorial_event.disconnect(on_event)
	assert_eq(got.size(), 2, "each notice is a tutorial kill")
	if got.size() == 2:
		assert_eq(got[0], ["creature_killed", { "creature": species, "tags": ["creature"] }], "with the species")
		assert_eq(str(got[1][1]["creature"]), "", "an unknown species is not passed on")
	n.free()

## The `--quit-after-boot` CI gate (#711/#747) counts player-side rounds only: a creature that spawned beside the
## fresh body and swung at it depends on the random world, not on the boot tail.
func _test_boot_counter_skips_creature_rounds() -> void:
	var r := _host_rig()
	var c: CreatureSlice = r["c"]
	var w: CombatWiring = r["w"]
	var ids: Array = c._instances.keys()
	assert_true(ids.size() >= 1, "the rig has a creature")
	if ids.is_empty():
		_free_host_rig(r)
		return
	var iid: String = ids[0]
	w.boot_combat_rounds = 0
	w._count_boot_combat_round(iid, "player")
	assert_eq(w.boot_combat_rounds, 0, "a creature's swing at the player is not counted")
	w._count_boot_combat_round("player", iid)
	w._count_boot_combat_round("p5", iid)
	assert_eq(w.boot_combat_rounds, 2, "the local body's and a peer's swings are")
	assert_false(CombatWiring.is_creature_attacker("player", null), "no creature slice: nothing is a creature")
	_free_host_rig(r)
