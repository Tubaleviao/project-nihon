extends "res://src/core/wiring.gd"
## Phase 301 — a completed fill, flatten or smooth hold (`GameBus.ground_shape_requested`) reaches the voxel slice's
## edit path: the host shapes the ground, a client predicts it and sends the intent (`VoxelEdit._on_shape_requested`).

func _connect_all() -> void:
	connect_bus(GameBus.ground_shape_requested, _on_shape_requested)

func _on_shape_requested(kind: String, position: Vector3, normal: Vector3, player_id: String, exact: Dictionary) -> void:
	if root._voxel != null and is_instance_valid(root._voxel):
		root._voxel._edit._on_shape_requested(kind, position, normal, player_id, exact)
