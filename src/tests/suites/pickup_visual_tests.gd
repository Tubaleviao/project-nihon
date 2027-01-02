extends "res://src/tests/test_support.gd"
## Phase 403 — dropped items look like what they are, and E picks them up: the model each drop is drawn with, its size and
## seat, the fallback card, the marker, the shared multimeshes, and the interact key's target, prompt and request.

const HoldablesData := preload("res://src/inventory/holdables.gd")
const PickupVisuals := preload("res://src/loot/pickup_visuals.gd")
const LootWiring := preload("res://src/loot/loot_wiring.gd")
const InteractInput := preload("res://src/player/interact_input.gd")
const InteractTarget := preload("res://src/player/interact_target.gd")
const NewcomerGrounds := preload("res://src/world/newcomer_grounds.gd")
const GameRootScript := preload("res://src/core/game_root.gd")

func register() -> void:
	_run_test("pickup look: every droppable id has a placeholder model at its key, listed in the manifest", _test_models_exist)
	_run_test("pickup look: a drop is drawn with its own item's model, and unlike things share none", _test_own_model)
	_run_test("pickup look: a drop with no model is its icon on an upright card, never a box", _test_card)
	_run_test("pickup look: every drop is inside the size limits and its lowest point is on the ground", _test_size_and_seat)
	_run_test("pickup look: the turn comes from the pickup id, so every machine draws the same", _test_turn)
	_run_test("pickup look: many drops of one type share one multimesh, and the marker stops at its distance", _test_shared_nodes)
	_run_test("pickup look: a drop follows the ground under it, and a drop under a roof stays on the floor", _test_ground)
	_run_test("pickup look: a rebase moves the drawn drops and their click bodies together", _test_rebase)
	_run_test("pickup look: a server and a headless boot build no node for a drop", _test_no_nodes)
	_run_test("pickup key: a drop in reach is E's target, named with its count; out of reach it is not", _test_target_and_prompt)
	_run_test("pickup key: E sends one request for the targeted drop, and Shift and Ctrl none", _test_one_request)
	_run_test("pickup key: two drops in reach go one per press, the one nearest the centre first", _test_two_drops)
	_run_test("pickup key: a full pack keeps the drop on the ground and says so", _test_full_pack)

func _loot() -> LootSlice:
	var l := LootSlice.new()
	add_child(l)
	return l

func _test_models_exist() -> void:
	var ids := HoldablesData.ids()
	assert_true(ids.size() > 140, "the audit covers items, materials and harvest outputs (%d)" % ids.size())
	var missing: Array = []
	for id: String in ids:
		var key := AssetOverlay.item_model_key(id)
		if not AssetOverlay.has_key("meshes", key) or not FileAccess.file_exists("res://assets/" + key):
			missing.append(id)
	assert_eq(missing, [], "no droppable id is without a placeholder model")

func _test_own_model() -> void:
	var l := _loot()
	for id: String in HoldablesData.ids():
		l.spawn_pickup(id, 1, Vector3.ZERO)
	l.visuals.flush()
	var drawn := l.visuals.drawn()
	var wrong: Array = []
	for id: String in HoldablesData.ids():
		var mm: MultiMesh = drawn.get(id, null)
		if mm == null or mm.mesh != PickupVisuals.model_of(id) or mm.mesh is BoxMesh or mm.instance_count != 1:
			wrong.append(id)
	assert_eq(wrong, [], "each drop is drawn once, with its own model")
	var kinds := ["Branch", "Thornwood", "LooseStone", "FerriteIngot", "FerriteShortSword", "Chest", "Soil", "Ferrite", "bison_meat", "bison_hide"]
	for i in kinds.size():
		for j in range(i + 1, kinds.size()):
			var a := PickupVisuals.model_of(kinds[i])
			var b := PickupVisuals.model_of(kinds[j])
			assert_true(a != b and a.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] != b.surface_get_arrays(0)[Mesh.ARRAY_VERTEX],
				"%s and %s are not one mesh" % [kinds[i], kinds[j]])
	l.free()

func _test_card() -> void:
	var ghost := "NoSuchItem403"
	assert_true(PickupVisuals.model_of(ghost) == null, "an id with no key has no model")
	var card := PickupVisuals.mesh_of(ghost)
	assert_true(card is QuadMesh and not card is BoxMesh, "it is drawn as a card")
	# An item whose model is gone keeps its icon: the cached model is taken away for the test.
	var kept: Mesh = PickupVisuals.model_of("Ferrite")
	PickupVisuals._meshes["Ferrite"] = null
	var ferrite := PickupVisuals.mesh_of("Ferrite")
	var mat := (ferrite as QuadMesh).material as StandardMaterial3D
	assert_true(ferrite is QuadMesh and mat.albedo_texture != null, "with the item's icon on it")
	assert_eq(mat.billboard_mode, BaseMaterial3D.BILLBOARD_FIXED_Y, "upright, turned to the camera")
	var bb := PickupVisuals.bounds_of("p", "Ferrite")
	assert_true(absf(bb.position.y) < 0.001 and bb.size.y > 0.4, "standing on the ground")
	PickupVisuals._meshes["Ferrite"] = kept

func _test_size_and_seat() -> void:
	var bad: Array = []
	for id: String in HoldablesData.ids():
		for pid: String in ["pickup_0", "pickup_17"]:
			var mesh := PickupVisuals.mesh_of(id)
			var size := mesh.get_aabb().size * PickupVisuals.fit_scale(mesh.get_aabb())
			var longest := maxf(size.x, maxf(size.y, size.z))
			if longest < PickupVisuals.MIN_SIZE_M - 0.001 or longest > PickupVisuals.MAX_SIZE_M + 0.001:
				bad.append("%s is %.2f m" % [id, longest])
			# The seat is read from the vertices themselves, not from the bounds the code seats by.
			var at := PickupVisuals.look_of(pid, id)
			var low := INF
			for s in mesh.get_surface_count():
				for v: Vector3 in mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]:
					low = minf(low, (at * v).y)
			if absf(low) > 0.002:
				bad.append("%s lies %.3f m off the ground" % [id, low])
	assert_eq(bad, [], "sizes and seats")
	# A tall thin thing lies down, a chest stands.
	assert_true(PickupVisuals.bounds_of("p", "FerriteShortSword").size.y < 0.15, "a sword lies flat")
	assert_true(PickupVisuals.bounds_of("p", "Chest").size.y > 0.4, "a chest stands")
	assert_true(PickupVisuals.fit_scale(PickupVisuals.model_of("Lockpick").get_aabb()) > 1.0, "a lockpick is drawn larger")
	assert_true(PickupVisuals.fit_scale(PickupVisuals.model_of("Forge").get_aabb()) < 1.0, "a forge smaller")

func _test_turn() -> void:
	assert_eq(PickupVisuals.look_of("pickup_4", "Branch"), PickupVisuals.look_of("pickup_4", "Branch"), "the same id, the same turn")
	var turns := {}
	for i in 12:
		turns[snappedf(PickupVisuals.yaw_of("pickup_%d" % i), 0.01)] = true
	assert_true(turns.size() >= 10, "and different ids turn differently (%d of 12)" % turns.size())

func _test_shared_nodes() -> void:
	var l := _loot()
	for i in 40:
		l.spawn_pickup("Thornwood", 1, Vector3(float(i % 8), 0.0, float(i / 8)))
	l.spawn_pickup("Ferrite", 3, Vector3(20, 0, 0))
	l.visuals.flush()
	var meshes := l.visuals.find_children("*", "MultiMeshInstance3D", false, false)
	assert_eq(meshes.size(), 3, "forty logs, an ore and the markers are three nodes")
	assert_eq(l.visuals.drawn()["Thornwood"].instance_count, 40, "every log is an instance")
	assert_eq(l.visuals._marker.multimesh.instance_count, 41, "every drop has its marker")
	var mat := PickupVisuals.marker_mesh().surface_get_material(0) as ShaderMaterial
	assert_eq(float(mat.get_shader_parameter("end_m")), PickupVisuals.MARKER_END_M, "which stops at a fixed distance")
	assert_true(mat.shader.code.contains("if (d >= end_m)"), "past it an instance collapses")
	for id: String in l.ids():
		l.consume_pickup(id)
	l.visuals.flush()
	assert_eq(l.visuals.drawn().size(), 0, "nothing is drawn once they are taken")
	assert_true(l.visuals._marker == null, "nor marked")
	l.free()

func _test_ground() -> void:
	var l := _loot()
	var level := [10.0]
	l.ground_fn = func(_at: Vector3) -> float: return level[0]
	var id := l.spawn_pickup("Branch", 1, Vector3(2.0, 10.6, 3.0))
	assert_eq(l.visuals.spot_of(id), Vector3(2.0, 10.0, 3.0), "a drop at the hands lies on the ground")
	assert_true(absf((l._pickups[id]["body"] as Node3D).position.y - 10.0) < 0.001, "and so does the body a click finds")
	level[0] = 8.5
	l.visuals._process(PickupVisuals.RESEAT_S + 0.01)
	assert_eq(l.visuals.spot_of(id).y, 8.5, "dug away, it goes down with the ground")
	assert_true(absf((l._pickups[id]["body"] as Node3D).position.y - 8.5) < 0.001, "the click body too")
	level[0] = NAN
	var loose := l.spawn_pickup("Branch", 1, Vector3(0.0, 4.0, 0.0))
	assert_eq(l.visuals.spot_of(loose).y, 4.0, "with no ground loaded it lies at its own height")
	l.free()
	# Which solid the drop lies on.
	var runs := [{ "bottom": 0.0, "top": 10.0 }, { "bottom": 12.5, "top": 12.625 }]
	assert_eq(LootWiring.solid_under(runs, 10.6), 10.0, "under a roof: the floor")
	assert_eq(LootWiring.solid_under(runs, 13.0), 12.625, "on the roof: the roof")
	assert_eq(LootWiring.solid_under(runs, 9.4), 10.0, "a step into a slope: up on it")
	assert_true(is_nan(LootWiring.solid_under(runs, 3.0)), "deep inside solid ground there is none")
	assert_true(is_nan(LootWiring.solid_under([], 3.0)), "nor where nothing is loaded")

func _test_rebase() -> void:
	var l := _loot()
	var id := l.spawn_pickup("Ferrite", 1, Vector3(40.0, 5.0, -8.0))
	l.visuals.flush()
	var before: Vector3 = l.visuals.scene_transform(id).origin
	var shift := Vector3(-3008.0, 0.0, 64.0)
	l.shift_scene(shift)
	var after: Vector3 = l.visuals.scene_transform(id).origin
	assert_true(after.distance_to(before + shift) < 0.001, "the drawn drop moves by the shift")
	assert_true((l._pickups[id]["body"] as Node3D).position.distance_to(Vector3(40.0, 5.0, -8.0) + shift) < 0.001, "with its click body")
	assert_eq(l.get_pickup(id)["position"], Vector3(40.0, 5.0, -8.0), "and its world position stays")
	l.free()

func _test_no_nodes() -> void:
	var l := _loot()
	l.render_visuals = false
	var id := l.spawn_pickup("Ferrite", 2, Vector3(1, 0, 0))
	l.apply_view({ "id": "v1", "item_id": "Branch", "quantity": 1, "position": Vector3.ZERO })
	assert_eq(l.get_child_count(), 0, "no node is built")
	assert_true(l.visuals == null, "and nothing draws")
	assert_eq(l.pickups_in_reach(Vector3.ZERO, 3.0).size(), 2, "the drops are there all the same")
	l.shift_scene(Vector3(10, 0, 0))
	assert_false(l.consume_pickup(id).is_empty(), "and can be taken")
	l.remove_view("v1")
	assert_eq(l.ids(), [], "and withdrawn")
	l.free()
	var src := FileAccess.get_file_as_string("res://src/core/game_root.gd")
	assert_true(src.contains("_loot.render_visuals = not _is_server and DisplayServer.get_name() != \"headless\""), "the boot sets it so on a server and on a headless boot")

# --- the interact key --------------------------------------------------------

func _aim_rig() -> Dictionary:
	var ps := PlayerSlice.new()
	var stations := StationSlice.new()
	var cam := Camera3D.new()
	add_child(cam)
	cam.position = Vector3(0.0, 1.5, 4.0)
	ps.station_slice = stations
	ps._camera = cam
	var l := _loot()
	ps._interact.pickups_near = l.pickups_in_reach
	ps._interact.attach(cam)
	return { "ps": ps, "stations": stations, "cam": cam, "loot": l }

func _free_aim(r: Dictionary) -> void:
	for k: String in ["cam", "stations", "ps", "loot"]:
		r[k].free()

func _press(ps: Node, shift := false, ctrl := false) -> Array:
	var asked: Array = []
	var on := func(id: String) -> void: asked.append(id)
	GameBus.pickup_requested.connect(on)
	var e := InputEventKey.new()
	e.pressed = true
	e.keycode = KEY_E
	e.shift_pressed = shift
	e.ctrl_pressed = ctrl
	ps._interact.handle(e, true)
	GameBus.pickup_requested.disconnect(on)
	return asked

func _test_target_and_prompt() -> void:
	var r := _aim_rig()
	var ps: Node = r["ps"]
	var l: LootSlice = r["loot"]
	var reach := float(NewcomerGrounds.rule()["pickReachMetres"])
	var far := l.spawn_pickup("Thornwood", 3, Vector3(reach + 0.2, 0.0, 0.0))
	ps._interact.refresh(ps, null, true)
	assert_eq(ps._interact.target, {}, "a drop past the loose items' reach is no target")
	assert_false(ps._interact._prompt.visible, "and has no prompt")
	l.consume_pickup(far)
	l.spawn_pickup("Thornwood", 3, Vector3(1.0, 0.0, 0.0))
	ps._interact.refresh(ps, null, true)
	assert_eq(str(ps._interact.target.get("kind", "")), "pickup", "in reach it is E's target")
	assert_true(ps._interact._prompt.visible, "with a prompt")
	var old := TranslationServer.get_locale()
	for loc: String in ["en", "pt_BR"]:
		TranslationServer.set_locale(loc)
		var text := InteractInput.prompt_text(ps._interact.target)
		assert_true(text.begins_with("[E]\n") and text.contains(I18nScript.content("item", "Thornwood")) and text.contains("×3"),
			"%s: the prompt names the key, the item and the count (%s)" % [loc, text])
		var one := InteractInput.prompt_text(InteractTarget.gather(Vector3.ZERO, [], [], [], [], [{ "id": "p", "pos": Vector3.ZERO, "item_id": "Ferrite", "quantity": 1 }])[0])
		assert_true(one.contains(I18nScript.content("item", "Ferrite")) and not one.contains("×"), "%s: one item has no count (%s)" % [loc, one])
	TranslationServer.set_locale(old)
	_free_aim(r)

func _test_one_request() -> void:
	var r := _aim_rig()
	var ps: Node = r["ps"]
	var id: String = r["loot"].spawn_pickup("Ferrite", 1, Vector3(1.0, 0.0, 0.0))
	ps._interact.refresh(ps, null, true)
	assert_eq(_press(ps, true), [], "Shift + E is not a pick-up")
	assert_eq(_press(ps, false, true), [], "nor Ctrl + E")
	assert_eq(_press(ps), [id], "E asks for the targeted drop")
	assert_eq(_press(ps), [], "a second press before the answer does not ask again")
	ps._interact.refresh(ps, null, true)
	assert_eq(ps._interact.target, {}, "while the host answers it is no target")
	ps._interact._asked[id] = Time.get_ticks_msec() - InteractInput.ASKED_MS - 1
	ps._interact.refresh(ps, null, true)
	assert_eq(_press(ps), [id], "a refused one can be asked for again")
	_free_aim(r)

func _test_two_drops() -> void:
	var r := _aim_rig()
	var ps: Node = r["ps"]
	var side: String = r["loot"].spawn_pickup("Ferrite", 1, Vector3(2.2, 0.0, 0.0))
	var middle: String = r["loot"].spawn_pickup("Branch", 1, Vector3(0.2, 1.0, 0.0))
	ps._interact.refresh(ps, null, true)
	assert_eq(_press(ps), [middle], "the first press takes the one nearest the centre")
	ps._interact.refresh(ps, null, true)
	assert_eq(_press(ps), [side], "the next press the other")
	_free_aim(r)

func _test_full_pack() -> void:
	var r := _aim_rig()
	var l: LootSlice = r["loot"]
	var inv := InventorySlice.new()
	add_child(inv)
	inv.loot_slice = l
	inv._max_slots = 0
	var id := l.spawn_pickup("Ferrite", 2, Vector3(1.0, 0.0, 0.0))
	var told: Array = []
	var on := func() -> void: told.append("full")
	GameBus.inventory_full.connect(on)
	r["ps"]._interact.refresh(r["ps"], null, true)
	_press(r["ps"])
	GameBus.inventory_full.disconnect(on)
	assert_eq(told, ["full"], "the player is told the pack is full")
	assert_false(l.get_pickup(id).is_empty(), "and the item stays on the ground")
	inv.free()
	_free_aim(r)
