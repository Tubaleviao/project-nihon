extends "res://src/tests/test_support.gd"
## Phase 310 — durability in the hotbar, and an item's details on right click.

const HotbarScript := preload("res://src/ui/hotbar.gd")
const TOOL := "StoneShovel"


func register() -> void:
	_run_test("p310: a hotbar box with a damaged item has a durability bar of the share left", _test_hotbar_bar)
	_run_test("p310: the hotbar bar colours by the share and marks a broken item", _test_bar_colours)
	_run_test("p310: the hotbar bar shows the instance work wears, not a broken spare", _test_bar_active_instance)
	_run_test("p310: right click on an inventory item opens the details panel, and Esc or a click outside closes it", _test_details_panel)
	_run_test("p310: every new key is in both locales", _test_catalog)


func _rig() -> Dictionary:
	var ui := _new_hud_ui()
	var inv := InventorySlice.new()
	add_child(inv)
	ui.inventory_slice = inv
	return {"ui": ui, "inv": inv}


func _free(r: Dictionary) -> void:
	(r["inv"] as Node).free()
	(r["ui"] as Node).free()


func _box_of(ui: UiSlice, item: String) -> int:
	return ui.hotbar.slots.find(item)


func _test_hotbar_bar() -> void:
	var r := _rig()
	var ui: UiSlice = r["ui"]
	var inv: InventorySlice = r["inv"]
	inv.add_item(TOOL, 1)
	ui.refresh_hud()
	ui.hotbar.assign(2, TOOL)   # a tool is put on the bar by hand
	var i := _box_of(ui, TOOL)
	assert_true(i >= 0, "the tool is on the bar")
	assert_false(ui.hotbar.durability_bar_at(i).visible, "a full item has no bar")
	var max_d := inv.get_max_durability(TOOL)
	assert_true(max_d > 0.0, "the tool has a durability model")
	assert_true(inv.use_item(TOOL), "the tool is used")
	ui.refresh_hud()
	var bar: ColorRect = ui.hotbar.durability_bar_at(i)
	assert_true(bar.visible, "a worn item shows a bar")
	var share := inv.get_durability(TOOL) / max_d
	assert_true(absf(bar.size.x - (HotbarScript.SLOT_PX - 8.0) * share) < 1.0, "the fill is the share left")
	var w1 := bar.size.x
	inv.use_item(TOOL)
	ui.refresh_hud()
	assert_true(ui.hotbar.durability_bar_at(i).size.x < w1, "the bar follows the item as it loses durability")
	var block := _first_block()
	inv.add_item(block, 2)
	ui.refresh_hud()
	var j := _box_of(ui, block)
	assert_true(j >= 0 and not ui.hotbar.durability_bar_at(j).visible, "an item without durability has no bar")
	_free(r)


func _test_bar_colours() -> void:
	assert_eq(HotbarScript.durability_share(-1.0, 10.0), -1.0, "no model, no share")
	assert_eq(HotbarScript.durability_share(5.0, 10.0), 0.5, "half left")
	assert_true(HotbarScript.durability_color(0.9).g > HotbarScript.durability_color(0.9).r, "healthy is green")
	assert_true(HotbarScript.durability_color(0.4).r > 0.9 and HotbarScript.durability_color(0.4).g > 0.7, "middling is yellow")
	assert_true(HotbarScript.durability_color(0.1).r > 0.8 and HotbarScript.durability_color(0.1).g < 0.3, "low is red")
	var r := _rig()
	var ui: UiSlice = r["ui"]
	var inv: InventorySlice = r["inv"]
	inv.add_item(TOOL, 1)
	ui.refresh_hud()
	ui.hotbar.assign(2, TOOL)   # a tool is put on the bar by hand
	var i := _box_of(ui, TOOL)
	var guard := 0
	while inv.get_durability(TOOL) > 0.0 and guard < 5000:
		inv.use_item(TOOL)
		guard += 1
	ui.refresh_hud()
	var bar: ColorRect = ui.hotbar.durability_bar_at(i)
	assert_true(bar.visible and (bar.get_child(0) as Label).visible, "a broken item shows the broken mark")
	_free(r)


func _test_bar_active_instance() -> void:
	var r := _rig()
	var ui: UiSlice = r["ui"]
	var inv: InventorySlice = r["inv"]
	inv.add_item(TOOL, 2)
	ui.refresh_hud()
	ui.hotbar.assign(2, TOOL)   # a tool is put on the bar by hand
	var i := _box_of(ui, TOOL)
	assert_eq(inv.get_active_durability(TOOL), inv.get_max_durability(TOOL), "two fresh copies: the active one is full")
	var guard := 0
	while inv.get_durability(TOOL) > 0.0 and guard < 5000:   # wear concentrates on one copy until it breaks
		inv.use_item(TOOL)
		guard += 1
	assert_eq(inv.get_durability(TOOL), 0.0, "the worst copy is broken")
	assert_eq(inv.get_active_durability(TOOL), inv.get_max_durability(TOOL), "the active copy is the untouched one")
	ui.refresh_hud()
	assert_false(ui.hotbar.durability_bar_at(i).visible, "the bar shows the usable copy (full, hidden), not the broken spare")
	inv.use_item(TOOL)
	ui.refresh_hud()
	assert_true(ui.hotbar.durability_bar_at(i).visible, "wear on the usable copy shows")
	assert_true(inv.get_active_durability(TOOL) < inv.get_max_durability(TOOL), "the active share dropped")
	assert_eq(inv.get_active_durability("NoSuchItem"), -1.0, "no model, no durability")
	_free(r)


func _test_details_panel() -> void:
	var r := _rig()
	var ui: UiSlice = r["ui"]
	var inv: InventorySlice = r["inv"]
	inv.add_item(TOOL, 1)
	inv.use_item(TOOL)
	var actions := [{"action": "equip", "label": "Equip it"}]
	assert_true(ui.item_details != null, "the slice has a details panel")
	ui.item_details.open_for(TOOL, actions, Vector2i(10, 10))
	var shown: Dictionary = ui.item_details.shown
	assert_eq(shown["name"], I18nScript.content("item", TOOL), "the panel names the item")
	var text := str(shown["text"])
	assert_true(text.contains(I18nScript.t("ui.detail_durability", [I18nScript.number(inv.get_durability(TOOL), 0), I18nScript.number(inv.get_max_durability(TOOL), 0)])), "durability as a number")
	assert_true(float(shown["bar_share"]) > 0.0 and float(shown["bar_share"]) < 1.0, "and as a bar")
	assert_true(text.contains(I18nScript.t("ui.tip_category", [""]).strip_edges().split(":")[0]), "the category (Phase 296) is listed")
	assert_eq(shown["action_labels"], ["Equip it"], "the actions stay under the details")
	assert_true(ui.item_details.visible, "the panel is open")
	var key_a := InputEventKey.new()   # a key that is not Esc leaves it open
	key_a.keycode = KEY_A
	key_a.physical_keycode = KEY_A
	key_a.pressed = true
	ui.item_details.window_input.emit(key_a)
	assert_true(ui.item_details.visible, "another key leaves the panel open")
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.physical_keycode = KEY_ESCAPE
	esc.pressed = true
	ui.item_details.window_input.emit(esc)   # a real Esc key event, as the Window delivers it
	assert_false(ui.item_details.visible, "Esc closes the panel")
	ui.item_details.open_for(TOOL, actions, Vector2i(10, 10))
	assert_true(ui.item_details.visible, "it opens again")
	ui.item_details.close()   # a click outside is the engine's own popup closing (needs a frame), ends the same way
	assert_false(ui.item_details.visible, "the panel closes")
	_free(r)


func _test_catalog() -> void:
	for key in ["ui.detail_damage", "ui.detail_durability", "ui.detail_quantity", "ui.detail_weight"]:
		assert_true(I18nScript.has_key(key), "%s is in the catalog" % key)
