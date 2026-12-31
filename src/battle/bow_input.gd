extends Node
## Phase 343 — the local player's bow: with a bow in hand, holding the left button draws it and letting go shoots
## toward the pointer. Added after the player, so it sees the click first; Shift and Ctrl clicks pass through.

var bow_in_hand: Callable   # () -> bool
var aim_fn: Callable        # () -> Vector3, the direction to shoot
var _drawing := false

func drawing() -> bool:
	return _drawing

func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventMouseButton) or event.button_index != MOUSE_BUTTON_LEFT:
		return
	if event.pressed:
		if event.shift_pressed or event.ctrl_pressed or not bool(bow_in_hand.call()):
			return
		_drawing = true
		GameBus.bow_intent.emit("draw", Vector3.ZERO, "")
	elif _drawing:
		_drawing = false
		GameBus.bow_intent.emit("fire", aim_fn.call(), "")
	else:
		return
	get_viewport().set_input_as_handled()
