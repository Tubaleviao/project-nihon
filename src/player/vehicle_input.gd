extends Node
## Phase 234 — the boat placement click. With a raft or boat selected on the hotbar (`hotbar_vehicle_selected`), a
## bare left click asks the host to place it 3 m ahead of the player, along the camera's flat forward. The host
## binds the player, takes the item from their pack and refuses an unfit spot (`VehicleSlice.place_from`). Boarding
## and leaving are E's (`InteractInput`), not this node's.

const InputLabels := preload("res://src/ui/input_labels.gd")
const VehicleRules := preload("res://src/world/vehicle_rules.gd")

## How far ahead of the player (metres) a click places a vehicle; inside the fabric's board reach.
const PLACE_AHEAD_M := 3.0

## The vehicle item armed on the hotbar ("" disarms the click).
var item := ""
## `() -> bool`: whether world input is allowed now (not in a menu, not loading). Wired by VehicleWiring.
var input_allowed: Callable = Callable()
## The local player slice (its `_camera` gives the flat forward for the click).
var body: Node = null
## `() -> String`: the hotbar's selected item now, read once when the node enters the tree (a selection made before
## attach). Wired by VehicleWiring.
var selected_item: Callable = Callable()

func _ready() -> void:
	GameBus.hotbar_vehicle_selected.connect(_on_selected)
	if selected_item.is_valid():
		_on_selected(str(selected_item.call()))

func _exit_tree() -> void:
	if GameBus.hotbar_vehicle_selected.is_connected(_on_selected):
		GameBus.hotbar_vehicle_selected.disconnect(_on_selected)

func _on_selected(item_id: String) -> void:
	item = item_id if VehicleRules.is_vehicle_item(item_id) else ""

func _unhandled_input(event: InputEvent) -> void:
	if item == "" or not InputLabels.is_press(event, "primary") or event.is_echo():
		return
	var mods := event as InputEventWithModifiers
	if mods.shift_pressed or mods.ctrl_pressed or mods.alt_pressed:
		return
	if input_allowed.is_valid() and not bool(input_allowed.call()):
		return
	var cam: Camera3D = body.get("_camera") if body != null else null
	if cam == null or not cam.is_inside_tree():
		return
	var forward := -cam.global_transform.basis.z
	GameBus.vehicle_intent.emit("place", request(item, forward), "")
	get_viewport().set_input_as_handled()

## The "place" intent's args for `item_id`: the offset from the player (`ox`, `oz`, metres, flat) and the heading the
## boat faces (its bow along `forward`; the seat offsets of VehicleWiring use the same convention). Pure.
static func request(item_id: String, forward: Vector3) -> Dictionary:
	var flat := Vector3(forward.x, 0.0, forward.z)
	if flat.length() < 0.001:
		flat = Vector3(0.0, 0.0, -1.0)
	flat = flat.normalized()
	return {
		"item": item_id,
		"ox": flat.x * PLACE_AHEAD_M,
		"oz": flat.z * PLACE_AHEAD_M,
		"heading": atan2(-flat.x, -flat.z),
	}
