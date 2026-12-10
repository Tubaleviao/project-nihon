extends "res://src/tests/test_support.gd"
## Phase 312 — a fight you can read: the host's `combat_hit` carries the damage and the creature's HP share, a client
## relays them as `combat_hit_detail_synced`, and the readout model turns them into a bar and floating numbers.

const FightReadout := preload("res://src/battle/fight_readout.gd")
const FightHud := preload("res://src/battle/fight_hud.gd")
const NetPackets := preload("res://src/networking/net_packets.gd")
const GameSettings := preload("res://src/core/game_settings.gd")

func register() -> void:
	_run_test("fight readout: the host's combat_hit carries the damage and the HP share; a swing carries none", _test_host_packet)
	_run_test("fight readout: a client relays the host's numbers, clamped, and -1 for a malformed one", _test_client_relay)
	_run_test("fight readout: the aimed bar, a killed bar, a tiny hit, the struck peer's damage, despawn (Phase 321)", _test_aim_and_813)
	_run_test("fight readout: the battle's HP share is what the creature has left", _test_hp_share)
	_run_test("fight readout: the HUD draws a bar with the creature's name and a number over the impact, and every creature has a name", _test_hud)
	_run_test("fight readout: the bar shows the synced share, hides after the timeout, and the options hide bar and numbers", _test_readout)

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
	n.free()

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

## Phase 321 — the aimed creature's bar, and the #813 items that are code.
func _test_aim_and_813() -> void:
	var r := FightReadout.new()
	r.on_aim("c:w0", 1.0, 10.0)
	assert_eq(r.bar_share("c:w0", 10.0 + FightReadout.FIGHT_TIMEOUT_SEC * 5.0), 1.0, "the aimed creature's bar shows with no hit and no timeout")
	r.on_detail("p:9", "c:w0", "hit", 2.0, 0.6, 11.0)
	assert_eq(r.bar_share("c:w0", 12.0), 0.6, "a hit on the aimed creature (anyone's) moves its share")
	r.on_aim("c:w1", 0.9, 20.0)
	assert_eq(r.bar_share("c:w0", 20.0 + 1.0), 0.6, "the creature the aim left keeps its bar for the fight timeout")
	assert_eq(r.bar_share("c:w0", 20.0 + FightReadout.FIGHT_TIMEOUT_SEC + 0.1), -1.0, "then it hides")
	r.clear_aim(30.0)
	assert_eq(r.bar_share("c:w1", 30.0 + FightReadout.FIGHT_TIMEOUT_SEC + 0.1), -1.0, "an aim moved off every creature times out too")
	assert_eq(r.bar_share("c:w1", 31.0), 0.9, "and shows until then")
	r.on_aim("c:w2", -1.0, 40.0)
	assert_eq(r.aimed(), "", "an unknown share shows no bar")
	r.on_aim("p:3", 1.0, 40.0)
	assert_eq(r.aimed(), "", "only a creature is aimed at")
	# kill drops the bar at once
	r.on_detail("p:1", "c:w3", "hit", 3.0, 0.5, 50.0)
	r.on_detail("p:1", "c:w3", "kill", 5.0, 0.0, 51.0)
	assert_eq(r.bar_share("c:w3", 51.0), -1.0, "a killed creature's bar goes at once")
	# a tiny hit is not Blocked
	assert_true(NetPackets.wire_damage(0.04) > 0.0, "a 0.04 hit goes out as more than 0")
	assert_eq(NetPackets.wire_damage(0.0), 0.0, "a real block stays 0")
	assert_true(absf(NetPackets.wire_damage(7.26) - 7.3) < 0.001, "other figures are snapped to a tenth")
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.HOST
	n.set_transport(MemoryTransport.new([4]))
	n.remember_player_state(4, Vector3.ZERO)
	n.send_combat_hit("p:1", "c:w0", "hit", Vector3.ZERO, "", 0.04, 0.5)
	assert_true(float(n.memory_transport().outbox[0]["payload"]["m"]) > 0.0, "the packet carries it positive")
	# creature-to-player damage goes to the struck peer only
	n.memory_transport().outbox.clear()
	n.send_combat_damage(4, "c:w0", "p:4", "hit", 3.0)
	var dmg: Array = n.memory_transport().outbox
	assert_eq([dmg.size(), int(dmg[0]["peer_id"]), dmg[0]["payload"]["type"]], [1, 4, "combat_dmg"], "the damage figure is delivered to the struck peer alone")
	n.memory_transport().outbox.clear()
	n.send_combat_damage(1, "c:w0", "p:1", "hit", 3.0)
	assert_eq(n.memory_transport().outbox.size(), 0, "the host's own body gets no packet")
	n.free()
	# client side: both packets relay, malformed ones do not
	var c := NetworkingSlice.new()
	add_child(c)
	c._role = NetworkingSlice.Role.CLIENT
	var got: Array = []
	var d_cb := func(a: String, d: String, o: String, dmg2: float, share: float) -> void: got.append([a, d, o, dmg2, share])
	var a_cb := func(k: String, s: float) -> void: got.append([k, s])
	GameBus.combat_hit_detail_synced.connect(d_cb)
	GameBus.aim_share_synced.connect(a_cb)
	c._route_h2c({ "type": "combat_dmg", "a": "c:w0", "d": "p:4", "o": "hit", "m": 3.0 })
	c._route_h2c({ "type": "combat_dmg", "a": "c:w0", "d": "p:4", "o": "hit", "m": "x" })
	c._route_h2c({ "type": "aim_share", "d": "c:w0", "h": 0.5 })
	c._route_h2c({ "type": "aim_share", "d": "p:4", "h": 0.5 })
	c._route_h2c({ "type": "aim_share", "d": "c:w0", "h": "x" })
	GameBus.combat_hit_detail_synced.disconnect(d_cb)
	GameBus.aim_share_synced.disconnect(a_cb)
	assert_eq(got, [["c:w0", "p:4", "hit", 3.0, -1.0], ["c:w0", 0.5]], "a client relays a well-formed damage and aim answer only")
	c.free()
	# the battle forgets a creature that despawns
	var b := BattleSlice.new()
	add_child(b)
	b._hp_state["w0"] = 5.0
	b._max_hp_state["w0"] = 20.0
	GameBus.creature_despawned.emit("w0")
	assert_false(b._hp_state.has("w0") or b._max_hp_state.has("w0"), "a despawned creature's HP records are erased")
	b.free()
	# an unresolved position skips the frame and keeps the bar
	var hud := FightHud.new()
	add_child(hud)
	var t := [10.0]
	hud.clock = func() -> float: return t[0]
	var where := [Vector3(1.0, 2.0, 3.0)]
	hud.scene_position_fn = func(_k: String) -> Vector3: return where[0]
	hud.name_fn = func(_k: String) -> String: return "Wolf"
	hud.on_detail("p:1", "c:w0", "hit", 6.0, 0.6)
	hud._process(0.0)
	where[0] = Vector3.INF
	hud._process(0.0)
	assert_eq(hud.readout.bar_share("c:w0", 10.0), 0.6, "an unresolved frame keeps the bar")
	hud.free()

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
	assert_eq(FightHud.bar_text(0.5), "[#####-----]", "half a bar")
	assert_eq(FightHud.bar_text(0.0), "[----------]", "an empty bar")
	var font := ThemeDB.fallback_font
	if font != null:
		for ch in FightHud.bar_text(0.5):
			assert_true(font.has_char(ch.unicode_at(0)), "the default font covers the bar glyph %s" % ch)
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
