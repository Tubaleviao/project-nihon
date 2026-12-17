extends PanelContainer
## Tutorial card (Phase 186, 326) — a small HUD panel on the right, under the minimap, that does not block play. It is
## not a window. Collapsed it shows the title and an expand control; expanded it adds the chapter, the body with the
## player's own keys, a step counter, **Dismiss** and **Turn off tutorial**. The expanded state is saved in the
## settings. A completed step shows a short check, then the next step. Only the display; `TutorialSlice` owns the state.

const I18n := preload("res://src/core/i18n.gd")
const Rules := preload("res://src/tutorial/tutorial_rules.gd")
const InputLabels := preload("res://src/ui/input_labels.gd")
const WindowShortcuts := preload("res://src/ui/window_shortcuts.gd")
const WindowStyle := preload("res://src/ui/window_style.gd")

var slice: Node = null
## The slice the `?` panel's controls drive (set by `bind`).
static var active: Node = null
## Under the windows (30), above the minimap (20) and the horizon markers (10).
const LAYER := 25
## Phase 355 — an `inputs` entry `window:<key>` names that window's shortcut.
const WINDOW_INPUT := "window:"
## Phase 326 — layout: right-aligned, below the minimap (`game_root` puts it at x -180..-12, y 12..180).
const MARGIN := 12.0
const MINIMAP_BOTTOM := 180.0
const WIDTH := 220.0
## The tallest the panel gets, and the room under it kept for the hotbar and the chat.
const MAX_HEIGHT := 260.0
const BOTTOM_RESERVE := 150.0
## Theme constants: the background's alpha (a window is 1.0) and the font sizes (a window's body is `BODY_FONT`).
const BG_ALPHA := 0.55
const FONT_SIZE := WindowStyle.BODY_FONT - 1
const SMALL_FONT_SIZE := WindowStyle.BODY_FONT - 3
## Seconds the check stays after a step completes.
const CHECK_SECONDS := 1.5

var _toggle: Button
var _body_box: VBoxContainer
var _scroll: ScrollContainer
var _chapter: Label
var _title: Label
var _body: Label
var _counter: Label
var _check: Label
var _check_left: float = 0.0
var _dismiss: Button
var _off: Button

func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(WIDTH, 0)
	var style := WindowStyle.opaque_style()
	style.bg_color = Color(WindowStyle.BG.r, WindowStyle.BG.g, WindowStyle.BG.b, BG_ALPHA)
	style.set_content_margin_all(6)
	add_theme_stylebox_override("panel", style)
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(box)
	var head := HBoxContainer.new()
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(head)
	_title = Label.new()
	_title.add_theme_font_size_override("font_size", FONT_SIZE)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_title.custom_minimum_size = Vector2(WIDTH - 50.0, 0)
	head.add_child(_title)
	_toggle = Button.new()
	_toggle.focus_mode = Control.FOCUS_NONE
	_toggle.flat = true
	_toggle.add_theme_font_size_override("font_size", FONT_SIZE)
	_toggle.pressed.connect(func() -> void: if slice != null: slice.set_expanded(not slice.is_expanded()))
	head.add_child(_toggle)
	_body_box = VBoxContainer.new()
	_body_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_body_box)
	_chapter = Label.new()
	_chapter.add_theme_font_size_override("font_size", SMALL_FONT_SIZE)
	_chapter.add_theme_color_override("font_color", Color(1.0, 0.85, 0.3))
	_body_box.add_child(_chapter)
	_body = Label.new()
	_body.add_theme_font_size_override("font_size", FONT_SIZE)
	_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body.custom_minimum_size = Vector2(WIDTH - 16.0, 0)
	# A long description scrolls instead of growing the panel over the hotbar and the chat (`fit_to`).
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	_body_box.add_child(_scroll)
	_scroll.add_child(_body)
	_check = Label.new()
	_check.add_theme_font_size_override("font_size", FONT_SIZE)
	_check.add_theme_color_override("font_color", Color(0.5, 1.0, 0.5))
	box.add_child(_check)
	_counter = Label.new()
	_counter.add_theme_font_size_override("font_size", SMALL_FONT_SIZE)
	_body_box.add_child(_counter)
	var row := HBoxContainer.new()
	_body_box.add_child(row)
	_dismiss = Button.new()
	_dismiss.focus_mode = Control.FOCUS_NONE
	_dismiss.add_theme_font_size_override("font_size", SMALL_FONT_SIZE)
	_dismiss.pressed.connect(func() -> void: if slice != null: slice.dismiss_current())
	row.add_child(_dismiss)
	_off = Button.new()
	_off.focus_mode = Control.FOCUS_NONE
	_off.add_theme_font_size_override("font_size", SMALL_FONT_SIZE)
	_off.pressed.connect(func() -> void: if slice != null: slice.set_enabled(false))
	row.add_child(_off)
	visible = false

## The panel's rectangle in `viewport` for a panel `height` tall: right-aligned, under the minimap, at most
## `MAX_HEIGHT` and never lower than the room kept for the hotbar and the chat.
static func rect_for(viewport: Vector2, height: float) -> Rect2:
	var top := MINIMAP_BOTTOM + MARGIN
	var room := maxf(viewport.y - BOTTOM_RESERVE - top, 0.0)
	var w := minf(WIDTH, maxf(viewport.x - 2.0 * MARGIN, 1.0))
	return Rect2(viewport.x - MARGIN - w, top, w, minf(height, minf(MAX_HEIGHT, room)))

## Place the panel for `viewport` (its own size follows the content, clamped by `rect_for`).
func fit_to(viewport: Vector2) -> void:
	_scroll.custom_minimum_size.y = 0.0
	reset_size()
	var room := rect_for(viewport, INF).size.y
	var allowed := maxf(room - size.y, 0.0)
	_scroll.custom_minimum_size.y = clampf(_body.get_combined_minimum_size().y, 0.0, allowed)
	reset_size()
	var r := rect_for(viewport, size.y)
	offset_left = r.position.x - viewport.x
	offset_right = r.end.x - viewport.x
	offset_top = r.position.y
	offset_bottom = r.end.y

func bind(tutorial: Node) -> void:
	slice = tutorial
	active = tutorial
	if not GameBus.tutorial_changed.is_connected(refresh):
		GameBus.tutorial_changed.connect(refresh)
		GameBus.locale_changed.connect(func(_l: String) -> void: refresh())
	refresh()

## The player's own key text for each input action a step names, from the `?` rows.
static func keys_for(step: Dictionary, rows: Array) -> String:
	var out: Array = []
	for action in step["inputs"]:
		if str(action).begins_with(WINDOW_INPUT):   # Phase 355: a window's shortcut, from the shortcut table
			var label := WindowShortcuts.label_of(str(action).substr(WINDOW_INPUT.length()))
			if label != "":
				out.append(label)
			continue
		for row in rows:
			if str(row["action"]) == str(action) and str(row["keys"]) != "":
				out.append(str(row["keys"]))
	return " / ".join(out)

## Phase 289 — a step's body. Bodies of timed-work steps (chop, dig, mine) carry `{0}`, the shared
## `tutorial.hold_hint` naming the input to hold (Shift + click for a step that mines, a click otherwise); other
## bodies have no placeholder and read unchanged. `{1}` is the interact key, `{2}` (Phase 316) the crafting
## window's shortcut, read from the shortcut table.
static func body_text(step: Dictionary) -> String:
	var kind := "block" if (step.get("inputs", []) as Array).has("mine") else "tree"
	var hold := I18n.t("tutorial.hold_hint", [InputLabels.work_input(kind)])
	return I18n.t("tutorial.%s.body" % str(step["id"]), [hold, InputLabels.action_keys(InputLabels.INTERACT), WindowShortcuts.label_of("crafting")])

## The body with the player's keys for the step's inputs on a line under it.
static func full_text(step: Dictionary, rows: Array) -> String:
	var keys := keys_for(step, rows)
	return body_text(step) + ("\n" + keys if keys != "" else "")

## Redraw for the current step (a completed one keeps its check for CHECK_SECONDS first).
func refresh() -> void:
	if slice == null:
		return
	var step: Dictionary = slice.current_step()
	if step.is_empty() and _check_left <= 0.0:
		visible = false
		return
	visible = true
	var open: bool = slice.is_expanded()
	_body_box.visible = open
	_toggle.text = "-" if open else "+"
	_toggle.tooltip_text = I18n.t("tutorial.collapse" if open else "tutorial.expand")
	_dismiss.text = I18n.t("tutorial.dismiss")
	_off.text = I18n.t("tutorial.turn_off")
	_check.text = I18n.t("tutorial.done") if _check_left > 0.0 else ""
	if step.is_empty():
		return
	var id := str(step["id"])
	var rows: Array = load("res://src/ui/ui_slice.gd").controls_rows()
	_chapter.text = I18n.t("tutorial.chapter.%s" % step["chapter"])
	_title.text = I18n.t("tutorial.%s.title" % id)
	_body.text = full_text(step, rows)
	if is_inside_tree():
		fit_to(get_viewport().get_visible_rect().size)
	var steps: Array = slice.steps()
	var done: int = (slice.state["done"] as Array).size()
	_counter.text = I18n.t("tutorial.counter", [mini(done + 1, steps.size()), steps.size()])

## A step just completed: show the check for a moment, then the next card.
func show_check() -> void:
	_check_left = CHECK_SECONDS
	refresh()

func _process(delta: float) -> void:
	if _check_left > 0.0:
		_check_left -= delta
		if _check_left <= 0.0:
			refresh()

## The `?` panel's tutorial toggle. Restart lives only in the options window's Game tab (Phase 327). It is in the
## "tutorial_settings" group so a rebuild of the key rows keeps it.
static func add_settings(box: Control) -> void:
	var toggle := CheckButton.new()
	toggle.focus_mode = Control.FOCUS_NONE
	toggle.add_to_group("tutorial_settings")
	toggle.name = "TutorialToggle"
	box.add_child(toggle)
	toggle.text = I18n.t("tutorial.toggle")
	toggle.toggled.connect(func(on: bool) -> void: if is_instance_valid(active): active.set_enabled(on))
	var sync := func() -> void:
		if is_instance_valid(active):
			toggle.set_pressed_no_signal(bool(active.state["enabled"]))
		toggle.text = I18n.t("tutorial.toggle")
	GameBus.tutorial_changed.connect(sync)
	var on_locale := func(_l: String) -> void: sync.call()
	GameBus.locale_changed.connect(on_locale)
	toggle.tree_exiting.connect(func() -> void:
		GameBus.tutorial_changed.disconnect(sync)
		GameBus.locale_changed.disconnect(on_locale))
	sync.call()
