extends Control
## Phase 225 — the options window: Sound, Graphics and Game tabs over `GameSettings`. Reached from the main
## menu and the Esc menu (each owns one). Every control writes through `GameSettings.set_value`, so a change
## is validated, saved and applied at once. Labels are catalog keys (`options.*`) re-rendered on a language
## switch. Presentation only: no state of its own beyond the controls.

const I18n := preload("res://src/core/i18n.gd")
const GameSettings := preload("res://src/core/game_settings.gd")
const LocaleSettings := preload("res://src/core/locale_settings.gd")
const InputBinds := preload("res://src/ui/input_binds.gd")
const WindowStyle := preload("res://src/ui/window_style.gd")
const TutorialCard := preload("res://src/tutorial/tutorial_card.gd")

signal closed
## Phase 327 — the Game tab's Controls button; the host of the window (the Esc menu) closes this window and opens the controls window.
signal controls_requested
## Phase 374 — the Game tab's Respawn button, confirmed; the Esc menu closes and the `/respawn` command goes out.
signal respawn_requested

const TOGGLE_W := 320.0
const TABS := ["sound", "graphics", "game"]

var _tabs: TabContainer = null
var _scroll: ScrollContainer = null
var _toggles: GridContainer = null
var _box: VBoxContainer = null
var _controls := {}   # setting key → Control
var _labels: Array = []   # [{ node, key }] re-localized on a language switch
var _language_button: Button = null
var _close_button: Button = null
var _controls_button: Button = null
var _respawn_button: Button = null
var _respawn_confirm: ConfirmationDialog = null
var _key_ui: VBoxContainer = null   # Phase 337: Back up key / Restore key
var _choices := {}   # setting key → OptionButton, its items re-localized on a language switch
var _world_note: Label = null
var _dragging := ""   # the slider key being dragged: applied live, saved when the drag ends

## Set by the Esc menu: a world is running, so WORLD_KEYS are saved for the next world, not applied.
var in_world := false:
	set(v):
		in_world = v
		if _world_note != null:
			_world_note.visible = v
		if _controls_button != null:
			_controls_button.visible = v
		if _respawn_button != null:
			_respawn_button.visible = v

func _init() -> void:
	name = "OptionsWindow"
	visible = false
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var dim := ColorRect.new()
	dim.color = Color(0.0, 0.0, 0.0, 0.6)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(560, 0)
	center.add_child(panel)
	var frame := VBoxContainer.new()
	frame.add_theme_constant_override("separation", 8)
	panel.add_child(frame)
	_scroll = ScrollContainer.new()   # Phase 349: a large interface scale scrolls the window instead of cutting it
	frame.add_child(_scroll)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(box)
	_box = box
	_tabs = TabContainer.new()
	_tabs.custom_minimum_size = Vector2(0, 540)   # every Game tab row fits; with Close and the frame, inside a 648 px viewport
	box.add_child(_tabs)
	for t in TABS:
		var page := VBoxContainer.new()
		page.name = t
		page.add_theme_constant_override("separation", 6)
		_tabs.add_child(page)
	for key in GameSettings.SPEC:
		var rule: Dictionary = GameSettings.SPEC[key]
		_add_row(_tabs.get_node(str(rule["tab"])) as VBoxContainer, key, rule)
	_build_game_extras(_tabs.get_node("game") as VBoxContainer)
	_world_note = Label.new()
	_world_note.name = "world_note"
	_world_note.visible = in_world
	_world_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	(_tabs.get_node("graphics") as VBoxContainer).add_child(_world_note)
	_labels.append({ "node": _world_note, "key": "next_world" })
	_close_button = Button.new()
	_close_button.name = "Close"
	_close_button.pressed.connect(close)
	frame.add_child(_close_button)   # outside the scroll: always in view

func _ready() -> void:
	GameBus.locale_changed.connect(_on_locale_changed)
	GameBus.tutorial_changed.connect(_sync)
	get_viewport().size_changed.connect(fit)
	_box.minimum_size_changed.connect(fit)   # wrapped labels know their height only after a layout pass
	relocalize()

func _exit_tree() -> void:
	if GameBus.locale_changed.is_connected(_on_locale_changed):
		GameBus.locale_changed.disconnect(_on_locale_changed)
	if GameBus.tutorial_changed.is_connected(_sync):
		GameBus.tutorial_changed.disconnect(_sync)

## The window at most as large as `viewport` (the game's when zero).
func fit(viewport: Vector2 = Vector2.ZERO) -> void:
	if viewport == Vector2.ZERO:
		if not is_inside_tree():
			return
		viewport = get_viewport().get_visible_rect().size
	if _toggles != null:   # each switch takes up to TOGGLE_W, so its label stays on one line where there is room
		var w := clampf((viewport.x - 2.0 * (WindowStyle.MARGIN + WindowStyle.PAD) - 16.0) * 0.5, 200.0, TOGGLE_W)
		for c in _toggles.get_children():
			(c as Control).custom_minimum_size.x = w
	var close_h := _close_button.get_combined_minimum_size().y + 8.0
	WindowStyle.fit_scroll(_scroll, _box, viewport - Vector2(0.0, close_h))

func _label(parent: Control, key: String) -> Label:
	var l := Label.new()
	l.custom_minimum_size = Vector2(190, 0)
	parent.add_child(l)
	_labels.append({ "node": l, "key": key })
	return l

func _add_row(page: VBoxContainer, key: String, rule: Dictionary) -> void:
	if str(rule["type"]) == "bool":
		var parent: Control = page
		if str(rule["tab"]) == "game":   # ten switches: two to a line, so the tab still fits
			if _toggles == null:
				_toggles = GridContainer.new()
				_toggles.name = "toggles"
				_toggles.columns = 2
				_toggles.add_theme_constant_override("h_separation", 16)
				page.add_child(_toggles)
			parent = _toggles
		var c := CheckButton.new()
		c.focus_mode = Control.FOCUS_NONE
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if parent == _toggles:   # two to a line: a long label wraps instead of widening the window
			c.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		c.toggled.connect(func(on: bool) -> void: _commit(key, on))
		parent.add_child(c)
		_controls[key] = c
		_labels.append({ "node": c, "key": key })
		return
	var row := HBoxContainer.new()
	row.name = key
	page.add_child(row)
	_label(row, key)
	match str(rule["type"]):
		"choice":
			var o := OptionButton.new()
			o.focus_mode = Control.FOCUS_NONE
			for v in rule["values"]:
				o.add_item(choice_text(key, str(v)))
			o.item_selected.connect(func(i: int) -> void: _commit(key, str(rule["values"][i])))
			row.add_child(o)
			_controls[key] = o
			_choices[key] = o
		_:
			var s := HSlider.new()
			s.focus_mode = Control.FOCUS_NONE
			s.custom_minimum_size = Vector2(220, 0)
			s.min_value = float(rule["min"])
			s.max_value = float(rule["max"])
			s.step = float(rule.get("step", 1.0 if str(rule["type"]) == "int" else 0.05))
			s.drag_started.connect(func() -> void: _dragging = key)
			s.drag_ended.connect(func(_changed: bool) -> void:
				_dragging = ""
				GameSettings.save()
				if key == "ui_scale":
					GameSettings.apply(key))
			s.value_changed.connect(func(v: float) -> void: _commit(key, v))
			row.add_child(s)
			_controls[key] = s

func _build_game_extras(page: VBoxContainer) -> void:
	var lang_row := HBoxContainer.new()
	lang_row.name = "language"
	page.add_child(lang_row)
	_label(lang_row, "language")
	_language_button = Button.new()
	_language_button.focus_mode = Control.FOCUS_NONE
	_language_button.pressed.connect(func() -> void: LocaleSettings.set_locale(LocaleSettings.next_locale(), GameBus))
	lang_row.add_child(_language_button)
	var reset := Button.new()
	reset.name = "tutorial_reset"
	reset.focus_mode = Control.FOCUS_NONE
	reset.pressed.connect(reset_tutorial)
	page.add_child(reset)
	_labels.append({ "node": reset, "key": "tutorial_reset" })
	_controls_button = Button.new()
	_controls_button.name = "controls_button"
	_controls_button.focus_mode = Control.FOCUS_NONE
	_controls_button.visible = in_world   # the controls window belongs to a running world
	_controls_button.pressed.connect(func() -> void: controls_requested.emit())
	page.add_child(_controls_button)
	_labels.append({ "node": _controls_button, "key": "controls" })
	_respawn_button = Button.new()
	_respawn_button.name = "respawn_button"
	_respawn_button.focus_mode = Control.FOCUS_NONE
	_respawn_button.visible = in_world
	_respawn_button.pressed.connect(func() -> void: _respawn_confirm.popup_centered())
	page.add_child(_respawn_button)
	_labels.append({ "node": _respawn_button, "key": "respawn" })
	_respawn_confirm = ConfirmationDialog.new()   # it kills the character: ask first
	_respawn_confirm.name = "respawn_confirm"
	_respawn_confirm.dialog_autowrap = true
	_respawn_confirm.min_size = Vector2i(420, 0)
	_respawn_confirm.confirmed.connect(func() -> void: respawn_requested.emit())
	add_child(_respawn_confirm)
	_key_ui = preload("res://src/ui/key_backup_ui.gd").new()   # Phase 337
	page.add_child(_key_ui)

## Write one option and apply it; the live tutorial slice (when there is one) keeps its own state in step.
## A slider mid-drag applies without writing the file; WORLD_KEYS in a live world are saved, not applied.
func _commit(key: String, value: Variant) -> void:
	# The interface scale applies when the drag ends: applied live it would move the slider from under the pointer.
	GameSettings.set_value(key, value, null, _dragging != key,
		not (in_world and GameSettings.WORLD_KEYS.has(key)) and not (key == "ui_scale" and _dragging == key))
	if key == "palette":
		InputBinds.announce(GameBus)   # whatever is coloured by role redraws
	if key == "tutorial" and is_instance_valid(TutorialCard.active):
		TutorialCard.active.set_enabled(bool(value))

func reset_tutorial() -> void:
	if is_instance_valid(TutorialCard.active):
		TutorialCard.active.restart()
	else:
		GameSettings.reset_tutorial()
		GameSettings.set_value("tutorial", true)
		_sync()

## Put every control on the value now in effect, without writing it back.
func _sync() -> void:
	GameSettings.load_values()
	for key in _controls:
		var c: Control = _controls[key]
		var v: Variant = GameSettings.get_value(key)
		if c is CheckButton:
			(c as CheckButton).set_pressed_no_signal(bool(v))
		elif c is OptionButton:
			(c as OptionButton).select((GameSettings.SPEC[key]["values"] as Array).find(v))
		elif c is HSlider:
			(c as HSlider).set_value_no_signal(float(v))

func _on_locale_changed(_l: String) -> void:
	relocalize()

func relocalize() -> void:
	for e in _labels:
		(e["node"] as Control).set("text", I18n.t("options." + str(e["key"])))
	for i in TABS.size():
		_tabs.set_tab_title(i, I18n.t("options.tab." + str(TABS[i])))
	_language_button.text = _language_text()
	if _key_ui != null:
		_key_ui.relocalize()
	_close_button.text = I18n.t("options.close")
	_respawn_confirm.title = I18n.t("options.respawn")
	_respawn_confirm.dialog_text = I18n.t("options.respawn_ask")
	_respawn_confirm.ok_button_text = I18n.t("options.respawn")
	_respawn_confirm.cancel_button_text = I18n.t("options.respawn_cancel")
	for key in _choices:
		var o: OptionButton = _choices[key]
		var vals: Array = GameSettings.SPEC[key]["values"]
		for i in vals.size():
			o.set_item_text(i, choice_text(key, str(vals[i])))

## A choice's label: `options.<key>.<value>` when the catalog has it (resolutions show as they are).
static func choice_text(key: String, value: String) -> String:
	var k := "options.%s.%s" % [key, value]
	return I18n.t(k) if I18n.has_key(k) else value

func _language_text() -> String:
	var loc := LocaleSettings.current()
	var key := "locale." + loc
	return I18n.t("settings.language", [I18n.t(key) if I18n.has_key(key) else loc])

func is_open() -> bool:
	return visible

func open() -> void:
	_sync()
	relocalize()
	visible = true
	fit()

func close() -> void:
	if visible:
		visible = false
		closed.emit()

## The control for a setting key (the suite drives them).
func control(key: String) -> Control:
	return _controls.get(key)
