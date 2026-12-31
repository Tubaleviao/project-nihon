extends VBoxContainer
## Phase 236 — the Barber window, opened only with E at a placed Stylist Bench (Phase 375). It lists the hair styles
## of the player's gender and the hair colours the creation screen offers. A style needs scissors in the pack, a colour
## the matching dye, and both a Stylist Bench within station reach: without them the choices are greyed. The client only
## sends the choice (`barber_intent`); the host checks the item and the bench in reach itself and answers with a system
## message and the new look.

const I18n := preload("res://src/core/i18n.gd")
const CreationRules := preload("res://src/character/creation_rules.gd")
const BarberRules := preload("res://src/character/barber_rules.gd")
const BarberSliceScript := preload("res://src/character/barber_slice.gd")

var _sl: Node
var _hint: Label
var _styles: HBoxContainer
var _colors: HBoxContainer
## Section heading Label -> its catalog key.
var _headings: Dictionary = {}
## What the last redraw showed (bench in reach, hair, colour): `_process` redraws when it changes.
var _shown_sig: Array = []

func setup(sl: Node) -> void:
	_sl = sl
	add_theme_constant_override("separation", 6)
	_hint = Label.new()
	_hint.name = "BarberHint"
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.custom_minimum_size = Vector2(420, 0)
	add_child(_hint)
	_add_heading("ui.barber_styles")
	_styles = HBoxContainer.new()
	_styles.name = "BarberStyles"
	add_child(_styles)
	_add_heading("ui.barber_colors")
	_colors = HBoxContainer.new()
	_colors.name = "BarberColors"
	add_child(_colors)
	visibility_changed.connect(refresh)
	GameBus.inventory_changed.connect(_on_inventory_changed)
	GameBus.locale_changed.connect(_on_locale_changed)
	refresh()

func _add_heading(key: String) -> void:
	var heading := Label.new()
	heading.text = I18n.t(key)
	add_child(heading)
	_headings[heading] = key

## The language changed: the two headings, and the hint, which `refresh` writes.
func _on_locale_changed(_locale: String) -> void:
	for heading: Label in _headings:
		heading.text = I18n.t(_headings[heading])
	refresh()

func _signature() -> Array:
	var state: Dictionary = _sl._creation_state if _sl != null else {}
	return [bench_in_reach(), state.get("hair", ""), state.get("hairColor", -1)]

## The new look arrives after the inventory change that paid for it, and the bench is only checked at a redraw:
## redraw while open when either differs from what is shown.
func _process(_delta: float) -> void:
	if is_visible_in_tree() and _styles != null and _signature() != _shown_sig:
		refresh()

func _on_inventory_changed() -> void:
	if is_visible_in_tree():
		refresh()

func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE:
		return
	if GameBus.inventory_changed.is_connected(_on_inventory_changed):
		GameBus.inventory_changed.disconnect(_on_inventory_changed)
	if GameBus.locale_changed.is_connected(_on_locale_changed):
		GameBus.locale_changed.disconnect(_on_locale_changed)

## Whether a Stylist Bench is within the host's reach of this player (the host decides again).
func bench_in_reach() -> bool:
	if _sl == null or _sl.station_slice == null or _sl.player_slice == null:
		return false
	return str(_sl.station_slice.nearest_station(_sl.player_slice.get_position(), BarberRules.station(), BarberSliceScript.STATION_RADIUS)) != ""

func _held(item: String) -> int:
	return int(_sl.inventory_slice.get_item_count(item)) if _sl != null and _sl.inventory_slice != null and item != "" else 0

## The styles shown: { id, enabled } in order, for the player's gender. `enabled` is what this machine knows.
func style_rows() -> Array:
	var state: Dictionary = _sl._creation_state if _sl != null else {}
	var out: Array = []
	if not CreationRules.is_created(state):
		return out
	var ok := _held(BarberRules.scissors()) > 0 and bench_in_reach()
	for id: String in CreationRules.hair_options(str(state["gender"])):
		out.append({ "id": id, "enabled": ok, "current": id == str(state["hair"]) })
	return out

## The colours shown: { color, enabled, dye }.
func color_rows() -> Array:
	var state: Dictionary = _sl._creation_state if _sl != null else {}
	var out: Array = []
	if not CreationRules.is_created(state):
		return out
	var near := bench_in_reach()
	for c: int in CreationRules.color_options():
		var dye := BarberRules.dye_for(c)
		out.append({ "color": c, "dye": dye, "enabled": near and _held(dye) > 0, "current": c == int(state["hairColor"]) })
	return out

## The reason the styles are greyed, as an i18n key ("" when they are available).
func style_hint_key() -> String:
	if _held(BarberRules.scissors()) < 1:
		return BarberRules.refusal_key("needs_scissors")
	if not bench_in_reach():
		return BarberRules.refusal_key("needs_stylist_bench")
	return ""

func refresh() -> void:
	if _styles == null:
		return
	_shown_sig = _signature()
	for box: HBoxContainer in [_styles, _colors]:
		for child in box.get_children():
			child.hide()   # stays parented until the frame frees it: no stray node
			child.queue_free()
	var key := style_hint_key()
	_hint.text = I18n.t(key, [I18n.ref("station", BarberRules.station())]) if key != "" else ""
	var n := 0
	for r: Dictionary in style_rows():
		n += 1
		var b := Button.new()
		b.text = str(n)   # the picker shows icons, never names (Phase 181): a number keeps the row language-neutral
		b.disabled = not bool(r["enabled"]) or bool(r["current"])
		b.pressed.connect(func() -> void: GameBus.barber_intent.emit("style", str(r["id"]), ""))
		_styles.add_child(b)
	for r: Dictionary in color_rows():
		var b := Button.new()
		b.text = " "
		b.custom_minimum_size = Vector2(28, 28)
		var flat := StyleBoxFlat.new()
		flat.bg_color = _sl.character_slice.palette_color(int(r["color"])) if _sl.character_slice != null else Color.GRAY
		for state: String in ["normal", "disabled", "hover", "pressed"]:
			b.add_theme_stylebox_override(state, flat)
		b.disabled = not bool(r["enabled"]) or bool(r["current"])
		b.pressed.connect(func() -> void: GameBus.barber_intent.emit("color", int(r["color"]), ""))
		_colors.add_child(b)
