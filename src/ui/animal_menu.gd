extends RefCounted
## Phase 352 — the animal menu: right-click one of your kept animals for Stay or Follow, Feed and Collect, enabled
## from what the host says of it. Each entry names the animal only; the host checks the rest.

const CarcassHover := preload("res://src/player/carcass_hover.gd")

const PICK_RADIUS_M := 1.0
const CENTRE_LIFT_M := 0.6

var sl: Node
var husbandry: Object = null   # HusbandryWiring: `view`
var creatures: Node = null
var _menu: PanelContainer = null
var _target: String = ""

func _init(ui: Node) -> void:
	sl = ui

## The entries for one view entry, as [entry, enabled].
static func entries(e: Dictionary) -> Array:
	var mine := bool(e.get("mine", false))
	return [
		["follow" if bool(e.get("stay", false)) else "stay", mine],
		["feed", mine and bool(e.get("wants", false))],
		["collect", bool(e.get("clan", false)) and bool(e.get("ready", false))],
	]

func is_open() -> bool:
	return _menu != null and is_instance_valid(_menu)

func close(deferred: bool = false) -> void:
	if is_open():
		_menu.get_parent().remove_child(_menu)
		if deferred:
			_menu.queue_free()
		else:
			_menu.free()
	_menu = null

func open_for(id: String, at: Vector2) -> void:
	close()
	_target = id
	_menu = PanelContainer.new()
	var box := VBoxContainer.new()
	for row: Array in entries(husbandry.view.get(id, {})):
		var b := Button.new()
		b.set_meta("entry", row[0])
		b.disabled = not bool(row[1])
		sl._set_tr(b, "text", "husbandry.menu." + str(row[0]))
		b.pressed.connect(choose.bind(str(row[0])))
		box.add_child(b)
	_menu.add_child(box)
	_menu.position = at
	sl._ui.add_child(_menu)

func choose(entry: String) -> void:
	close(true)
	GameBus.husbandry_intent.emit(entry, { "id": _target }, "")

## The kept animal of mine (or my clan's) whose body the ray passes through, "" for none.
func pick(from: Vector3, dir: Vector3) -> String:
	var cands: Array = []
	for id: String in husbandry.view:
		if bool(husbandry.view[id].get("clan", false)) and not creatures.instance_record(id).is_empty():
			cands.append({ "id": id, "point": creatures.get_instance_position(id) + Vector3(0.0, CENTRE_LIFT_M, 0.0) })
	return str(CarcassHover.under_ray(from, dir, cands, PICK_RADIUS_M))

## True when a right-click opened the menu (consumed); any other press closes an open one.
func handle_input(event: InputEvent) -> bool:
	if husbandry == null or not (event is InputEventMouseButton) or not event.pressed:
		return false
	var vp: Viewport = sl.get_viewport()
	if is_open():
		var over: Control = vp.gui_get_hovered_control()
		if over == null or not _menu.is_ancestor_of(over):
			close()
		return false
	if event.button_index != MOUSE_BUTTON_RIGHT or sl.player_slice == null or not sl.player_slice.world_input_allowed():
		return false
	var cam: Camera3D = vp.get_camera_3d()
	if vp.gui_get_hovered_control() != null or cam == null:
		return false
	var id := pick(cam.project_ray_origin(event.position), cam.project_ray_normal(event.position))
	if id == "":
		return false
	open_for(id, event.position)
	return true
