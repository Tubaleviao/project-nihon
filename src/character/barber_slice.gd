extends Node
## Barber slice (Phase 236) — changing a hair style or colour after creation. A style needs scissors in the pack (worn
## by one), a colour the dye of its colour family (one is used up), and both a placed Stylist Bench within station
## reach (Phase 375). The host decides everything: who acts is the intent's bound player, the bench is found from the host's own
## view of where that player stands, and the style or colour must be one the creation screen offers (for a style, one
## of the player's own gender). The change is written into the character's creation record, so it is saved with it and
## `player_look_changed` tells everyone in range.
##
## Plug contract (GameBus):
##   IN  : barber_intent(kind, value, player_id)     kind "style" (value = a hair id) or "color" (value = a palette index)
##   OUT : barber_resolved(player_id, kind, value, ok, reason)   reason is "" or a BarberRules.REASONS code
##         player_look_changed(player_id, look)       on success

const BarberRules := preload("res://src/character/barber_rules.gd")
const CreationRules := preload("res://src/character/creation_rules.gd")

## Metres from the player a Stylist Bench must stand (the writing station's reach).
const STATION_RADIUS := 8.0
## Milliseconds between one player's barber intents on the host.
const GAP_MS := 250
const MAX_TRACKED := 256

var is_host: bool = true
var registry: Node = null
## (player_id) -> the player's inventory node, or null.
var inventory_for: Callable
## (player_id) -> the player's scene position (Vector3), or null.
var position_of: Callable
## (pos, type, radius) -> the nearest station id of `type`, or "".
var nearest_station: Callable
var now_ms: Callable = func() -> int: return Time.get_ticks_msec()

var _last_ms: Dictionary = {}

func _ready() -> void:
	GameBus.barber_intent.connect(_on_intent)

func _on_intent(kind: String, value: Variant, player_id: String) -> void:
	if not is_host:
		return
	resolve(kind, value, player_id)

## Resolve one intent and announce it. Returns "" on success, else a REASONS code.
func resolve(kind: String, value: Variant, player_id: String) -> String:
	if player_id == "" and registry != null and "local_player_id" in registry:
		player_id = str(registry.local_player_id)   # the host's own window binds no id
	if kind != "style" and kind != "color":
		GameBus.barber_resolved.emit(player_id, kind, value, false, "unknown_kind")
		return "unknown_kind"
	var why := "rate"
	var now := int(now_ms.call())
	if not (_last_ms.has(player_id) and now - int(_last_ms[player_id]) < GAP_MS):
		if _last_ms.size() >= MAX_TRACKED:
			_prune(now)
		_last_ms[player_id] = now
		why = _apply(kind, value, player_id)
	GameBus.barber_resolved.emit(player_id, kind, value, why == "", why)
	return why

func _apply(kind: String, value: Variant, player_id: String) -> String:
	if registry == null:
		return "not_created"
	var state: Dictionary = registry.creation_of(player_id)
	if not CreationRules.is_created(state):
		return "not_created"
	var inv: Node = inventory_for.call(player_id) if inventory_for.is_valid() else null
	var next: Dictionary = state.duplicate()
	match kind:
		"style":
			if not (value is String):
				return "unknown_style"
			var hair: String = (value as String).left(CreationRules.MAX_FIELD_LEN)
			if hair not in CreationRules.hair_options(str(state["gender"])):
				return "unknown_style"
			if hair == str(state.get("hair", "")):
				return ""   # already worn: nothing changes, nothing is used up
			var scissors := BarberRules.scissors()
			if inv == null or scissors == "" or int(inv.get_item_count(scissors)) < 1:
				return "needs_scissors"
			if not _near_bench(player_id):
				return "needs_stylist_bench"
			if not bool(inv.use_item(scissors, "use")):
				return "needs_scissors"
			for _i in range(1, BarberRules.wear()):
				inv.use_item(scissors, "use")
			next["hair"] = hair
		"color":
			if not (value is int or value is float) or float(value) != floorf(float(value)):
				return "unknown_color"
			var color := int(value)
			if color not in CreationRules.color_options():
				return "unknown_color"
			if color == int(state.get("hairColor", -1)):
				return ""   # already worn: nothing changes, nothing is used up
			var dye := BarberRules.dye_for(color)
			if inv == null or dye == "" or int(inv.get_item_count(dye)) < 1:
				return "needs_dye"
			if not _near_bench(player_id):
				return "needs_stylist_bench"
			if not inv.consume_items({ dye: 1 }):
				return "needs_dye"
			next["hairColor"] = color
	registry.get_record(player_id)["creation"] = next
	GameBus.player_look_changed.emit(player_id, registry.look_of(player_id))
	return ""

func _near_bench(player_id: String) -> bool:
	var here: Variant = position_of.call(player_id) if position_of.is_valid() else null
	if not (here is Vector3) or not nearest_station.is_valid():
		return false
	return str(nearest_station.call(here, BarberRules.station(), STATION_RADIUS)) != ""

func _prune(now: int) -> void:
	for pid: String in _last_ms.keys():
		if now - int(_last_ms[pid]) >= GAP_MS:
			_last_ms.erase(pid)
