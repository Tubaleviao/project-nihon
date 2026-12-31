extends "res://src/tests/test_support.gd"
## Phase 236 — changing a hair style or colour after creation. A style needs scissors (worn by one) and a placed Stylist
## Bench in reach; a colour needs the matching dye (one used up) and the bench too; the host refuses a missing item, a
## change away from a bench, and an id or colour outside the creation tables. The Stylist Bench is built at a carpentry bench and placed like
## the other stations. Every Barber label and refusal key exists in both locales.

const BarberSlice := preload("res://src/character/barber_slice.gd")
const BarberRules := preload("res://src/character/barber_rules.gd")
const CreationRules := preload("res://src/character/creation_rules.gd")
const StationRules := preload("res://src/world/station_rules.gd")

const CraftCatalog := preload("res://src/crafting/craft_catalog.gd")
const UiSliceScript := preload("res://src/ui/ui_slice.gd")

const AT := Vector3(10.5, 2.125, 10.5)

func register() -> void:
	_run_test("barber: scissors at a stylist bench change the style and wear one point; the look is the new one", _test_style)
	_run_test("barber: the host's own empty id maps to the local player; an unknown kind is refused", _test_host_and_kind)
	_run_test("barber: a dye changes the colour and one dye is used up", _test_color)
	_run_test("barber: wearing the style or colour already worn costs nothing", _test_same_look_costs_nothing)
	_run_test("barber: the host refuses a missing item, no bench in reach, and ids outside the tables", _test_refusals)
	_run_test("barber: the stylist bench is built at a carpentry bench and placed like the other stations", _test_bench_item)
	_run_test("barber: every dye paints creation colours and every creation colour has a dye", _test_dyes)
	_run_test("barber: every label and refusal key is in both locales", _test_keys)
	_run_test("barber: the host rate-limits one player's intents", _test_rate)
	_run_test("barber: only E at a Stylist Bench opens the window, and walking away closes it", _test_bench_opens)
	_run_test("barber: the Barber window greys the styles with the reason away from a bench or scissors", _test_window)
	_run_test("barber: the wire binds the connection's player and a client forwards", _test_wire)

func _rig(near: bool = true) -> Dictionary:
	var reg := PlayerRegistry.new()
	add_child(reg)
	reg.set_local_player("host")
	reg.ensure_player("p1")
	var made := reg.create_character("p1", { "name": "Mira", "gender": "feminine", "hair": "hair_f_bob", "hairColor": CreationRules.color_options()[0] }, 0)
	assert_eq(made, "", "the character is created")
	var clock := [100000]
	var b := BarberSlice.new()
	b.registry = reg
	b.inventory_for = func(pid: String) -> Node: return reg.get_inventory(pid)
	b.position_of = func(_pid: String) -> Variant: return AT
	var station := { "near": near }
	b.nearest_station = func(pos: Vector3, type: String, radius: float) -> String:
		return "st1" if bool(station["near"]) and type == BarberRules.station() and pos.distance_to(AT) <= radius else ""
	b.now_ms = func() -> int:
		clock[0] += 1000
		return clock[0]
	add_child(b)
	return { "reg": reg, "b": b, "station": station, "clock": clock }

func _free(r: Dictionary) -> void:
	r["b"].free()
	r["reg"].free()

func _give(r: Dictionary, item: String, n: int) -> void:
	assert_true(r["reg"].get_inventory("p1").add_item(item, n), "p1 gets %d %s" % [n, item])

func _count(r: Dictionary, item: String) -> int:
	return int(r["reg"].get_inventory("p1").get_item_count(item))

func _look(r: Dictionary) -> Dictionary:
	return r["reg"].look_of("p1")

func _test_host_and_kind() -> void:
	var r := _rig()
	_give(r, "Scissors", 1)
	r["reg"].set_local_player("p1")
	assert_eq(r["b"].resolve("style", "hair_f_long", ""), "", "the host's own window (no id) acts for the local player")
	assert_eq(_look(r)["hair"], "hair_f_long", "the local player's look changed")
	assert_eq(r["b"].resolve("foo", 1, "p1"), "unknown_kind", "an unknown kind has its own refusal")
	assert_eq(preload("res://src/crafting/craft_catalog.gd").STYLIST_BENCH, BarberRules.station(), "the catalog's bench string is the fabric's")
	_free(r)

func _test_style() -> void:
	var r := _rig()
	_give(r, "Scissors", 1)
	var before: float = float(r["reg"].get_inventory("p1").get_durability_values("Scissors")[0])
	var seen := []
	var cb := func(pid: String, look: Dictionary) -> void: seen.append([pid, look.get("hair", "")])
	GameBus.player_look_changed.connect(cb)
	assert_eq(r["b"].resolve("style", "hair_f_long", "p1"), "", "scissors at a bench change the style")
	GameBus.player_look_changed.disconnect(cb)
	assert_eq(_look(r)["hair"], "hair_f_long", "the appearance on the character is the new style")
	assert_eq(r["reg"].creation_of("p1")["hair"], "hair_f_long", "and the saved creation record is too")
	assert_eq(float(r["reg"].get_inventory("p1").get_durability_values("Scissors")[0]), before - float(BarberRules.wear()), "the scissors wore by the fabric's amount")
	assert_eq(seen, [["p1", "hair_f_long"]], "the new look is announced for the peers in range")
	_free(r)

func _test_same_look_costs_nothing() -> void:
	var r := _rig()
	_give(r, "Scissors", 1)
	var color: int = int(_look(r)["hairColor"])
	var dye := BarberRules.dye_for(color)
	_give(r, dye, 1)
	var worn: float = float(r["reg"].get_inventory("p1").get_durability_values("Scissors")[0])
	assert_eq(r["b"].resolve("style", str(_look(r)["hair"]), "p1"), "", "the style already worn is a no-op")
	assert_eq(float(r["reg"].get_inventory("p1").get_durability_values("Scissors")[0]), worn, "and the scissors do not wear")
	assert_eq(r["b"].resolve("color", color, "p1"), "", "the colour already worn is a no-op")
	assert_eq(_count(r, dye), 1, "and no dye is used up")
	_free(r)

func _test_color() -> void:
	var r := _rig()
	var color: int = CreationRules.color_options()[3]
	var dye := BarberRules.dye_for(color)
	assert_true(dye != "", "the colour has a dye")
	_give(r, dye, 2)
	assert_eq(r["b"].resolve("color", color, "p1"), "", "the matching dye changes the colour at a bench")
	assert_eq(int(_look(r)["hairColor"]), color, "the appearance has the new colour")
	assert_eq(_count(r, dye), 1, "one dye was used up")
	# Phase 375 — a dye away from a bench is refused, and nothing is consumed.
	r["station"]["near"] = false
	var next: int = CreationRules.color_options().filter(func(c: int) -> bool: return c != color and BarberRules.dye_for(c) == dye)[0]
	assert_eq(r["b"].resolve("color", next, "p1"), "needs_stylist_bench", "a dye with no bench in reach: refused")
	assert_eq(_count(r, dye), 1, "the dye is kept")
	assert_eq(int(_look(r)["hairColor"]), color, "the colour is unchanged")
	_free(r)

func _test_refusals() -> void:
	var r := _rig()
	var hair: String = _look(r)["hair"]
	assert_eq(r["b"].resolve("style", "hair_f_long", "p1"), "needs_scissors", "no scissors: refused")
	_give(r, "Scissors", 1)
	r["station"]["near"] = false
	var dur: Array = r["reg"].get_inventory("p1").get_durability_values("Scissors")
	assert_eq(r["b"].resolve("style", "hair_f_long", "p1"), "needs_stylist_bench", "scissors but no bench in reach: refused")
	assert_eq(r["reg"].get_inventory("p1").get_durability_values("Scissors"), dur, "nothing was worn")
	assert_eq(_look(r)["hair"], hair, "the appearance is unchanged")
	r["station"]["near"] = true
	assert_eq(r["b"].resolve("style", "hair_m_crop", "p1"), "unknown_style", "a style of the other gender is refused")
	assert_eq(r["b"].resolve("style", "no_such_style", "p1"), "unknown_style", "a style not in the table is refused")
	assert_eq(r["b"].resolve("style", 7, "p1"), "unknown_style", "a non-string style is refused")
	var color: int = CreationRules.color_options()[2]
	assert_eq(r["b"].resolve("color", color, "p1"), "needs_dye", "no dye: refused")
	_give(r, BarberRules.dye_for(color), 1)
	assert_eq(r["b"].resolve("color", 9999, "p1"), "unknown_color", "a colour not in the table is refused")
	assert_eq(r["b"].resolve("color", "red", "p1"), "unknown_color", "a non-number colour is refused")
	var other: int = CreationRules.color_options()[-1]
	assert_eq(r["b"].resolve("color", other, "p1"), "needs_dye", "the dye of another family does not paint this colour")
	assert_eq(_count(r, BarberRules.dye_for(color)), 1, "no dye was consumed by a refusal")
	assert_eq(r["b"].resolve("style", "hair_f_long", "ghost"), "not_created", "a player with no character is refused")
	_free(r)

func _test_bench_item() -> void:
	assert_eq(StationRules.placement_item(BarberRules.station()), "StylistBench", "the bench's placement item")
	assert_eq(StationRules.type_for_item("StylistBench"), "stylist bench", "and the type it places")
	var recipe: Resource = GameData.RECIPES.get("RecipeStylistBench", null)
	assert_true(recipe != null, "the recipe exists")
	if recipe != null:
		var rd: Dictionary = recipe.get("recipe")
		assert_eq(str(rd["station"]), "carpentry bench", "it is built at a carpentry bench")
		assert_eq(str(rd["outputs"][0]["item"]), "StylistBench", "and yields the bench")
	assert_true(GameData.ITEMS.has("BlueprintRecipeStylistBench"), "its blueprint can be written")

func _test_dyes() -> void:
	var painted := {}
	for dye: String in BarberRules.dye_items():
		assert_true(GameData.ITEMS.has(dye), "%s is an item" % dye)
		var row: Dictionary = BarberRules.rules()["dyes"][dye]
		for c: Variant in row["colors"]:
			assert_true(int(c) in CreationRules.color_options(), "%s paints a creation colour" % dye)
			painted[int(c)] = true
	for c: int in CreationRules.color_options():
		assert_true(painted.has(c), "colour %d has a dye" % c)
		assert_true(BarberRules.dye_for(c) != "", "dye_for(%d)" % c)
	assert_eq(BarberRules.dye_for(-1), "", "no dye paints an unknown colour")

func _test_keys() -> void:
	for code: String in BarberRules.REASONS:
		assert_true(I18nScript.has_key(BarberRules.refusal_key(code)), "%s is in the locale" % code)
	for key in ["win.barber", "ui.barber_styles", "ui.barber_colors", "barber.ok.style", "barber.ok.color"]:
		assert_true(I18nScript.has_key(key), "%s is in the locale" % key)
	for item in ["Scissors", "StylistBench"] + BarberRules.dye_items():
		assert_true(I18nScript.has_key("item.%s.name" % item), "%s has a name" % item)
	assert_true(I18nScript.t("barber.refused.needs_stylist_bench", [I18nScript.resolve_arg(I18nScript.ref("station", BarberRules.station()))]).contains(I18nScript.content("station", "stylist bench")), "the bench refusal names the station")

func _test_rate() -> void:
	var r := _rig()
	r["b"].now_ms = func() -> int: return 5000
	assert_eq(r["b"].resolve("color", 99, "p1"), "unknown_color", "the first intent is judged")
	assert_eq(r["b"].resolve("color", 99, "p1"), "rate", "the second one at once is rate-limited")
	_free(r)

## Phase 375 — the bench is the only way in: no button on the Character sheet; E at a placed bench opens the window and
## walking out of reach closes it.
func _test_bench_opens() -> void:
	var ui := _new_hud_ui()
	assert_true(ui._ui.find_children("BarberButton", "", true, false).is_empty(), "no Barber button on any window")
	var stations := StationSlice.new()
	add_child(stations)
	ui.station_slice = stations
	var bench: String = stations.place_station(BarberRules.station(), Vector3(2.0, 0.0, 0.0))
	ui.open_window(UiSliceScript.WINDOW_BARBER)
	assert_false(ui.is_window_open(UiSliceScript.WINDOW_BARBER), "no bench used, no Barber window")
	GameBus.station_window_requested.emit(bench)
	assert_true(ui.is_window_open(UiSliceScript.WINDOW_BARBER), "E at a Stylist Bench opens the Barber window")
	assert_false(ui.check_station_reach(Vector3(1.0, 0.0, 0.0)), "in reach it stays")
	assert_true(ui.check_station_reach(Vector3(200.0, 0.0, 0.0)), "out of reach")
	assert_false(ui.is_window_open(UiSliceScript.WINDOW_BARBER), "it closes")
	# Switching between station windows keeps the new station, so walking away still closes it.
	var desk: String = stations.place_station(CraftCatalog.WRITING_STATION, Vector3(-2.0, 0.0, 0.0))
	for ids: Array in [[desk, bench, UiSliceScript.WINDOW_BARBER], [bench, desk, UiSliceScript.WINDOW_WRITING]]:
		GameBus.station_window_requested.emit(ids[0])
		GameBus.station_window_requested.emit(ids[1])
		assert_eq(ui.station_id, ids[1], "the switched-to station is remembered")
		assert_true(ui.check_station_reach(Vector3(200.0, 0.0, 0.0)), "walking away still closes it")
		assert_false(ui.is_window_open(ids[2]), "closed after a switch")
	GameBus.station_window_requested.emit(bench)
	ui._close_all_windows()
	ui.open_window(UiSliceScript.WINDOW_BARBER)
	assert_false(ui.is_window_open(UiSliceScript.WINDOW_BARBER), "closing every window forgets the bench")
	ui.free()
	stations.free()

func _test_wire() -> void:
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.HOST
	n.set_transport(MemoryTransport.new([9]))
	var seen: Array = []
	var cb := func(kind: String, value: Variant, pid: String) -> void: seen.append([kind, value, pid])
	GameBus.barber_intent.connect(cb)
	n._route_c2h(9, { "type": "barber_intent", "what": "style", "value": "hair_f_long", "player_id": "p2" })
	assert_eq(seen.size(), 0, "an un-handshaked peer's intent is dropped")
	n.set_player_id(9, "p3")
	n._route_c2h(9, { "type": "barber_intent", "what": "style", "value": "hair_f_long", "player_id": "p1" })
	n._route_c2h(9, { "type": "barber_intent", "what": "color", "value": 41 })
	n._route_c2h(9, { "type": "barber_intent", "what": "color", "value": [1] })
	assert_eq(seen, [["style", "hair_f_long", "p3"], ["color", 41, "p3"], ["color", "", "p3"]], "the host binds the connection's player and keeps only a string or a number")
	GameBus.barber_intent.disconnect(cb)
	n.free()
	var c := NetworkingSlice.new()
	add_child(c)
	c._role = NetworkingSlice.Role.CLIENT
	c.set_transport(MemoryTransport.new([1]))
	assert_true(GameBus.barber_intent.is_connected(c._m2.forward_barber_intent), "a client forwards barber intents")
	c.free()

func _test_window() -> void:
	var ui := UiSliceScript.new()
	ui._creation_state = { "state": CreationRules.STATE_CREATED, "name": "Mira", "gender": "feminine", "hair": "hair_f_bob", "hairColor": CreationRules.color_options()[0] }
	var inv := InventorySlice.new()
	ui.inventory_slice = inv
	var win: Control = load("res://src/ui/barber_window.gd").new()
	win.setup(ui)
	var rows: Array = win.style_rows()
	assert_eq(rows.size(), CreationRules.hair_options("feminine").size(), "every style of the player's gender is listed")
	assert_true(rows.all(func(r: Dictionary) -> bool: return not bool(r["enabled"])), "without scissors every style is greyed")
	assert_eq(win.style_hint_key(), "barber.refused.needs_scissors", "and the reason is the scissors")
	assert_true(inv.add_item("Scissors", 1), "scissors in the pack")
	assert_eq(win.style_hint_key(), "barber.refused.needs_stylist_bench", "scissors but no bench in reach: the reason is the bench")
	assert_true(win.style_rows().all(func(r: Dictionary) -> bool: return not bool(r["enabled"])), "the styles stay greyed away from a bench")
	var colors: Array = win.color_rows()
	assert_eq(colors.size(), CreationRules.color_options().size(), "every creation colour is listed")
	assert_true(colors.all(func(r: Dictionary) -> bool: return not bool(r["enabled"])), "no dye: every colour is greyed")
	assert_true(inv.add_item(BarberRules.dye_for(CreationRules.color_options()[4]), 1), "a dye in the pack")
	assert_true(win.color_rows().all(func(r: Dictionary) -> bool: return not bool(r["enabled"])), "a dye away from a bench: still greyed (Phase 375)")
	assert_true(inv.consume_items({ "Scissors": 1 }), "the scissors are put away")
	assert_eq(win.style_hint_key(), "barber.refused.needs_scissors", "the styles' reason is the scissors again")
	var stations := StationSlice.new()
	add_child(stations)
	var body := PlayerSlice.new()   # not in the tree: it stands at the origin
	ui.station_slice = stations
	ui.player_slice = body
	stations.place_station(BarberRules.station(), Vector3(2.0, 0.0, 0.0))
	assert_true(win.color_rows().any(func(r: Dictionary) -> bool: return bool(r["enabled"])), "at a bench the colours of that dye's family are offered")
	# #1025 — a language switch renames the headings and the hint of the open window.
	var was := TranslationServer.get_locale()
	var headings: Array = win.get_children().filter(func(c: Node) -> bool: return c is Label and c.name != "BarberHint")
	assert_eq(headings.size(), 2, "two section headings")
	for loc: String in I18nScript.locales():
		TranslationServer.set_locale(loc)
		GameBus.locale_changed.emit(loc)
		assert_eq(headings.map(func(h: Label) -> String: return h.text), [I18nScript.t("ui.barber_styles"), I18nScript.t("ui.barber_colors")], "%s: the headings" % loc)
		assert_true((win.get_node("BarberHint") as Label).text.begins_with(I18nScript.t("barber.refused.needs_scissors").left(8)), "%s: the hint" % loc)
	TranslationServer.set_locale(was)
	GameBus.locale_changed.emit(was)
	win.free()
	body.free()
	stations.free()
	inv.free()
	ui.free()
