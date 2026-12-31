extends "res://src/tests/test_support.gd"
## Phase 280 — the hotbar item in the hand: the mesh at `socket_weapon_r`, and the host's checks on a held-item message.

const HeldItem := preload("res://src/character/held_item.gd")
const ComboChain := preload("res://src/battle/combo_chain.gd")
const WorkTime := preload("res://src/core/work_time.gd")
const RigTree := preload("res://src/character/rig_tree.gd")
const Hotbar := preload("res://src/ui/hotbar.gd")
const StationRules := preload("res://src/world/station_rules.gd")
const WorkHold := preload("res://src/player/work_hold.gd")
const I18n := preload("res://src/core/i18n.gd")

const MAIN := "VeilsteelLongsword"
const TOOL := "StonePick"
const AXE := "StoneAxe"


func register() -> void:
	_run_test("held item: a hotbar item attaches its mesh under socket_weapon_r and a missing model is a box", _test_attach_and_fallback)
	_run_test("held item (356): a selected stone axe is the real model under socket_weapon_r, not the box", _test_axe_is_real_model)
	_run_test("held item (356 fix): on a rig scene the item hangs on the scene's hand bone and is drawn", _test_rig_scene_hand)
	_run_test("held item (356 fix): an item held before the rig attaches moves onto the rig's hand", _test_held_before_rig)
	_run_test("held item (367): an empty slot empties the hand, the worn main hand hidden too, and switching frees the old mesh", _test_restore_and_free)
	_run_test("held item (367): on a rig body the worn main hand is drawn until a box is chosen; an empty box empties the hand", _test_rig_draws_worn_main)
	_run_test("held item: a grip on the model offsets the mesh", _test_grip)
	_run_test("held item: a tool in the rig's hand leads with its head", _test_rig_tool_head)
	_run_test("held item (381): every archetype sits in the hand by its fabric grip", _test_fabric_grips)
	_run_test("held item (381): every held archetype stays out of the body and the legs, standing, walking and in every blow and stroke", _test_heads_clear_the_body)
	_run_test("held item: the grip node is read in the mesh's space, and worn gear hangs by it", _test_grip_node)
	_run_test("held item: a main hand worn or cleared under a held item keeps one mesh in the hand", _test_equip_under_held)
	_run_test("held item: the swing reads the held item", _test_attack_clip)
	_run_test("held item: the host refuses an item not in the pack, an unknown id and a skill entry", _test_host_refusals)
	_run_test("held item (367): an empty box is bare hands on the host; a skill box and no choice yet keep the worn main hand", _test_empty_box_is_bare_on_host)
	_run_test("held item: changes over the rate limit are dropped", _test_rate_limit)
	_run_test("held item (370): a broken item stays in the hand while its slabs still place", _test_slab_credit_is_held)
	_run_test("held item: a refused box clears the hand, a rate-limited change lands later", _test_refused_clears_and_defers)
	_run_test("held item: using up the held item syncs empty", _test_pack_empties)
	_run_test("held item: the hotbar selection is the held item and a skill box holds nothing", _test_hotbar_emits)
	_run_test("hotbar (314): a (re)join re-sends the selected box's item as the held intent", _test_identity_resends_selected)
	_run_test("held item: a station is carried at the chest, shrunk to its carried size", _test_station_carried)
	_run_test("held item (309): work reads the held item, never the rest of the pack", _test_work_reads_hand)
	_run_test("held item (309): a pack with no hand resolver is bare hands, and resolvers are per pack", _test_unbound_pack_is_bare)
	_run_test("held item (309): durability is taken from the held item only", _test_wear_from_held)
	_run_test("held item (309): no work path searches the pack for a tool", _test_no_pack_search_in_work_paths)
	_run_test("held item (309): every equipment category's model attaches under socket_weapon_r", _test_every_category_attaches)
	_run_test("held item (314): a client's hand is the host's, synced straight to it; work and the work bar read it", _test_client_hand_is_host_synced)
	_run_test("held item (314): a selected item that enters the pack later is held with no new intent; no pick is needed on either side", _test_item_entering_pack_is_held)
	_run_test("held item (314): a rate-limited selection is held on the first host tick after the window, and synced", _test_deferred_lands_next_tick)
	_run_test("held item (314): the hand is read from one source, never the avatar", _test_one_source_for_the_hand)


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


func _test_axe_is_real_model() -> void:
	var f := _char_fixture()
	var ch: CharacterSlice = f["ch"]
	var iid: String = f["iid"]
	CharacterSlice._item_models.erase(AXE)
	assert_true(ch.set_held_item(iid, AXE), "the axe is held")
	var node := ch.held_node_of(iid) as MeshInstance3D
	assert_true(node != null, "the held axe mesh exists")
	if node != null:
		assert_false(node.mesh is BoxMesh, "the axe is its model, not the box fallback")
		assert_eq(str(node.get_meta("item_model", "")), AXE, "the mesh is tagged with the axe model")
		assert_eq(str(node.get_meta("socket", "")), "socket_weapon_r", "under the right-hand weapon socket")
		assert_true(node.mesh != null and node.mesh.get_aabb().size.length() > 0.05, "the model has size")
		assert_true(node.is_visible_in_tree(), "the mesh is drawn (no hidden ancestor)")
	# A new look rebuilds the body (the creation screen's confirm does): the axe must be in the new body's hand.
	var old := node
	assert_true(ch.apply_appearance(iid, {"skeleton": "HumanoidSkeleton"}), "a new look is applied")
	var again := ch.held_node_of(iid) as MeshInstance3D
	assert_true(again != null and again != old, "the axe is drawn again on the rebuilt body")
	if again != null:
		assert_false(again.mesh is BoxMesh, "still the model after a rebuild")
		assert_true(again.is_inside_tree() and again.get_parent() != null, "the axe hangs in the new body")
		assert_true(again.is_visible_in_tree(), "the axe on the rebuilt body is drawn")
	ch.free()


## The node's transform in its character's root space (the body root, not the world).
func _root_xf(ch: CharacterSlice, iid: String, node: Node) -> Transform3D:
	return HeldItem.to_root(node, ch._instances[iid]["root"])


## Phase 356 fix — the player rig scene hides the procedural body: the held item must hang on the scene's own
## right hand (so it is drawn and follows the clips), and the bone attachment goes when the item does.
func _test_rig_scene_hand() -> void:
	var f := _char_fixture()
	var ch: CharacterSlice = f["ch"]
	var iid: String = f["iid"]
	var skel := HeldItem.scene_skeleton(ch._instances[iid])
	assert_true(skel != null, "the player rig scene has a skeleton")
	assert_true(ch.set_held_item(iid, AXE), "the axe is held")
	var node := ch.held_node_of(iid)
	assert_true(node != null, "the held mesh exists")
	if node == null or skel == null:
		ch.free()
		return
	var att := node.get_parent() as BoneAttachment3D
	assert_true(att != null and att.get_parent() == skel, "the item hangs from a bone attachment on the rig scene's skeleton")
	if att != null:
		assert_eq(att.bone_name, str(node.get_meta("attached_bone", "")), "on the socket's bone")
		assert_true(skel.find_bone(att.bone_name) != -1, "a bone the scene has")
	assert_true(node.is_visible_in_tree(), "the held item is drawn")
	var hand: Vector3 = (HeldItem.to_root(skel, ch._instances[iid]["root"]) * skel.get_bone_global_rest(skel.find_bone(att.bone_name))).origin
	assert_true(_root_xf(ch, iid, node).origin.distance_to(hand) < 0.6, "the item is at the scene's hand at rest")
	var count := skel.find_children("*", "BoneAttachment3D", false, false).size()
	ch.set_held_item(iid, TOOL)
	ch.set_held_item(iid, AXE)
	assert_eq(skel.find_children("*", "BoneAttachment3D", false, false).size(), count, "switching items leaves no empty attachment behind")
	ch.set_held_item(iid, "")
	assert_eq(skel.find_children("*", "BoneAttachment3D", false, false).size(), count - 1, "an empty hand removes the item's attachment")
	ch.free()


func _test_held_before_rig() -> void:
	var ch := CharacterSlice.new()
	add_child(ch)
	var iid := ch.create_character_from_recipe({"skeleton": "HumanoidSkeleton"}, Vector3.ZERO)
	assert_true(ch.set_held_item(iid, AXE), "the axe is held on the procedural body")
	assert_true(ch.attach_rig(iid, "models/player_rig.glb.raw"), "the player rig attaches after")
	var node := ch.held_node_of(iid)
	assert_true(node != null and node.is_visible_in_tree(), "the axe is drawn on the rig")
	assert_true(node != null and HeldItem.scene_skeleton(ch._instances[iid]).is_ancestor_of(node), "on the rig scene's skeleton")
	ch.free()


## A character on the procedural body (no rig scene): worn gear is drawn on its own skeleton.
func _proc_fixture() -> Dictionary:
	var ch := CharacterSlice.new()
	add_child(ch)
	var iid := ch.create_character_from_recipe({"skeleton": "HumanoidSkeleton"}, Vector3.ZERO)
	ch.set_player_character(iid)
	return {"ch": ch, "iid": iid}


## Phase 356 fix — equipping a tool makes it the held item (Phase 315), and the worn mesh hangs on the procedural
## skeleton the rig scene hides: the held view draws it on the rig's hand, and an empty box shows the main hand.
func _test_rig_draws_worn_main() -> void:
	var f := _char_fixture()
	var ch: CharacterSlice = f["ch"]
	var iid: String = f["iid"]
	var skel := HeldItem.scene_skeleton(ch._instances[iid])
	assert_true(ch.apply_equipment(iid, "MainHand", AXE), "the axe is worn")
	ch.set_held_item(iid, AXE)
	var node := ch.held_node_of(iid) as MeshInstance3D
	assert_true(node != null and node.is_visible_in_tree(), "the worn axe, held, is drawn")
	assert_true(node != null and skel.is_ancestor_of(node), "on the rig scene's hand")
	assert_true(node != null and not node.mesh is BoxMesh, "as its model")
	ch.set_held_item(iid, "")
	assert_true(ch.held_node_of(iid) == null, "an empty box draws nothing in the hand, the worn axe neither")
	assert_eq(ch.held_item_of(iid), "", "the hotbar holds nothing")
	assert_eq(ch._held.hand_of(iid), "", "an empty box is bare hands, the axe still worn")
	ch.refresh_held_item(iid)
	assert_true(ch.held_node_of(iid) == null, "a redraw (a look change) keeps the chosen empty hand empty")
	ch.clear_equipment(iid, "MainHand")
	assert_true(ch.held_node_of(iid) == null, "taking the main hand off keeps the hand empty")
	ch.free()
	# A body never given a hand (built before any selection) still shows its worn main hand on the rig.
	var g := _char_fixture()
	var ch2: CharacterSlice = g["ch"]
	var iid2: String = g["iid"]
	assert_true(ch2.apply_equipment(iid2, "MainHand", AXE), "the axe is worn on a fresh body")
	ch2.refresh_held_item(iid2)
	var worn := ch2.held_node_of(iid2) as MeshInstance3D
	assert_true(worn != null and worn.is_visible_in_tree(), "with no box chosen the worn axe is drawn")
	assert_eq(ch2._held.hand_of(iid2), AXE, "and it is the hand")
	ch2.free()


func _test_restore_and_free() -> void:
	var f := _proc_fixture()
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
	assert_false(main_node.visible, "an empty slot hides the worn main-hand mesh: the hand is empty")
	assert_eq(ch.held_item_of(iid), "", "nothing is held")
	assert_eq(ch._held.hand_of(iid), "", "the hand reads bare")
	ch.set_held_item(iid, MAIN)
	assert_true(main_node.visible, "choosing the worn main hand's box shows it again")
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
	var base: Transform3D = _root_xf(ch, iid, ch.held_node_of(iid))
	ch.set_held_item(iid, "HeldGripped")
	var xf := _root_xf(ch, iid, ch.held_node_of(iid))
	assert_true((xf * Vector3(0.0, 0.0, 0.2)).distance_to(base.origin) < 0.0001, "the grip point goes to the hand")
	var want := base.basis * Basis.from_euler(Vector3(0.0, deg_to_rad(90.0), 0.0))
	assert_true(xf.basis.is_equal_approx(want), "the grip rotation applies")
	CharacterSlice._item_models.erase("HeldGripPlain")
	CharacterSlice._item_models.erase("HeldGripped")
	ch.free()


## Phase 356 fix — a tool is set in the rig hand bone's frame: in the rest pose (the arm hangs) its grip is at the hand, and
## its head hangs below the grip and in front of the body (-Z), so a swing that brings the forearm forward leads with the
## head, not the handle.
func _test_rig_tool_head() -> void:
	var f := _char_fixture()
	var ch: CharacterSlice = f["ch"]
	var iid: String = f["iid"]
	ch.set_held_item(iid, AXE)
	var node := ch.held_node_of(iid) as MeshInstance3D
	var inst: Dictionary = ch._instances[iid]
	var skel := HeldItem.scene_skeleton(inst)
	var hand: Transform3D = HeldItem.to_root(skel, inst["root"]) * skel.get_bone_global_rest(skel.find_bone("Hand_R"))
	var m: Transform3D = hand * node.transform
	var head: Vector3 = m * Vector3(0.0, node.mesh.get_aabb().end.y, 0.0)
	assert_true(m.origin.distance_to(hand.origin) < 0.15, "the grip is at the hand")
	assert_true(head.y < m.origin.y, "the head hangs below the grip")
	assert_true(head.z < m.origin.z, "the head is in front of the body")
	assert_true(is_equal_approx(m.basis.get_scale().x, 1.0), "the tool keeps its size")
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
	assert_eq(seen, [["p1", ""]], "an item the player does not have is refused: the hand is synced empty once (367)")
	seen.clear()
	GameBus.held_item_intent.emit("", "p1")   # Phase 314: an empty box, so the item entering the pack below is not taken up
	f["inv"].add_item(TOOL, 1)
	assert_true(seen.is_empty(), "an item entering the pack while no box names it is not held")
	GameBus.held_item_intent.emit("NoSuchItemAtAll", "p1")
	assert_true(seen.is_empty(), "an unknown id is refused")
	GameBus.held_item_intent.emit("skill:Mining", "p1")
	assert_true(seen.is_empty(), "a skill entry is refused")
	GameBus.held_item_intent.emit(TOOL, "p1")
	assert_eq(seen, [["p1", TOOL]], "an item the player has is held and synced")
	GameBus.held_item_intent.emit("", "p1")
	assert_eq(str(seen[-1][1]), "", "empty hands sync empty")
	_free_host(f)


## Phase 367 — an empty box is bare hands on the host, a main hand worn or not; a player who never chose a box keeps the
## worn main hand as the hand.
func _test_empty_box_is_bare_on_host() -> void:
	var f := _host_fixture()
	var gr: Node = f["gr"]
	assert_true(gr._registry.record_equipment("p1", { "MainHand": MAIN }), "a main hand is worn")
	assert_eq(gr._held_item_wiring.hand_of("p1"), MAIN, "no box chosen yet: the worn main hand is the hand")
	GameBus.held_item_intent.emit("", "p1")
	assert_eq(gr._held_item_wiring.hand_of("p1"), "", "an empty box empties the hand, the main hand still worn")
	assert_eq(f["seen"], [["p1", ""]], "and the empty hand is synced, so no view draws the worn main hand")
	gr._combat_wiring.root = gr
	assert_eq(gr._combat_wiring._registry_main_hand("p1"), "", "a swing with an empty box is bare-handed")
	gr._combat_wiring.root = null
	f["inv"].add_item(MAIN, 1)
	GameBus.held_item_intent.emit("skill:Mining", "p1")
	assert_eq(gr._held_item_wiring.hand_of("p1"), MAIN, "a skill box keeps the worn main hand in the hand")
	assert_eq(f["seen"][-1], ["p1", MAIN], "and syncs it")
	GameBus.held_item_intent.emit("", "p1")
	assert_eq(gr._held_item_wiring.hand_of("p1"), "", "only an empty box empties it")
	_free_host(f)


## Phase 370 — the slabs left of a broken item count as holding the material.
func _test_slab_credit_is_held() -> void:
	var f := _host_fixture()
	var gr: Node = f["gr"]
	var v: Node = (load("res://src/terrain/voxel_slice.gd") as GDScript).new()
	v.player_registry = gr._registry
	gr._voxel = v
	v._edit._dig._store_remainders("p1", { "Soil": 0.5 })
	GameBus.held_item_intent.emit("Soil", "p1")
	assert_eq(gr._held_item_wiring.hand_of("p1"), "Soil", "no whole item, but slabs to place")
	v._edit._dig._store_remainders("p1", {})
	assert_eq(gr._held_item_wiring.hand_of("p1"), "", "the last slab spent empties the hand")
	gr._voxel = null
	v.free()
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
	assert_eq(f["gr"]._held_item_wiring.hand_of("p1"), "", "and the host records an empty hand (367: not the worn main hand)")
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
	assert_eq(seen, ["Thornwood", "skill:Mining", ""], "a block is held, a skill box sends its entry (367), an empty box nothing")
	hb.free()


## Phase 314: a (re)join starts with empty hands on both sides; the selected box's item is sent again on identity.
func _test_identity_resends_selected() -> void:
	var seen: Array = []
	var cb := func(item: String, _pid: String) -> void: seen.append(item)
	var hb := Hotbar.new()
	hb.build()
	hb.slots[0] = "Thornwood"   # build() sized `slots` to its boxes; keep that size
	hb.select_slot(0)
	GameBus.held_item_intent.connect(cb)
	GameBus.player_identity_assigned.emit("p1")
	GameBus.held_item_intent.disconnect(cb)
	assert_eq(seen, ["Thornwood"], "the identity re-sends the selected box's item as the held intent")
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
		var size: Vector3 = node.get_aabb().size * _root_xf(ch, iid, node).basis.get_scale()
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


## Phase 314 — a host (NetworkingSlice over a MemoryTransport, peer 4 bound to a player) and that player's client (its
## own pack, wiring and router) in one process: the host's wiring ignores client-only signals and the client's ignores
## host-only ones. The client's router stays out of the tree: it only turns host packets into bus signals.
func _net_rig() -> Dictionary:
	var reg := PlayerRegistry.new()
	reg.is_authoritative = true
	add_child(reg)
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.HOST
	n.player_registry = reg
	var wire := MemoryTransport.new([4])
	n.set_transport(wire)
	var pid := reg.resolve_identity(4, "")
	n.set_player_id(4, pid)
	var host: Node = (load("res://src/core/game_root.gd") as GDScript).new()
	host._registry = reg
	host._networking = n
	host._is_client = false
	host._held_item_wiring.wire(host)
	var cinv := InventorySlice.new()
	add_child(cinv)
	var client: Node = (load("res://src/core/game_root.gd") as GDScript).new()
	client._is_client = true
	client._inventory = cinv
	client._held_item_wiring.wire(client)
	var cn := NetworkingSlice.new()
	cn._role = NetworkingSlice.Role.CLIENT
	return {"reg": reg, "n": n, "wire": wire, "pid": pid, "host": host, "client": client, "cinv": cinv, "cn": cn}


## The `held_own` packets the host sent to peer 4, in order.
func _own_held_packets(r: Dictionary) -> Array:
	var wire: MemoryTransport = r["wire"]
	return wire.outbox.filter(func(o: Dictionary) -> bool:
		return int(o["peer_id"]) == 4 and str((o["payload"] as Dictionary).get("type", "")) == "held_own")


func _free_net_rig(r: Dictionary) -> void:
	r["client"]._held_item_wiring.unwire()
	r["host"]._held_item_wiring.unwire()
	r["cn"].free()
	r["cinv"].free()
	r["client"].free()
	r["host"].free()
	r["n"].free()
	r["reg"].free()


## Phase 314 — select a box holding a stone axe on a client: after the host's sync, `held_for_work("fell")` on the client
## and on the host both return the axe, and the work bar names the axe, not bare hands. The host has no position for
## the holder, so the AOI echo would not reach it: the `held_own` packet does.
func _test_client_hand_is_host_synced() -> void:
	var r := _net_rig()
	var pid: String = r["pid"]
	var cinv: InventorySlice = r["cinv"]
	r["reg"].get_inventory(pid).add_item(AXE, 1)
	cinv.add_item(AXE, 1)   # the client's copy of its pack
	assert_eq(cinv.held_for_work("fell"), "", "before the host says so the client's hand is empty")
	r["n"]._route_c2h(4, { "type": "held_intent", "i": AXE })   # the client selected the axe's box
	assert_eq(r["reg"].get_inventory(pid).held_for_work("fell"), AXE, "the host fells with the axe")
	var own := _own_held_packets(r)
	assert_eq(own.size(), 1, "the holder's own client is told, though the host has no position for it yet")
	r["cn"]._route_h2c((own[0]["payload"] as Dictionary).duplicate())
	assert_eq(cinv.held_for_work("fell"), AXE, "the client fells with the axe the host synced")
	var vp := SubViewport.new()
	vp.size = Vector2i(1280, 720)
	add_child(vp)
	var wh: Control = WorkHold.new()
	vp.add_child(wh)
	wh.held_provider = func(action: String) -> String: return WorkTime.held_tool(cinv, action)
	wh.show_work("chop", "Thornwood", 4.0, 1.0, "tree")
	var label := str(wh._label.text)
	assert_true(label.contains(I18n.content("item", AXE)), "the work bar names the axe: %s" % label)
	assert_false(label.contains(I18n.t("work.tool.hands")), "not bare hands")
	vp.free()
	r["cn"]._route_h2c({ "type": "held_own", "i": "x".repeat(HeldItem.MAX_ID_CHARS + 1) })
	assert_eq(cinv.held_for_work("fell"), AXE, "an oversize id from the wire is dropped")
	r["n"]._route_c2h(4, { "type": "held_intent", "i": "" })
	own = _own_held_packets(r)
	assert_eq(str((own[-1]["payload"] as Dictionary).get("i", "?")), "", "an empty box syncs empty hands to the holder")
	r["cn"]._route_h2c((own[-1]["payload"] as Dictionary).duplicate())
	assert_eq(cinv.held_for_work("fell"), "", "and the client's hand empties")
	_free_net_rig(r)


## Phase 314 — the selected box names a stone pick the pack does not hold yet; the pick then enters the pack (crafted or
## picked up): the host holds it from the pack change with no new intent, and `needs_pick` is false on both sides.
func _test_item_entering_pack_is_held() -> void:
	var r := _net_rig()
	var pid: String = r["pid"]
	var host_pack: Node = r["reg"].get_inventory(pid)
	var w = r["host"]._held_item_wiring
	var v := _make_voxel()
	var intents := [0]
	var count_intent := func(_i: String, _p: String) -> void: intents[0] += 1
	GameBus.held_item_intent.connect(count_intent)
	r["n"]._route_c2h(4, { "type": "held_intent", "i": TOOL })
	assert_eq(w.held_of(pid), "", "nothing to hold yet")
	assert_eq(_own_held_packets(r).size(), 1, "the empty hand is synced once (367), the pick not yet")
	assert_true(v._edit.needs_pick(true, "Ferrite", host_pack), "with nothing in hand the host would ask for a pick")
	host_pack.add_item(TOOL, 1)
	r["cinv"].add_item(TOOL, 1)   # the client's copy of the pack
	GameBus.held_item_intent.disconnect(count_intent)
	assert_eq(intents[0], 1, "no new intent was sent")
	assert_eq(w.held_of(pid), TOOL, "the host holds the pick from the pack change")
	var own := _own_held_packets(r)
	assert_eq(own.size(), 2, "and tells the holder's own client")
	r["cn"]._route_h2c((own[-1]["payload"] as Dictionary).duplicate())
	assert_false(v._edit.needs_pick(true, "Ferrite", host_pack), "the host's mine check sees the pick in hand")
	assert_false(v._edit.needs_pick(true, "Ferrite", r["cinv"]), "so does the client's")
	v.free()
	_free_net_rig(r)


## Phase 314 — a selection over the rate limit waits; a pack change does not jump the limit; the first host tick after
## the window holds it and syncs it to the holder's own client.
func _test_deferred_lands_next_tick() -> void:
	var r := _net_rig()
	var pid: String = r["pid"]
	var w = r["host"]._held_item_wiring
	r["reg"].get_inventory(pid).add_item(TOOL, 1)
	var now := Time.get_ticks_msec()
	var full: Array = []
	for i in HeldItem.RATE_LIMIT:
		full.append(now)
	w._stamps[pid] = full
	r["n"]._route_c2h(4, { "type": "held_intent", "i": TOOL })
	assert_eq(w.held_of(pid), "", "over the rate limit the selection is not held at once")
	assert_eq(str(w._deferred.get(pid, "")), TOOL, "it waits")
	r["reg"].get_inventory(pid).add_item("Thornwood", 1)
	assert_eq(w.held_of(pid), "", "a pack change does not jump the limit")
	w.tick(0.0)
	assert_eq(w.held_of(pid), "", "a tick inside the window holds nothing yet")
	var aged: Array = []
	for i in HeldItem.RATE_LIMIT:
		aged.append(now - HeldItem.RATE_WINDOW_MS - 1)
	w._stamps[pid] = aged
	w.tick(0.0)
	assert_eq(w.held_of(pid), TOOL, "the next host tick holds it")
	assert_false(w._deferred.has(pid), "the wait is cleared")
	var own := _own_held_packets(r)
	assert_true(not own.is_empty() and str((own[-1]["payload"] as Dictionary).get("i", "")) == TOOL, "and syncs it to the holder")
	r["cn"]._route_h2c((own[-1]["payload"] as Dictionary).duplicate())
	r["cinv"].add_item(TOOL, 1)
	assert_eq(r["cinv"].held_for_work("mine"), TOOL, "the client mines with it")
	_free_net_rig(r)


## Phase 314 — the hand work reads is the host's record (synced to the holder), never a body's mesh: the resolver, the
## work bar, the work host, the pick check and the tutorial never read the avatar.
func _test_one_source_for_the_hand() -> void:
	for path in ["res://src/character/held_item_wiring.gd", "res://src/player/work_hold.gd", "res://src/core/work_host.gd",
			"res://src/core/work_time.gd", "res://src/terrain/voxel_edit.gd", "res://src/tutorial/tutorial_wiring.gd",
			"res://src/tutorial/tutorial_slice.gd", "res://src/tutorial/tutorial_rules.gd"]:
		var text := FileAccess.get_file_as_string(path)
		assert_true(text != "", "%s is readable" % path)
		assert_false(text.contains("wielded(") or text.contains("held_item_of("), "%s reads the hand through held_for_work, not the avatar" % path)


## One item of each archetype that has a grip in the fabric: archetype -> item id.
func _gripped_items() -> Dictionary:
	var out := {}
	for id: String in GameData.ITEMS:
		var shape: Dictionary = GameData.ITEMS[id].get("shape")
		if shape.has("grip"):
			out[shape["archetype"]] = id
	return out


func _test_fabric_grips() -> void:
	var f := _char_fixture()
	var ch: CharacterSlice = f["ch"]
	var iid: String = f["iid"]
	var items := _gripped_items()
	for a in ["pick", "axe", "hammer", "shovel", "sword", "longsword", "knife", "saw", "bow", "shield", "rod", "hoe", "lockpick"]:
		assert_true(items.has(a), "%s has a grip" % a)
	for a: String in items:
		var shape: Dictionary = GameData.ITEMS[items[a]].get("shape")
		var grip: Dictionary = shape["grip"]
		assert_true(ch.set_held_item(iid, items[a]), "%s is held" % a)
		var node := ch.held_node_of(iid) as MeshInstance3D
		var skel := HeldItem.scene_skeleton(ch._instances[iid])
		var bone_scale: float = (HeldItem.to_root(skel, ch._instances[iid]["root"]) * skel.get_bone_global_rest(skel.find_bone("Hand_R"))).basis.get_scale().x
		var at := Vector3(grip["at"][0], grip["at"][1], grip["at"][2]) * float(shape["scale"])   # as the generator places it
		var palm := node.transform * at * bone_scale
		assert_true(palm.distance_to(Vector3(grip["out"], HeldItem.PALM, 0.0)) < 0.001, "%s: its grip point is in the palm (%s)" % [a, palm])
		var shaft := node.transform.basis.y.normalized()
		assert_true(absf(rad_to_deg(shaft.angle_to(Vector3.UP)) - absf(float(grip["tilt"]))) < 0.1, "%s: tilted %s degrees from the forearm" % [a, grip["tilt"]])
		var face := node.transform.basis.z.normalized()
		var want: Vector3 = { "swing": Vector3(0.0, shaft.z, -shaft.y), "back": Vector3(0.0, -shaft.z, shaft.y), "out": Vector3.RIGHT }[grip["face"]]
		assert_true(face.distance_to(want) < 0.001, "%s: faces %s" % [a, grip["face"]])
	assert_eq(HeldItem.hold_of("Soil"), HeldItem.LOOSE_HOLD, "a block has no grip of its own")
	ch.free()


## Pose of `bone` at `time` of `anim`, in the skeleton's space (parent chain; no frame runs in the suite).
func _clip_pose(skel: Skeleton3D, anim: Animation, time: float, bone: int) -> Transform3D:
	var out := Transform3D.IDENTITY
	while bone != -1:
		var local := skel.get_bone_rest(bone)
		for t in anim.get_track_count():
			if str(anim.track_get_path(t).get_concatenated_subnames()) != skel.get_bone_name(bone):
				continue
			if anim.track_get_type(t) == Animation.TYPE_ROTATION_3D:
				local.basis = Basis(anim.rotation_track_interpolate(t, time)).scaled(local.basis.get_scale())
			elif anim.track_get_type(t) == Animation.TYPE_POSITION_3D:
				local.origin = anim.position_track_interpolate(t, time)
		out = local * out
		bone = skel.get_bone_parent(bone)
	return out


## #1031 — the hand point is read in the mesh's own space, and worn gear on the procedural rig hangs by it too.
func _test_grip_node() -> void:
	var root := Node3D.new()
	var holder := MeshInstance3D.new()
	holder.mesh = BoxMesh.new()
	holder.transform = Transform3D(Basis(Vector3.UP, PI / 2.0), Vector3(0.0, 1.0, 0.0))
	var mark := Node3D.new()
	mark.name = "grip"
	mark.position = Vector3(0.0, 1.0, 0.3)
	root.add_child(holder)
	root.add_child(mark)
	assert_eq(AssetOverlay.marker_in(root, "grip"), Vector3(0.0, 1.0, 0.3), "in the scene")
	var at: Vector3 = AssetOverlay.marker_in(root, "grip", true)
	assert_true((holder.transform * at).is_equal_approx(mark.position), "in the mesh, whose node is turned and raised (%s)" % at)
	assert_eq(AssetOverlay.marker_in(root, "anchor", true), null, "no such node")
	root.free()
	var f := _proc_fixture()
	var ch: CharacterSlice = f["ch"]
	var iid: String = f["iid"]
	for state: String in ["equipped", "sheathed"]:
		assert_true(ch.apply_equipment(iid, "OffHand", "FerriteShield", state), "%s: worn" % state)
		var rec: Dictionary = ch._instances[iid]["equipment"]["OffHand"]
		var rig: Object = ch._instances[iid]["rig"]
		var socket_at: Vector3 = ch._socket_offset(rig, rec["socket"], ch._instances[iid]["appearance"].get("proportions", {}))
		if str(rec["bone"]) != "":
			socket_at -= rig.get_bone_global_rest(rec["bone"])
		var node: Node3D = rec["node"]
		assert_true(HeldItem.grip_point("FerriteShield").length() > 0.1, "a shield's hand point is off its origin")
		assert_true((node.transform * HeldItem.grip_point("FerriteShield")).distance_to(socket_at) < 0.0001, "%s: its hand point is at the socket" % state)
	ch.free()


## The body as a capsule from the hips to the neck, `BODY_RADIUS` thick, and each leg as two of `LEG_RADIUS`.
const BODY_RADIUS := 0.12
const LEG_RADIUS := 0.05
## A shield covers the thigh, so a run's knee comes up closer behind its rim.
const LEG_RADIUS_BEHIND_SHIELD := 0.03
const LEGS := [["Leg_L", "Shin_L"], ["Shin_L", "Foot_L"], ["Leg_R", "Shin_R"], ["Shin_R", "Foot_R"]]
## What is this close to the palm is in the hand, which may rest against the body.
const IN_HAND := 0.12

func _test_heads_clear_the_body() -> void:
	var ch := CharacterSlice.new()
	add_child(ch)
	for g in ["masculine", "feminine"]:
		var iid: String = ch.create_character_from_recipe(ch.creation_recipe({ "gender": g, "hair": "hair_m_crop" if g == "masculine" else "hair_f_bob", "hairColor": 129 }), Vector3.ZERO)
		assert_true(ch.attach_default_rig(iid), "%s: a rig attaches" % g)
		var scene: Node3D = ch._instances[iid]["rig_node"]
		var skel := HeldItem.scene_skeleton(ch._instances[iid])
		var player := scene.find_child("AnimationPlayer", true, false) as AnimationPlayer
		var items := _gripped_items()
		for a: String in items:
			ch.set_held_item(iid, items[a])
			var node := ch.held_node_of(iid) as MeshInstance3D
			# Every corner past the hand counts, both ends (#1031); the head is the far part of the model.
			var palm := HeldItem.grip_point(items[a])
			var parts := {}
			var far := 0.0
			for s in node.mesh.get_surface_count():
				for v: Vector3 in node.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]:
					if v.distance_to(palm) > IN_HAND:
						parts[v] = v.distance_to(palm)
						far = maxf(far, parts[v])
			assert_true(parts.size() >= 4, "%s: %d corners past the hand" % [a, parts.size()])
			# Every blow of the item's combo, not only the first.
			var combo: Array = ComboChain.chain(ComboChain.weapon_class(items[a], GameData.ITEMS))["clips"]
			var clips: Array = ["idle", "walk", "run"] + combo
			if not clips.has(ch.attack_clip_of(iid)):
				clips.append(ch.attack_clip_of(iid))
			if a in ["pick", "axe", "shovel"]:
				clips.append({ "pick": "mine", "axe": "chop", "shovel": "dig" }[a])
			for clip: String in clips:
				assert_true(player.has_animation(clip), "the rig has %s" % clip)
				var anim := player.get_animation(clip)
				var nearest := INF
				var leg := INF
				var moved := false
				var first := _clip_pose(skel, anim, 0.0, skel.find_bone("Hand_R"))
				for k in 25:
					var time := anim.length * k / 24.0
					var hand := _clip_pose(skel, anim, time, skel.find_bone("Hand_R"))
					moved = moved or not hand.is_equal_approx(first)
					var bones := {}
					for b: String in ["Hips", "Neck", "Leg_L", "Shin_L", "Foot_L", "Leg_R", "Shin_R", "Foot_R"]:
						bones[b] = _clip_pose(skel, anim, time, skel.find_bone(b)).origin
					var held := hand * node.transform
					for v: Vector3 in parts:
						var at := held * v
						nearest = minf(nearest, at.distance_to(Geometry3D.get_closest_point_to_segment(at, bones["Hips"], bones["Neck"])))
						if parts[v] < far * 0.6:
							continue
						for l: Array in LEGS:
							leg = minf(leg, at.distance_to(Geometry3D.get_closest_point_to_segment(at, bones[l[0]], bones[l[1]])))
				assert_true(moved or clip == "idle", "%s moves the hand" % clip)
				assert_true(nearest > BODY_RADIUS, "%s: the %s stays out of the body in %s (%.3f m)" % [g, a, clip, nearest])
				var need := LEG_RADIUS_BEHIND_SHIELD if a == "shield" and clip == "run" else LEG_RADIUS
				assert_true(leg > need, "%s: the %s's head stays out of the legs in %s (%.3f m)" % [g, a, clip, leg])
	ch.free()
