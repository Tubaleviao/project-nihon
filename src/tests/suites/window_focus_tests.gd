extends "res://src/tests/test_support.gd"
## Phase 317 — a focused window owns the input: while one has focus, Space is its primary action (crafting: craft the
## selected recipe), the wheel, E, WASD, jump and the hotbar digits do nothing in the world; clicking the world or
## closing the window gives the world the input back. Every world-input read is behind `world_input_allowed()`.

const InteractInputScript := preload("res://src/player/interact_input.gd")

func register() -> void:
	_run_test("window focus: opening or clicking a window focuses it, the world click clears it", _test_focus_model)
	_run_test("window focus: a focused crafting window owns Space, wheel, E, WASD and the digits", _test_focused_owns_input)
	_run_test("window focus: clicking the world or closing the window returns the input", _test_world_returns)
	_run_test("window focus: every world-input read is behind world_input_allowed", _test_source_audit)

func _rig() -> Dictionary:
	var ui := _new_test_ui()
	var inv := InventorySlice.new()
	add_child(inv)
	inv._max_slots = 1000
	inv._max_weight = 1000000.0
	var craft := CraftingSlice.new()
	add_child(craft)
	var station := StationSlice.new()
	add_child(station)
	craft.inventory_slice = inv
	craft.station_slice = station
	ui.inventory_slice = inv
	ui.crafting_slice = craft
	ui.station_slice = station
	station.set_player_position(Vector3.ZERO)
	var player := PlayerSlice.new()
	add_child(player)
	ui.player_slice = player
	return { "ui": ui, "inv": inv, "craft": craft, "station": station, "player": player }

func _free(rig: Dictionary) -> void:
	for k in ["player", "ui", "inv", "craft", "station"]:
		rig[k].free()

func _key(code: int, pressed: bool = true) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = pressed
	return e

func _send(e: InputEvent) -> void:
	Input.parse_input_event(e)
	Input.flush_buffered_events()

func _mouse(button: int) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.pressed = true
	return e

func _test_focus_model() -> void:
	var rig := _rig()
	var ui: UiSlice = rig["ui"]
	var player: PlayerSlice = rig["player"]
	assert_eq(ui.focused_window, "", "no window, no focus")
	ui.open_window(UiSlice.WINDOW_CRAFTING)
	assert_eq(ui.focused_window, UiSlice.WINDOW_CRAFTING, "opening focuses")
	assert_true(player.window_focus_hold, "the body is told")
	ui.open_window(UiSlice.WINDOW_INVENTORY)
	assert_eq(ui.focused_window, UiSlice.WINDOW_INVENTORY, "the newest window has focus")
	var bar_of := func(k: String) -> Control: return ui._panels[k].get_meta("title_bar")
	assert_true(bool(bar_of.call(UiSlice.WINDOW_INVENTORY).get_meta("focused")), "its title bar carries the highlight flag")
	assert_false(bool(bar_of.call(UiSlice.WINDOW_CRAFTING).get_meta("focused")), "the other bar does not")
	var click := _mouse(MOUSE_BUTTON_LEFT)
	ui._panels[UiSlice.WINDOW_INVENTORY].gui_input.emit(click)   # a click inside the window (Phase 328: the only open one)
	assert_eq(ui.focused_window, UiSlice.WINDOW_INVENTORY, "clicking inside focuses it")
	ui._unhandled_input(_mouse(MOUSE_BUTTON_LEFT))   # a click nothing consumed: the world's
	assert_eq(ui.focused_window, "", "clicking the world clears the focus")
	assert_false(bool(bar_of.call(UiSlice.WINDOW_CRAFTING).get_meta("focused")), "the highlight goes")
	assert_false(player.window_focus_hold, "the body is free")
	_free(rig)

func _test_focused_owns_input() -> void:
	var rig := _rig()
	var ui: UiSlice = rig["ui"]
	var inv: InventorySlice = rig["inv"]
	var player: PlayerSlice = rig["player"]
	(rig["craft"] as CraftingSlice).set_skill("Carpentry", "novice")
	inv.add_item("Branch", 3)
	inv.add_item("LooseStone", 3)
	ui.open_window(UiSlice.WINDOW_CRAFTING)
	ui.refresh_crafting()
	ui.hand_window.select("RecipeStoneAxe")
	var asked: Array = []
	var on_req := func(rid: String) -> void: asked.append(rid)
	GameBus.craft_requested.connect(on_req)
	var picked: Array = []
	var on_pick := func(id: String, _o: String) -> void: picked.append(id)
	GameBus.loose_pick_requested.connect(on_pick)
	_send(_key(KEY_SPACE))
	_send(_key(KEY_SPACE, false))
	assert_eq(asked.size(), 1, "Space crafts the selected recipe once")
	assert_eq(ui.hand_window.craft_button.focus_mode, Control.FOCUS_NONE, "the button cannot press itself on Space")
	assert_false(player.jump_requested(), "and the player does not jump")
	var before: float = player._cam_distance
	player._unhandled_input(_mouse(MOUSE_BUTTON_WHEEL_DOWN))
	assert_eq(player._cam_distance, before, "the wheel does not zoom")
	player._interact.target = { "kind": "loose", "id": "L1" }
	player._unhandled_input(_key(KEY_E))
	assert_eq(picked, [], "E emits no interact intent")
	assert_false(player.world_input_allowed(), "no world action")
	assert_false(player.keys_live(), "polled keys are off")
	assert_eq(player.wish_direction(), Vector3.ZERO, "WASD does not move")
	var slot: int = ui.hotbar.selected if ui.hotbar != null else -1
	_send(_key(KEY_2)); _send(_key(KEY_2, false))
	if ui.hotbar != null:
		assert_eq(ui.hotbar.selected, slot, "a digit picks no hotbar slot")
	# Esc and the Alt+letter shortcuts still work.
	ui.focus_window(UiSlice.WINDOW_CRAFTING)
	assert_eq(ui.window_primary_action(UiSlice.WINDOW_INVENTORY), false, "a window with no primary action has none")
	GameBus.craft_requested.disconnect(on_req)
	GameBus.loose_pick_requested.disconnect(on_pick)
	_free(rig)

func _test_world_returns() -> void:
	var rig := _rig()
	var ui: UiSlice = rig["ui"]
	var player: PlayerSlice = rig["player"]
	ui.open_window(UiSlice.WINDOW_CRAFTING)
	assert_false(player.world_input_allowed(), "held while focused")
	ui.close_window(UiSlice.WINDOW_CRAFTING)
	assert_eq(ui.focused_window, "", "closing returns the focus")
	assert_true(player.world_input_allowed(), "the world is live")
	assert_true(player.keys_live(), "polled keys are live (Space jumps)")
	var before: float = player._cam_distance
	ui.open_window(UiSlice.WINDOW_CRAFTING)
	ui._unhandled_input(_mouse(MOUSE_BUTTON_RIGHT))   # right-click look
	assert_eq(ui.focused_window, "", "a right click on the world returns the focus")
	player._end_look()
	player._unhandled_input(_mouse(MOUSE_BUTTON_WHEEL_DOWN))
	if player._camera != null:
		assert_true(player._cam_distance != before, "the wheel zooms again")
	ui._close_all_windows()
	assert_true(player.world_input_allowed(), "close-all frees the world")
	_free(rig)

## Every read of a world input in the player and interact input files sits behind the gate.
func _test_source_audit() -> void:
	var src := FileAccess.get_file_as_string("res://src/player/player_slice.gd")
	var gated_fns := ["keys_live", "wish_direction", "jump_requested"]
	var in_gate := false
	for line in src.split("\n"):
		if line.begins_with("func "):
			in_gate = false
			for f in gated_fns:
				if line.begins_with("func %s(" % f):
					in_gate = true
		var polled: bool = ("Input.is_action_" in line or "Input.is_key_pressed" in line) and not line.strip_edges().begins_with("#")
		if polled and not in_gate:
			assert_true("keys_live()" in line or "world_input_allowed()" in line or "consume" in line, "polled read behind the gate: " + line.strip_edges())
	assert_true("window_focus_hold" in src.substr(src.find("func world_input_allowed"), 400), "world_input_allowed checks the window focus")
	assert_true("window_focus_hold" in src.substr(src.find("func keys_live"), 300), "keys_live checks the window focus")
	var ii := FileAccess.get_file_as_string("res://src/player/interact_input.gd")
	assert_false("Input.is_" in ii, "interact_input polls nothing: its event comes through _unhandled_input's gate")
