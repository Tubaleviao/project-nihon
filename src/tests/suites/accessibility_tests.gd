extends "res://src/tests/test_support.gd"
## Phase 349 — interface scale, sound captions and colour-safe markers.

const GameSettings := preload("res://src/core/game_settings.gd")
const LocaleSettings := preload("res://src/core/locale_settings.gd")
const UiPalette := preload("res://src/ui/ui_palette.gd")
const CaptionStrip := preload("res://src/ui/caption_strip.gd")
const WindowStyle := preload("res://src/ui/window_style.gd")
const OptionsWindow := preload("res://src/ui/options_window.gd")
const FightHud := preload("res://src/battle/fight_hud.gd")
const FightReadout := preload("res://src/battle/fight_readout.gd")
const FriendsWindow := preload("res://src/ui/friends_window.gd")
const SoundEvents := preload("res://src/audio/sound_events.gd")
const I18n := preload("res://src/core/i18n.gd")

const PATH := "user://test_accessibility.json"
const SCALES := [0.75, 1.0, 1.25, 1.5, 1.75, 2.0]

func register() -> void:
	_run_test("access: the interface scale is stepped, saved, reloaded and set on the root window", _test_scale)
	_run_test("access: at every scale step every window fits a 1280x720 window", _test_scale_fit)
	_run_test("access: captions name a heard sound with its direction, merge repeats, drop the oldest and skip footsteps and far sounds", _test_captions)
	_run_test("access: captions off, a headless boot and a server build no strip", _test_captions_off)
	_run_test("access: every role has a colour in every palette and the told-apart pairs differ in lightness", _test_palette)
	_run_test("access: markers are told by shape or text too, and ask the palette", _test_markers)
	_run_test("access: the tutorial panel keeps room at twice the interface scale", _test_tutorial_at_scale)

func _with_settings(fn: Callable) -> void:
	var old_path := LocaleSettings.settings_path
	var old_values := GameSettings.values.duplicate()
	var root: Window = Engine.get_main_loop().root
	var old_factor := root.content_scale_factor
	LocaleSettings.settings_path = PATH
	DirAccess.remove_absolute(PATH)
	GameSettings.load_values()
	fn.call()
	GameSettings.values = old_values
	root.content_scale_factor = old_factor
	for setting in [GameSettings.SCALE_SETTING, GameSettings.CAPTIONS_SETTING, UiPalette.SETTING]:
		ProjectSettings.set_setting(setting, null)
	DirAccess.remove_absolute(PATH)
	LocaleSettings.settings_path = old_path

func _test_scale() -> void:
	_with_settings(func() -> void:
		var root: Window = Engine.get_main_loop().root
		assert_eq(GameSettings.get_value("ui_scale"), 1.0, "1.0 by default")
		GameSettings.set_value("ui_scale", 1.6)
		assert_eq(GameSettings.get_value("ui_scale"), 1.5, "stepped by 0.25")
		assert_eq(root.content_scale_factor, 1.5, "set on the root window")
		assert_eq(ProjectSettings.get_setting("nihon/ui/scale"), 1.5, "and in nihon/ui/scale")
		assert_eq(GameSettings.load_values()["ui_scale"], 1.5, "saved and reloaded")
		assert_eq(GameSettings.sanitize("ui_scale", 9.0), 2.0, "clamped")
		assert_eq(GameSettings.sanitize("ui_scale", 0.1), 0.75, "clamped below")
		var w := OptionsWindow.new()
		add_child(w)
		w.open()
		var slider := w.control("ui_scale") as HSlider
		slider.drag_started.emit()
		slider.value = 2.0
		assert_eq(root.content_scale_factor, 1.5, "a drag does not move the window under the pointer")
		slider.drag_ended.emit(true)
		assert_eq(root.content_scale_factor, 2.0, "it applies when the drag ends")
		w.free())

func _test_scale_fit() -> void:
	var ui := _new_test_ui()
	for scale in SCALES:
		# The visible area of a 1280x720 window, and of the project's 1152x648 base stretched into it.
		for size in [Vector2(1280, 720), Vector2(1152, 648)]:
			var vp: Vector2 = size / float(scale)
			ui.viewport_size_override = vp
			for k in ui._panels:
				if k == UiSlice.WINDOW_STATION or k == UiSlice.WINDOW_ADMIN:
					continue
				if k == UiSlice.WINDOW_BARBER:
					ui.station_id = "bench"
				ui.open_window(k)
				var p: Control = ui._panels[k]
				var r := Rect2(p.position, p.size)
				assert_true(Rect2(Vector2.ZERO, vp).encloses(r), "%s at %s inside %s: %s" % [k, scale, vp, r])
				ui.close_window(k)
			var options := OptionsWindow.new()
			options.in_world = true
			add_child(options)
			options.open()
			options.fit(vp)
			var panel: Control = options._scroll.get_parent().get_parent()
			var need := panel.get_combined_minimum_size()
			var room := WindowStyle.max_size(vp) - Vector2.ONE * 2.0 * WindowStyle.PAD
			var content := options._box.get_combined_minimum_size()
			assert_true(content.x <= room.x, "options at %s need no sideways scroll: %s in %s" % [scale, content, room])
			if scale <= 1.0:
				room.y -= options._close_button.get_combined_minimum_size().y + 8.0
				assert_true(content.y <= room.y, "options at %s need no scroll at all: %s in %s" % [scale, content, room])
			assert_true(need.x <= vp.x and need.y <= vp.y, "options at %s inside %s: %s" % [scale, vp, need])
			options.free()
	ui.free()

func _plan(event: String, at: Variant = null) -> void:
	Sound.play(event, at)

func _test_captions() -> void:
	var enabled := Sound.enabled
	var tracing := Sound.tracing
	Sound.enabled = true
	Sound.tracing = true
	Sound.trace.clear()
	Sound.set_captions(true)
	var strip: CanvasLayer = Sound.captions
	assert_true(strip != null, "the strip is built")
	strip.listener_fn = func() -> Transform3D: return Transform3D.IDENTITY   # at the origin, looking down -Z
	_plan("world.dig", Vector3(5, 0, 0))
	assert_eq(Sound.trace.size(), 1, "one sound traced")
	assert_eq(strip.lines.size(), 1, "one caption")
	assert_eq([strip.lines[0]["key"], strip.lines[0]["dir"]], ["caption.world.dig", "right"], "its key and direction")
	assert_true(str(strip.texts()[0]).contains(I18n.t("caption.world.dig")), "shown by name")
	assert_true(str(strip.texts()[0]).contains(I18n.t("caption.dir.right")), "and the side in words")
	_plan("world.dig", Vector3(-5, 0, 0))
	assert_eq([strip.lines.size(), strip.lines[0]["count"], strip.lines[0]["dir"]], [1, 2, "left"], "a repeat merges and counts")
	_plan("footstep.grass", Vector3(1, 0, 0))
	_plan("ui.click")
	_plan("world.dig", Vector3(0, 0, float(SoundEvents.event("world.dig")["maxDistance"]) + 1.0))
	assert_eq([strip.lines.size(), strip.lines[0]["count"]], [1, 2], "footsteps, clicks and far sounds add nothing")
	assert_eq(CaptionStrip.direction(Transform3D.IDENTITY, Vector3(0, 0, 4)), "behind", "behind")
	assert_eq(CaptionStrip.direction(Transform3D.IDENTITY, Vector3(0, 0, -4)), "", "ahead has no arrow")
	for event in ["world.pickup", "world.till", "world.plant", "world.eat", "world.drink"]:
		_plan(event)
	assert_eq(strip.lines.size(), CaptionStrip.MAX_LINES, "at most five")
	assert_false(strip.lines.any(func(l): return l["event"] == "world.dig"), "the sixth dropped the oldest")
	strip.step(CaptionStrip.LIFE_SEC + 0.1)
	assert_eq([strip.lines.size(), strip.texts().size()], [0, 0], "they fade away")
	for id in SoundEvents.ids():
		var key := str(SoundEvents.event(id).get("caption", ""))
		if key != "":
			assert_true(I18n.has_key(key), "%s has its catalog row" % key)
	Sound.stop_all()
	assert_true(Sound.captions == strip and is_instance_valid(strip), "stopping the sounds keeps the strip")
	Sound.set_captions(false)
	Sound.trace.clear()
	Sound.tracing = tracing
	Sound.enabled = enabled

func _test_captions_off() -> void:
	_with_settings(func() -> void:
		var enabled := Sound.enabled
		assert_eq(GameSettings.get_value("captions"), false, "off by default")
		Sound.enabled = true
		GameSettings.set_value("captions", true)
		assert_true(Sound.captions == null, "a headless boot builds no strip")
		Sound.enabled = false
		Sound.set_captions(true)
		assert_true(Sound.captions == null, "nor does a server, where sound is off")
		Sound.enabled = enabled)

func _test_palette() -> void:
	for palette in UiPalette.PALETTES:
		for role in UiPalette.ROLES:
			assert_true(UiPalette.color(role, palette) != Color.WHITE, "%s in %s" % [role, palette])
		for pair in UiPalette.TOLD_APART:
			var ratio := UiPalette.contrast(UiPalette.color(pair[0], palette), UiPalette.color(pair[1], palette))
			assert_true(ratio >= UiPalette.MIN_CONTRAST, "%s: %s against %s is %.2f" % [palette, pair[0], pair[1], ratio])
	assert_true(absf(UiPalette.contrast(Color.BLACK, Color.WHITE) - 21.0) < 0.01, "the contrast formula")
	_with_settings(func() -> void:
		GameSettings.set_value("palette", "deuteranopia")
		assert_eq(UiPalette.color("damage_taken"), UiPalette.color("damage_taken", "deuteranopia"), "the setting picks it")
		assert_eq(GameSettings.load_values()["palette"], "deuteranopia", "saved"))

func _test_markers() -> void:
	var dealt := { "text": "7", "style": FightReadout.STYLE_DEALT }
	var taken := { "text": "7", "style": FightReadout.STYLE_TAKEN }
	assert_true(FightHud.number_text(dealt) != FightHud.number_text(taken), "damage dealt and taken differ in text")
	assert_true(FriendsWindow.status_dot(true) != FriendsWindow.status_dot(false), "online and offline differ in shape")
	for online in [true, false]:
		assert_true(ThemeDB.fallback_font.has_char(FriendsWindow.status_dot(online).unicode_at(1)), "the font has the mark")
	assert_eq(FightHud.bar_color(1.0), UiPalette.color("creature_hp_high"), "the creature bar asks the palette")
	# No hard-coded colour in the bar, damage-number, online-dot or request-card code.
	for path in ["res://src/battle/fight_hud.gd", "res://src/ui/friends_window.gd", "res://src/ui/trade_request_card.gd", "res://src/ui/player_menu.gd"]:
		assert_false(FileAccess.get_file_as_string(path).contains("Color("), "%s asks UiPalette" % path)
	var player := FileAccess.get_file_as_string("res://src/player/player_slice.gd")
	var from := player.find("var hp_label")
	var to := player.find("_hud.add_child(hp_label)")
	assert_true(from > 0 and to > from and not player.substr(from, to - from).contains("Color("), "the HP bar's label asks UiPalette")
	var update := player.find("func _update_hp_bar()")
	assert_false(player.substr(update, player.find("\nfunc ", update + 10) - update).contains("Color("), "and so does its redraw")

func _test_tutorial_at_scale() -> void:
	const Card := preload("res://src/tutorial/tutorial_card.gd")
	var small := Vector2(576, 324)
	var r := Card.rect_for(small, 999.0)
	assert_true(Rect2(Vector2.ZERO, small).encloses(r) and r.size.y >= Card.MIN_ROOM, "at twice the scale the tutorial panel keeps room: %s" % r)
	assert_true(r.end.x <= small.x - Card.MINIMAP_WIDTH, "beside the minimap")
