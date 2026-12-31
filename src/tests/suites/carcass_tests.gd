extends "res://src/tests/test_support.gd"
## Phase 161 — harvesting at runtime: a kill leaves a body, a tool works it, a player carries it.

const CreatureVisuals := preload("res://src/creature/creature_visuals.gd")
const CarcassHover := preload("res://src/player/carcass_hover.gd")
const DeathPush := preload("res://src/battle/death_push.gd")
const NetPackets := preload("res://src/networking/net_packets.gd")



func register() -> void:
	_run_test("carcass: a kill creates a carcass and no immediate pickups", _test_kill_makes_carcass)
	_run_test("carcass: a knife yields the knife entries only, a bone tool the bone entries, bare hands the none entries", _test_tool_categories)
	_run_test("carcass: Skinning 0 and the cap give the table's min and max quantity and the lowest and highest grade; XP and wear follow", _test_level_scaling)
	_run_test("carcass: the host refuses out of range, no tool, an empty body and a carry over capacity", _test_refusals)
	_run_test("carcass: carrying slows the walk from the fabric, blocks harvest, drop places it and death drops it", _test_carry)
	_run_test("carcass: a body expires after corpseSeconds and a saved world restores it", _test_expiry_and_save)
	_run_test("carcass: a region keeps at most maxCarcassesPerRegion bodies, the oldest decaying first", _test_region_cap)
	_run_test("carcass: the prompt names what the held tools can take and what is missing", _test_prompt)
	_run_test("carcass: a carried body that decays releases its carrier; a refused carry keeps the harvest running", _test_carrier_lost)
	_run_test("carcass: hostile saved data and unknown creatures are dropped", _test_hostile_save)
	_run_test("carcass: a remote peer's harvest pushes its changed bag to that peer", _test_peer_harvest_syncs_bag)
	_run_test("carcass: the host moves a carried body no faster than the slowed walk; an over-speed carrier loses it", _test_carry_speed_host_rule)
	_run_test("carcass: a loaded world keeps the region cap and a worn-out tool is not counted for the prompt", _test_load_cap_and_worn_tool)
	_run_test("carcass: body nodes follow an origin rebase and sit at world position plus the offset", _test_rebase_shifts_bodies)
	_run_test("carcass: a drop puts the body where the host has it, not at a client-reported position", _test_drop_uses_host_position)
	_run_test("carcass: a poor tool scales only its own entries; none entries keep the bare-hand yield", _test_bare_hand_entries_ignore_tool)
	_run_test("carcass: a harvested stack keeps its quality grade through the bag, a sync and a save", _test_harvest_quality_reaches_stack)
	_run_test("carcass: harvesting wears by the default value", _test_harvest_wear_value)
	_run_test("carcass: a knife in the pack with an empty hand is bare hands (Phase 309)", _test_tool_is_held_only)
	_run_test("carcass: a fresh body adopts the dying creature's model, one body per kill", _test_adopts_dying_model)
	_run_test("carcass: a body with no model to adopt draws the creature's own, never a white block", _test_own_body_model)
	_run_test("carcass: a fully worked body is a skeleton: saved, refused, and gone after the fabric's time (Phase 378)", _test_skeleton)
	_run_test("carcass: the bones are drawn in place of the body, one model per skeleton kind (Phase 378)", _test_skeleton_drawn)
	_run_test("carcass: how a body lies is saved, sent and checked; bones mirror a fall to the left and keep a model's own look (#1030)", _test_lie)
	_run_test("carcass: bones give way to bodies: pointer, region cap, a second harvester (Phase 378)", _test_bones_give_way)
	_run_test("carcass: a carried body rides on the carrier's shoulders, a dragged one stays down", _test_carried_body_lift)


## A host-shaped GameRoot with the carcass slice and wiring, one player "p1" at `at` and a bag.
func _fixture() -> Dictionary:
	var gr: Node = (load("res://src/core/game_root.gd") as GDScript).new()
	gr._registry = PlayerRegistry.new()
	gr._registry.local_player_id = "p1"
	var inv := InventorySlice.new()
	add_child(inv)
	gr._inventory = inv
	gr._registry.set_inventory("p1", inv)
	var loot := LootSlice.new()
	add_child(loot)
	gr._loot = loot
	var sl := CarcassSlice.new()
	add_child(sl)
	gr._carcass = sl
	var at := [Vector3.ZERO]
	gr._carcass_wiring.position_probe = func(_pid: String) -> Vector3: return at[0]
	gr._carcass_wiring.wire(gr)
	return {"gr": gr, "inv": inv, "loot": loot, "sl": sl, "at": at}


func _free_fixture(f: Dictionary) -> void:
	f["gr"]._carcass_wiring.unwire()
	f["sl"].free()
	f["loot"].free()
	f["inv"].free()
	f["gr"]._registry.free()
	f["gr"].free()


func _work(f: Dictionary, cid: String) -> Array:
	var got := []
	var h := func(_p: String, _c: String, reason: String, items: Array) -> void: got.append([reason, items])
	GameBus.harvest_resolved.connect(h)
	GameBus.harvest_intent.emit(cid, "p1")
	f["gr"]._carcass_wiring.tick(CarcassRules.rule_f("harvestSeconds", 4.0) + 0.1)
	GameBus.harvest_resolved.disconnect(h)
	return got


func _items_of(result: Array) -> Array:
	var out := []
	for it: Dictionary in result[0][1]:
		out.append(it["item"])
	return out


func _test_kill_makes_carcass() -> void:
	var f := _fixture()
	GameBus.creature_died.emit("ForestBoar", Vector3(5, 0, 5), "p1", Vector3.ZERO)
	assert_eq(f["sl"].count(), 1, "one body")
	assert_eq(f["loot"].get_pickups_near(Vector3(5, 0, 5), 50.0).size(), 0, "no pickups")
	var c: Dictionary = f["sl"].get_carcass(f["sl"].ids()[0])
	assert_eq(c["creature"], "ForestBoar", "the boar's body")
	assert_eq((c["entries"] as Array).size(), CarcassRules.entries_for("ForestBoar").size(), "all entries remain")
	_free_fixture(f)


func _test_harvest_quality_reaches_stack() -> void:
	var f := _fixture()
	var cid: String = f["sl"].create_for_death("ForestBoar", Vector3(1, 0, 0), "p1")
	f["at"][0] = Vector3(1, 0, 0)
	f["inv"].add_item("SkinningKnife", 1)
	f["inv"].add_item("BoneSaw", 1)
	for e: Dictionary in f["sl"]._carcasses[cid]["entries"]:
		e["chance"] = 1.0
	f["gr"]._registry.add_skill_xp("p1", "Skinning", 100000)
	var r := _work(f, cid)
	assert_eq(r[0][0], "", "the harvest succeeds")
	var checked := 0
	for it: Dictionary in r[0][1]:
		var want := str(it["quality"])
		assert_true(want != "", "the roll carries a grade")
		assert_eq(f["inv"].get_quality(str(it["item"])), want, "%s stack carries the rolled grade" % it["item"])
		checked += 1
	assert_true(checked > 0, "something was harvested")
	var item: String = str(r[0][1][0]["item"])
	var grade: String = f["inv"].get_quality(item)
	# A sync (durabilities channel) and a JSON save round trip keep it.
	var copy := InventorySlice.new()
	add_child(copy)
	copy.replace_contents(f["inv"].get_contents(), f["inv"].get_durability_data())
	assert_eq(copy.get_quality(item), grade, "a synced bag shows the same grade")
	var saved: Dictionary = JSON.parse_string(JSON.stringify(f["gr"]._registry.get_player_data("p1")))
	var other := PlayerRegistry.new()
	other.apply_player_data("p1", saved)
	assert_eq(other.get_inventory("p1").get_quality(item), grade, "a save round trip keeps the grade")
	# #474: a transfer (trade) carries the grade into the other bag.
	var dst := InventorySlice.new()
	add_child(dst)
	assert_true(bool(InventorySlice.transfer(f["inv"], dst, { item: 1 })["success"]), "the transfer succeeds")
	assert_eq(dst.get_quality(item), grade, "the moved unit keeps its grade")
	dst.free()
	# Mixing: a lesser grade pulls the stack down, an ungraded unit clears it, a fresh stack starts over.
	var inv: InventorySlice = f["inv"]
	inv.add_item(item, 1, [], "poor")
	assert_eq(inv.get_quality(item), "poor", "the stack holds its worst grade")
	inv.add_item(item, 1, [], "prime")
	assert_eq(inv.get_quality(item), "poor", "a better unit does not lift the stack")
	inv.add_item(item, 1)
	assert_eq(inv.get_quality(item), "", "an ungraded unit leaves the stack ungraded")
	assert_false(inv.get_quality_data().has(item), "no grade is saved for it")
	inv.drop_item(item, inv.get_item_count(item))
	inv.add_item(item, 1, [], "fine")
	assert_eq(inv.get_quality(item), "fine", "a new stack starts at its own grade")
	other.get_inventory("p1").free()
	other.free()
	copy.free()
	_free_fixture(f)


func _test_tool_categories() -> void:
	var f := _fixture()
	var cid: String = f["sl"].create_for_death("ForestBoar", Vector3(1, 0, 0), "p1")
	f["at"][0] = Vector3(1, 0, 0)
	# Bare hands: only `none` entries; the boar has none, so nothing can be done.
	var none_only := CarcassRules.entries_for("ForestBoar").filter(func(e): return e["tool"] == "none")
	if none_only.is_empty():
		assert_eq(_work(f, cid)[0][0], "no_tool", "bare hands cannot work a boar")
	f["inv"].add_item("SkinningKnife", 1)
	# Pin the rolls: a fixed level 10 and chance 1 for each entry.
	for e: Dictionary in f["sl"]._carcasses[cid]["entries"]:
		e["chance"] = 1.0
	f["gr"]._registry.add_skill_xp("p1", "Skinning", 100000)
	var r := _work(f, cid)
	assert_eq(r[0][0], "", "the knife harvest succeeds")
	for item in _items_of(r):
		var tool_needed := ""
		for e: Dictionary in CarcassRules.entries_for("ForestBoar"):
			if e["item"] == item:
				tool_needed = e["tool"]
		assert_eq(tool_needed, "knife", "%s came off with the knife" % item)
	var left: Array = f["sl"].get_carcass(cid)["entries"].map(func(e): return e["tool"])
	assert_true(left.has("bonetool") and not left.has("knife"), "the bone entries stay for a bone tool")
	f["inv"].add_item("BoneSaw", 1)
	var r2 := _work(f, cid)
	assert_eq(r2[0][0], "", "the saw harvest succeeds")
	assert_true(f["sl"].is_skeleton(cid), "an emptied body is bones (Phase 378)")
	_free_fixture(f)


func _test_level_scaling() -> void:
	var s := GameData.SKILLS["Skinning"]
	var cap := int(s.get("levelCap"))
	var entry := {"item": "x", "chance": 1.0, "minQty": 1, "maxQty": 5, "tool": "knife"}
	assert_eq(CarcassRules.quantity(entry, 0, 0.0), 1, "level 0 gives minQty")
	assert_eq(CarcassRules.quantity(entry, cap, 0.0), 5, "the cap gives maxQty")
	assert_eq(CarcassRules.quality(0), "poor", "level 0 is the lowest grade")
	assert_eq(CarcassRules.quality(cap), "prime", "the cap is the highest grade")
	var prev := 0
	for l in cap + 1:
		var q := CarcassRules.quantity(entry, l, 0.0)
		assert_true(q >= prev, "quantity never falls at level %d" % l)
		prev = q
	assert_eq(CarcassRules.effective_level(cap, 0.5), cap / 2, "a poor tool works at half level")
	assert_eq(CarcassRules.level_for_xp(0), 0, "no XP is level 0")
	assert_eq(CarcassRules.level_for_xp(100000000), cap, "lots of XP is the cap")
	# A real harvest: XP is granted and the knife wears.
	var f := _fixture()
	f["inv"].add_item("SkinningKnife", 1)
	var before: float = f["inv"].get_durability("SkinningKnife")
	var cid: String = f["sl"].create_for_death("ForestBoar", Vector3.ZERO, "p1")
	var xp_before: int = f["gr"]._registry.get_skill_xp("p1", "Skinning")
	assert_eq(_work(f, cid)[0][0], "", "harvested")
	assert_eq(f["gr"]._registry.get_skill_xp("p1", "Skinning") - xp_before, int(preload("res://src/character/work_skills.gd").gather_row("carcass")["xp"]), "XP granted")
	assert_true(f["inv"].get_durability("SkinningKnife") < before, "the knife wore")
	_free_fixture(f)


func _test_refusals() -> void:
	var f := _fixture()
	f["inv"].add_item("SkinningKnife", 1)
	var far: String = f["sl"].create_for_death("ForestBoar", Vector3(50, 0, 0), "p1")
	assert_eq(_work(f, far)[0][0], "out_of_range", "out of range")
	f["at"][0] = Vector3(50, 0, 0)
	var bison: String = f["sl"].create_for_death("SteppeBison", Vector3(50, 0, 0), "p1")
	var got := []
	var h := func(_p: String, _c: String, reason: String, _i: Array) -> void: got.append(reason)
	GameBus.harvest_resolved.connect(h)
	GameBus.carry_intent.emit(bison, "p1")
	assert_eq(got, ["too_heavy"], "an immovable body cannot be carried")
	got.clear()
	GameBus.harvest_intent.emit("carcass_999", "p1")
	assert_eq(got, ["unknown_carcass"], "unknown body")
	f["inv"].consume_items({"SkinningKnife": 1})
	GameBus.harvest_intent.emit(far, "p1")
	assert_eq(got[1], "no_tool", "no tool held")
	GameBus.harvest_resolved.disconnect(h)
	f["sl"].get_carcass(far)
	f["sl"]._carcasses[far]["entries"] = []
	assert_eq(f["sl"].check_harvest(far, Vector3(50, 0, 0), "knife", "p1"), "empty", "an empty body")
	_free_fixture(f)


func _test_carry() -> void:
	var f := _fixture()
	var rules := GameData.HARVESTS["HarvestRules"]
	var cap := CarcassRules.capacity_kg(0)
	var heavy := ""
	var light := ""
	for key: String in GameData.CREATURES:
		var m := CarcassRules.mass_of(key)
		if CarcassRules.carry_rule(key) == "carry" and m > cap * float(rules.get("carrySlowAboveFraction")) and heavy == "":
			heavy = key
		if CarcassRules.carry_rule(key) == "carry" and m <= cap * float(rules.get("carrySlowAboveFraction")) and light == "":
			light = key
	var cid: String = f["sl"].create_for_death(heavy, Vector3(1, 0, 0), "p1")
	f["at"][0] = Vector3(1, 0, 0)
	GameBus.carry_intent.emit(cid, "p1")
	assert_eq(f["sl"].carried_by("p1"), cid, "carried")
	assert_eq(f["sl"].speed_multiplier("p1", 0), float(rules.get("carrySlowSpeedMultiplier")), "a heavy body slows the walk")
	var lid: String = f["sl"].create_for_death(light, Vector3(1, 0, 0), "p1")
	assert_eq(f["sl"].check_harvest(lid, Vector3(1, 0, 0), "", "p1"), "carrying", "harvest is blocked while carrying")
	f["at"][0] = Vector3(9, 0, 3)
	f["sl"].follow("p1", Vector3(9, 0, 3))
	GameBus.carcass_drop_intent.emit("p1")
	assert_eq(f["sl"].carried_by("p1"), "", "dropped")
	assert_eq(f["sl"].get_carcass(cid)["position"], Vector3(9, 0, 3), "placed at the player")
	GameBus.carry_intent.emit(cid, "p1")
	var pl := PlayerSlice.new()
	f["gr"]._player = pl
	pl.set_hp(0.0)
	GameBus.player_damaged.emit(5.0, "x", "p1")
	f["gr"]._carcass_wiring.tick(0.01)   # the death check runs once the hit has been applied
	assert_eq(f["sl"].carried_by("p1"), "", "dying drops the body")
	assert_false(pl.carrying, "the carry state is cleared with it")
	pl.free()
	f["gr"]._player = null
	_free_fixture(f)


func _test_expiry_and_save() -> void:
	var f := _fixture()
	var cid: String = f["sl"].create_for_death("ForestBoar", Vector3(3, 0, 4), "p1")
	var data: Dictionary = JSON.parse_string(JSON.stringify(f["sl"].to_data()))
	var g := CarcassSlice.new()
	add_child(g)
	g.from_data(data)
	assert_eq(g.count(), 1, "the saved body is restored")
	assert_eq(g.get_carcass(cid)["position"], Vector3(3, 0, 4), "at the same place")
	g.advance(CarcassRules.corpse_seconds("ForestBoar") + 1.0)
	assert_eq(g.count(), 0, "it expired after corpseSeconds")
	g.free()
	f["sl"].advance(CarcassRules.corpse_seconds("ForestBoar") - 1.0)
	assert_eq(f["sl"].count(), 1, "still there before the time")
	f["sl"].advance(2.0)
	assert_eq(f["sl"].count(), 0, "gone after the time")
	_free_fixture(f)


func _test_region_cap() -> void:
	var f := _fixture()
	var cap := int(GameData.HARVESTS["HarvestRules"].get("maxCarcassesPerRegion"))
	var first := ""
	for i in cap + 3:
		var id: String = f["sl"].create_for_death("ForestBoar", Vector3(float(i), 0, 0), "p1")
		f["sl"]._carcasses[id]["remaining"] = 1000.0 + float(i)
		if first == "":
			first = id
	assert_eq(f["sl"].count(), cap, "the region keeps its cap")
	assert_false(f["sl"].has_carcass(first), "the oldest decayed first")
	_free_fixture(f)


func _test_prompt() -> void:
	var entries := CarcassRules.entries_for("ForestBoar")
	assert_eq(CarcassRules.prompt_for(entries, ["knife"], false)[0], "hud.carcass.harvest", "a knife can work something")
	var none: Array = CarcassRules.prompt_for(entries, [], false)
	assert_eq(none[0], "hud.carcass.needs", "no tool names what is missing")
	assert_eq(none[1], ["tool.knife"], "the knife")
	assert_eq(CarcassRules.prompt_for(entries, [], true)[0], "hud.carcass.carrying", "carrying")
	for key in ["hud.carcass.harvest", "hud.carcass.needs", "hud.carcass.carrying", "hud.carcass.empty", "tool.knife", "tool.bonetool"]:
		assert_true(I18nScript.has_key(key), "%s is in the catalog" % key)


func _test_carrier_lost() -> void:
	var f := _fixture()
	var pl := PlayerSlice.new()
	f["gr"]._player = pl
	var cid: String = f["sl"].create_for_death("ForestBoar", Vector3.ZERO, "p1")
	GameBus.carry_intent.emit(cid, "p1")
	assert_true(pl.carrying, "carrying")
	f["sl"].remove(cid)
	assert_false(pl.carrying, "a body that vanishes releases its carrier")
	assert_eq(pl.carry_speed_factor, 1.0, "speed back to normal")
	f["inv"].add_item("SkinningKnife", 1)
	var other: String = f["sl"].create_for_death("ForestBoar", Vector3(40, 0, 0), "p1")
	var near: String = f["sl"].create_for_death("ForestBoar", Vector3.ZERO, "p1")
	GameBus.harvest_intent.emit(near, "p1")
	GameBus.carry_intent.emit(other, "p1")   # out of range: refused, the harvest goes on
	assert_true(f["gr"]._carcass_wiring._actions.has("p1"), "a refused carry does not cancel the harvest")
	pl.free()
	f["gr"]._player = null
	_free_fixture(f)


func _test_hostile_save() -> void:
	var g := CarcassSlice.new()
	add_child(g)
	g.from_data({"next_id": 5, "carcasses": [
		{"id": "a", "creature": "Nope", "pos": [0, 0, 0], "entries": [], "remaining": 10.0},
		{"id": "b", "creature": "ForestBoar", "pos": [0, 0], "entries": [], "remaining": 10.0},
		{"id": "c", "creature": "ForestBoar", "pos": [0, 0, 0], "entries": [{"item": "diamond"}], "remaining": 10.0},
		{"id": "d", "creature": "ForestBoar", "pos": [0, 0, 0], "entries": [{"item": CarcassRules.entries_for("ForestBoar")[0]["item"]}], "remaining": -3.0},
		{"id": "e", "creature": "ForestBoar", "pos": [0, 0, 0], "entries": [{"item": CarcassRules.entries_for("ForestBoar")[0]["item"]}], "remaining": 99999999.0}]})
	g.from_data({"carcasses": [{"id": "n", "creature": "ForestBoar", "pos": [NAN, 0, 0], "entries": [{"item": CarcassRules.entries_for("ForestBoar")[0]["item"]}], "remaining": 10.0},
		{"id": "s", "creature": "ForestBoar", "pos": ["x", 0, 0], "entries": [{"item": CarcassRules.entries_for("ForestBoar")[0]["item"]}], "remaining": 10.0}]})
	assert_eq(g.count(), 0, "a non-finite or non-numeric position is dropped")
	g.from_data({"next_id": 5, "carcasses": [
		{"id": "a", "creature": "Nope", "pos": [0, 0, 0], "entries": [], "remaining": 10.0},
		{"id": "b", "creature": "ForestBoar", "pos": [0, 0], "entries": [], "remaining": 10.0},
		{"id": "c", "creature": "ForestBoar", "pos": [0, 0, 0], "entries": [{"item": "diamond"}], "remaining": 10.0},
		{"id": "d", "creature": "ForestBoar", "pos": [0, 0, 0], "entries": [{"item": CarcassRules.entries_for("ForestBoar")[0]["item"]}], "remaining": -3.0},
		{"id": "e", "creature": "ForestBoar", "pos": [0, 0, 0], "entries": [{"item": CarcassRules.entries_for("ForestBoar")[0]["item"]}], "remaining": 99999999.0}]})
	assert_eq(g.count(), 1, "only the valid body survives")
	assert_true(g.get_carcass("e")["remaining"] <= CarcassRules.corpse_seconds("ForestBoar"), "remaining time is clamped")
	g.from_data({"next_id": 1, "carcasses": [{"id": "carcass_7", "creature": "ForestBoar", "pos": [0, 0, 0],
		"entries": [{"item": CarcassRules.entries_for("ForestBoar")[0]["item"]}], "remaining": 10.0}]})
	assert_true(int(g.to_data()["next_id"]) >= 8, "the id counter passes every restored id")
	g.from_data("garbage")
	assert_eq(g.count(), 0, "garbage clears")
	g.free()


func _test_load_cap_and_worn_tool() -> void:
	var g := CarcassSlice.new()
	add_child(g)
	var cap := int(CarcassRules.rule_f("maxCarcassesPerRegion", 24.0))
	var item: String = CarcassRules.entries_for("ForestBoar")[0]["item"]
	var list: Array = []
	for i in cap + 10:
		list.append({"id": "c%d" % i, "creature": "ForestBoar", "pos": [0, 0, 0], "entries": [{"item": item}], "remaining": 10.0 + i})
	g.from_data({"carcasses": list})
	assert_eq(g.count(), cap, "a loaded record cannot exceed the per-region cap")
	g.from_data({"carcasses": [{"id": "far", "creature": "ForestBoar", "pos": [2.0e7, 0, 0], "entries": [{"item": item}], "remaining": 10.0}]})
	assert_eq(g.count(), 1, "a far-out body on a planet-scale world survives a reload")
	g.free()
	assert_false(PlayerSlice.CarcassHover.has_usable_copy({"SkinningKnife": [0.0]}, "SkinningKnife"), "a fully worn tool is not usable")
	assert_true(PlayerSlice.CarcassHover.has_usable_copy({"SkinningKnife": [0.0, 5.0]}, "SkinningKnife"), "one good copy is enough")
	assert_true(PlayerSlice.CarcassHover.has_usable_copy({}, "SkinningKnife"), "a non-durable item is usable")


func _test_peer_harvest_syncs_bag() -> void:
	var f := _fixture()
	var net := NetworkingSlice.new()
	add_child(net)
	net.emulate_network = true
	net._role = NetworkingSlice.Role.HOST
	f["gr"]._networking = net
	f["gr"]._registry.ensure_player("p2")
	f["gr"]._registry._peer_ids[7] = "p2"
	var bag := InventorySlice.new()
	add_child(bag)
	f["gr"]._registry.set_inventory("p2", bag)
	bag.add_item("SkinningKnife", 1)
	var cid: String = f["sl"].create_for_death("ForestBoar", Vector3.ZERO, "p1")
	for e: Dictionary in f["sl"]._carcasses[cid]["entries"]:
		e["chance"] = 1.0
	net._pending.clear()
	var got := []
	var h := func(_p: String, _c: String, reason: String, items: Array) -> void: got.append([reason, items])
	GameBus.harvest_resolved.connect(h)
	GameBus.harvest_intent.emit(cid, "p2")
	f["gr"]._carcass_wiring.tick(CarcassRules.rule_f("harvestSeconds", 4.0) + 0.1)
	GameBus.harvest_resolved.disconnect(h)
	assert_eq(got.size(), 1, "the peer's harvest resolved")
	assert_eq(got[0][0] if got.size() > 0 else "?", "", "and succeeded")
	var pushes := []
	for q: Dictionary in net._pending:
		var packet: Dictionary = JSON.parse_string(q["payload"])
		if str(packet.get("type", "")) == "own_state_synced":
			pushes.append([int(q["peer_id"]), packet])
	assert_eq(pushes.size(), 1, "one own-state push")
	if pushes.size() == 1:
		assert_eq(pushes[0][0], 7, "addressed to the harvester's peer")
		var contents: Dictionary = pushes[0][1]["data"].get("inventory", {})
		for it: Dictionary in got[0][1]:
			assert_true(int(contents.get(it["item"], 0)) >= int(it["quantity"]), "the push carries %s" % it["item"])
	f["gr"]._networking = null
	net.free()
	bag.free()
	_free_fixture(f)


func _test_rebase_shifts_bodies() -> void:
	var sl := CarcassSlice.new()
	sl.render_visuals = true
	add_child(sl)
	var a: String = sl.create_for_death("ForestBoar", Vector3(10, 0, 0), "p1")
	sl.tick_visuals(CarcassSlice.ADOPT_WAIT_SECONDS)   # no dying model came: the body draws its marker
	var lift := Vector3(0.0, 0.2, 0.0)
	assert_eq((sl._nodes[a] as Node3D).position, Vector3(10, 0, 0) + lift, "no rebase yet: the world position")
	var shift := Vector3(-64, 0, 32)
	sl.shift_scene(shift)
	assert_eq((sl._nodes[a] as Node3D).position, Vector3(10, 0, 0) + shift + lift, "a rebase moves the body node")
	assert_eq(sl.position_of(a), Vector3(10, 0, 0), "the record keeps its world position")
	var b: String = sl.create_for_death("ForestBoar", Vector3(20, 0, 0), "p1")
	sl.tick_visuals(CarcassSlice.ADOPT_WAIT_SECONDS)
	assert_eq((sl._nodes[b] as Node3D).position, Vector3(20, 0, 0) + shift + lift, "a body made after the rebase uses the offset")
	sl.free()


func _test_carry_speed_host_rule() -> void:
	var f := _fixture()
	var cw = f["gr"]._carcass_wiring
	var light := ""
	for key: String in GameData.CREATURES:
		if CarcassRules.carry_rule(key) == "carry" and light == "":
			light = key
	var cid: String = f["sl"].create_for_death(light, Vector3.ZERO, "p1")
	f["at"][0] = Vector3.ZERO
	GameBus.carry_intent.emit(cid, "p1")
	assert_eq(f["sl"].carried_by("p1"), cid, "carried")
	var walk: float = PlayerSlice.SPEED * f["sl"].speed_multiplier("p1", cw.level_of("p1"))
	# An honest carrier at its slowed walk, whose reports stall for half a second and then jump.
	var x := 0.0
	for i in 40:
		x += walk * 0.1
		if i < 10 or i >= 15:
			f["at"][0] = Vector3(x, 0, 0)
		cw.tick(0.1)
	for i in 10:
		cw.tick(0.1)
	assert_eq(f["sl"].carried_by("p1"), cid, "an honest carrier keeps the body through a stalled report")
	assert_true(f["sl"].position_of(cid).distance_to(Vector3(x, 0, 0)) < 0.5, "and the body catches up")
	# A carrier reporting twice the walk speed outruns the body and lets go of it.
	var start := x
	for i in 30:
		x += walk * 2.0 * 0.1
		f["at"][0] = Vector3(x, 0, 0)
		cw.tick(0.1)
	assert_eq(f["sl"].carried_by("p1"), "", "an over-speed carrier loses the body")
	var left_at: Vector3 = f["sl"].position_of(cid)
	assert_true(left_at.x > start and left_at.x < x - CarcassRules.rule_f("harvestRangeMetres", 3.0), "the body stays where it got to, behind the carrier")
	_free_fixture(f)


func _test_drop_uses_host_position() -> void:
	var f := _fixture()
	var light := ""
	for key: String in GameData.CREATURES:
		if CarcassRules.carry_rule(key) == "carry" and light == "":
			light = key
	var cid: String = f["sl"].create_for_death(light, Vector3(1, 0, 0), "p1")
	f["at"][0] = Vector3(1, 0, 0)
	GameBus.carry_intent.emit(cid, "p1")
	assert_eq(f["sl"].carried_by("p1"), cid, "carried")
	# The carrier reports a far position and drops before the body could follow it there.
	f["at"][0] = Vector3(500, 0, 500)
	GameBus.carcass_drop_intent.emit("p1")
	assert_eq(f["sl"].carried_by("p1"), "", "dropped")
	assert_eq(f["sl"].position_of(cid), Vector3(1, 0, 0), "the body stays where the host had it")
	_free_fixture(f)


func _test_bare_hand_entries_ignore_tool() -> void:
	var sl := CarcassSlice.new()
	add_child(sl)
	var cap := int(GameData.SKILLS["Skinning"].get("levelCap"))
	var cid: String = sl.create_for_death("ForestBoar", Vector3.ZERO, "p1")
	var item: String = CarcassRules.entries_for("ForestBoar")[0]["item"]
	sl._carcasses[cid]["entries"] = [
		{"item": item, "chance": 1.0, "minQty": 1, "maxQty": 5, "tool": "none"},
		{"item": item, "chance": 1.0, "minQty": 1, "maxQty": 5, "tool": "knife"}]
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	var got: Array = sl.resolve_harvest(cid, "knife", 0.0, cap, rng)
	assert_eq(got.size(), 2, "both entries rolled")
	if got.size() == 2:
		assert_eq(int(got[0]["quantity"]), 5, "the none entry yields at the full level")
		assert_eq(str(got[0]["quality"]), CarcassRules.quality(cap), "and grades at it")
		assert_eq(int(got[1]["quantity"]), 1, "the knife entry follows the useless knife")
	sl.free()


## Phase 309 — work reads the held item only (selected hotbar item, else main hand), never the rest of the pack.
func _test_tool_is_held_only() -> void:
	var f := _fixture()
	var cid: String = f["sl"].create_for_death("ForestBoar", Vector3(1, 0, 0), "p1")
	f["inv"].add_item("SkinningKnife", 1)
	var hand := _rig_hand(f["inv"])
	var wiring = f["gr"]._carcass_wiring
	assert_true(wiring.tool_for("p1", cid).is_empty(), "a knife in the pack with an empty hand is bare hands")
	assert_false(wiring._holds("p1", "SkinningKnife"), "an unheld knife is not held")
	hand["item"] = "SkinningKnife"
	assert_eq(str(wiring.tool_for("p1", cid).get("item", "")), "SkinningKnife", "the held knife works the body")
	assert_true(wiring._holds("p1", "SkinningKnife"), "and counts as held")
	_free_fixture(f)


## Phase 195 — a harvest wears the knife by the default decrement; its own entry equalled it and is gone (#444).
func _test_harvest_wear_value() -> void:
	assert_false(InventorySlice.ACTION_DECREMENT.has("harvest"), "harvest has no entry of its own")
	assert_eq(float(InventorySlice.ACTION_DECREMENT.get("harvest", InventorySlice.DURABILITY_DECREMENT)), 1.0,
		"a harvest still wears one point (the default)")


func _test_adopts_dying_model() -> void:
	var sl := CarcassSlice.new()
	sl.render_visuals = true
	add_child(sl)
	var built := [0]
	sl.model_source = func(_cid: String, _pose: String) -> Node3D:
		built[0] += 1
		return Node3D.new()
	var a: String = sl.create_for_death("ForestBoar", Vector3(10, 0, 0), "p1", 1.0)
	assert_false(sl._nodes.has(a), "a fresh body waits for the dying model instead of drawing one")
	var holder := Node3D.new()
	add_child(holder)
	var far := Node3D.new()
	holder.add_child(far)
	far.position = Vector3(10 + CarcassSlice.ADOPT_RADIUS_M + 1.0, 0, 0)
	assert_false(sl.adopt_corpse("ForestBoar", far), "a model too far from the body is not taken")
	var other := Node3D.new()
	holder.add_child(other)
	other.position = Vector3(10.5, 0, 0)
	assert_false(sl.adopt_corpse("GrayWolfPack", other), "a model of another creature is not taken")
	var dying := Node3D.new()
	holder.add_child(dying)
	dying.position = Vector3(10.5, 0, 0)
	dying.rotation.y = 1.0
	assert_true(sl.adopt_corpse("ForestBoar", dying), "the dying model becomes the body")
	assert_eq(dying.get_parent(), sl, "the carcass owns the node")
	assert_eq(sl._nodes[a], dying, "it is the body's node")
	assert_eq(dying.position, Vector3(10, 0, 0), "drawn where the body lies")
	assert_true(absf(dying.rotation.y - 1.0) < 0.001, "lying the way the record says it fell")
	sl.tick_visuals(CarcassSlice.ADOPT_WAIT_SECONDS)
	assert_eq(built[0], 0, "no second body is built")
	assert_eq(sl.get_child_count(), 1, "one body node for one kill")
	var again := Node3D.new()
	holder.add_child(again)
	again.position = Vector3(10, 0, 0)
	assert_false(sl.adopt_corpse("ForestBoar", again), "a body that adopted a model takes no other")
	sl.remove(a)
	assert_false(is_instance_valid(dying), "the model goes with the body")
	holder.free()
	sl.free()


func _test_own_body_model() -> void:
	var sl := CarcassSlice.new()
	sl.render_visuals = true
	add_child(sl)
	var asked: Array = []
	sl.model_source = func(cid: String, _pose: String) -> Node3D:
		asked.append(cid)
		return Node3D.new()
	var a: String = sl.create_for_death("ForestBoar", Vector3(3, 0, 0), "p1")
	sl.tick_visuals(CarcassSlice.ADOPT_WAIT_SECONDS * 0.5)
	assert_false(sl._nodes.has(a), "still waiting")
	sl.tick_visuals(CarcassSlice.ADOPT_WAIT_SECONDS * 0.5)
	assert_eq(asked, ["ForestBoar"], "the creature's own model is asked for")
	assert_false(sl._nodes[a] is MeshInstance3D, "the body is the model, not a box")
	assert_eq((sl._nodes[a] as Node3D).position, Vector3(3, 0, 0), "on the ground where it lies")
	# A body seen late (from a save, or coming into view) draws its model at once.
	sl.apply_view({ "id": "carcass_late", "creature": "ForestBoar", "position": Vector3(5, 0, 0), "remaining": 1.0 })
	assert_true(sl._nodes.has("carcass_late"), "an old body does not wait")
	# A type with no usable model draws an earth-toned marker, not the untextured white box.
	sl.model_source = func(_cid: String, _pose: String) -> Node3D: return null
	var b: String = sl.create_for_death("ForestBoar", Vector3(7, 0, 0), "p1")
	sl.tick_visuals(CarcassSlice.ADOPT_WAIT_SECONDS)
	var marker := sl._nodes[b] as MeshInstance3D
	assert_true(marker != null, "a marker stands in")
	if marker != null:
		var mat := (marker.mesh as BoxMesh).material as StandardMaterial3D
		assert_true(mat != null and mat.albedo_color != Color.WHITE, "and it is not white")
	sl.free()


func _test_carried_body_lift() -> void:
	var f := _fixture()
	var sl: Node = f["sl"]
	sl.render_visuals = true
	sl.model_source = func(_cid: String, _pose: String) -> Node3D: return Node3D.new()
	var cid: String = sl.create_for_death("GlimmerFox", Vector3(1, 0, 0), "p1")
	sl.tick_visuals(CarcassSlice.ADOPT_WAIT_SECONDS)
	sl._carcasses[cid]["mass"] = 1.0   # light enough to lift at Skinning 0
	assert_true(cid != "", "a fox leaves a body")
	GameBus.carry_intent.emit(cid, "p1")
	assert_eq(sl.carried_by("p1"), cid, "carried")
	assert_eq(str(sl._carcasses[cid]["mode"]), "carry", "lifted, not dragged")
	assert_eq((sl._nodes[cid] as Node3D).position, Vector3(1, CarcassSlice.CARRY_LIFT_M, 0), "on the carrier's shoulders")
	sl._carcasses[cid]["mode"] = "drag"
	sl._place(cid)
	assert_eq((sl._nodes[cid] as Node3D).position, Vector3(1, 0, 0), "a dragged body stays on the ground")
	GameBus.carcass_drop_intent.emit("p1")
	# Phase 195 — it goes down at the carrier's host position (the fixture's p1 stands at the origin, in reach).
	assert_eq((sl._nodes[cid] as Node3D).position, Vector3(0, 0, 0), "a dropped body lies on the ground at its carrier")
	_free_fixture(f)


func _test_lie() -> void:
	var sl := CarcassSlice.new()
	sl.render_visuals = true
	sl.model_source = func(_c: String, _pose: String) -> Node3D: return Node3D.new()
	add_child(sl)
	# Facing north (yaw 0) and thrown west: onto its left. Saved, sent and loaded as it lay.
	var left: String = sl.create_for_death("ForestBoar", Vector3(1, 0, 0), "p1", 0.5, Vector3(-1, 0, 0))
	var right: String = sl.create_for_death("ForestBoar", Vector3(9, 0, 0), "p1", 0.5, Vector3(1, 0, 0))
	assert_eq([sl.get_carcass(left)["pose"], sl.get_carcass(right)["pose"]], [DeathPush.DEATH_SIDE_LEFT, DeathPush.DEATH_SIDE_RIGHT], "the side away from the blow")
	var packet := NetPackets.carcass_packet(sl.view_of(left))
	assert_eq([packet["yaw"], packet["pose"]], [0.5, DeathPush.DEATH_SIDE_LEFT], "the packet carries both")
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.CLIENT
	var got: Array = []
	var on_view := func(rec: Dictionary) -> void: got.append(rec)
	GameBus.peer_carcass_synced.connect(on_view)
	n._route_h2c(JSON.parse_string(JSON.stringify(packet)))
	n._route_h2c(packet.merged({ "id": "forged", "yaw": NAN, "pose": ["x"] }, true))
	GameBus.peer_carcass_synced.disconnect(on_view)
	n.free()
	var c := CarcassSlice.new()
	add_child(c)
	for rec: Dictionary in got:
		c.apply_view(rec)
	assert_eq([c.get_carcass(left)["yaw"], c.get_carcass(left)["pose"]], [0.5, DeathPush.DEATH_SIDE_LEFT], "a client keeps what the host chose")
	assert_eq([c.get_carcass("forged")["yaw"], c.get_carcass("forged")["pose"]], [0.0, DeathPush.DEATH_SIDE_RIGHT], "a bad value reads as the default")
	c.free()
	var data: Dictionary = JSON.parse_string(JSON.stringify(sl.to_data()))
	var g := CarcassSlice.new()
	add_child(g)
	g.from_data(data)
	assert_eq([g.get_carcass(left)["yaw"], g.get_carcass(left)["pose"]], [0.5, DeathPush.DEATH_SIDE_LEFT], "a save keeps both")
	for rec: Dictionary in data["carcasses"]:
		rec.erase("yaw")
		rec.erase("pose")
	data["carcasses"][1].merge({ "yaw": "north", "pose": DeathPush.DEATH_BACK })
	g.from_data(data)
	for id: String in [left, right]:
		assert_eq([g.get_carcass(id)["yaw"], g.get_carcass(id)["pose"]], [0.0, DeathPush.DEATH_SIDE_RIGHT], "an older or a bad save loads as bodies were drawn before")
	g.free()
	# The bones of each: one model, mirrored for the left.
	for id: String in [left, right]:
		_to_bones(sl, id)
	var a := (sl._nodes[left] as Node3D).basis
	var b := (sl._nodes[right] as Node3D).basis
	assert_true(b.is_equal_approx(Basis(Vector3.UP, 0.5)), "bones of a body on its right are the model as made")
	assert_true(a.determinant() < 0.0 and (a * Vector3.RIGHT).is_equal_approx(b * Vector3.LEFT), "on its left, the mirror image")
	assert_true((a * Vector3.FORWARD).is_equal_approx(b * Vector3.FORWARD), "with the head the same way")
	# The public bones are plain and get the bone colour; a model with a look of its own keeps it.
	var bones := sl._nodes[right] as MeshInstance3D
	assert_eq((bones.get_active_material(0) as StandardMaterial3D).albedo_color, CarcassSlice.BONE_COLOR, "a plain model is bone-coloured")
	assert_true(CarcassSlice._is_plain(null) and CarcassSlice._is_plain(StandardMaterial3D.new()), "no material, or an untouched one, is plain")
	var tinted := StandardMaterial3D.new()
	tinted.albedo_color = Color.RED
	var painted := StandardMaterial3D.new()
	painted.vertex_color_use_as_albedo = true
	var textured := StandardMaterial3D.new()
	textured.albedo_texture = ImageTexture.create_from_image(Image.create_empty(2, 2, false, Image.FORMAT_RGB8))
	for mat: Material in [tinted, painted, textured, ShaderMaterial.new()]:
		assert_false(CarcassSlice._is_plain(mat), "%s is a look of its own" % mat)
	sl.free()


func _test_bones_give_way() -> void:
	var f := _fixture()
	var sl: Node = f["sl"]
	# A second harvester's action is cancelled once the body is bones.
	var cid: String = sl.create_for_death("ForestBoar", Vector3(1, 0, 0), "p1")
	f["at"][0] = Vector3(1, 0, 0)
	f["inv"].add_item("SkinningKnife", 1)
	var got: Array = []
	var h := func(_p: String, _c: String, reason: String, _items: Array) -> void: got.append(reason)
	GameBus.harvest_resolved.connect(h)
	GameBus.harvest_intent.emit(cid, "p1")
	_to_bones(sl, cid)
	f["gr"]._carcass_wiring.tick(0.1)
	GameBus.harvest_resolved.disconnect(h)
	assert_eq(got, ["empty"], "the harvest stops when someone else finishes the body")
	# The pointer takes a full body over bones on the same ray; bones alone still answer.
	var full: String = sl.create_for_death("ForestBoar", Vector3(1.4, 0, 0), "p1")
	var from := Vector3(1, 10, 0)
	assert_eq(CarcassHover.hovered(sl, Vector3(1, 0, 0), Vector3.ZERO, from, Vector3.DOWN), full, "the full body is under the pointer")
	sl.remove(full)
	assert_eq(CarcassHover.hovered(sl, Vector3(1, 0, 0), Vector3.ZERO, from, Vector3.DOWN), cid, "with none, the bones are")
	# The region cap drops bones before any body with loot, however little time that body has left.
	var cap := int(CarcassRules.rule_f("maxCarcassesPerRegion", 24.0))
	var first := ""
	for i in cap - 1:
		var id: String = sl.create_for_death("ForestBoar", Vector3(2, 0, 2), "p1")
		if first == "":
			first = id
	sl._carcasses[first]["remaining"] = 1.0
	sl.create_for_death("ForestBoar", Vector3(2, 0, 2), "p1")
	assert_false(sl.has_carcass(cid), "the bones make room")
	assert_true(sl.has_carcass(first), "the body with loot stays")
	_free_fixture(f)


## Phase 378 — work every entry of body `id` off.
func _to_bones(sl: Node, id: String) -> void:
	for tool in CarcassRules.TOOL_CATEGORIES:
		sl.resolve_harvest(id, tool, 1.0, 10, RandomNumberGenerator.new())


func _test_skeleton() -> void:
	var f := _fixture()
	var sl: Node = f["sl"]
	var cid: String = sl.create_for_death("ForestBoar", Vector3(1, 0, 0), "p1")
	sl.resolve_harvest(cid, "knife", 1.0, 10, RandomNumberGenerator.new())
	assert_false(sl.is_skeleton(cid), "a partly worked body stays a carcass")
	assert_true(float(sl.get_carcass(cid)["remaining"]) > CarcassRules.rule_f("skeletonSeconds", 0.0), "on its own time")
	assert_eq(sl.carry(cid, "p1", Vector3(1, 0, 0), 0, 100000.0), "", "it can be carried")
	var lost: Array = []
	var on_lost := func(pid: String) -> void: lost.append(pid)
	GameBus.carcass_carrier_lost.connect(on_lost)
	_to_bones(sl, cid)
	GameBus.carcass_carrier_lost.disconnect(on_lost)
	assert_true(sl.has_carcass(cid) and sl.is_skeleton(cid), "with nothing left it is a skeleton, not removed")
	assert_eq([lost, sl.carried_by("p1")], [["p1"], ""], "its carrier lets go")
	assert_eq(float(sl.get_carcass(cid)["remaining"]), CarcassRules.rule_f("skeletonSeconds", 0.0), "on the fabric's shorter time")
	assert_eq(sl.check_harvest(cid, Vector3(1, 0, 0), "knife", "p1"), "empty", "a harvest is refused")
	f["at"][0] = Vector3(1, 0, 0)
	var said: Array = _work(f, cid)
	assert_true(said.size() == 1 and said[0][0] == "empty", "and so is the intent, with the reason (%s)" % str(said))
	assert_eq(sl.carry(cid, "p1", Vector3(1, 0, 0), 0, 100000.0), "empty", "nor can it be carried")
	var fresh: String = sl.create_for_death("ForestBoar", Vector3(2.5, 0, 0), "p1")
	assert_eq(sl.nearest(Vector3(1, 0, 0), 3.0), fresh, "a body with something left is found before nearer bones")
	sl.remove(fresh)
	assert_eq(sl.nearest(Vector3(1, 0, 0), 3.0), cid, "with none, the bones are")
	assert_eq(CarcassRules.prompt_for(sl.view_of(cid)["entries"], ["knife", "bonetool"], false)[0], "hud.carcass.empty", "the prompt says nothing is left")
	# Saved and reloaded, through JSON as the world file does.
	var data: Dictionary = JSON.parse_string(JSON.stringify(sl.to_data()))
	var g := CarcassSlice.new()
	add_child(g)
	g.from_data(data)
	assert_true(g.is_skeleton(cid), "it reloads as a skeleton")
	data["carcasses"][0]["entries"] = [{ "item": "no_such_item" }]
	g.from_data(data)
	assert_eq(g.count(), 0, "entries that are not the creature's are not bones")
	data["carcasses"][0]["entries"] = []
	data["carcasses"][0]["remaining"] = 1.0e9
	g.from_data(data)
	assert_true(float(g.get_carcass(cid)["remaining"]) <= CarcassRules.rule_f("skeletonSeconds", 0.0), "a saved time is bounded by the skeleton's")
	# A client's view of it is one too.
	var c := CarcassSlice.new()
	add_child(c)
	c.apply_view(sl.view_of(cid))
	assert_true(c.is_skeleton(cid), "the client's view is a skeleton")
	c.free()
	g.advance(CarcassRules.rule_f("skeletonSeconds", 0.0) - 1.0)
	assert_eq(g.count(), 1, "still there before its time")
	g.advance(2.0)
	assert_eq(g.count(), 0, "gone after it")
	g.free()
	_free_fixture(f)


func _test_skeleton_drawn() -> void:
	var kinds := {}
	for cid: String in GameData.CREATURES:
		var kind := CreatureVisuals.skeleton_kind(cid)
		kinds[kind] = true
		var mesh := AssetOverlay.load_mesh(CarcassSlice.BONES_KEY % kind)
		assert_true(mesh != null, "%s has a bone model (%s)" % [cid, kind])
		if mesh != null:
			var box := mesh.get_aabb()
			assert_true(absf(box.position.y) <= 0.01 and box.size.y <= 0.3, "%s lies on the ground (%s)" % [kind, box])
	var sl := CarcassSlice.new()
	add_child(sl)
	sl.render_visuals = true
	sl.model_source = func(_c: String, _pose: String) -> Node3D: return Node3D.new()
	var id: String = sl.create_for_death("ForestBoar", Vector3(1, 0, 0), "p1", 1.0)
	sl.tick_visuals(CarcassSlice.ADOPT_WAIT_SECONDS + 0.1)
	assert_false(sl._nodes[id] is MeshInstance3D, "the body draws the creature")
	assert_true(is_equal_approx((sl._nodes[id] as Node3D).rotation.y, 1.0), "the way it faced")
	_to_bones(sl, id)
	assert_true(is_equal_approx((sl._nodes[id] as Node3D).rotation.y, 1.0), "the bones face the way the body lay")
	assert_true(sl._nodes[id] is MeshInstance3D and (sl._nodes[id] as MeshInstance3D).mesh != null, "worked off, the bones")
	assert_eq(sl.get_child_count(), 1, "in place of the body")
	var dying := Node3D.new()
	add_child(dying)
	dying.position = Vector3(1, 0, 0)
	assert_false(sl.adopt_corpse("ForestBoar", dying), "a dying model is not handed to bones")
	dying.free()
	sl.free()
