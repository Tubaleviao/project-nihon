extends "res://src/tests/test_support.gd"
## Phase 402 — the building ghost and its clicks through the PlayerSlice's own input, the hand a block box leaves alone, and
## the tutorial's shelter chapter: its steps, its checklist and the marker round the bed.

const PlayerSliceScript := preload("res://src/player/player_slice.gd")
const BuildPlacer := preload("res://src/player/build_placer.gd")
const BuildPieces := preload("res://src/terrain/build_pieces.gd")
const VoxelConsts := preload("res://src/terrain/voxel_consts.gd")
const ShelterRule := preload("res://src/world/shelter_rule.gd")
const ShelterGuide := preload("res://src/tutorial/shelter_guide.gd")
const TutorialWiring := preload("res://src/tutorial/tutorial_wiring.gd")
const TutorialSlice := preload("res://src/tutorial/tutorial_slice.gd")
const TutorialCard := preload("res://src/tutorial/tutorial_card.gd")
const TutorialState := preload("res://src/tutorial/tutorial_state.gd")
const Rules := preload("res://src/tutorial/tutorial_rules.gd")
const InputLabels := preload("res://src/ui/input_labels.gd")

const WOOD := "Thornwood"
const STATE_FILE := "user://test_build_ghost_tutorial.json"

func register() -> void:
	_run_test("build ghost: it follows the aim with the cells of the piece, tinted by the answer, and hides under a menu", _test_ghost)
	_run_test("build ghost: with no hammer in the hand it shows refused, with the hammer as its reason", _test_ghost_no_hammer)
	_run_test("build ghost: the shape is the cells' own box, with no face between two of them", _test_mesh)
	_run_test("build ghost: with a hammer a left or a middle click builds, N changes the piece and R turns it", _test_clicks)
	_run_test("build ghost: a block selected and no hammer, a left click still attacks, chops and picks up, and places nothing", _test_click_no_hammer)
	_run_test("build ghost: Shift + click still mines with a hammer in the hand", _test_shift_mines)
	_run_test("build ghost: a block box leaves the worn main hand in the hand; with none worn the block is held", _test_block_box_hand)
	_run_test("build ghost: the pieces, the line and the controls have words in both locales", _test_words)
	_run_test("tutorial shelter: hammer, block and wall steps complete on their own events and facts", _test_steps)
	_run_test("tutorial shelter: a saved finished shelter keeps its step and passes the new ones; an open one sees them", _test_saved)
	_run_test("tutorial shelter: the checklist is ShelterRule's for no walls to three, with and without a roof", _test_checklist)
	_run_test("tutorial shelter: a player's own wall is told from a hillside", _test_built_side)
	_run_test("tutorial shelter: the guide outlines the sides still open and the missing roof", _test_guide)

# --- rigs ---------------------------------------------------------------------------------------

class CreatureStub extends Node:
	func nearest_creature(_at: Variant, _range: float) -> String:
		return "wolf_1"

func _rig(held: String = "StoneHammer") -> Dictionary:
	var v := _make_voxel()
	v.is_authoritative = false   # requests are counted, not applied
	v._build.sink = {}
	var inv := InventorySlice.new()
	add_child(inv)
	inv.add_item("StoneHammer", 1)
	inv.add_item(WOOD, 20)
	var hand := _rig_hand(inv, held)
	v.inventory_slice = inv
	v.set_place_material(WOOD)
	var p := PlayerSliceScript.new()
	add_child(p)
	p.voxel_slice = v
	p.inventory_slice = inv
	p.spawn_at(Vector3(8.0, 3.0, 8.0))
	_look_at(p, Vector2i(20, 20))
	return { "v": v, "inv": inv, "hand": hand, "p": p }

func _free_rig(r: Dictionary) -> void:
	r["p"].free()
	r["v"].free()
	r["inv"].free()

## The pointer on the top of `tile`.
func _look_at(p: Node, tile: Vector2i) -> void:
	p._aimed_block_hit = true
	p._aimed_block_pos = Vector3((float(tile.x) + 0.5) * 0.5, 2.0, (float(tile.y) + 0.5) * 0.5)
	p._aimed_block_normal = Vector3.UP
	p._aimed_block_exact = WorldPos.from_scene(p._aimed_block_pos, Vector2i.ZERO)

func _button(index: MouseButton, shift: bool = false) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.button_index = index
	ev.pressed = true
	ev.shift_pressed = shift
	return ev

func _press(code: Key) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.pressed = true
	return ev

## Everything the player's clicks ask for while `body` runs, as `[what, ...]`.
func _asked(body: Callable) -> Array:
	var out: Array = []
	var links := [
		[GameBus.block_place_requested, func(_p: Vector3, _n: Vector3, pid: String, m: String, _e: Dictionary) -> void: out.append(["block", pid, m])],
		[GameBus.block_piece_requested, func(id: String, rot: int, at: Vector3, pid: String, _e: Dictionary) -> void: out.append(["piece", id, rot, at, pid])],
		[GameBus.combat_round_requested, func(a: String, d: String) -> void: out.append(["attack", a, d])],
		[GameBus.pickup_requested, func(id: String) -> void: out.append(["pickup", id])],
		[GameBus.work_start_requested, func(kind: String, tree: String, _p: Vector3, _n: Vector3, _e: Dictionary, _pid: String) -> void: out.append(["work", kind, tree])],
		[GameBus.block_cycle_material_requested, func() -> void: out.append(["cycle"])],
	]
	for l: Array in links:
		(l[0] as Signal).connect(l[1])
	body.call()
	for l: Array in links:
		(l[0] as Signal).disconnect(l[1])
	return out

# --- the ghost ------------------------------------------------------------------------------------

func _test_ghost() -> void:
	var r := _rig()
	var p: Node = r["p"]
	var pl: BuildPlacer = p._build_placer
	p._update_station_ghost()
	assert_true(pl.showing() and pl.ghost != null and pl.ghost.visible, "a block selected, a hammer in hand, a face aimed at: the ghost shows")
	assert_eq(pl.refusal, "", "placeable")
	assert_eq((pl.ghost.material_override as StandardMaterial3D).albedo_color, BuildPlacer.OK_TINT, "and green")
	assert_true(pl.ghost.global_position.is_equal_approx(Vector3(10.25, 2.0, 10.25)), "on the aimed tile (%s)" % pl.ghost.global_position)
	assert_true(p._station_label.text.contains(I18nScript.t("build.piece.block")), "the HUD line names the piece")
	p._unhandled_input(_press(KEY_N))
	p._update_station_ghost()
	assert_eq(BuildPieces.count(pl.answer["cells"]), 80, "a wall is eighty slabs")
	for part: String in [I18nScript.t("build.piece.wall"), InputLabels.key_name(BuildPlacer.PIECE_KEY), InputLabels.key_name(BuildPlacer.TURN_KEY), "10", "20"]:
		assert_true(p._station_label.text.contains(part), "the line gives the piece, both keys, the cost and the pack: %s in %s" % [part, p._station_label.text])
	_look_at(p, Vector2i(24, 20))
	p._update_station_ghost()
	assert_true(pl.ghost.global_position.is_equal_approx(Vector3(12.25, 2.0, 10.25)), "it follows the aim")
	r["inv"].drop_item(WOOD, 15)
	p._update_station_ghost()
	assert_eq(pl.refusal, "not_enough_blocks", "the pack runs short: refused at once")
	assert_eq((pl.ghost.material_override as StandardMaterial3D).albedo_color, BuildPlacer.REFUSED_TINT, "and red")
	assert_true(p._station_label.text.contains(I18nScript.t("structure.refused.not_enough_blocks")), "with the reason in the line")
	p.pause_hold = true
	p._update_station_ghost()
	assert_false(pl.ghost.visible, "hidden under a menu")
	assert_eq(p._station_label.text, "", "with its line")
	p.pause_hold = false
	p._world_input_frozen = true
	p._update_station_ghost()
	assert_false(pl.ghost.visible, "and on the loading freeze")
	p._world_input_frozen = false
	p._aimed_block_hit = false
	p._update_station_ghost()
	assert_false(pl.showing(), "nothing aimed at: no ghost")
	_look_at(p, Vector2i(24, 20))
	r["v"].set_place_material("")
	p._update_station_ghost()
	assert_false(pl.showing(), "no block selected: no ghost")
	_free_rig(r)

func _test_ghost_no_hammer() -> void:
	var r := _rig("StoneAxe")
	var p: Node = r["p"]
	p._update_station_ghost()
	assert_true(p._build_placer.ghost.visible, "the ghost shows")
	assert_eq(p._build_placer.refusal, "build_required", "refused for the hammer")
	assert_eq((p._build_placer.ghost.material_override as StandardMaterial3D).albedo_color, BuildPlacer.REFUSED_TINT, "red")
	assert_true(p._station_label.text.contains(I18nScript.t("structure.refused.build_required")), "and the line says a hammer is needed")
	_free_rig(r)

func _test_mesh() -> void:
	var flat := func(_t: Vector2i) -> Array: return [{ "bottom": -96.0, "top": 2.0, "material": "" }]
	for id: String in BuildPieces.ids():
		var spans: Array = BuildPieces.spans(BuildPieces.piece(id), Vector2i(7, 9), 16, 0, flat)["spans"]
		var mesh := BuildPlacer.mesh_of(BuildPlacer.local_boxes(spans, Vector2i(7, 9), 16))
		var want := AABB()
		var first := true
		for sp: Array in spans:
			var lo := Vector3(float((sp[0] as Vector2i).x - 7) * 0.5 - 0.25, float(int(sp[1]) - 16) * 0.125, float((sp[0] as Vector2i).y - 9) * 0.5 - 0.25)
			var box := AABB(lo, Vector3(0.5, float(sp[2]) * 0.125, 0.5))
			want = box if first else want.merge(box)
			first = false
		var got := mesh.get_aabb().grow(-BuildPlacer.SKIN)
		assert_true(got.position.distance_to(want.position) < 0.001 and got.size.distance_to(want.size) < 0.001, "%s: the shape is its cells' box (%s, %s)" % [id, got, want])
	# Two columns side by side: ten faces, not twelve.
	var pair := BuildPlacer.mesh_of([[Vector2i(0, 0), 0, 4], [Vector2i(1, 0), 0, 4]])
	assert_eq(pair.surface_get_array_len(0), 10 * 6, "the two faces between them are left out")

# --- the clicks -------------------------------------------------------------------------------------

func _test_clicks() -> void:
	var r := _rig()
	var p: Node = r["p"]
	var creatures := CreatureStub.new()
	add_child(creatures)
	p.creature_slice = creatures
	var mode: String = p._work_hold.shovel_mode.mode
	p._update_station_ghost()
	var got := _asked(func() -> void: p._unhandled_input(_button(MOUSE_BUTTON_LEFT)))
	assert_eq(got, [["block", "", ""]], "a left click places the slab the ghost shows, and does nothing else")
	assert_eq(_asked(func() -> void: p._unhandled_input(_button(MOUSE_BUTTON_MIDDLE))), [["block", "", ""]], "so does a middle click")
	got = _asked(func() -> void:
		p._work_hold.shovel_mode._unhandled_input(_press(KEY_N))   # the tree gives the key to the mode label first
		p._unhandled_input(_press(KEY_N))
		p._unhandled_input(_press(KEY_R)))
	assert_eq(got, [], "N and R ask for nothing")
	assert_eq([p._build_placer.piece, p._build_placer.rotation], ["wall", 1], "N picks the wall, R turns it")
	assert_eq(p._work_hold.shovel_mode.mode, mode, "and the shovel's mode stays")
	_look_at(p, Vector2i(24, 20))   # the slabs above were predicted where they were clicked
	got = _asked(func() -> void:
		p._unhandled_input(_button(MOUSE_BUTTON_LEFT))
		p._unhandled_input(_button(MOUSE_BUTTON_MIDDLE)))
	assert_eq(got.size(), 2, "one request a click")
	assert_eq(got[0], ["piece", "wall", 1, Vector3(12.25, 2.0, 10.25), ""], "a piece, its turn and its anchor")
	for i in 4:
		p._unhandled_input(_press(KEY_N))
	assert_eq(p._build_placer.piece, "block", "N comes round to the slab")
	r["hand"]["item"] = "StoneShovel"
	assert_eq(_asked(func() -> void: p._unhandled_input(_press(KEY_R))), [["cycle"]], "with no hammer in the hand R cycles the block, as before")
	p._unhandled_input(_press(KEY_N))
	assert_eq(p._build_placer.piece, "block", "and N is the shovel's")
	_free_rig(r)
	creatures.free()

func _test_click_no_hammer() -> void:
	var r := _rig("StoneAxe")
	var p: Node = r["p"]
	var creatures := CreatureStub.new()
	add_child(creatures)
	p.creature_slice = creatures
	p._update_station_ghost()
	assert_eq(_asked(func() -> void: p._unhandled_input(_button(MOUSE_BUTTON_LEFT))), [["attack", "player", "wolf_1"]], "a left click attacks")
	p._aimed_tree_id = "tree_1"
	var got := _asked(func() -> void: p._unhandled_input(_button(MOUSE_BUTTON_LEFT)))
	assert_eq(got, [["work", "tree", "tree_1"]], "with a tree under the pointer it chops")
	p._work_hold.release()
	p._aimed_tree_id = ""
	p._aimed_pickup_id = "drop_1"
	assert_eq(_asked(func() -> void: p._unhandled_input(_button(MOUSE_BUTTON_LEFT))), [["pickup", "drop_1"]], "with a drop it picks up")
	r["hand"]["item"] = ""
	assert_eq(_asked(func() -> void: p._unhandled_input(_button(MOUSE_BUTTON_LEFT))), [["attack", "player", "wolf_1"]], "bare-handed too")
	_free_rig(r)
	creatures.free()

func _test_shift_mines() -> void:
	var r := _rig()
	var p: Node = r["p"]
	p._update_station_ghost()
	assert_eq(_asked(func() -> void: p._unhandled_input(_button(MOUSE_BUTTON_LEFT, true))), [["work", "block", ""]], "Shift + click starts the dig")
	p._work_hold.release()
	_free_rig(r)

# --- the hand ----------------------------------------------------------------------------------------

func _test_block_box_hand() -> void:
	var gr: Node = (load("res://src/core/game_root.gd") as GDScript).new()
	gr._registry = PlayerRegistry.new()
	gr._registry.local_player_id = "host"
	gr._registry.ensure_player("p1")
	gr._voxel = _make_voxel()
	var inv: Node = gr._registry.get_inventory("p1")
	gr._held_item_wiring.wire(gr)
	inv.add_item("StoneHammer", 1)
	inv.add_item("StoneAxe", 1)
	inv.add_item(WOOD, 4)
	var w: Object = gr._held_item_wiring
	GameBus.held_item_intent.emit(WOOD, "p1")
	assert_eq(w.hand_of("p1"), WOOD, "no main hand worn: the block is in the hand")
	assert_eq(str(gr._voxel._edit._place.selected_block.call("p1")), WOOD, "and the host knows what the player builds with")
	gr._registry.record_equipment("p1", { "MainHand": "StoneHammer" })
	GameBus.held_item_intent.emit("StoneHammer", "p1")
	GameBus.held_item_intent.emit(WOOD, "p1")
	assert_eq(w.hand_of("p1"), "StoneHammer", "a worn hammer stays in the hand under a block box")
	assert_eq(str(inv.held_for_work("build")), "StoneHammer", "so the host lets it build")
	gr._registry.record_equipment("p1", { "MainHand": "StoneAxe" })
	GameBus.held_item_intent.emit(WOOD, "p1")
	assert_eq(str(inv.held_for_work("fell")), "StoneAxe", "an axe still chops")
	assert_eq(str(inv.held_for_work("build")), "", "and does not build")
	inv.drop_item("StoneAxe", 1)
	w._recheck("p1")
	assert_eq(w.hand_of("p1"), WOOD, "the axe gone from the pack: the block is held")
	GameBus.held_item_intent.emit("StoneHammer", "p1")
	assert_eq(w.block_of("p1"), "", "any other box selects no block")
	GameBus.held_item_intent.emit("NotABlock", "p1")
	assert_eq(w.block_of("p1"), "", "nor does an unknown id")
	w.unwire()
	gr._voxel.free()
	gr._registry.free()
	gr.free()

# --- the words ---------------------------------------------------------------------------------------

func _test_words() -> void:
	var catalog: Dictionary = I18nScript.parse_csv("res://locale/ui.csv")["catalog"]
	var keys: Array = ["hud.build_place", "tutorial.shelter.walls", "tutorial.shelter.roof_missing", "tutorial.shelter.roof_done", "tutorial.shelter.no_bed", "tutorial.shelter.bed"]
	for id: String in BuildPieces.ids():
		keys.append("build.piece." + id)
	for locale: String in ["en", "pt_BR"]:
		for key: String in keys:
			assert_true(str(catalog[locale].get(key, "")) != "", "%s has words in %s" % [key, locale])
	assert_false(str(catalog["en"]["tutorial.craft_planks.body"]).contains("almost everything"), "the planks card no longer says planks build everything")
	assert_false(str(catalog["pt_BR"]["tutorial.craft_planks.body"]).contains("quase tudo"), "nor in Portuguese")
	var by_action := {}
	for row: Dictionary in InputLabels.controls_rows():
		by_action[str(row["action"])] = row
	assert_eq(str(by_action["build_piece"]["keys"]), InputLabels.key_name(BuildPlacer.PIECE_KEY), "the `?` window names the piece key")
	assert_eq(str(by_action["build_turn"]["keys"]), InputLabels.key_name(BuildPlacer.TURN_KEY), "and the turn key")
	assert_eq(int(by_action["build"]["mouse"]), MOUSE_BUTTON_LEFT, "and the click that builds")
	for id: String in ["place_wall", "build_shelter"]:
		var body := TutorialCard.body_text(_step(id))
		assert_true(body.contains(InputLabels.key_name(BuildPlacer.PIECE_KEY)) and not body.contains("{"), "the %s card names the player's key (%s)" % [id, body])

# --- the tutorial --------------------------------------------------------------------------------------

func _step(id: String) -> Dictionary:
	for s: Dictionary in Rules.steps():
		if str(s["id"]) == id:
			return s
	return {}

const CHAIN := ["hold_hammer", "select_block", "place_wall", "build_shelter"]

## Every step before the shelter's own done.
func _before() -> Array:
	var out: Array = []
	for s: Dictionary in Rules.steps():
		if str(s["id"]) == CHAIN[0]:
			break
		out.append(str(s["id"]))
	return out

func _tutorial(done: Array) -> TutorialSlice:
	var t := TutorialSlice.new()
	t.path = STATE_FILE
	TutorialState.save_state({ "enabled": true, "done": done, "dismissed": [] }, STATE_FILE)
	add_child(t)
	t.load_saved()
	return t

func _test_steps() -> void:
	var t := _tutorial(_before())
	assert_eq(str(t.current_step()["id"]), "hold_hammer", "with the hammer made, the next thing is to hold it")
	assert_eq(t.note_event("tool_held", { "work": "fell" }), "", "an axe is no hammer")
	for e: Array in [["tool_held", { "work": "build" }], ["block_selected", {}], ["piece_placed", { "pieceKind": "wall" }], ["shelter_complete", {}]]:
		var at := str(t.current_step()["id"])
		assert_eq(t.note_event(e[0], e[1]), at, "%s completes %s and nothing before it" % [e[0], at])
	assert_true(t.is_done("build_shelter"), "the chapter ends with the shelter")
	assert_eq(BuildPieces.kind_of("doorway"), "wall", "a doorway is a wall")
	assert_false(Rules.event_completes(_step("place_wall"), "piece_placed", { "pieceKind": "floor" }), "a floor is not")
	t.free()
	# What the player already has passes the steps silently, one after the other.
	var facts := { "works": ["build"], "block": true, "pieces": ["wall"], "shelter": false }
	var state := { "enabled": true, "done": _before(), "dismissed": [] }
	assert_eq(Rules.met_ids(state, facts), CHAIN.slice(0, 3), "a hammer in hand, logs selected and a wall by the bed pass three steps")
	facts["block"] = false
	assert_eq(Rules.met_ids(state, facts), ["hold_hammer"], "and stop at the first one not met")

func _test_saved() -> void:
	var done := _before() + ["build_shelter"]
	var t := _tutorial(done)
	for id: String in CHAIN:
		assert_true(t.is_done(id), "%s: a finished shelter is behind the player" % id)
	assert_false(CHAIN.has(str(t.current_step()["id"])), "and none of its steps comes up")
	t.free()
	t = _tutorial(_before())
	assert_eq(str(t.current_step()["id"]), "hold_hammer", "a player whose shelter was open sees the new steps first")
	assert_false(t.is_done("hold_hammer"), "none passed for them")
	t.free()
	var skipped := { "enabled": true, "done": ["build_shelter"], "dismissed": ["select_block"] }
	assert_false(Rules.implied_ids(skipped).has("select_block"), "a dismissed step stays dismissed")
	assert_eq(Rules.implied_ids({ "done": [], "dismissed": [] }), [], "a new player has nothing behind them")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(STATE_FILE))

## Ground at 2 m with `walls` of the four sides walled 1.5 m from tile (10, 10) and, with `roof`, a slab over it.
func _room(walls: int, roof: bool, material: String = WOOD) -> Callable:
	var solid := {}
	for i in walls:
		var dir: Vector2i = ShelterRule.SIDES[i]
		for a in range(-2, 2):
			solid[Vector2i(10, 10) + dir * 3 + Vector2i(-dir.y, dir.x) * a] = [2.0, 4.5]
	if roof:
		solid[Vector2i(10, 10)] = [4.5, 4.625]
	return func(t: Vector2i) -> Array:
		var runs := [{ "bottom": -96.0, "top": 2.0, "material": "" }]
		if solid.has(t):
			runs.append({ "bottom": solid[t][0], "top": solid[t][1], "material": material })
		return runs

func _test_checklist() -> void:
	var bed := Vector3(5.25, 2.0, 5.25)
	for roof: bool in [false, true]:
		for walls in 5:
			var runs := _room(walls, roof)
			var list := ShelterRule.checklist(bed, runs)
			var r := ShelterRule.rules()
			assert_eq([list["walls"], list["roof"]], [mini(ShelterRule.closed_sides(bed, runs, r), 3), ShelterRule.has_roof(bed, runs, r)], "%d walls, roof %s: what the rule counts" % [walls, roof])
			assert_eq([list["walls"], list["roof"], (list["open"] as Array).size()], [mini(walls, 3), roof, 4 - walls], "as built")
			assert_eq(int(list["walls"]) >= int(list["need"]) and bool(list["roof"]), ShelterRule.is_sheltered(bed, runs), "and it is complete exactly when the bed is sheltered")
			var text := TutorialWiring.checklist_lines(list)
			assert_true(text.contains(I18nScript.t("tutorial.shelter.walls", [str(mini(walls, 3)), "3"])), "the card counts the walls: %s" % text)
			assert_true(text.contains(I18nScript.t("tutorial.shelter.roof_done" if roof else "tutorial.shelter.roof_missing")), "and names the roof")
	# The card shows the list under the shelter step alone, live.
	var t := _tutorial(_before() + CHAIN.slice(0, 3))
	var card := TutorialCard.new()
	add_child(card)
	var built := { "walls": 1 }
	card.checklist = func(id: String) -> String: return TutorialWiring.checklist_lines(ShelterRule.checklist(bed, _room(built["walls"], false))) if id == "build_shelter" else ""
	card.bind(t)
	assert_true(card._body.text.contains(I18nScript.t("tutorial.shelter.walls", ["1", "3"])), "one wall on the card")
	built["walls"] = 2
	card.refresh()
	assert_true(card._body.text.contains(I18nScript.t("tutorial.shelter.walls", ["2", "3"])), "then two")
	card.free()
	t.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(STATE_FILE))

func _test_built_side() -> void:
	var bed := Vector3(5.25, 2.0, 5.25)
	var dir: Vector2i = ShelterRule.SIDES[0]
	for row: Array in [[WOOD, true], ["", false]]:
		var runs := _room(1, false, row[0])
		assert_true(ShelterRule.is_side_closed(bed, runs, ShelterRule.rules(), dir), "the side is closed either way")
		assert_eq(ShelterRule.is_side_closed(bed, runs, ShelterRule.rules(), dir, true), row[1], "but only a block a player placed is their wall")

func _test_guide() -> void:
	var g := ShelterGuide.new()
	add_child(g)
	var bed := { "chunk": Vector2i(0, 0), "local": Vector3(5.25, 2.0, 5.25) }
	var at := Vector3(5.25, 2.0, 5.25)
	g.show_for(bed, ShelterRule.checklist(at, _room(2, false)))
	assert_eq(g.open, [ShelterRule.SIDES[2], ShelterRule.SIDES[3]], "the two open sides are outlined")
	assert_false(g.roof, "and the roof")
	var tall := g._lines.mesh.get_aabb()
	assert_true(tall.size.z > 2.5 and tall.end.y >= ShelterGuide.POLE_M, "round the bed, under a pole that shows from afar")
	g.show_for(bed, ShelterRule.checklist(at, _room(3, true)))
	assert_eq([g.open, g.roof], [[], true], "with three walls the last side is not asked for")
	assert_true(g._lines.mesh.get_aabb().size.x < 0.2, "and only the pole is left")
	g.follow({ "chunk": Vector2i(0, 0), "local": Vector3(8.25, 3.0, 9.25) }, Vector3(100.0, 3.0, 50.0))
	assert_true(g.position.is_equal_approx(Vector3(97.0, 2.0, 46.0)), "it stands at the bed whatever the scene's origin")
	g.free()
