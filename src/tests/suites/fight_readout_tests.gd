extends "res://src/tests/test_support.gd"
## Phase 312 — a fight you can read: the host's `combat_hit` carries the damage and the creature's HP share, a client
## relays them as `combat_hit_detail_synced`, and the readout model turns them into a bar and floating numbers.

const FightReadout := preload("res://src/battle/fight_readout.gd")
const FightHud := preload("res://src/battle/fight_hud.gd")
const GameSettings := preload("res://src/core/game_settings.gd")

func register() -> void:
	_run_test("fight readout: the host's combat_hit carries the damage and the HP share; a swing carries none", _test_host_packet)
	_run_test("fight readout: a client relays the host's numbers, clamped, and -1 for a malformed one", _test_client_relay)
	_run_test("fight readout: the battle's HP share is what the creature has left", _test_hp_share)
	_run_test("fight readout: the HUD draws a bar with the creature's name and a number over the impact, and every creature has a name", _test_hud)
	_run_test("fight readout: the bar shows the synced share, hides after the timeout, and the options hide bar and numbers", _test_readout)
	_run_test("fight readout: a kill drops the creature's bar at once, and the local key's hit shows a bar", _test_kill_and_local_key)
	_run_test("fight readout: a creature's hit on a player sends the damage figure to that player's peer only", _test_figure_peer)

func _test_host_packet() -> void:
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.HOST
	n.set_transport(MemoryTransport.new([4]))
	n.remember_player_state(4, Vector3.ZERO)
	n.send_combat_hit("p:1", "c:w0", "hit", Vector3.ZERO, "", 7.26, 0.4321)
	var sent: Array = n.memory_transport().outbox.filter(func(o): return o["payload"].get("type") == "combat_hit")
	assert_eq(sent.size(), 1, "one combat_hit went out")
	var p: Dictionary = sent[0]["payload"]
	assert_true(absf(float(p["m"]) - 7.3) < 0.001 and absf(float(p["h"]) - 0.43) < 0.001, "it carries the damage and the HP share the host computed")
	n.memory_transport().outbox.clear()
	n.send_combat_hit("p:1", "c:w0", "swing", Vector3.ZERO, "attack")
	var swing: Dictionary = n.memory_transport().outbox[0]["payload"]
	assert_false(swing.has("m") or swing.has("h"), "a swing (a cancelled hit sends only this) carries no numbers")
	n.memory_transport().outbox.clear()
	n.send_combat_hit("p:1", "c:w0", "hit", Vector3.ZERO, "", 0.04)
	var tiny: Dictionary = n.memory_transport().outbox[0]["payload"]
	assert_true(float(tiny["m"]) > 0.0, "a positive hit below one step never encodes as 0 (the clients read 0 as blocked)")
	n.free()

func _test_figure_peer() -> void:
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.HOST
	n.set_transport(MemoryTransport.new([4, 5]))
	n.remember_player_state(4, Vector3.ZERO)
	n.remember_player_state(5, Vector3.ZERO)
	n.send_combat_hit("c:w0", "p:4", "hit", Vector3.ZERO, "", 3.0)
	var sent: Array = n.memory_transport().outbox.filter(func(o): return o["payload"].get("type") == "combat_hit")
	var figures: Array = sent.filter(func(o): return o["payload"].has("m"))
	assert_eq(sent.size(), 2, "both peers in range get the hit")
	assert_eq(figures.size(), 1, "exactly one of them carries the damage figure")
	assert_eq(figures[0]["peer_id"], 4, "and it is the player who was hit")
	n.free()

func _test_kill_and_local_key() -> void:
	var r := FightReadout.new()
	r.local_key = "p:7"
	r.on_detail("p:7", "c:w0", "hit", 6.0, 0.6, 10.0)
	assert_eq(r.bar_share("c:w0", 10.5), 0.6, "a hit the local key dealt shows its bar")
	r.on_detail("p:7", "c:w0", "kill", 9.0, 0.0, 11.0)
	assert_eq(r.bar_share("c:w0", 11.5), -1.0, "a kill drops the bar at once, not after the timeout")
	assert_eq(r.take_numbers().size(), 2, "the kill still spawns its numbers")

func _test_client_relay() -> void:
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.CLIENT
	var got: Array = []
	var cb := func(a: String, d: String, o: String, dmg: float, share: float) -> void: got.append([a, d, o, dmg, share])
	GameBus.combat_hit_detail_synced.connect(cb)
	n._route_h2c({ "type": "combat_hit", "a": "p:1", "d": "c:w0", "o": "hit", "m": 5.0, "h": 0.5 })
	n._route_h2c({ "type": "combat_hit", "a": "p:1", "d": "c:w0", "o": "hit", "m": "x", "h": 9.0 })
	n._route_h2c({ "type": "combat_hit", "a": "p:1", "d": "c:w0", "o": "hit" })
	GameBus.combat_hit_detail_synced.disconnect(cb)
	assert_eq(got.size(), 3, "three hits relayed")
	assert_eq([got[0][3], got[0][4]], [5.0, 0.5], "the host's numbers arrive")
	assert_eq([got[1][3], got[1][4]], [-1.0, 1.0], "a malformed damage is unknown and a share is clamped")
	assert_eq([got[2][3], got[2][4]], [-1.0, -1.0], "absent numbers are unknown")
	n.free()

func _test_hp_share() -> void:
	var b := BattleSlice.new()
	add_child(b)
	assert_eq(b.hp_share("w0"), -1.0, "a creature not in combat has no share")
	b._hp_state["w0"] = 5.0
	b._max_hp_state["w0"] = 20.0
	assert_eq(b.hp_share("w0"), 0.25, "5 of 20 left is 0.25")
	b.reset_hp("w0")
	assert_eq(b.hp_share("w0"), -1.0, "a reset creature has none")
	b.free()

func _test_readout() -> void:
	var r := FightReadout.new()
	r.on_detail("p:1", "c:w0", "hit", 6.0, 0.7, 10.0)
	assert_eq(r.bar_share("c:w0", 11.0), 0.7, "the bar shows the synced share")
	assert_eq(r.bar_share("c:w0", 10.0 + FightReadout.FIGHT_TIMEOUT_SEC + 0.1), -1.0, "it hides after the fight timeout")
	r.on_detail("p:1", "c:w1", "hit", 1.0, 0.5, 10.0 + FightReadout.FIGHT_TIMEOUT_SEC + 1.0)
	assert_false(r._bars.has("c:w0"), "a bar past the timeout is dropped on the next hit")
	r.take_numbers()
	r.forget("c:w1")
	r.on_detail("p:1", "c:w0", "hit", 6.0, 0.7, 10.0)
	var nums := r.take_numbers()
	assert_eq(nums.size(), 1, "a number spawned")
	assert_eq(nums[0]["style"], FightReadout.STYLE_DEALT, "damage the player deals has the dealt style")
	r.on_detail("c:w0", "p:1", "stagger", 3.0, -1.0, 12.0)
	var taken := r.take_numbers()
	assert_eq([taken[0]["style"], taken[0]["scale"]], [FightReadout.STYLE_TAKEN, FightReadout.HEAVY_SCALE], "damage taken has its own style and a heavy hit is larger")
	assert_eq(taken[0]["creature_key"], "c:w0", "a number for damage taken floats at the creature, not the player")
	assert_eq(r.bar_share("c:w0", 13.0), 0.7, "a creature that hits back keeps its bar up")
	r.on_detail("p:1", "c:w0", "miss", 0.0, 0.7, 14.0)
	assert_eq(r.take_numbers()[0]["text"], I18nScript.t("fight.miss"), "a miss is a word")
	r.on_detail("p:2", "c:w1", "hit", 4.0, 0.5, 14.0)
	assert_eq(r.bars_at(14.5), ["c:w0"], "a fight the local player is not in shows nothing")
	r.show_bars = false
	r.show_numbers = false
	r.on_detail("p:1", "c:w0", "hit", 6.0, 0.6, 15.0)
	assert_eq(r.bar_share("c:w0", 15.0), -1.0, "the bar option hides the bar")
	assert_eq(r.take_numbers().size(), 0, "the numbers option spawns none")
	for k in ["fight_bars", "fight_numbers"]:
		assert_true(GameSettings.SPEC.has(k) and bool(GameSettings.SPEC[k]["default"]), "%s is an option, on by default" % k)
		assert_true(I18nScript.has_key("options." + k), "options.%s is in the catalog" % k)

func _test_hud() -> void:
	assert_eq(FightHud.bar_text(0.5), "█████░░░░░", "half a bar")
	assert_eq(FightHud.bar_text(0.0), "░░░░░░░░░░", "an empty bar")
	assert_true(FightHud.bar_color(0.8) != FightHud.bar_color(0.1), "the colour follows the share")
	var hud := FightHud.new()
	add_child(hud)
	var t := [10.0]
	hud.clock = func() -> float: return t[0]
	hud.scene_position_fn = func(_k: String) -> Vector3: return Vector3(1.0, 2.0, 3.0)
	hud.name_fn = func(_k: String) -> String: return "Wolf"
	hud.on_detail("p:1", "c:w0", "hit", 6.0, 0.6)
	hud._process(0.0)
	assert_eq(hud.get_child_count(), 2, "a number and a bar are drawn")
	var texts: Array = hud.get_children().map(func(c: Node) -> String: return (c as Label3D).text)
	assert_true(texts.any(func(x: String) -> bool: return x.begins_with("Wolf\n")), "the bar carries the name")
	var seen: Array = []
	hud.scene_position_fn = func(k: String) -> Vector3:
		seen.append(k)
		return Vector3(1.0, 2.0, 3.0)
	hud.on_detail("c:w0", "p:1", "hit", 3.0, -1.0)
	assert_true(seen == ["c:w0"], "damage taken is placed by the creature's key")
	t[0] = 10.0 + FightHud.NUMBER_LIFE_SEC + 0.1
	hud._process(0.0)
	t[0] = 10.0 + FightReadout.FIGHT_TIMEOUT_SEC + 1.0
	hud._process(0.0)
	hud.free()
	for id in ["ForestBoar", "GraywolfPack", "SteppeBison", "RidgeHawk", "LavaSlug", "CinderGargoyle", "GlimmerFox", "VeilStalker", "VoidSerpent", "RiftWarden"]:
		assert_true(I18nScript.has_content("creature", id), "%s has a name" % id)
