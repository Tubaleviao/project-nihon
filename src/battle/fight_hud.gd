extends Node3D
## Phase 312 — draws what `FightReadout` models: a health bar with the creature's name over each creature the local
## player is fighting, and floating damage numbers at the point of impact (the player's damage dealt in one colour,
## damage taken in another, a heavy hit larger). Client side; it reads the host's numbers from the bus and changes
## no game state. Each label is a billboard `Label3D`; the bar is a row of block characters coloured by the share.

const FightReadout := preload("res://src/battle/fight_readout.gd")
const UiPalette := preload("res://src/ui/ui_palette.gd")
const I18n := preload("res://src/core/i18n.gd")
const GameSettings := preload("res://src/core/game_settings.gd")

const BAR_CELLS := 10
## Phase 321: plain ASCII, which every font covers (the block glyphs were missing from the default one).
const BAR_FULL := "#"
const BAR_EMPTY := "-"
const NUMBER_LIFE_SEC := 1.1
const NUMBER_RISE_M := 1.6
const BAR_HEIGHT_M := 2.6

var readout := FightReadout.new()
## `(creature_key) -> Vector3` the creature's scene position, or Vector3.INF when it is gone. Set by the wiring.
var scene_position_fn: Callable = Callable()
## `(creature_key) -> String` its display name.
var name_fn: Callable = Callable()
var clock: Callable = Callable()
var _bars: Dictionary = {}      # creature key -> Label3D
var _floating: Array = []       # { label, born, from }

func _now() -> float:
	return float(clock.call()) if clock.is_valid() else Time.get_ticks_msec() / 1000.0

## The text of a bar of `share`: filled cells then empty ones.
static func bar_text(share: float) -> String:
	var full := clampi(ceili(clampf(share, 0.0, 1.0) * BAR_CELLS), 0, BAR_CELLS)
	return "[" + BAR_FULL.repeat(full) + BAR_EMPTY.repeat(BAR_CELLS - full) + "]"

## The bar's colour: green above half, yellow above a quarter, red below.
static func bar_color(share: float) -> Color:
	return UiPalette.color("creature_hp_high" if share > 0.5 else ("creature_hp_mid" if share > 0.25 else "creature_hp_low"))

## A floating number as drawn: damage the player takes is marked with "-", so it reads without its colour.
static func number_text(n: Dictionary) -> String:
	return str(n["text"]) if n["style"] == FightReadout.STYLE_DEALT else "- " + str(n["text"])

func on_detail(attacker_key: String, defender_key: String, outcome: String, damage: float, hp_share: float) -> void:
	readout.show_bars = bool(GameSettings.get_value("fight_bars"))
	readout.show_numbers = bool(GameSettings.get_value("fight_numbers"))
	readout.on_detail(attacker_key, defender_key, outcome, damage, hp_share, _now())
	for n: Dictionary in readout.take_numbers():
		_spawn_number(n)

## Phase 321 — the host's answer to the aim: the aimed creature's share ("" = the aim is on nothing).
func on_aim(creature_key: String, share: float) -> void:
	if creature_key == "":
		readout.clear_aim(_now())
	else:
		readout.show_bars = bool(GameSettings.get_value("fight_bars"))
		readout.on_aim(creature_key, share, _now())

func _label() -> Label3D:
	var l := Label3D.new()
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.outline_size = 8
	l.pixel_size = 0.01
	add_child(l)
	return l

func _spawn_number(n: Dictionary) -> void:
	var at: Vector3 = scene_position_fn.call(str(n["creature_key"])) if scene_position_fn.is_valid() else Vector3.INF
	if not at.is_finite():
		return
	var l := _label()
	l.text = number_text(n)
	l.modulate = UiPalette.color("damage_dealt" if n["style"] == FightReadout.STYLE_DEALT else "damage_taken")
	l.font_size = int(32.0 * float(n["scale"]))
	l.position = at + Vector3(0.0, 1.4, 0.0)
	_floating.append({ "label": l, "born": _now(), "from": l.position })

func _process(_delta: float) -> void:
	var now := _now()
	for f in _floating.duplicate():
		var age := now - float(f["born"])
		var l: Label3D = f["label"]
		if age >= NUMBER_LIFE_SEC:
			l.queue_free()
			_floating.erase(f)
			continue
		l.position = (f["from"] as Vector3) + Vector3(0.0, NUMBER_RISE_M * age / NUMBER_LIFE_SEC, 0.0)
		l.modulate.a = 1.0 - age / NUMBER_LIFE_SEC
	var shown := readout.bars_at(now)
	for key in _bars.keys():
		if not shown.has(key):
			(_bars[key] as Label3D).queue_free()
			_bars.erase(key)
	for key in shown:
		var at: Vector3 = scene_position_fn.call(str(key)) if scene_position_fn.is_valid() else Vector3.INF
		if not at.is_finite():
			if _bars.has(key):
				(_bars[key] as Label3D).visible = false   # skip the frame: a position that cannot be read now may be later
			continue
		if not _bars.has(key):
			_bars[key] = _label()
		var share := readout.bar_share(str(key), now)
		var l: Label3D = _bars[key]
		l.visible = true
		l.text = "%s\n%s" % [name_fn.call(str(key)) if name_fn.is_valid() else "", bar_text(share)]
		l.modulate = bar_color(share)
		l.position = at + Vector3(0.0, BAR_HEIGHT_M, 0.0)
