extends VBoxContainer
## Phase 346 — the controls window's content: the legend (`controls_rows()`, filled by `UiSlice`) and under it one
## row per rebindable action with Change and Reset, plus Reset all. Change waits for the next key or mouse button
## (Esc cancels); a key another action holds is refused, naming it, until the player confirms a swap. Every write
## goes through `InputBinds`; `announce` then re-renders whatever names a key.

const I18n := preload("res://src/core/i18n.gd")
const InputBinds := preload("res://src/ui/input_binds.gd")
const InputLabels := preload("res://src/ui/input_labels.gd")

const VIEW_SIZE := Vector2(580, 420)

var waiting := ""          # the action waiting for its new key
var pending: Dictionary = {}   # a refused change offered as a swap: { action, code, reset }
var scroll: ScrollContainer = null
var status: Label = null
var swap_button: Button = null
var cancel_button: Button = null
var reset_all_button: Button = null
var note: Label = null
## action -> { name: Label, key: Label, change: Button, reset: Button }
var rows: Dictionary = {}
var _heads: Dictionary = {}   # category -> Label
var _message: Array = []   # [key, args_fn] of the status line, re-rendered on a language switch

func _init(legend: Control = null) -> void:
	name = "ControlsPanel"
	add_theme_constant_override("separation", 6)
	status = Label.new()
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.custom_minimum_size = Vector2(200, 0)
	add_child(status)
	var bar := HBoxContainer.new()   # under the sentence, so a long one never pushes the buttons out of the window
	add_child(bar)
	swap_button = _button(bar, confirm_swap)
	cancel_button = _button(bar, cancel)
	scroll = ScrollContainer.new()
	scroll.custom_minimum_size = VIEW_SIZE
	add_child(scroll)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(box)
	if legend != null:
		box.add_child(legend)
	box.add_child(HSeparator.new())
	_build_rows(box)
	reset_all_button = _button(box, reset_all)
	note = Label.new()
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.custom_minimum_size = Vector2(320, 0)
	box.add_child(note)
	refresh()

func _button(parent: Control, on_press: Callable) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(on_press)
	parent.add_child(b)
	return b

func _build_rows(box: VBoxContainer) -> void:
	var grid := GridContainer.new()
	grid.name = "binds_grid"
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 10)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(grid)
	for cat in InputLabels.CATEGORIES:
		var head := Label.new()
		head.add_theme_font_size_override("font_size", 16)
		grid.add_child(head)
		for i in 3:
			grid.add_child(Control.new())
		_heads[cat] = head
		for action in InputBinds.actions():
			if InputBinds.category_of(action) != cat:
				continue
			var label := Label.new()
			label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			label.custom_minimum_size = Vector2(190, 0)
			label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			grid.add_child(label)
			var key := Label.new()
			key.custom_minimum_size = Vector2(90, 0)
			key.add_theme_color_override("font_color", Color(1.0, 0.85, 0.3))
			grid.add_child(key)
			rows[action] = { "name": label, "key": key, "change": _button(grid, start.bind(action)),
				"reset": _button(grid, reset.bind(action)) }

## The list's viewport, smaller in a small (or scaled up) game window so the window itself never outgrows it.
func fit(viewport: Vector2) -> void:
	scroll.custom_minimum_size = Vector2(clampf(viewport.x - 72.0, 200.0, VIEW_SIZE.x), clampf(viewport.y - 170.0, 100.0, VIEW_SIZE.y))

func _ready() -> void:
	GameBus.locale_changed.connect(_on_locale_changed)
	get_viewport().size_changed.connect(_fit_to_view)
	_fit_to_view()

func _fit_to_view() -> void:
	fit(get_viewport().get_visible_rect().size)

func _exit_tree() -> void:
	if GameBus.locale_changed.is_connected(_on_locale_changed):
		GameBus.locale_changed.disconnect(_on_locale_changed)

func _on_locale_changed(_l: String) -> void:
	refresh()

## An action's name in the player's language.
static func action_name(action: String) -> String:
	if action.begins_with(InputBinds.WINDOW_PREFIX):
		return I18n.t("controls.bind.open_window", [I18n.t("dock." + action.substr(InputBinds.WINDOW_PREFIX.length()))])
	if action.begins_with(InputBinds.HOTBAR_PREFIX):
		return I18n.t("controls.bind.hotbar_box", [action.substr(InputBinds.HOTBAR_PREFIX.length()).to_int() + 1])
	return I18n.t("controls.bind.action." + action)

## The bind as shown: the key or button, "Alt+X" for a window.
static func bind_text(action: String) -> String:
	var code := InputBinds.code_of(action)
	var text := InputLabels.code_name(code)
	if action == "jump" or action.begins_with("map_zoom"):
		text = InputLabels.action_keys(action) if code != 0 else text
	if code != 0 and InputBinds.context_of(action) == InputBinds.WINDOW:
		return "%s+%s" % [I18n.t("controls.key.alt"), text]
	return text

func refresh() -> void:
	for cat in _heads:
		(_heads[cat] as Label).text = I18n.t("controls.cat." + str(cat))
	for action in rows:
		var r: Dictionary = rows[action]
		(r["name"] as Label).text = action_name(action)
		(r["key"] as Label).text = bind_text(action)
		(r["change"] as Button).text = I18n.t("controls.bind.change")
		(r["reset"] as Button).text = I18n.t("controls.bind.reset")
		(r["reset"] as Button).disabled = InputBinds.is_default(action)
	swap_button.text = I18n.t("controls.bind.swap")
	cancel_button.text = I18n.t("controls.bind.cancel")
	reset_all_button.text = I18n.t("controls.bind.reset_all")
	note.text = I18n.t("controls.bind.fixed_note")
	status.text = "" if _message.is_empty() else I18n.t(str(_message[0]), (_message[1] as Callable).call())
	swap_button.visible = not pending.is_empty()
	cancel_button.visible = not pending.is_empty() or waiting != ""

func _say(key: String, args_fn: Callable = func() -> Array: return []) -> void:
	_message = [] if key == "" else [key, args_fn]
	refresh()

## The Change button: the next key or mouse button is `action`'s.
func start(action: String) -> void:
	waiting = action
	pending = {}
	_say("controls.bind.waiting", func() -> Array: return [action_name(action)])

func cancel() -> void:
	waiting = ""
	pending = {}
	_say("")

## Offer `event` to a waiting Change. True when it was taken (the caller marks it handled).
func capture(event: InputEvent) -> bool:
	if waiting == "" or not event.is_pressed() or event.is_echo():
		return false
	if event is InputEventKey:
		var k := event as InputEventKey
		var code := InputBinds.code_of_event(k)
		if code == KEY_ESCAPE:
			cancel()
			return true
		if code in [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META]:
			return true   # a modifier alone: keep waiting
		if InputBinds.context_of(waiting) != InputBinds.WINDOW and (k.alt_pressed or k.ctrl_pressed or k.meta_pressed):
			return true   # a chord is not a bind
		offer(code)
		return true
	if event is InputEventMouseButton:
		var button := (event as InputEventMouseButton).button_index
		if InputBinds.key_only(waiting) or not InputBinds.MOUSE_BINDABLE.has(button):
			return false   # the wheel still scrolls, and a click still reaches Cancel
		offer(-int(button))
		return true
	return false

## Give `code` to the waiting action. The result is `InputBinds.plan`'s.
func offer(code: int) -> Dictionary:
	var action := waiting
	var res := InputBinds.bind(action, code)
	if res["ok"]:
		_done()
	elif res["reason"] == "conflict":
		waiting = ""
		pending = { "action": action, "code": code, "reset": false }
		var other := str(res["other"])
		_say("controls.bind.conflict", func() -> Array: return [InputLabels.code_name(code), action_name(other)])
	else:
		_say("controls.bind.refused", func() -> Array: return [InputLabels.code_name(code)])
	return res

func confirm_swap() -> void:
	if pending.is_empty():
		return
	var action := str(pending["action"])
	if pending["reset"]:
		InputBinds.reset(action, true)
	else:
		InputBinds.bind(action, int(pending["code"]), true)
	_done()

func reset(action: String) -> void:
	waiting = ""
	pending = {}
	var res := InputBinds.reset(action)
	if res["ok"]:
		_done()
		return
	pending = { "action": action, "code": 0, "reset": true }
	var other := str(res["other"])
	_say("controls.bind.reset_conflict", func() -> Array: return [action_name(other)])

func reset_all() -> void:
	InputBinds.reset_all()
	_done()

func _done() -> void:
	waiting = ""
	pending = {}
	_message = []
	InputBinds.announce(GameBus)
	refresh()

func _input(event: InputEvent) -> void:
	if waiting == "":
		return
	if not is_visible_in_tree():
		cancel()   # the window was closed while waiting
		return
	if capture(event):
		get_viewport().set_input_as_handled()
