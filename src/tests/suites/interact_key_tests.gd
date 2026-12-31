extends "res://src/tests/test_support.gd"
## Phase 279/311 — interacting is the `interact` input action (E), the equipment toggle is `toggle_equipment` (T). The
## handlers read the action, not a keycode, and still ignore Alt+letter window shortcuts and focused text fields.

const InteractTarget := preload("res://src/player/interact_target.gd")
const InteractInput := preload("res://src/player/interact_input.gd")
const ChestSlice := preload("res://src/world/chest_slice.gd")
const InputLabels := preload("res://src/ui/input_labels.gd")
const HotbarScript := preload("res://src/ui/hotbar.gd")


func register() -> void:
	_run_test("interact key: E with a pickup in reach emits the pick-up intent; T emits the equipment toggle", _test_e_picks_t_toggles)
	_run_test("interact key: E in a focused text field neither picks up nor toggles equipment", _test_focused_field)
	_run_test("interact key: Alt+E opens the inventory and does not pick up", _test_alt_e_inventory)
	_run_test("interact key: no KEY_E / KEY_T / KEY_U literal in the handlers; labels of interact and toggle_equipment are E and T", _test_audit_and_labels)
	_run_test("interact key: the target is the interactable nearest the screen centre in line of sight; E acts on it alone", _test_target_nearest_the_centre)
	_run_test("interact key: Shift+E picks a lock, Ctrl+E hits it, E uses it", _test_shift_ctrl_on_lock)
	_run_test("interact key: the host takes the chest the client names when it is in reach", _test_host_takes_the_named_lock)
	_run_test("interact key: E at a carcass sends one harvest intent, X sends none, Z still carries (Phase 371)", _test_e_skins)
	_run_test("interact key: a pickup nearer the aim takes E from a carcass; an emptied or carried body is no target (Phase 371)", _test_carcass_target)
	_run_test("interact key: nothing behind the camera is a target (Phase 371)", _test_behind_camera)
	_run_test("interact key: a passenger looking aft can still disembark; the prompt waits until the helm is in view (#1023)", _test_disembark_looking_aft)
	_run_test("interact key: bones take E only under the pointer, and from no other target (#1030)", _test_bones_when_pointed)
	_run_test("interact key: a dead player, or one typing, is offered neither E nor the carry key (#1023)", _test_no_prompt_when_keys_are_dead)
	_run_test("interact key: the pointed body's prompt offers the skin key only when E acts on that body (Phase 371)", _test_body_prompt_matches_e)
	_run_test("interact key: the skin hint, the controls row and the hunting step name E in every locale, no carcass text writes a key (Phase 371)", _test_skin_texts)

func _key(code: int, alt: bool = false) -> InputEventKey:
	var e := InputEventKey.new()
	e.pressed = true
	e.keycode = code
	e.alt_pressed = alt
	return e

## Feeds `event` to the player slice; returns [pick intents, equipment toggles, chest intents, station windows].
func _feed(ps: Node, event: InputEvent) -> Array:
	var picks: Array = []
	var toggles: Array = []
	var chests: Array = []
	var windows: Array = []
	var on_pick := func(id: String, _pid: String) -> void: picks.append(id)
	var on_toggle := func() -> void: toggles.append(1)
	var on_chest := func(action: String, args: Dictionary, _pid: String) -> void: chests.append([action, args.get("id", "")])
	var on_window := func(id: String) -> void: windows.append(id)
	GameBus.loose_pick_requested.connect(on_pick)
	GameBus.character_equipment_toggle_requested.connect(on_toggle)
	GameBus.chest_intent.connect(on_chest)
	GameBus.station_window_requested.connect(on_window)
	ps._unhandled_input(event)
	GameBus.loose_pick_requested.disconnect(on_pick)
	GameBus.character_equipment_toggle_requested.disconnect(on_toggle)
	GameBus.chest_intent.disconnect(on_chest)
	GameBus.station_window_requested.disconnect(on_window)
	return [picks, toggles, chests, windows]

func _player_with(target: Dictionary) -> Node:
	var ps := PlayerSlice.new()
	ps._interact.target = target
	return ps

func _test_e_picks_t_toggles() -> void:
	var ps := _player_with({ "kind": "loose", "id": "L1", "pos": Vector3.ZERO })
	var e := _feed(ps, _key(KEY_E))
	assert_eq(e[0], ["L1"], "E picks up the targeted item")
	assert_eq(e[1].size(), 0, "and does not toggle the equipment")
	var echo := _key(KEY_E)
	echo.echo = true
	assert_eq(_feed(ps, echo)[0].size(), 0, "a held E (echo) does not pick again")
	var t := _feed(ps, _key(KEY_T))
	assert_eq(t[0].size(), 0, "T does not pick up")
	assert_eq(t[1].size(), 1, "T toggles the equipment")
	assert_eq(_feed(ps, _key(KEY_U))[3].size() + _feed(ps, _key(KEY_U))[2].size(), 0, "U is free: it opens and uses nothing")
	ps.free()

func _test_focused_field() -> void:
	var ps := _player_with({ "kind": "loose", "id": "L1", "pos": Vector3.ZERO })
	var line := LineEdit.new()
	add_child(line)
	line.grab_focus()
	assert_true(get_viewport().gui_get_focus_owner() == line, "the field holds the keyboard")
	var e := _feed(ps, _key(KEY_E))
	assert_eq(e[0].size(), 0, "E typed into a field does not interact")
	assert_eq(e[1].size(), 0, "and does not toggle the equipment")
	assert_eq(_feed(ps, _key(KEY_T))[1].size(), 0, "T typed into a field does not toggle the equipment")
	line.free()
	ps.free()

func _test_alt_e_inventory() -> void:
	var ps := _player_with({ "kind": "loose", "id": "L1", "pos": Vector3.ZERO })
	var ui := _new_hud_ui()
	ui._input(_key(KEY_E, true))
	assert_true(ui.is_window_open("inventory"), "Alt+E opens the inventory")
	var r := _feed(ps, _key(KEY_E, true))
	assert_eq(r[0].size() + r[2].size() + r[3].size(), 0, "Alt+E interacts with nothing")
	assert_eq(r[1].size(), 0, "nor toggle the equipment")
	var at := _feed(ps, _key(KEY_T, true))
	assert_eq(at[1].size(), 0, "Alt+T (technology window) does not toggle the equipment")
	ui.free()
	ps.free()

## The `_unhandled_input` body of a source file (up to the next top-level declaration).
func _handler_src(path: String) -> String:
	var src := FileAccess.get_file_as_string(path)
	var at := src.find("func _unhandled_input(")
	if at == -1:
		return ""
	var re := RegEx.create_from_string("\\n(func |static func |var |const |## |# -)")
	var m := re.search(src, at + 1)
	return src.substr(at, (m.get_start() if m != null else src.length()) - at)

func _test_audit_and_labels() -> void:
	for path in ["res://src/player/interact_input.gd", "res://src/player/interact_target.gd", "res://src/player/player_slice.gd"]:
		var re := RegEx.create_from_string("\\bKEY_[ETU]\\b")
		var body := _handler_src(path) if path.ends_with("player_slice.gd") else FileAccess.get_file_as_string(path)
		assert_true(body != "", "%s has source" % path)
		assert_true(re.search(body) == null, "%s: no KEY_E / KEY_T / KEY_U literal in the interaction handlers" % path)
	assert_true(FileAccess.get_file_as_string("res://src/world/loose_item_slice.gd").find("PICK_UP") == -1, "the loose slice no longer reads a pick key")
	assert_true(FileAccess.get_file_as_string("res://src/player/interact_input.gd").contains("InputLabels.INTERACT"), "the interact handler reads the action")
	assert_true(_handler_src("res://src/player/player_slice.gd").contains("InputLabels.TOGGLE_EQUIPMENT"), "the toggle reads toggle_equipment")
	assert_true(InputMap.has_action(InputLabels.INTERACT) and not InputMap.has_action("pick_up"), "interact replaces pick_up in the input map")
	assert_eq(InputLabels.action_keys(InputLabels.INTERACT), "E", "interact resolves to E")
	assert_eq(InputLabels.action_keys(InputLabels.TOGGLE_EQUIPMENT), "T", "toggle_equipment resolves to T")
	assert_eq(InputLabels.action_keycode(InputLabels.INTERACT), KEY_E, "the bot presses E to interact")
	var rows := {}
	for r: Dictionary in InputLabels.controls_rows():
		rows[r["action"]] = str(r["keys"])
	assert_eq(rows.get("interact", ""), InputLabels.action_keys(InputLabels.INTERACT), "the help row reads the action")
	assert_eq(rows.get("equipment", ""), InputLabels.action_keys(InputLabels.TOGGLE_EQUIPMENT), "the help row for the equipment toggle reads the action")
	assert_eq(rows.get("chest", ""), "E · Shift+E · Ctrl+E", "the chest help row names the interact key, not U")
	assert_true(FileAccess.get_file_as_string("res://src/player/interact_input.gd").contains("q.exclude = [skip]"), "the line-of-sight ray skips the player's own body")
	assert_true(HotbarScript.RESERVED_KEYS.has(KEY_E) and HotbarScript.RESERVED_KEYS.has(KEY_T), "both keys stay reserved for hotbar boxes")
	for key in ["interact.pick_up", "interact.open"]:
		assert_true(I18nScript.has_key(key), "%s is in the catalog" % key)
	assert_true(not FileAccess.get_file_as_string("res://locale/ui.csv").contains("(U)"), "no hint names U any more")

func _test_target_nearest_the_centre() -> void:
	var stations: Array = [
		{ "id": "chest1", "type": "chest", "position": Vector3(0.0, 0.0, -2.0) },
		{ "id": "bench1", "type": "forge", "position": Vector3(2.0, 0.0, -2.0) },
	]
	var loose: Array = [{ "id": "L1", "pos": Vector3(-2.0, 0.0, -2.0) }]
	var cands := InteractTarget.gather(Vector3.ZERO, stations, loose)
	assert_eq(cands.size(), 3, "a chest, a station and a loose item are in reach")
	var eye := Vector3(0.0, 0.0, 0.0)
	assert_eq(InteractTarget.pick(cands, eye, Vector3(0.0, 0.0, -1.0))["id"], "chest1", "looking ahead: the chest")
	assert_eq(InteractTarget.pick(cands, eye, Vector3(1.0, 0.0, -1.0))["id"], "bench1", "turned right: the station")
	assert_eq(InteractTarget.pick(cands, eye, Vector3(-1.0, 0.0, -1.0))["id"], "L1", "turned left: the loose item")
	var no_chest := func(c: Dictionary) -> bool: return c["id"] != "chest1"
	assert_true(InteractTarget.pick(cands, eye, Vector3(0.0, 0.0, -1.0), no_chest)["id"] != "chest1", "out of line of sight: not a target")
	assert_eq(InteractTarget.gather(Vector3(50.0, 0.0, 0.0), stations, []).size(), 0, "out of reach: nothing")
	# Only the target has a prompt text; E acts on it alone.
	var ps := _player_with(InteractTarget.pick(cands, eye, Vector3(1.0, 0.0, -1.0)))
	var r := _feed(ps, _key(KEY_E))
	assert_eq(r[3], ["bench1"], "E opens the targeted station")
	assert_eq(r[0].size() + r[2].size(), 0, "and acts on nothing else")
	assert_true(InteractInput.prompt_text(ps._interact.target).begins_with("[E]"), "the prompt names the key")
	assert_eq(InteractInput.prompt_text({}), "", "no target, no prompt")
	ps.free()

func _test_shift_ctrl_on_lock() -> void:
	var ps := _player_with({ "kind": "lock", "id": "chest1", "pos": Vector3.ZERO })
	var shift := _key(KEY_E)
	shift.shift_pressed = true
	var ctrl := _key(KEY_E)
	ctrl.ctrl_pressed = true
	assert_eq(_feed(ps, shift)[2], [["pick", "chest1"]], "Shift+E picks the lock of the targeted chest")
	assert_eq(_feed(ps, ctrl)[2], [["hit", "chest1"]], "Ctrl+E hits it")
	assert_eq(_feed(ps, _key(KEY_E))[2], [["use", "chest1"]], "E uses it")
	ps.free()

func _test_host_takes_the_named_lock() -> void:
	var cs := ChestSlice.new()
	_own(cs)
	cs.is_host = true
	cs.position_of = func(_pid: String) -> Variant: return Vector3.ZERO
	assert_true(cs.register("a", "chest", Vector3(1.0, 0.0, 0.0), "p1"), "chest a registered")
	assert_true(cs.register("b", "chest", Vector3(0.0, 0.0, 2.5), "p1"), "chest b registered")
	assert_eq(cs.resolve("use", {}, "p1"), "", "no id: the nearest opens")
	assert_eq(cs.open_of("p1"), "a", "the nearest is a")
	cs.close("p1")
	assert_eq(cs.resolve("use", { "id": "b" }, "p1"), "", "a named chest in reach opens")
	assert_eq(cs.open_of("p1"), "b", "the named one, not the nearest")
	cs.close("p1")
	assert_eq(cs.resolve("use", { "id": "zzz" }, "p1"), "", "an unknown id falls back to the nearest")
	assert_eq(cs.open_of("p1"), "a", "a")

# --- Phase 371: E skins a carcass ---

func _test_e_skins() -> void:
	var ps := _player_with({ "kind": "carcass", "id": "c1", "pos": Vector3.ZERO, "name_key": "interact.skin", "creature": "ForestBoar" })
	var carcasses := CarcassSlice.new()
	add_child(carcasses)
	var cid := str(carcasses.create_for_death("ForestBoar", Vector3.ZERO, "p1"))
	ps.carcass_slice = carcasses
	ps._aimed_carcass_id = cid
	ps._interact.target["id"] = cid
	var harvests: Array = []
	var carries: Array = []
	var casts: Array = []
	var uses: Array = []
	var on_use := func() -> void: uses.append(1)
	GameBus.hotbar_use_requested.connect(on_use)
	var on_harvest := func(id: String, _pid: String) -> void: harvests.append(id)
	var on_carry := func(id: String, _pid: String) -> void: carries.append(id)
	var on_cast := func(action: String, _args: Dictionary, _pid: String) -> void: casts.append(action)
	GameBus.harvest_intent.connect(on_harvest)
	GameBus.carry_intent.connect(on_carry)
	GameBus.fish_intent.connect(on_cast)
	# A rod in hand and a body it can work (an entry that needs no tool): the body wins over the cast.
	var entry: Dictionary = (carcasses._carcasses[cid]["entries"][0] as Dictionary).duplicate(true)
	entry["tool"] = "none"
	carcasses._carcasses[cid]["entries"] = [entry]
	var inv := InventorySlice.new()
	add_child(inv)
	inv.add_item("WoodenRod", 1)
	_rig_hand(inv, "WoodenRod")
	ps.inventory_slice = inv
	assert_eq(InteractInput.bodies_near(carcasses, Vector3.ZERO, false, inv).size(), 1, "the body is offered to the rod hand")
	_feed(ps, _key(KEY_E))
	assert_eq(harvests, [cid], "E sends one harvest intent for the target")
	assert_eq(casts, [], "and casts no rod")
	assert_eq(uses, [], "nor eats what the selected box holds (Phase 341)")
	GameBus.hotbar_use_requested.disconnect(on_use)
	var echo := _key(KEY_E)
	echo.echo = true
	_feed(ps, echo)
	_feed(ps, _key(KEY_X))
	assert_eq(harvests.size(), 1, "a held E and X send none")
	assert_eq(carries, [], "nor a carry")
	_feed(ps, _key(KEY_Z))
	assert_eq(carries, [cid], "Z carries the body under the pointer")
	assert_eq(harvests.size(), 1, "and does not harvest it")
	ps._aimed_carcass_id = ""
	_feed(ps, _key(KEY_Z))
	assert_eq(carries.size(), 1, "with the pointer on no body, Z carries none, though E targets one")
	GameBus.harvest_intent.disconnect(on_harvest)
	GameBus.carry_intent.disconnect(on_carry)
	GameBus.fish_intent.disconnect(on_cast)
	inv.free()
	carcasses.free()
	ps.free()

func _test_carcass_target() -> void:
	var carcasses := CarcassSlice.new()
	add_child(carcasses)
	var cid := str(carcasses.create_for_death("ForestBoar", Vector3(0.0, 0.0, -2.0), "p1"))
	var bodies := InteractInput.bodies_near(carcasses, Vector3.ZERO, false)
	assert_eq(bodies.map(func(b: Dictionary) -> String: return b["id"]), [cid], "the body in reach is offered")
	assert_eq(InteractInput.bodies_near(carcasses, Vector3(0.0, 0.0, 50.0), false), [], "one out of reach is not")
	assert_eq(InteractInput.bodies_near(carcasses, Vector3.ZERO, true), [], "nor any while a body is carried")
	var bare := InventorySlice.new()
	add_child(bare)
	assert_eq(InteractInput.bodies_near(carcasses, Vector3.ZERO, false, bare), [], "no tool in hand: E is left to its other jobs")
	bare.free()
	for case: Array in [["SkinningKnife", [cid]], ["WoodenRod", []]]:
		var inv := InventorySlice.new()
		add_child(inv)
		inv.add_item(case[0], 1)
		_rig_hand(inv, case[0])
		var offered := InteractInput.bodies_near(carcasses, Vector3.ZERO, false, inv)
		assert_eq(offered.map(func(b: Dictionary) -> String: return b["id"]), case[1], "%s in hand" % case[0])
		inv.free()
	var loose: Array = [{ "id": "L1", "pos": Vector3(2.0, 0.0, -2.0) }]
	var cands := InteractTarget.gather(Vector3.ZERO, [], loose, [], bodies)
	var ahead := InteractTarget.pick(cands, Vector3.ZERO, Vector3(0.0, 0.0, -1.0))
	assert_eq([ahead["kind"], ahead["id"]], ["carcass", cid], "looking at the body: E skins it")
	assert_eq(InteractTarget.pick(cands, Vector3.ZERO, Vector3(1.0, 0.0, -1.0))["kind"], "loose", "a pickup nearer the aim takes E")
	carcasses._carcasses[cid]["entries"] = []
	var rod := InventorySlice.new()
	add_child(rod)
	assert_eq(InteractInput.bodies_near(carcasses, Vector3.ZERO, false, rod), [], "bones nobody points at leave the rod its cast (#1030)")
	var bones := InteractInput.bodies_near(carcasses, Vector3.ZERO, false, rod, cid)
	assert_eq(bones.map(func(b: Dictionary) -> String: return b["id"]), [cid], "bones under the pointer are offered to any hand (Phase 378)")
	assert_eq(InteractTarget.gather(Vector3.ZERO, [], [], [], bones)[0]["name_key"], "interact.bones", "under their own name")
	rod.free()
	var full := str(carcasses.create_for_death("ForestBoar", Vector3(1.0, 0.0, -2.0), "p1"))
	assert_eq(InteractInput.bodies_near(carcasses, Vector3.ZERO, false).map(func(b: Dictionary) -> String: return b["id"]),
		[full], "a body with something left takes E before bones")
	carcasses.free()

func _test_behind_camera() -> void:
	var carcasses := CarcassSlice.new()
	add_child(carcasses)
	var cid := str(carcasses.create_for_death("ForestBoar", Vector3(0.0, 0.0, 1.0), "p1"))
	var entry: Dictionary = (carcasses._carcasses[cid]["entries"][0] as Dictionary).duplicate(true)
	entry["tool"] = "none"
	carcasses._carcasses[cid]["entries"] = [entry]
	var ps := PlayerSlice.new()
	var stations := StationSlice.new()
	var cam := Camera3D.new()
	add_child(cam)
	ps.carcass_slice = carcasses
	ps.station_slice = stations
	ps._camera = cam
	# The camera looks along -Z from the player's place: the body at +Z is behind it.
	ps._interact.refresh(ps, null, true)
	assert_eq(ps._interact.target, {}, "a body behind the camera is no target")
	cam.rotation.y = PI
	ps._interact.refresh(ps, null, true)
	assert_eq(str(ps._interact.target.get("id", "")), cid, "turned toward it, it is")
	cam.free()
	stations.free()
	ps.free()
	carcasses.free()

## A PlayerSlice with an active camera looking along -Z from the player's place, and an attached prompt.
func _camera_rig() -> Dictionary:
	var ps := PlayerSlice.new()
	var stations := StationSlice.new()
	var cam := Camera3D.new()
	var hud := Control.new()
	add_child(cam)
	add_child(hud)
	ps.station_slice = stations
	ps._camera = cam
	ps._interact.attach(hud)
	return { "ps": ps, "stations": stations, "cam": cam, "hud": hud }

func _free_camera_rig(rig: Dictionary) -> void:
	for key: String in ["cam", "hud", "stations", "ps"]:
		(rig[key] as Node).free()

func _test_disembark_looking_aft() -> void:
	var rig := _camera_rig()
	var ps: Node = rig["ps"]
	var boat := { "id": "b1", "pos": Vector3(0.0, 0.0, 2.5), "aboard": true }
	ps._interact.vehicles_near = func(_here: Vector3) -> Array: return [boat]
	ps._interact.refresh(ps, null, true)
	assert_eq(str(ps._interact.target.get("id", "")), "b1", "the boat the player is aboard is a target with its helm behind the camera")
	assert_false(ps._interact._prompt.visible, "but no prompt is drawn for a place that is not on the screen")
	var asked: Array = []
	var on_ask := func(action: String, _args: Dictionary, _pid: String) -> void: asked.append(action)
	GameBus.vehicle_intent.connect(on_ask)
	_feed(ps, _key(KEY_E))
	GameBus.vehicle_intent.disconnect(on_ask)
	assert_eq(asked, ["disembark"], "E gets off instead of casting or eating")
	boat["aboard"] = false
	ps._interact.refresh(ps, null, true)
	assert_eq(ps._interact.target, {}, "a boat to board, behind the camera, is no target")
	boat["aboard"] = true
	(rig["cam"] as Camera3D).rotation.y = PI
	ps._interact.refresh(ps, null, true)
	assert_true(ps._interact._prompt.visible, "looking at the helm the prompt shows")
	_free_camera_rig(rig)

func _test_bones_when_pointed() -> void:
	var rig := _camera_rig()
	var ps: Node = rig["ps"]
	var carcasses := CarcassSlice.new()
	add_child(carcasses)
	ps.carcass_slice = carcasses
	var bones := str(carcasses.create_for_death("ForestBoar", Vector3(0.0, 0.0, -1.0), "p1"))
	carcasses._carcasses[bones]["entries"] = []
	var target := func() -> String:
		ps._interact.refresh(ps, null, true)
		return str(ps._interact.target.get("id", ""))
	assert_eq(target.call(), "", "bones nobody points at are no target: E casts or eats")
	ps._aimed_carcass_id = bones
	assert_eq(target.call(), bones, "under the pointer they are")
	# A body E can work but not see (behind the camera) does not hide the bones in front.
	var full := str(carcasses.create_for_death("ForestBoar", Vector3(0.0, 0.0, 1.2), "p1"))
	var entry: Dictionary = (carcasses._carcasses[full]["entries"][0] as Dictionary).duplicate(true)
	entry["tool"] = "none"
	carcasses._carcasses[full]["entries"] = [entry]
	assert_eq(target.call(), bones, "a body behind the camera leaves the bones their prompt")
	carcasses._carcasses[full]["position"] = Vector3(1.2, 0.0, -0.3)
	assert_eq(target.call(), full, "one in view takes E, however near the centre the bones are")
	carcasses.free()
	ps.carcass_slice = null
	_free_camera_rig(rig)

func _test_no_prompt_when_keys_are_dead() -> void:
	var rig := _camera_rig()
	var ps: Node = rig["ps"]
	var carcasses := CarcassSlice.new()
	add_child(carcasses)
	ps.carcass_slice = carcasses
	var cid := str(carcasses.create_for_death("ForestBoar", Vector3(0.0, 0.0, -1.0), "p1"))
	ps._aimed_carcass_id = cid
	assert_true(ps._carcass_prompt() != "", "alive and in the world, the body has its prompt")
	var line := LineEdit.new()
	add_child(line)
	line.grab_focus()
	assert_eq(ps._carcass_prompt(), "", "while typing Z carries nothing, so nothing says it does")
	line.free()
	ps.window_focus_hold = true
	assert_eq(ps._carcass_prompt(), "", "nor with a window in focus")
	ps.window_focus_hold = false
	ps._alive = false
	assert_eq(ps._carcass_prompt(), "", "nor for a dead player")
	# The E target of a dead player's frame is cleared too (the frame's own call).
	var src := FileAccess.get_file_as_string("res://src/player/player_slice.gd")
	assert_true(src.contains("_interact.refresh(self, loose_slice, _alive and world_input_allowed())"), "a dead player's frame offers E nothing")
	carcasses.free()
	ps.carcass_slice = null
	_free_camera_rig(rig)

func _test_body_prompt_matches_e() -> void:
	var was := TranslationServer.get_locale()
	var carcasses := CarcassSlice.new()
	add_child(carcasses)
	var cid := str(carcasses.create_for_death("ForestBoar", Vector3.ZERO, "p1"))
	# An entry that needs no tool, so an empty hand can work the body.
	var entry: Dictionary = (carcasses._carcasses[cid]["entries"][0] as Dictionary).duplicate(true)
	entry["tool"] = "none"
	carcasses._carcasses[cid]["entries"] = [entry]
	var ps := _player_with({ "kind": "carcass", "id": cid, "pos": Vector3.ZERO, "name_key": "interact.skin", "creature": "ForestBoar" })
	ps.carcass_slice = carcasses
	ps._aimed_carcass_id = cid
	var skin := InputLabels.action_keys(InputLabels.INTERACT) + ":"
	var carry := InputLabels.key_name(InputLabels.CARRY_KEY) + ":"
	for loc: String in I18nScript.locales():
		TranslationServer.set_locale(loc)
		ps._interact.target = { "kind": "carcass", "id": cid }
		var text: String = ps._carcass_prompt()
		assert_true(text.begins_with(skin) and text.contains(carry) and text.contains(I18nScript.content("item", str(entry["item"]))),
			"%s: E acts on the pointed body: skin key, item and carry key (%s)" % [loc, text])
		for other: Dictionary in [{}, { "kind": "loose", "id": "L1" }, { "kind": "carcass", "id": "another" }]:
			ps._interact.target = other
			text = ps._carcass_prompt()
			assert_true(text.begins_with(carry) and not text.contains(skin), "%s: E acts elsewhere (%s): only the carry (%s)" % [loc, other, text])
	TranslationServer.set_locale(was)
	ps.free()
	carcasses.free()

func _test_skin_texts() -> void:
	var was := TranslationServer.get_locale()
	var e := InputLabels.action_keys(InputLabels.INTERACT)
	var carry := InputLabels.key_name(InputLabels.CARRY_KEY)
	# A capital alone; the Portuguese articles A and O count only where a key would stand ("A:", "[O]").
	var letter := RegEx.create_from_string("(^|[^A-Za-zÀ-ÿ{])([B-NP-Z]|[AO](?=\\s*[:)\\]]))([^A-Za-zÀ-ÿ}]|$)")
	var csv := FileAccess.open("res://locale/ui.csv", FileAccess.READ)
	var head := csv.get_csv_line()
	var audited := 0
	while not csv.eof_reached():
		var row := csv.get_csv_line()
		if row.size() < head.size() or not row[0].begins_with("hud.carcass."):
			continue
		audited += 1
		for i in range(1, head.size()):
			assert_true(letter.search(row[i]) == null, "%s (%s) has no key letter written into it: %s" % [row[0], head[i], row[i]])
	assert_true(audited > 10, "the carcass texts were audited (%d)" % audited)
	assert_true(letter.search("X: harvest") != null and letter.search("Nothing · Z: carry") != null, "the audit sees a key letter")
	for loc: String in I18nScript.locales():
		TranslationServer.set_locale(loc)
		var hint := InteractInput.prompt_text({ "kind": "carcass", "name_key": "interact.skin", "creature": "ForestBoar" })
		assert_true(hint.contains("[%s]" % e) and hint.contains(I18nScript.content("creature", "ForestBoar")), "%s: the hint names E and the creature (%s)" % [loc, hint])
		var rows := InputLabels.controls_rows().filter(func(r: Dictionary) -> bool: return r["action"] == "interact")
		assert_eq(str(rows[0]["keys"]), e, "%s: the controls row is E's" % loc)
		assert_true(str(rows[0]["desc"]).to_lower().contains("carca"), "%s: and names the carcass" % loc)
		var body := preload("res://src/tutorial/tutorial_card.gd").body_text({ "id": "harvest", "inputs": ["interact"] })
		assert_true(RegEx.create_from_string("\\b%s\\b" % e).search(body) != null, "%s: the hunting step names E (%s)" % [loc, body])
		var text := I18nScript.t("hud.carcass.harvest", ["Meat", e, carry])
		assert_true(text.contains(e + ":") and text.contains(carry + ":"), "%s: the body's prompt names both keys (%s)" % [loc, text])
	TranslationServer.set_locale(was)
