extends VBoxContainer
## Phase 373 — the small sign beside the hotbar when the local player earns experience: the skill's icon and "+N", gone
## in about a second and a half. Gains of one skill inside that time add up in one row. It never takes the mouse.

const I18n := preload("res://src/core/i18n.gd")
const UiIcons := preload("res://src/ui/ui_icons.gd")
const GameSettings := preload("res://src/core/game_settings.gd")

const SHOW_SECONDS := 1.5
## The last part of `SHOW_SECONDS` the row fades over.
const FADE_SECONDS := 0.6
## Rows on screen at once; the oldest gives way.
const MAX_ROWS := 4
const ICON_PX := 20.0

## { skill: { amount, left (seconds), row, label } }, oldest first.
var _rows: Dictionary = {}

func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	anchor_left = 0.5
	anchor_right = 0.5
	anchor_top = 1.0
	anchor_bottom = 1.0
	offset_left = 312.0   # the hotbar ends at 300
	offset_right = 312.0
	offset_top = -13.0
	offset_bottom = -12.0
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	set_process(false)

func _ready() -> void:
	GameBus.own_skill_xp_gained.connect(add_gain)
	GameBus.locale_changed.connect(func(_l: String) -> void: _relabel())

func add_gain(skill: String, delta: int) -> void:
	if delta <= 0 or not bool(GameSettings.get_value("xp_sign")):
		return
	if not _rows.has(skill):
		while _rows.size() >= MAX_ROWS:
			_drop(str(_rows.keys()[0]))
		_rows[skill] = _new_row(skill)
	var r: Dictionary = _rows[skill]
	r["amount"] = int(r["amount"]) + delta
	r["left"] = SHOW_SECONDS
	(r["row"] as Control).modulate.a = 1.0
	_relabel()
	set_process(true)

## What is on screen: { skill: amount }.
func shown() -> Dictionary:
	var out := {}
	for skill in _rows:
		out[skill] = int(_rows[skill]["amount"])
	return out

func text_of(skill: String) -> String:
	return (_rows[skill]["label"] as Label).text if _rows.has(skill) else ""

func _process(delta: float) -> void:
	advance(delta)

func advance(delta: float) -> void:
	for skill: String in _rows.keys():
		var r: Dictionary = _rows[skill]
		r["left"] = float(r["left"]) - delta
		if float(r["left"]) <= 0.0:
			_drop(skill)
		else:
			(r["row"] as Control).modulate.a = clampf(float(r["left"]) / FADE_SECONDS, 0.0, 1.0)
	set_process(not _rows.is_empty())

func _drop(skill: String) -> void:
	var row: Control = _rows[skill]["row"]
	_rows.erase(skill)
	remove_child(row)
	row.free()

func _new_row(skill: String) -> Dictionary:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var tex: Texture2D = UiIcons.load_icon(UiIcons.skill_key(skill))
	if tex != null:
		var icon := TextureRect.new()
		icon.texture = tex
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.custom_minimum_size = Vector2(ICON_PX, ICON_PX)
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(icon)
	var label := Label.new()
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", 14)
	label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	label.add_theme_constant_override("outline_size", 4)
	row.add_child(label)
	add_child(row)
	return { "amount": 0, "left": SHOW_SECONDS, "row": row, "label": label, "icon": tex != null }

## A skill with no icon is named, so the sign never says only a number.
func _relabel() -> void:
	for skill: String in _rows:
		var r: Dictionary = _rows[skill]
		(r["label"] as Label).text = I18n.t("hud.xp_gain", [int(r["amount"])]) if bool(r["icon"]) \
			else I18n.t("hud.xp_gain_named", [int(r["amount"]), I18n.content("skill", skill)])
