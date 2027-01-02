extends "res://src/tests/test_support.gd"
## Phase 225 — the options window: every setting round-trips through `user://settings.json` into a fresh
## load and is applied (bus volume, locale, tutorial flag, FPS cap, project settings), invalid values fall back,
## the file's other keys survive, and every label is in both catalog columns.

const GameSettings := preload("res://src/core/game_settings.gd")
const TreeMaterial := preload("res://src/world/tree_material.gd")
const CharacterMaterial := preload("res://src/character/character_material.gd")
const LocaleSettings := preload("res://src/core/locale_settings.gd")
const OptionsWindow := preload("res://src/ui/options_window.gd")
const TutorialState := preload("res://src/tutorial/tutorial_state.gd")
const I18n := preload("res://src/core/i18n.gd")
const PauseMenu := preload("res://src/ui/pause_menu.gd")

## Phase 275: every bus of `default_bus_layout.tres` that a volume option sets.
const BUSES := ["Master", "Music", "Effects", "Ambience", "UI"]

func register() -> void:
	_run_test("options: each setting is saved, reloaded in a fresh load and applied", _test_round_trip)
	_run_test("options: invalid or out-of-range values load as defaults or clamp; the file's other keys survive", _test_sanitize)
	_run_test("options: the window's controls write through and a pause menu opens it", _test_window)
	_run_test("options: boot applies every volume, saved or default, even from a file older than the option", _test_startup_volumes)
	_run_test("options: every label is a key in both en and pt_BR", _test_catalog)
	_run_test("options: the ground cover choices are exactly the keys of GROUND_COVER (#841)", _test_ground_cover_choices)
	_run_test("options #844: the settings rules are a const, so nothing changes them at runtime", _test_spec_const_844)

func _with_settings(fn: Callable) -> void:
	var old_path: String = LocaleSettings.settings_path
	var old_locale := TranslationServer.get_locale()
	var old_fps := Engine.max_fps
	var old_rings: Variant = ProjectSettings.get_setting("nihon/graphics/lod_rings")
	var old_quality: Variant = ProjectSettings.get_setting("nihon/graphics/terrain_quality")
	var old_sway: Variant = ProjectSettings.get_setting("nihon/graphics/tree_sway", true)
	var old_cover: Variant = ProjectSettings.get_setting("nihon/graphics/ground_cover_distance", 60.0)
	var old_look: Variant = ProjectSettings.get_setting(CharacterMaterial.LOOK_SETTING, true)
	var old_vol: Array = []
	for b in BUSES:
		old_vol.append(AudioServer.get_bus_volume_db(AudioServer.get_bus_index(b)))
	LocaleSettings.settings_path = "user://test_settings_p225.json"
	if FileAccess.file_exists(LocaleSettings.settings_path):
		DirAccess.remove_absolute(LocaleSettings.settings_path)
	GameSettings.values = {}
	fn.call()
	if FileAccess.file_exists(LocaleSettings.settings_path):
		DirAccess.remove_absolute(LocaleSettings.settings_path)
	LocaleSettings.settings_path = old_path
	GameSettings.values = {}
	TranslationServer.set_locale(old_locale)
	Engine.max_fps = old_fps
	ProjectSettings.set_setting("nihon/graphics/lod_rings", old_rings)
	ProjectSettings.set_setting("nihon/graphics/terrain_quality", old_quality)
	ProjectSettings.set_setting("nihon/graphics/tree_sway", old_sway)
	ProjectSettings.set_setting("nihon/graphics/ground_cover_distance", old_cover)
	ProjectSettings.set_setting(CharacterMaterial.LOOK_SETTING, old_look)
	CharacterMaterial.refresh_look()
	var i := 0
	for b in BUSES:
		var idx := AudioServer.get_bus_index(b)
		AudioServer.set_bus_volume_db(idx, old_vol[i])
		AudioServer.set_bus_mute(idx, false)
		i += 1

func _test_round_trip() -> void:
	_with_settings(func() -> void:
		var changes := {
			"volume_master": 0.5, "volume_music": 0.25, "volume_effects": 0.75, "volume_ambience": 0.4,
			"volume_ui": 0.6, "window_mode": "windowed",
			"resolution": "1600x900", "vsync": false, "view_distance": 3, "fps_cap": 120, "render_scale": 0.75,
			"scale_mode": "fsr2", "terrain_quality": "low", "tutorial": false, "mouse_sensitivity": 1.5, "invert_y": true,
			"camera_shake": false, "hit_stop": false, "fight_bars": false, "fight_numbers": false, "ground_cover": "far",
			"friend_toasts": false, "xp_sign": false, "gather_lines": false,
			"character_look": false, "ui_scale": 1.25, "captions": true, "palette": "tritanopia",
		}
		assert_eq(changes.size(), GameSettings.SPEC.size(), "the test changes every setting")
		var vp := SubViewport.new()
		for k in changes:
			assert_true(GameSettings.set_value(k, changes[k], vp), "%s is accepted" % k)
		# A fresh load from the file reads the same values back.
		GameSettings.values = {}
		var back := GameSettings.load_values()
		for k in changes:
			assert_eq(back[k], changes[k], "%s round-trips through the file" % k)
		# And each was applied.
		var db := func(b: String) -> float: return AudioServer.get_bus_volume_db(AudioServer.get_bus_index(b))
		assert_true(absf(db.call("Master") - linear_to_db(0.5)) < 0.01, "master bus volume applied")
		assert_true(absf(db.call("Music") - linear_to_db(0.25)) < 0.01, "music bus volume applied")
		assert_true(absf(db.call("Effects") - linear_to_db(0.75)) < 0.01, "effects bus volume applied")
		assert_true(absf(db.call("Ambience") - linear_to_db(0.4)) < 0.01, "ambience bus volume applied (Phase 275)")
		assert_true(absf(db.call("UI") - linear_to_db(0.6)) < 0.01, "UI bus volume applied (Phase 275)")
		assert_eq(float(ProjectSettings.get_setting("nihon/ui/scale")), 1.25, "interface scale applied (Phase 349)")
		assert_eq(str(ProjectSettings.get_setting("nihon/ui/palette")), "tritanopia", "palette applied")
		for k in ["nihon/ui/scale", "nihon/ui/palette", "nihon/ui/captions"]:
			ProjectSettings.set_setting(k, null)
		assert_eq(Engine.max_fps, 120, "FPS cap applied")
		assert_false(CharacterMaterial.look_enabled(), "the character outline is off (Phase 405)")
		assert_eq(int(ProjectSettings.get_setting("nihon/graphics/lod_rings")), 3, "view distance sets the LOD rings")
		assert_eq(int(ProjectSettings.get_setting("nihon/graphics/terrain_quality")), 0, "terrain quality applied")
		assert_false(TreeMaterial.sway_enabled(), "low terrain quality turns tree sway off (Phase 283)")
		assert_eq(float(ProjectSettings.get_setting("nihon/graphics/ground_cover_distance")), 120.0, "ground cover distance applied")
		assert_eq(vp.scaling_3d_mode, Viewport.SCALING_3D_MODE_FSR2, "FSR 2 upscaling applied")
		assert_true(is_equal_approx(vp.scaling_3d_scale, 0.75), "render scale applied")
		assert_false(bool(TutorialState.load_state()["enabled"]), "the tutorial flag is saved where the tutorial reads it")
		assert_true(is_equal_approx(GameSettings.look_scale(), 1.5) and GameSettings.look_y_sign() == -1.0, "look settings read back")
		# Language: saved preference wins, applied at once.
		assert_true(LocaleSettings.set_locale("pt_BR"), "language switches")
		assert_eq(TranslationServer.get_locale(), "pt_BR", "locale applied")
		assert_eq(LocaleSettings.saved_locale(), "pt_BR", "locale saved beside the options")
		assert_eq(GameSettings.load_values()["volume_music"], 0.25, "saving the locale kept the options")
		vp.free())

func _test_sanitize() -> void:
	_with_settings(func() -> void:
		var f := FileAccess.open(LocaleSettings.settings_path, FileAccess.WRITE)
		f.store_string(JSON.stringify({ "locale": "en", "other": 7, "options": {
			"volume_master": 9.0, "volume_music": "loud", "window_mode": "tiny", "fps_cap": -5, "vsync": 3, "bogus": 1 } }))
		f = null
		var v := GameSettings.load_values()
		assert_eq(v["volume_master"], 1.0, "a volume above 1 clamps")
		assert_eq(v["volume_music"], GameSettings.defaults()["volume_music"], "a string volume is the default")
		assert_eq(v["window_mode"], "windowed", "an unknown choice is the default")
		assert_eq(v["fps_cap"], 0, "a negative cap clamps to 0")
		assert_eq(v["vsync"], true, "a non-bool is the default")
		assert_false(GameSettings.set_value("bogus", 1), "an unknown key is refused")
		assert_true(GameSettings.set_value("invert_y", true), "a change saves")
		var raw: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(LocaleSettings.settings_path))
		assert_eq(raw["other"], 7, "unrelated keys survive a save")
		assert_eq(raw["locale"], "en", "the locale survives a save")
		assert_false((raw["options"] as Dictionary).has("tutorial"), "the tutorial switch is not duplicated under options"))

## Phase 275: a settings file from before the Ambience and UI options (and a fresh install, for every volume)
## still sets each bus to its slider's value at boot, not the layout's 0 dB.
func _test_startup_volumes() -> void:
	_with_settings(func() -> void:
		var f := FileAccess.open(LocaleSettings.settings_path, FileAccess.WRITE)
		f.store_string(JSON.stringify({ "options": { "volume_master": 0.5, "volume_music": 0.25, "volume_effects": 0.75,
			"fps_cap": 120 } }))
		f.close()
		var keys := GameSettings.startup_keys(GameSettings._read_file().get("options", {}))
		for k in GameSettings.VOLUME_BUSES:
			assert_true(keys.has(k), "%s is applied at boot" % k)
		assert_true(keys.has("fps_cap"), "a saved non-volume option is applied")
		assert_false(keys.has("window_mode") or keys.has("render_scale") or keys.has("tutorial"),
			"an unsaved window or render option, and the tutorial switch, are not")
		assert_eq(GameSettings.startup_keys({}).size(), GameSettings.VOLUME_BUSES.size(), "a fresh install applies only the volumes")
		for b in BUSES:
			AudioServer.set_bus_volume_db(AudioServer.get_bus_index(b), 0.0)
		GameSettings.load_values()
		for k in keys:
			if GameSettings.VOLUME_BUSES.has(k):
				GameSettings.apply(k)
		var db := func(b: String) -> float: return AudioServer.get_bus_volume_db(AudioServer.get_bus_index(b))
		var d: Dictionary = GameSettings.defaults()
		assert_true(absf(db.call("Music") - linear_to_db(0.25)) < 0.01, "the saved music volume is applied")
		assert_true(absf(db.call("Ambience") - linear_to_db(float(d["volume_ambience"]))) < 0.01, "ambience gets its default")
		assert_true(absf(db.call("UI") - linear_to_db(float(d["volume_ui"]))) < 0.01, "UI gets its default"))

func _test_window() -> void:
	_with_settings(func() -> void:
		var w := OptionsWindow.new()
		add_child(w)
		w.open()
		assert_true(w.is_open(), "the window opens")
		for k in GameSettings.SPEC:
			assert_true(w.control(k) != null, "a control for %s" % k)
		(w.control("fps_cap") as HSlider).value = 90
		assert_eq(Engine.max_fps, 90, "moving the slider applies at once")
		assert_eq(GameSettings.load_values()["fps_cap"], 90, "and saves")
		(w.control("vsync") as CheckButton).button_pressed = false
		assert_eq(GameSettings.load_values()["vsync"], false, "a toggle saves")
		var opt := w.control("scale_mode") as OptionButton
		opt.select(1)
		opt.item_selected.emit(1)
		assert_eq(GameSettings.load_values()["scale_mode"], "bilinear", "a choice saves")
		assert_eq(opt.get_item_text(2), I18n.t("options.scale_mode.fsr2"), "choices show catalog text, not ids")
		# A drag applies live and writes the file once, when it ends.
		var fps := w.control("fps_cap") as HSlider
		fps.drag_started.emit()
		fps.value = 45
		assert_eq(Engine.max_fps, 45, "a drag applies live")
		assert_eq(int(GameSettings._read_file()["options"]["fps_cap"]), 90, "but does not write mid-drag")
		fps.drag_ended.emit(true)
		assert_eq(int(GameSettings._read_file()["options"]["fps_cap"]), 45, "the drag's end saves")
		# Reset tutorial with no live slice turns the switch on and the checkbox shows it.
		(w.control("tutorial") as CheckButton).button_pressed = false
		w.reset_tutorial()
		assert_true((w.control("tutorial") as CheckButton).button_pressed, "reset re-syncs the tutorial switch")
		# In a live world, view distance is saved for the next world but not applied.
		var rings_before: Variant = ProjectSettings.get_setting("nihon/graphics/lod_rings")
		w.in_world = true
		var vd := w.control("view_distance") as HSlider
		vd.value = 1 if int(vd.value) != 1 else 2
		assert_eq(ProjectSettings.get_setting("nihon/graphics/lod_rings"), rings_before, "a live world keeps its rings")
		assert_eq(GameSettings.load_values()["view_distance"], int(vd.value), "the new view distance is saved")
		w.close()
		assert_false(w.is_open(), "close hides it")
		w.free()
		var m := PauseMenu.new()
		add_child(m)
		m.open()
		assert_true(m.options_enabled(), "the Esc menu's Options is live")
		m.button("options").pressed.emit()
		assert_true(m.options_window() != null and m.options_window().is_open(), "Options opens the window")
		m.close()
		assert_false(m.options_window().is_open(), "closing the menu closes the window")
		m.free())

func _test_ground_cover_choices() -> void:
	var keys: Array = GameSettings.GROUND_COVER.keys()
	assert_true(GameSettings.GROUND_COVER_CHOICES == keys, "the menu's choices are GROUND_COVER's keys, in order")
	assert_true((GameSettings.SPEC["ground_cover"]["values"] as Array) == keys, "the ground_cover rule offers the same choices")

func _test_catalog() -> void:
	var cats: Dictionary = I18n.parse_csv("res://locale/ui.csv")["catalog"]
	var keys: Array = ["options.close", "options.language", "options.tutorial_reset", "options.controls", "controls.cat.move", "controls.cat.world", "controls.cat.interface", "options.next_world"]
	for k in GameSettings.SPEC:
		keys.append("options." + str(k))
		var rule: Dictionary = GameSettings.SPEC[k]
		if str(rule["type"]) == "choice" and k != "resolution":
			for v in rule["values"]:
				keys.append("options.%s.%s" % [k, v])
	for t in OptionsWindow.TABS:
		keys.append("options.tab." + str(t))
	for k in keys:
		for loc in ["en", "pt_BR"]:
			assert_true(cats.has(loc) and str((cats[loc] as Dictionary).get(k, "")) != "", "%s is in %s" % [k, loc])


func _test_spec_const_844() -> void:
	var src := FileAccess.get_file_as_string("res://src/core/game_settings.gd")
	assert_true(src.contains("\nconst SPEC := {"), "SPEC is declared const")
	assert_false(src.contains("static var SPEC"), "not a mutable static var")
	assert_true(GameSettings.SPEC.is_read_only(), "and is read-only at runtime")
