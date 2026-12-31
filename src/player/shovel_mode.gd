extends Label
## Phase 301 — which ground op a block hold does with a tool that can shape the ground (the stone shovel: dig, fill,
## flatten, smooth; picks and bare hands only dig). `N` (bare, no modifier; a key the hotbar keeps from box
## shortcuts) cycles the ops the held tool's fabric brush lists; the line under the work bar names the op while it is
## not a plain dig, and for a moment after each change. `WorkHold` asks `effective()` when a block hold starts: a mode
## the held tool cannot do digs. The host checks the tool again and refuses an op it cannot do.

const I18n := preload("res://src/core/i18n.gd")
const InputLabels := preload("res://src/ui/input_labels.gd")
const WindowShortcuts := preload("res://src/ui/window_shortcuts.gd")
const TextFocus := preload("res://src/ui/text_focus.gd")
const GroundShaping := preload("res://src/terrain/ground_shaping.gd")
const VoxelShape := preload("res://src/terrain/voxel_shape.gd")
const RoadRules := preload("res://src/roads/road_rules.gd")
const RoadLaying := preload("res://src/roads/road_laying.gd")

const KEY := KEY_N
const SHOW_SECONDS := 2.5

var mode := "dig"
## The pack whose held tool decides the ops; unset, it is looked up on the player node above (`inventory_slice`).
var inventory: Node = null
var _show_left := 0.0

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_theme_color_override("font_color", Color(0.85, 0.95, 0.7))
	add_theme_color_override("font_outline_color", Color(0, 0, 0))
	add_theme_constant_override("outline_size", 4)
	visible = false

func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo or event.keycode != KEY:
		return
	var k := event as InputEventKey
	if k.alt_pressed or k.ctrl_pressed or k.shift_pressed or k.meta_pressed or WindowShortcuts.is_window_key(k):
		return
	if not _input_allowed():
		return
	var p := _player()
	if p != null and p.has_method("is_building") and bool(p.call("is_building")):
		return   # Phase 402: with a hammer in the hand the key changes the piece (`BuildPlacer`)
	cycle()
	get_viewport().set_input_as_handled()

func _input_allowed() -> bool:
	var p := _player()
	if p != null:
		return bool(p.call("world_input_allowed"))
	return not TextFocus.is_typing()

func _player() -> Node:
	var p := get_parent()
	while p != null and not p.has_method("world_input_allowed"):
		p = p.get_parent()
	return p

func _pack() -> Node:
	if inventory != null and is_instance_valid(inventory):
		return inventory
	var p := _player()
	return p.get("inventory_slice") if p != null else null

## The ops the held tool can do, dig first.
func available() -> Array:
	var out: Array = ["dig"]
	for op in VoxelShape.ops_of(VoxelShape.held_brush(_pack())):
		if GroundShaping.OPS.has(op):
			out.append(op)
	# Phase 235 — a tool that can do the fabric's `pave` work also lays roads (the pack must hold a road item: the host decides).
	var pack := _pack()
	if pack != null and pack.has_method("held_for_work") and str(pack.held_for_work(RoadLaying.work())) != "":
		out.append(RoadRules.OP)
	return out

## The op a block hold does now: the chosen mode when the held tool can do it, else a dig.
func effective() -> String:
	return mode if available().has(mode) else "dig"

## Next op the held tool can do (back to dig after the last); the new op.
func cycle() -> String:
	var ops := available()
	var i := ops.find(effective())
	mode = str(ops[(i + 1) % ops.size()])
	_show_left = SHOW_SECONDS
	_refresh()
	return mode

func _process(delta: float) -> void:
	if _show_left > 0.0:
		_show_left = maxf(_show_left - delta, 0.0)
	_refresh()

func _refresh() -> void:
	var op := effective()
	var show := op != "dig" or _show_left > 0.0
	if show:
		text = I18n.t("controls.shovel_mode", [I18n.t("shovel.op." + op), InputLabels.key_name(KEY)])
	visible = show
