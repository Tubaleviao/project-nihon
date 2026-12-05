extends "res://src/tests/test_support.gd"
## Phase 280 — the hotbar item in the hand: the mesh at `socket_weapon_r`, and the host's checks on a held-item message.

const HeldItem := preload("res://src/character/held_item.gd")
const WorkTime := preload("res://src/core/work_time.gd")
const RigTree := preload("res://src/character/rig_tree.gd")
const Hotbar := preload("res://src/ui/hotbar.gd")
const StationRules := preload("res://src/world/station_rules.gd")

const MAIN := "VeilsteelLongsword"
const TOOL := "StonePick"


func register() -> void:
	_run_test("held item: a hotbar item attaches its mesh under socket_weapon_r and a missing model is a box", _test_attach_and_fallback)
	_run_test("held item: an empty slot restores the main-hand mesh and switching frees the old mesh", _test_restore_and_free)
	_run_test("held item: a grip on the model offsets the mesh", _test_grip)
	_run_test("held item: a main hand worn or cleared under a held item keeps one mesh in the hand", _test_equip_under_held)
	_run_test("held item: the swing reads the held item", _test_attack_clip)
	_run_test("held item: the host refuses an item not in the pack, an unknown id and a skill entry", _test_host_refusals)
	_run_test("held item: changes over the rate limit are dropped", _test_rate_limit)
	_run_test("held item: a refused box clears the hand, a rate-limited change lands later", _test_refused_clears_and_defers)
	_run_test("held item: using up the held item syncs empty", _test_pack_empties)
	_run_test("held item: the hotbar selection is the held item and a skill box holds nothing", _test_hotbar_emits)
	_run_test("held item: a station is carried at the chest, shrunk to its carried size", _test_station_carried)
	_run_test("held item (309): work reads the held item, never the rest of the pack", _test_work_reads_hand)
	_run_test("held item (309): a pack with no hand resolver is bare hands, and resolvers are per pack", _test_unbound_pack_is_bare)
	_run_test("held item (309): durability is taken from the held item only", _test_wear_from_held)
	_run_test("held item (309): no work path searches the pack for a tool", _test_no_pack_search_in_work_paths)
	_run_test("held item (309): every equipment category's model attaches under socket_weapon_r", _test_every_category_attaches)


func _char_fixture() -> Dictionary:
	var ch := CharacterSlice.new()
	add_child(ch)
	var iid := ch.create_character_from_recipe({"skeleton": "HumanoidSkeleton"}, Vector3.ZERO)
	assert_true(ch.attach_rig(iid, "models/player_rig.glb.raw"), "the player rig attaches")
	ch.set_player_character(iid)
	return {"ch": ch, "iid": iid}


func _test_attach_and_fallback() -> void:
	var f := _char_fixture()
	var ch: CharacterSlice = f["ch"]
	var iid: String = f["iid"]
	assert_true(ch.set_held_item(iid, TOOL), "an item is held")
	var node := ch.held_node_of(iid)
	assert_true(node != null, "the held mesh exists")
	assert_eq(str(node.get_meta("socket", "")), "socket_weapon_r", "the held mesh sits at the right-hand weapon socket")
	assert_eq(ch.held_item_of(iid), TOOL, "the held id is kept")
	assert_true(ch.set_held_item(iid, "NoSuchItemForHeldTest"), "an item with no model is held")
	var box := ch.held_node_of(iid)
	assert_true(box != null and (box as MeshInstance3D).mesh is BoxMesh, "a missing model key gives the box fallback")
	assert_false(ch.set_held_item("nobody", TOOL), "an unknown instance holds nothing")
	CharacterSlice._item_models.erase("NoSuchItemForHeldTest")
	ch.free()


func _test_restore_and_free() -> void:
	var f := _char_fixture()
	var ch: CharacterSlice = f["ch"]
	var iid: String = f["iid"]
	assert_true(ch.apply_equipment(iid, "MainHand", MAIN), "a main hand is worn")
	var main_node: Node3D = ch.get_part_node(iid, "MainHand")
	main_node.visible = true   # a rig keeps worn parts hidden; this test shows it by hand
	ch.set_held_item(iid, TOOL)
	assert_false(main_node.visible, "a held item replaces the worn main-hand mesh")
	var first := ch.held_node_of(iid)
	ch.set_held_item(iid, "Torch")
	assert_false(is_instance_valid(first), "switching frees the old mesh")
	ch.set_held_item(iid, MAIN)
	assert_true(ch.held_node_of(iid) == null, "holding the worn main hand adds no second mesh")
	assert_true(main_node.visible, "the worn main hand shows when it is what is held")
	ch.set_held_item(iid, TOOL)
	var held := ch.held_node_of(iid)
	ch.set_held_item(iid, "")
	assert_false(is_instance_valid(held), "an empty slot frees the held mesh")
	assert_true(main_node.visible, "an empty slot restores the main-hand mesh")
	assert_eq(ch.held_item_of(iid), "", "nothing is held")
	ch.free()


func _test_equip_under_held() -> void:
	var f := _char_fixture()
	var ch: CharacterSlice = f["ch"]
	var iid: String = f["iid"]
	ch.set_held_item(iid, TOOL)
	assert_true(ch.apply_equipment(iid, "MainHand", MAIN), "a main hand is worn after the item is held")
	var worn: Node3D = ch.get_part_node(iid, "MainHand")
	assert_false(worn.visible, "the newly worn main hand stays hidden while another item is held")
	assert_true(ch.held_node_of(iid) != null, "the held mesh is still in the hand")
	ch.clear_equipment(iid, "MainHand")
	assert_true(ch.held_node_of(iid) != null, "clearing the main hand keeps the held mesh")
	ch.free()

func _test_grip() -> void:
	var f := _char_fixture()
	var ch: CharacterSlice = f["ch"]
	var iid: String = f["iid"]
	var plain := BoxMesh.new()
	CharacterSlice._item_models["HeldGripPlain"] = plain
	var gripped := BoxMesh.new()
	gripped.set_meta("grip_pos", Vector3(0.0, 0.0, 0.2))
	gripped.set_meta("grip_rot", Vector3(0.0, 90.0, 0.0))
	CharacterSlice._item_models["HeldGripped"] = gripped
	ch.set_held_item(iid, "HeldGripPlain")
	var base: Vector3 = ch.held_node_of(iid).position
	ch.set_held_item(iid, "HeldGripped")
	var node := ch.held_node_of(iid)
	assert_true(node.position.distance_to(base + Vector3(0.0, 0.0, -0.2)) < 0.0001, "the grip point goes to the hand")
	assert_true(absf(node.rotation_degrees.y - 90.0) < 0.01, "the grip rotation applies")
	CharacterSlice._item_models.erase("HeldGripPlain")
	CharacterSlice._item_models.erase("HeldGripped")
	ch.free()


func _test_attack_clip() -> void:
	var f := _char_fixture()
	var ch: CharacterSlice = f["ch"]
	var iid: String = f["iid"]
	assert_eq(ch.attack_clip_of(iid), RigTree.ATTACK_UNARMED, "bare hands punch")
	ch.set_held_item(iid, TOOL)
	assert_eq(ch.attack_clip_of(iid), RigTree.ATTACK_TOOL, "a pick held from the hotbar swings as a tool")
	ch.set_held_item(iid, "")
	assert_eq(ch.attack_clip_of(iid), RigTree.ATTACK_UNARMED, "an empty hand punches again")
	ch.free()


func _host_fixture() -> Dictionary:
	var gr: Node = (load("res://src/core/game_root.gd") as GDScript).new()
	gr._registry = PlayerRegistry.new()
	gr._registry.local_player_id = "p1"
	var inv := InventorySlice.new()
	gr._inventory = inv
	gr._registry.set_inventory("p1", inv)
	gr._held_item_wiring.wire(gr)
	var seen: Array = []
	var cb := func(pid: String, item: String) -> void: seen.append([pid, item])
	GameBus.held_item_synced.connect(cb)
	return {"gr": gr, "inv": inv, "seen": seen, "cb": cb}


func _free_host(f: Dictionary) -> void:
	GameBus.held_item_synced.disconnect(f["cb"])
	f["gr"]._held_item_wiring.unwire()
	f["inv"].free()
	f["gr"]._registry.free()
	f["gr"].free()


func _test_host_refusals() -> void:
	var f := _host_fixture()
	var gr: Node = f["gr"]
	var seen: Array = f["seen"]
	GameBus.held_item_intent.emit(TOOL, "p1")
	assert_true(seen.is_empty(), "an item the player does not have is refused and syncs nothing")
	f["inv"].add_item(TOOL, 1)
	GameBus.held_item_intent.emit("NoSuchItemAtAll", "p1")
	assert_true(seen.is_empty(), "an unknown id is refused")
	GameBus.held_item_intent.emit("skill:Mining", "p1")
	assert_true(seen.is_empty(), "a skill entry is refused")
	GameBus.held_item_intent.emit(TOOL, "p1")
	assert_eq(seen, [["p1", TOOL]], "an item the player has is held and synced")
	GameBus.held_item_intent.emit("", "p1")
	assert_eq(str(seen[-1][1]), "", "empty hands sync empty")
	_free_host(f)


func _test_rate_limit() -> void:
	var f := _host_fixture()
	f["inv"].add_item(TOOL, 1)
	f["inv"].add_item(MAIN, 1)
	for i in 20:
		GameBus.held_item_intent.emit(TOOL if i % 2 == 0 else MAIN, "p1")
	assert_eq((f["seen"] as Array).size(), HeldItem.RATE_LIMIT, "changes over the limit are dropped")
	var stamps: Array = []
	for i in HeldItem.RATE_LIMIT:
		stamps = HeldItem.admit(stamps, 1000 + i)
	assert_true(HeldItem.admit(stamps, 1500).is_empty(), "the pure limit refuses inside the window")
	assert_false(HeldItem.admit(stamps, 1000 + HeldItem.RATE_WINDOW_MS + HeldItem.RATE_LIMIT).is_empty(), "and admits after it")
	_free_host(f)


func _test_refused_clears_and_defers() -> void:
	var f := _host_fixture()
	f["inv"].add_item(TOOL, 1)
	GameBus.held_item_intent.emit(TOOL, "p1")
	GameBus.held_item_intent.emit("skill:Mining", "p1")
	assert_eq(str((f["seen"] as Array)[-1][1]), "", "a refused selection empties the hand")
	var w = f["gr"]._held_item_wiring
	w._stamps["p1"] = [Time.get_ticks_msec(), Time.get_ticks_msec(), Time.get_ticks_msec(), Time.get_ticks_msec(), Time.get_ticks_msec(), Time.get_ticks_msec()]
	GameBus.held_item_intent.emit(TOOL, "p1")
	assert_eq(w._deferred.get("p1", ""), TOOL, "a rate-limited change waits")
	w._stamps["p1"] = []
	w.tick(0.0)
	assert_eq(str((f["seen"] as Array)[-1][1]), TOOL, "and lands once the window frees")
	assert_false(w._deferred.has("p1"), "the wait is cleared")
	_free_host(f)


func _test_pack_empties() -> void:
	var f := _host_fixture()
	f["inv"].add_item(TOOL, 1)
	GameBus.held_item_intent.emit(TOOL, "p1")
	assert_eq(f["gr"]._held_item_wiring._held.get("p1", ""), TOOL, "held")
	f["inv"].consume_items({TOOL: 1})
	GameBus.inventory_changed.emit()
	assert_eq(str((f["seen"] as Array)[-1][1]), "", "using up the last one syncs empty")
	assert_false(f["gr"]._held_item_wiring._held.has("p1"), "and the host forgets it")
	# a peer's pack: the sync of its contents clears too
	f["inv"].add_item(TOOL, 1)
	GameBus.held_item_intent.emit(TOOL, "p1")
	GameBus.inventory_synced.emit("p1", {}, {})
	assert_eq(str((f["seen"] as Array)[-1][1]), "", "a pack sync without the item syncs empty")
	_free_host(f)


func _test_hotbar_emits() -> void:
	var seen: Array = []
	var cb := func(item: String, _pid: String) -> void: seen.append(item)
	GameBus.held_item_intent.connect(cb)
	var hb := Hotbar.new()
	hb.slots = ["Thornwood", "skill:Mining", "", "", "", "", "", "", "", ""]
	hb.select_slot(0)
	hb.select_slot(1)
	hb.select_slot(2)
	GameBus.held_item_intent.disconnect(cb)
	assert_eq(seen, ["Thornwood", "", ""], "a block is held, a skill box and an empty box hold nothing")
	hb.free()


## Follow-up #719: a station in the slot is its carried form (chest socket, longest edge at most CARRY_EXTENT), not a
## full-size station in the right hand.
func _test_station_carried() -> void:
	var station := ""
	for t: String in StationRules._stations():
		var item := str((StationRules._stations()[t] as Dictionary).get("placementItem", ""))
		if item != "":
			station = item
			break
	assert_true(station != "", "the fabric has a station item")
	assert_eq(HeldItem.carry_scale(Vector3(2.0, 1.0, 1.0)), HeldItem.CARRY_EXTENT / 2.0, "a 2 m station shrinks to the carry size")
	assert_eq(HeldItem.carry_scale(Vector3(0.2, 0.1, 0.1)), 1.0, "a small one is not grown")
	var f := _char_fixture()
	var ch: CharacterSlice = f["ch"]
	var iid: String = f["iid"]
	assert_true(ch.set_held_item(iid, station), "a station is held")
	var node := ch.held_node_of(iid) as MeshInstance3D
	assert_true(node != null, "the carried mesh exists")
	if node != null:
		assert_eq(str(node.get_meta("socket", "")), HeldItem.CARRY_SOCKET, "a station sits at the chest socket")
		assert_true(node.get_meta("carried", false), "the mesh is marked carried")
		var size: Vector3 = node.get_aabb().size * node.scale
		assert_true(maxf(size.x, maxf(size.y, size.z)) <= HeldItem.CARRY_EXTENT + 0.001, "carried size %s fits %s m" % [size, HeldItem.CARRY_EXTENT])
	assert_true(ch.set_held_item(iid, TOOL), "a tool after the station")
	assert_eq(str(ch.held_node_of(iid).get_meta("socket", "")), "socket_weapon_r", "a tool goes back to the right hand")
	ch.free()


## Phase 309 — an inventory whose hand is `hand["item"]`.
func _hand_pack(hand: Dictionary) -> InventorySlice:
	var inv := InventorySlice.new()
	add_child(inv)
	inv.hand_resolver = func(_owner: String) -> String: return str(hand["item"])
	return inv


func _test_work_reads_hand() -> void:
	var hand := {"item": ""}
	var inv := _hand_pack(hand)
	inv.add_item("StoneAxe", 1)
	inv.add_item("StonePick", 1)
	inv.add_item("StoneShovel", 1)
	for w in ["fell", "mine", "dig"]:
		assert_eq(inv.held_for_work(w), "", "%s: tools in the pack with an empty hand are bare hands" % w)
	assert_eq(WorkTime.held_tool(inv, "chop"), "", "felling with an empty hand runs at bare-hands speed")
	hand["item"] = "StoneAxe"
	assert_eq(inv.held_for_work("fell"), "StoneAxe", "the selected axe fells")
	assert_eq(inv.held_for_work("mine"), "", "an axe held does not mine, the pick in the pack is not used")
	hand["item"] = "StonePick"
	assert_eq(inv.held_for_work("mine"), "StonePick", "the selected pick mines")
	assert_eq(inv.held_for_work("fell"), "", "and does not fell")
	hand["item"] = "StoneShovel"
	assert_eq(inv.held_for_work("dig"), "StoneShovel", "the selected shovel digs")
	hand["item"] = "StoneAxe"
	inv.consume_items({"StoneAxe": 1})
	assert_eq(inv.held_for_work("fell"), "", "a held item that left the pack does nothing")
	inv.free()


func _test_unbound_pack_is_bare() -> void:
	var a := InventorySlice.new()
	var b := InventorySlice.new()
	add_child(a)
	add_child(b)
	a.add_item("StoneAxe", 1)
	b.add_item("StoneAxe", 1)
	assert_false(a.has_hand(), "no resolver bound")
	assert_eq(a.held_for_work("fell"), "", "an unbound pack is bare hands, the axe in it is not searched out")
	var hand := _rig_hand(a, "StoneAxe")
	assert_true(a.has_hand(), "a resolver is bound to this pack")
	assert_false(b.has_hand(), "the other pack has none: the resolver is not process-wide")
	assert_eq(a.held_for_work("fell"), "StoneAxe", "the bound pack works with its hand")
	assert_eq(b.held_for_work("fell"), "", "the other stays bare")
	hand["item"] = ""
	assert_eq(a.held_for_work("fell"), "", "an empty hand is bare hands")
	a.free()
	b.free()


func _test_wear_from_held() -> void:
	var hand := {"item": "StoneShovel"}
	var inv := _hand_pack(hand)
	inv._max_weight = 1.0e9
	var v := _make_voxel()
	v.inventory_slice = inv
	inv.add_item("StoneShovel", 1)
	inv.add_item("StonePick", 1)
	var top := v.get_voxel_height_at(Vector2(16.0, 16.0))
	var shovel_before := inv.get_durability("StoneShovel")
	var pick_before := inv.get_durability("StonePick")
	var r := v.mine_block(Vector3(16.0, top, 16.0))
	assert_true(bool(r.get("success", false)), "the held shovel digs the top of the column")
	assert_true(inv.get_durability("StoneShovel") < shovel_before, "the held shovel wears")
	assert_eq(inv.get_durability("StonePick"), pick_before, "the pick in the pack does not")
	v.free()
	inv.free()


func _test_no_pack_search_in_work_paths() -> void:
	# Phase 309 (#799): every pack-wide tool scan, not just find_for_work, stays in the owners listed here.
	var allowed := {"res://src/inventory/inventory_slice.gd": true, "res://src/character/equipment_rules.gd": true,
		"res://src/core/work_time.gd": true, "res://src/loot/carcass_rules.gd": true}
	var offenders: Array = []
	var stack: Array = ["res://src"]
	while not stack.is_empty():
		var dir: String = stack.pop_back()
		for sub in DirAccess.get_directories_at(dir):
			if sub != "tests":
				stack.append(dir + "/" + sub)
		for f in DirAccess.get_files_at(dir):
			var path: String = dir + "/" + f
			if not f.ends_with(".gd") or allowed.has(path):
				continue
			var text := FileAccess.get_file_as_string(path)
			for needle in ["find_for_work", "work_speed(", "_item_durability_cache"]:
				if text.contains(needle):
					offenders.append("%s: %s" % [path, needle])
	assert_eq(offenders, [], "only the inventory, the equipment rules and the work-time/carcass rules may rank pack items for work")


func _test_every_category_attaches() -> void:
	var f := _char_fixture()
	var ch: CharacterSlice = f["ch"]
	var iid: String = f["iid"]
	var seen: Dictionary = {}
	for key in GameData.ITEMS:
		var cat := EquipmentRules.category_of(str(key))
		if cat == "" or seen.has(cat):
			continue
		seen[cat] = str(key)
	assert_true(seen.size() >= 5, "the fabric names several equipment categories (%d)" % seen.size())
	for cat in seen:
		assert_true(ch.set_held_item(iid, str(seen[cat])), "%s (%s) is held" % [cat, seen[cat]])
		var node := ch.held_node_of(iid)
		assert_true(node != null, "%s: a mesh is in the hand" % cat)
		if node != null:
			assert_eq(str(node.get_meta("socket", "")), "socket_weapon_r", "%s: under socket_weapon_r" % cat)
	ch.free()
