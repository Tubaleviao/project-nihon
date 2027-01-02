extends "res://src/tests/test_support.gd"
## Phase 346 — every control is rebindable from one store (`input_binds.gd`).

const InputBinds := preload("res://src/ui/input_binds.gd")
const InputLabels := preload("res://src/ui/input_labels.gd")
const ControlsPanel := preload("res://src/ui/controls_panel.gd")
const WindowShortcuts := preload("res://src/ui/window_shortcuts.gd")
const HotbarScript := preload("res://src/ui/hotbar.gd")
const GesturePanel := preload("res://src/ui/gesture_panel.gd")
const LocaleSettings := preload("res://src/core/locale_settings.gd")
const I18n := preload("res://src/core/i18n.gd")

const PATH := "user://test_input_binds.json"

var _old_path := ""

func register() -> void:
	_run_test("binds: project.godot's defaults and the player's overrides merge; an unknown action is dropped", _test_merge)
	_run_test("binds: a conflict is refused with the other action's key, a swap moves both, a reserved key is refused", _test_conflicts)
	_run_test("binds: after a rebind the labels, every controls row and is_bare_action_press follow the new key", _test_follow)
	_run_test("binds: binds survive a save and load; Reset all restores project.godot; per-row reset asks before taking a key", _test_persist)
	_run_test("binds: the old hotbar and gesture settings move into input.binds once", _test_migrate)
	_run_test("binds: the controls window waits for a key or button, offers a swap, and Esc cancels", _test_panel)
	_run_test("binds: walking and the mouse actions read the store", _test_readers)

func _begin(contents: Dictionary = {}) -> void:
	_old_path = LocaleSettings.settings_path
	LocaleSettings.settings_path = PATH
	DirAccess.remove_absolute(PATH)
	if not contents.is_empty():
		var f := FileAccess.open(PATH, FileAccess.WRITE)
		f.store_string(JSON.stringify(contents))
		f.close()
	InputBinds.load_binds()

func _end() -> void:
	InputBinds.reset_all()
	DirAccess.remove_absolute(PATH)
	LocaleSettings.settings_path = _old_path
	InputBinds.load_binds()

func _file() -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(PATH))

func _press(code: int, alt := false) -> InputEventKey:
	var e := InputEventKey.new()
	e.pressed = true
	e.keycode = code as Key
	e.alt_pressed = alt
	return e

func _click(button: int) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.pressed = true
	e.button_index = button as MouseButton
	return e

func _test_merge() -> void:
	var defaults := { "a": [KEY_W], "b": [KEY_S], "c": [KEY_EQUAL, KEY_PLUS] }
	var merged := InputBinds.merge(defaults, { "a": KEY_Z, "b": 0, "gone": KEY_K })
	assert_eq(merged, { "a": [KEY_Z], "b": [], "c": [KEY_EQUAL, KEY_PLUS] }, "override, unbound, default")
	assert_eq(InputBinds.sanitize_overrides({ "gone_action": KEY_K, "jump": float(KEY_K), "carry": KEY_ESCAPE,
		"interact": "x", "window_map": -MOUSE_BUTTON_LEFT }), { "jump": KEY_K },
		"a vanished action, a reserved key, a wrong type and a mouse button for a window are dropped")
	_begin({ "input": { "binds": { "action_that_left": 70, "tame": KEY_H } }, "locale": "en" })
	assert_eq(InputBinds.code_of("tame"), KEY_H, "the good override loads")
	assert_eq(InputBinds.code_of("jump"), KEY_SPACE, "the rest are project.godot's")
	assert_eq(InputBinds.code_of("primary"), -MOUSE_BUTTON_LEFT, "mouse defaults too")
	_end()
	for action in InputBinds.actions():
		assert_true(InputMap.has_action(action), "project.godot has %s" % action)
		if not str(action).begins_with(InputBinds.HOTBAR_PREFIX):
			assert_true(InputBinds.code_of(action) != 0, "%s has a default" % action)
			assert_eq(InputBinds.holder(action, InputBinds.code_of(action)), "", "%s: its default is its own" % action)

func _test_conflicts() -> void:
	_begin()
	var res := InputBinds.bind("tame", KEY_W)
	assert_false(res["ok"], "W is taken")
	assert_eq([res["reason"], res["other"]], ["conflict", "move_forward"], "refused, naming the other action")
	assert_eq(ControlsPanel.action_name(str(res["other"])), I18n.t("controls.bind.action.move_forward"), "which has a catalog name")
	assert_eq(InputBinds.code_of("tame"), KEY_G, "nothing moved")
	assert_true(InputBinds.bind("tame", KEY_W, true)["ok"], "a confirmed swap")
	assert_eq([InputBinds.code_of("tame"), InputBinds.code_of("move_forward")], [KEY_W, KEY_G], "moves both")
	for code in [KEY_ESCAPE, KEY_ENTER, KEY_SHIFT, KEY_1, KEY_SLASH]:
		assert_eq(InputBinds.bind("carry", code)["reason"], "reserved", "%d is reserved" % code)
	assert_eq(InputBinds.bind("carry", -MOUSE_BUTTON_WHEEL_UP)["reason"], "invalid", "the wheel stays zoom")
	assert_true(InputBinds.bind("window_map", KEY_G)["ok"] == false, "Alt+G is the clan's")
	assert_true(InputBinds.bind("window_map", KEY_W)["ok"], "but Alt+W is another context than W")
	# A swap onto an action that cannot take a mouse button leaves it unbound.
	assert_true(InputBinds.bind("primary", KEY_Q, true)["ok"], "the wheel's Q for the main button")
	assert_eq(InputBinds.code_of(InputBinds.GESTURE), 0, "the wheel cannot take a mouse button")
	assert_eq(InputBinds.bind("no_such_action", KEY_K)["reason"], "unknown", "an unknown action")
	_end()

func _test_follow() -> void:
	_begin()
	assert_true(InputBinds.bind("interact", KEY_U)["ok"], "interact onto U")
	assert_eq(InputLabels.action_keys("interact"), "U", "the label")
	assert_eq(InputLabels.action_keycode("interact"), KEY_U, "the keycode")
	assert_true(InputLabels.is_bare_action_press(_press(KEY_U), "interact"), "answers the new key")
	assert_false(InputLabels.is_bare_action_press(_press(KEY_E), "interact"), "and not the old one")
	var rows := {}
	for r in InputLabels.controls_rows():
		rows[r["action"]] = r
	assert_eq(rows["interact"]["keys"], "U", "the interact row")
	assert_eq(rows["chest"]["keys"], "U · Shift+U · Ctrl+U", "the chest row")
	assert_true(str(rows["interact"]["desc"]).contains("Shift+U"), "the sentence names it too")
	for pair in [["move_forward", KEY_Z, "move"], ["carry", KEY_W, ""]]:
		InputBinds.bind(pair[0], pair[1], true)
	rows = {}
	for r in InputLabels.controls_rows():
		rows[r["action"]] = r
	assert_eq(rows["move"]["keys"], "ZASD", "AZERTY's first key")
	for pair in [["jump", "jump"], ["tame", "tame"], ["mount", "mount"], ["next_block", "next_block"],
			["shovel_mode", "shovel_mode"], ["place", "place"], ["look", "look"], ["primary", "attack"], ["toggle_equipment", "equipment"]]:
		assert_true(InputBinds.bind(pair[0], KEY_F2 + InputBinds.WORLD_ACTIONS.keys().find(pair[0]) % 10, true)["ok"], str(pair[0]))
		for r in InputLabels.controls_rows():
			if r["action"] == pair[1]:
				assert_true(str(r["keys"]).contains(InputLabels.action_keys(pair[0])), "%s row names %s" % [pair[1], InputLabels.action_keys(pair[0])])
	assert_true(InputBinds.bind("window_clan", KEY_J)["ok"], "the clan window onto Alt+J")
	assert_eq(WindowShortcuts.window_for(KEY_J, true, false, false), "clan", "Alt+J opens it")
	assert_eq(WindowShortcuts.window_for(KEY_G, true, false, false), "", "Alt+G no longer")
	assert_true(str(InputLabels.controls_rows().filter(func(r): return r["action"] == "windows")[0]["desc"]).contains("Alt+J"), "and the row says so")
	assert_eq(I18n.resolve_arg(I18n.ref("bind", "interact")), InputLabels.action_keys("interact"), "a host message names the reader's key")
	_end()
	assert_eq(InputLabels.action_keys("interact"), "E", "and back to E")

func _test_persist() -> void:
	_begin({ "locale": "en", "options": { "vsync": false } })
	InputBinds.bind("jump", KEY_K)
	InputBinds.bind("place", -MOUSE_BUTTON_XBUTTON1)
	assert_eq(_file()["locale"], "en", "other settings are untouched")
	InputBinds._loaded_path = ""
	assert_eq([InputBinds.code_of("jump"), InputBinds.code_of("place")], [KEY_K, -MOUSE_BUTTON_XBUTTON1], "loaded back")
	assert_true(InputMap.action_get_events("jump").any(func(e): return e is InputEventJoypadButton), "the pad button stays")
	InputBinds.reset_all()
	assert_eq([InputBinds.code_of("jump"), InputBinds.code_of("place")], [KEY_SPACE, -MOUSE_BUTTON_MIDDLE], "Reset all")
	assert_true(InputBinds.is_default("jump"), "and nothing is overridden")
	InputBinds.bind("tame", KEY_K)
	InputBinds.bind("carry", KEY_G)
	var res := InputBinds.reset("tame")
	assert_eq([res["ok"], res["other"]], [false, "carry"], "G is carry's now")
	assert_true(InputBinds.reset("tame", true)["ok"], "swap back")
	assert_eq([InputBinds.code_of("tame"), InputBinds.code_of("carry")], [KEY_G, KEY_K], "traded")
	_end()

func _test_migrate() -> void:
	_begin({ "gesture_key": KEY_F7 })
	assert_eq(InputBinds.code_of(InputBinds.GESTURE), KEY_F7, "the wheel key moved in")
	assert_false(_file().has("gesture_key"), "and the old key is gone")
	assert_eq(GesturePanel.key_code(), KEY_F7, "the wheel reads the store")
	var save := "user://test_input_binds_hotbar.json"
	var boxes: Array = []
	boxes.resize(HotbarScript.SLOT_COUNT)
	boxes.fill(0)
	boxes[9] = KEY_I
	boxes[10] = KEY_F7   # the wheel's: not taken
	var f := FileAccess.open(save, FileAccess.WRITE)
	f.store_string(HotbarScript.state_to_json([], boxes, true))
	f.close()
	var hb := HotbarScript.new()
	hb.save_path = save
	hb.load_state()
	assert_eq([hb.binds[9], hb.binds[10]], [KEY_I, 0], "the box keys moved in")
	assert_true(_file()["input"]["hotbar_migrated"], "marked")
	InputBinds.reset_all()
	hb.load_state()
	assert_eq(hb.binds[9], 0, "once: the old file is not read again")
	hb.free()
	DirAccess.remove_absolute(save)
	_end()

func _test_panel() -> void:
	_begin()
	var panel := ControlsPanel.new()
	assert_eq(panel.rows.size(), InputBinds.actions().size(), "a row for every action")
	assert_eq(InputLabels.code_name(0), "—", "an unbound action shows a dash, not a catalog key")
	for action in InputBinds.actions():
		assert_false(ControlsPanel.action_name(action).contains("controls.") or ControlsPanel.action_name(action).contains("dock."), "%s has a catalog name" % action)
	assert_false(panel.capture(_press(KEY_K)), "nothing is waiting")
	(panel.rows["tame"]["change"] as Button).pressed.emit()
	assert_true(panel.capture(_press(KEY_ALT)), "a lone modifier keeps it waiting")
	assert_true(panel.capture(_press(KEY_K)), "the next key is taken")
	assert_eq(InputBinds.code_of("tame"), KEY_K, "bound")
	assert_eq((panel.rows["tame"]["key"] as Label).text, "K", "shown")
	panel.start("tame")
	panel.capture(_press(KEY_ESCAPE))
	assert_eq([panel.waiting, InputBinds.code_of("tame")], ["", KEY_K], "Esc cancels")
	panel.start("tame")
	assert_true(panel.capture(_click(MOUSE_BUTTON_LEFT)), "a mouse button")
	assert_eq(panel.pending.get("action", ""), "tame", "is held by another: a swap is offered")
	assert_true(panel.status.text.contains(ControlsPanel.action_name("primary")), "naming it")
	panel.confirm_swap()
	assert_eq([InputBinds.code_of("tame"), InputBinds.code_of("primary")], [-MOUSE_BUTTON_LEFT, KEY_K], "swapped")
	panel.start("window_map")
	assert_false(panel.capture(_click(MOUSE_BUTTON_LEFT)), "a window takes keys only")
	panel.capture(_press(KEY_N, true))
	assert_eq(WindowShortcuts.label_of("map"), "Alt+N", "Alt held while choosing is fine")
	panel.start("carry")
	panel.capture(_press(KEY_ENTER))
	assert_eq(panel.waiting, "carry", "a reserved key is refused and it keeps waiting")
	(panel.rows["tame"]["reset"] as Button).pressed.emit()
	assert_eq(InputBinds.code_of("tame"), KEY_G, "the row's Reset")
	panel.reset_all_button.pressed.emit()
	assert_eq(InputBinds.code_of("window_map"), KEY_M, "Reset all")
	panel.free()
	_end()

func _test_readers() -> void:
	_begin()
	var player := PlayerSlice.new()
	InputBinds.bind("move_forward", KEY_UP)
	Input.parse_input_event(_press(KEY_UP))
	Input.flush_buffered_events()
	assert_eq(player.wish_direction(), Vector3(0, 0, -1), "the arrow walks forward")
	var up := _press(KEY_UP)
	up.pressed = false
	Input.parse_input_event(up)
	Input.flush_buffered_events()
	assert_eq(player.wish_direction(), Vector3.ZERO, "released")
	player.free()
	InputBinds.bind("primary", KEY_V)
	assert_true(InputLabels.is_press(_press(KEY_V), "primary"), "a key can be the main button")
	assert_false(InputLabels.is_press(_click(MOUSE_BUTTON_LEFT), "primary"), "the button no longer is")
	var released := _press(KEY_V)
	released.pressed = false
	assert_true(InputLabels.is_release(released, "primary"), "and releasing it ends the work")
	assert_true(InputLabels.work_input("tree") == "V", "the hold hint names it")
	_end()
