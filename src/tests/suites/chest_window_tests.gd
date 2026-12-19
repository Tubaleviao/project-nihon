extends "res://src/tests/test_support.gd"
## Phase 365 — the chest window opens the inventory beside it and items move by drag and drop, no typing: a stack of
## more than one asks how many in the quantity dialog (Shift moves it whole), as a ground drop does.

const ChestPanel := preload("res://src/ui/chest_panel.gd")
const I18n := preload("res://src/core/i18n.gd")

const VP := Vector2(1280, 720)

func register() -> void:
	_run_test("chest window (365): a chest opens the inventory beside it, closing it closes the inventory; a door opens none", _test_companion)
	_run_test("chest window (365): an inventory already open stays when the chest closes, and opening it keeps the chest", _test_companion_kept)
	_run_test("chest window (365): one slot per stack with its count, no text field, dragged out as a chest item", _test_slots)
	_run_test("chest window (365): an inventory stack dropped on the chest puts one or Shift's whole stack at once, more asks how many", _test_put)
	_run_test("chest window (365): a chest slot dropped on the inventory takes it out the same way; each side refuses its own kind", _test_take)
	_run_test("chest window (365): Shift+click on an inventory stack puts it all in the open chest, no dialog", _test_quick_put)
	_run_test("chest window (365): the quantity dialog names putting in and taking out in every locale", _test_dialog_text)

func _ui(items: Dictionary = { "Ferrite": 12, "Thornwood": 1 }, type: String = "chest") -> UiSlice:
	var ui := _new_hud_ui()
	ui.viewport_size_override = VP
	ui.chest_panel.source = func() -> Dictionary:
		return { "id": "station_1", "type": type, "mode": "everyone", "owner": true, "items": items, "used": items.size(),
			"capacity": 10, "hp": 10, "max_hp": 10 }
	ui.chest_panel.refresh()
	return ui

func _free(ui: UiSlice) -> void:
	ui.free()
	DirAccess.remove_absolute(_TEST_HOTBAR_FILE)

func _intents() -> Array:
	var seen: Array = []
	var cb := func(action: String, args: Dictionary, _pid: String) -> void: seen.append([action, str(args.get("item", "")), int(args.get("qty", 0))])
	GameBus.chest_intent.connect(cb)
	return [seen, cb]

func _test_companion() -> void:
	var ui := _ui()
	ui.open_window(UiSlice.WINDOW_CHEST)
	assert_true(ui.is_window_open(UiSlice.WINDOW_CHEST), "the chest window is open")
	assert_true(ui.is_window_open(UiSlice.WINDOW_INVENTORY), "and the inventory beside it")
	assert_eq(ui.focused_window, UiSlice.WINDOW_CHEST, "the chest keeps the focus")
	var inv: Control = ui._panels[UiSlice.WINDOW_INVENTORY]
	var chest: Control = ui._panels[UiSlice.WINDOW_CHEST]
	var a := Rect2(inv.position, inv.size)
	var b := Rect2(chest.position, chest.size)
	assert_false(a.intersects(b), "side by side, not over each other: %s %s" % [a, b])
	assert_true(a.position.x < b.position.x, "the inventory on the left")
	for r in [a, b]:
		assert_true(Rect2(Vector2.ZERO, VP).encloses(r), "both inside the game window: %s" % r)
	var n := 0
	for k in ui._panels:
		if ui.is_window_open(k): n += 1
	assert_eq(n, 2, "only the pair is open")
	ui.close_window(UiSlice.WINDOW_CHEST)
	assert_false(ui.is_window_open(UiSlice.WINDOW_INVENTORY), "closing the chest closes the inventory it opened")
	ui.open_window(UiSlice.WINDOW_CHEST)
	ui.open_window(UiSlice.WINDOW_SKILLS)
	assert_false(ui.is_window_open(UiSlice.WINDOW_CHEST) or ui.is_window_open(UiSlice.WINDOW_INVENTORY), "another window closes both")
	_free(ui)
	var door := _ui({}, "door")
	door.open_window(UiSlice.WINDOW_CHEST)
	assert_false(door.is_window_open(UiSlice.WINDOW_INVENTORY), "a door holds nothing: no inventory opens")
	_free(door)

func _test_companion_kept() -> void:
	var ui := _ui()
	ui.open_window(UiSlice.WINDOW_INVENTORY)
	ui.open_window(UiSlice.WINDOW_CHEST)
	assert_true(ui.is_window_open(UiSlice.WINDOW_INVENTORY), "the open inventory stays when the chest opens")
	ui.close_window(UiSlice.WINDOW_CHEST)
	assert_true(ui.is_window_open(UiSlice.WINDOW_INVENTORY), "and stays when the chest closes: the player opened it")
	ui.open_window(UiSlice.WINDOW_CHEST)
	ui.close_window(UiSlice.WINDOW_INVENTORY)
	ui.open_window(UiSlice.WINDOW_INVENTORY)
	assert_true(ui.is_window_open(UiSlice.WINDOW_CHEST), "opening the inventory keeps the chest open")
	_free(ui)

func _test_slots() -> void:
	var ui := _ui()
	var panel = ui.chest_panel
	assert_true(panel.find_children("*", "LineEdit", true, false).is_empty(), "no text field to type an item or a count")
	var s: Button = panel.slot_of("Ferrite")
	assert_true(s != null, "a slot for the ferrite")
	assert_true(s != null and s.text.contains("12"), "with its count")
	assert_true(panel.slot_of("Thornwood") != null, "a slot for each stack")
	assert_true(panel.slot_of("Lumenfite") == null, "none for what it does not hold")
	assert_eq(ChestPanel.drag_payload("Ferrite", 12), { "kind": "chest_item", "id": "Ferrite", "quantity": 12 }, "a slot drags as a chest item")
	var before: Button = panel.slot_of("Ferrite")
	panel.refresh()
	assert_true(panel.slot_of("Ferrite") == before, "an unchanged chest keeps its slots (a drag in progress survives a refresh)")
	_free(ui)

func _test_put() -> void:
	var ui := _ui()
	var t := _intents()
	var seen: Array = t[0]
	var stack := { "kind": "item", "id": "Ferrite", "quantity": 20 }
	assert_false(ui._m1.chest_accepts_drop(stack), "with the chest window shut nothing lands on it")
	ui.open_window(UiSlice.WINDOW_CHEST)
	assert_true(ui._m1.chest_accepts_drop(stack), "an inventory stack may be dropped on the open chest")
	assert_false(ui._m1.chest_accepts_drop(ChestPanel.drag_payload("Ferrite", 3)), "a chest slot is not put back into the chest")
	assert_true(ui.chest_panel._can_drop(Vector2.ZERO, stack), "the chest window itself takes the drop")
	assert_eq(ui._m1.chest_transfer("put", "Ferrite", 1, false), "sent", "one item goes at once")
	assert_eq(ui._m1.chest_transfer("put", "Ferrite", 20, true), "sent", "Shift sends the whole stack")
	assert_eq(seen, [["put", "Ferrite", 1], ["put", "Ferrite", 20]], "as put intents")
	assert_eq(ui._m1.chest_transfer("put", "Ferrite", 20, false), "dialog", "a stack asks how many")
	assert_true(ui.is_drop_dialog_open(), "the quantity dialog is up")
	ui.drop_dialog.set_quantity(7)
	ui.drop_dialog.button("confirm").pressed.emit()
	assert_eq(seen[-1], ["put", "Ferrite", 7], "its confirm puts the chosen amount in")
	assert_eq(seen.size(), 3, "and drops nothing on the ground")
	ui._m1.chest_transfer("put", "Ferrite", 20, false)
	ui.drop_dialog.button("cancel").pressed.emit()
	assert_eq(seen.size(), 3, "cancel moves nothing")
	ui._m1.chest_transfer("put", "Ferrite", 20, false)
	ui.close_window(UiSlice.WINDOW_CHEST)
	assert_false(ui.is_drop_dialog_open(), "closing the chest drops a move it was asking about")
	assert_eq(seen.size(), 3, "and sends nothing")
	ui.open_window(UiSlice.WINDOW_CHEST)
	var inv_w: Control = ui._panels[UiSlice.WINDOW_INVENTORY]
	inv_w.position += Vector2(0, 30)
	var moved := inv_w.position
	ui.open_window(UiSlice.WINDOW_CHEST)
	assert_eq(inv_w.position, moved, "using the chest again keeps where the player moved the pair")
	GameBus.chest_intent.disconnect(t[1])
	_free(ui)

func _test_take() -> void:
	var ui := _ui()
	var t := _intents()
	var seen: Array = t[0]
	var from_chest := ChestPanel.drag_payload("Ferrite", 12)
	assert_false(ui._m1.inventory_accepts_drop(from_chest), "with the chest shut the inventory takes no chest item")
	ui.open_window(UiSlice.WINDOW_CHEST)
	assert_true(ui._m1.inventory_accepts_drop(from_chest), "a chest slot may be dropped on the inventory")
	assert_false(ui._m1.inventory_accepts_drop({ "kind": "item", "id": "Ferrite", "quantity": 3 }), "an inventory slot onto the inventory is not a take")
	ui._m1.drop_on_inventory(ChestPanel.drag_payload("Thornwood", 1))
	assert_eq(seen, [["take", "Thornwood", 1]], "one item is taken at once")
	ui._m1.drop_on_inventory(from_chest)
	assert_true(ui.is_drop_dialog_open(), "a stack asks how many")
	ui.drop_dialog.set_quantity(5)
	ui.drop_dialog.confirm()
	assert_eq(seen[-1], ["take", "Ferrite", 5], "and takes the chosen amount out")
	ui._m1.drop_on_chest(from_chest)
	assert_eq(seen.size(), 2, "a chest item dropped back on the chest does nothing")
	GameBus.chest_intent.disconnect(t[1])
	_free(ui)

func _test_quick_put() -> void:
	var ui := _ui()
	var t := _intents()
	var seen: Array = t[0]
	assert_eq(ui._m1.quick_put("Ferrite", 20), "", "with the chest window shut a Shift+click moves nothing")
	ui.open_window(UiSlice.WINDOW_CHEST)
	assert_eq(ui._m1.quick_put("Ferrite", 20), "sent", "an open chest takes the whole stack at once")
	assert_eq(ui._m1.quick_put("Thornwood", 1), "sent", "a single item too")
	assert_eq(seen, [["put", "Ferrite", 20], ["put", "Thornwood", 1]], "as put intents of the full count")
	assert_false(ui.is_drop_dialog_open(), "no quantity dialog")
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.shift_pressed = true
	ui._on_slot_gui_input(click, "Ferrite", [], 9)
	assert_eq(seen[-1], ["put", "Ferrite", 9], "Shift+click on the slot sends it")
	ui._on_slot_gui_input(click, "Ferrite", [])
	assert_eq(seen.size(), 3, "a worn slot (no stack count) is not put")
	click.shift_pressed = false
	ui._on_slot_gui_input(click, "Ferrite", [], 9)
	assert_eq(seen.size(), 3, "a plain click moves nothing")
	assert_false(ui.is_drop_dialog_open(), "and opens no dialog")
	var door := _ui({}, "door")
	door.open_window(UiSlice.WINDOW_CHEST)
	assert_eq(door._m1.quick_put("Ferrite", 5), "", "a door holds nothing")
	GameBus.chest_intent.disconnect(t[1])
	_free(door)
	_free(ui)

func _test_dialog_text() -> void:
	var ui := _ui()
	var before := TranslationServer.get_locale()
	for loc in ["en", "pt_BR"]:
		TranslationServer.set_locale(loc)
		for action in ["put", "take"]:
			ui._m1.chest_transfer(action, "Ferrite", 4, false)
			var title: String = ui.drop_dialog._title.text
			assert_eq(title, I18n.t("chest.qty_%s_title" % action), "%s %s: titled" % [loc, action])
			assert_false(title.begins_with("chest."), "%s %s: the title is text, not a key" % [loc, action])
			assert_eq(ui.drop_dialog.button("confirm").text, I18n.t("chest." + action), "%s %s: the button names it" % [loc, action])
			ui.drop_dialog.cancel()
	TranslationServer.set_locale(before)
	# A ground drop after a chest move is titled as a drop again.
	var inv := InventorySlice.new()
	add_child(inv)
	inv.add_item("Ferrite", 4)
	ui.inventory_slice = inv
	assert_eq(ui.open_drop_dialog("Ferrite", 4), "dialog", "a ground drop of a stack asks how many")
	assert_eq(ui.drop_dialog.purpose, "drop", "a ground drop resets the purpose")
	assert_eq(ui.drop_dialog._title.text, I18n.t("ui.drop_qty_title"), "and the title")
	ui.drop_dialog.cancel()
	_free(ui)
	inv.free()
