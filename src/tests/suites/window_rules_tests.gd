extends "res://src/tests/test_support.gd"
## Phase 328 — windows are opaque, fit the game window, and only one is open at a time.

const WindowStyle := preload("res://src/ui/window_style.gd")
const SIZES := [Vector2(1024, 576), Vector2(1280, 720), Vector2(1920, 1080)]

func register() -> void:
	_run_test("window rules: every window's background is opaque", _test_opaque)
	_run_test("window rules: every window is inside the viewport at 1024x576, 1280x720 and 1920x1080", _test_fit)
	_run_test("window rules: a taller body scrolls instead of growing the window", _test_scrolls)
	_run_test("window rules: opening B closes A; no window is shown except through open_window", _test_one_open)
	_run_test("window rules: WindowStyle chrome constants match the built window (#874)", _test_chrome)
	_run_test("window rules: a toast leaves the open window open", _test_toast)

func _openable(ui: UiSlice) -> Array:
	var keys: Array = []
	for k in ui._panels:
		if k != UiSlice.WINDOW_STATION and k != UiSlice.WINDOW_ADMIN:
			keys.append(k)
	return keys

func _test_opaque() -> void:
	var ui := _new_test_ui()
	assert_true(not ui._panels.is_empty(), "windows exist")
	for k in ui._panels:
		var sb := (ui._panels[k] as Control).get_theme_stylebox("panel") as StyleBoxFlat
		assert_true(sb != null and is_equal_approx(sb.bg_color.a, 1.0), "window %s has an alpha 1.0 background" % k)
	ui.free()

func _test_fit() -> void:
	var ui := _new_test_ui()
	for vp in SIZES:
		ui.viewport_size_override = vp
		for k in _openable(ui):
			if k == UiSlice.WINDOW_BARBER:
				ui.station_id = "bench"   # Phase 375: only a bench opens it
			ui.open_window(k)
			var p: Control = ui._panels[k]
			var r := Rect2(p.position, p.size)
			assert_true(Rect2(Vector2.ZERO, vp).encloses(r), "%s inside %s: %s" % [k, vp, r])
			ui.close_window(k)
	ui.free()

func _test_scrolls() -> void:
	var ui := _new_test_ui()
	ui.viewport_size_override = Vector2(1024, 576)
	var p: Control = ui._panels[UiSlice.WINDOW_INVENTORY]
	var scroll: ScrollContainer = p.get_meta("body_scroll")
	var body: Control = scroll.get_child(0)
	body.custom_minimum_size = Vector2(100, 5000)
	ui.open_window(UiSlice.WINDOW_INVENTORY)
	assert_true(p.size.y <= 576.0, "a 5000 px body does not grow the window past the viewport (%s)" % p.size)
	assert_true(scroll.size.y < 5000.0, "the body scrolls")
	ui.free()

func _test_one_open() -> void:
	var ui := _new_test_ui()
	ui.open_window(UiSlice.WINDOW_INVENTORY)
	ui.open_window(UiSlice.WINDOW_SKILLS)
	assert_true(not ui.is_window_open(UiSlice.WINDOW_INVENTORY), "A closed")
	assert_true(ui.is_window_open(UiSlice.WINDOW_SKILLS), "B open")
	var n := 0
	for k in ui._panels:
		if ui.is_window_open(k): n += 1
	assert_eq(n, 1, "one window open")
	ui.close_window(UiSlice.WINDOW_SKILLS)
	assert_true(not ui.any_window_open(), "closing does not reopen another")
	ui.free()
	# Source audit: a window is made visible in exactly one place, `UiSlice.open_window` (a `_panels` entry or `p`).
	var shown := 0
	for path in ["res://src/ui/ui_slice.gd", "res://src/ui/ui_windows.gd", "res://src/ui/ui_sheet_hud.gd", "res://src/ui/ui_crafting.gd"]:
		var src := FileAccess.get_file_as_string(path)
		var rx := RegEx.create_from_string("(_panels\\s*(\\[[^\\]]*\\]|\\.get\\([^)]*\\))|\\bp)\\s*\\.visible\\s*=\\s*true")
		var hits := rx.search_all(src).size()
		shown += hits
		if path != "res://src/ui/ui_slice.gd":
			assert_eq(hits, 0, "%s shows no window itself" % path)
	assert_eq(shown, 1, "exactly one place shows a window (open_window)")

func _test_chrome() -> void:
	var ui := _new_test_ui()
	for k in ui._panels:
		var p: Control = ui._panels[k]
		var margin := p.get_child(0) as MarginContainer
		var vbox := margin.get_child(0) as VBoxContainer
		var bar: Control = p.get_meta("title_bar")
		var mv := margin.get_theme_constant("margin_top") + margin.get_theme_constant("margin_bottom")
		var mh := margin.get_theme_constant("margin_left") + margin.get_theme_constant("margin_right")
		assert_eq(float(mv + vbox.get_theme_constant("separation")) + WindowStyle.TITLE_BAR_H, WindowStyle.CHROME_H, "%s chrome height" % k)
		assert_eq(float(mh), WindowStyle.CHROME_W, "%s chrome width" % k)
		assert_true(bar.get_combined_minimum_size().y <= WindowStyle.TITLE_BAR_H, "%s title bar fits its reserved height (%s)" % [k, bar.get_combined_minimum_size().y])
	ui.free()

func _test_toast() -> void:
	var ui := _new_test_ui()
	ui.open_window(UiSlice.WINDOW_INVENTORY)
	ui.push_toast("a trade request")
	assert_true(ui.is_window_open(UiSlice.WINDOW_INVENTORY), "the window stays open")
	ui.free()
