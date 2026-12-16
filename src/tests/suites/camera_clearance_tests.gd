extends "res://src/tests/test_support.gd"
## Phase 304 — the camera never goes into the ground: `CameraClearance` against a dug pit, a missing collider
## (the voxel field alone is read) and flat open ground.

const ChunkSurface := preload("res://src/terrain/chunk_surface.gd")
const CameraClearance := preload("res://src/player/camera_clearance.gd")
const AIM := Vector3(16.25, 2.0, 16.25)   # the middle of a tile on the flat 2 m chunk

func register() -> void:
	_run_test("camera clearance: in a dug pit the camera and its near-plane corners are never inside solid ground", _test_pit)
	_run_test("camera clearance: the fallback reads the voxel field, so it needs no collider", _test_fallback_without_collider)
	_run_test("camera clearance: on flat open ground the camera distance is unchanged", _test_open_ground)
	_run_test("camera clearance: the arm moves in at once and eases back out", _test_smooth)
	_run_test("camera clearance: the voxel fallback reads logical columns after a scene origin shift", _test_shifted_origin)
	_run_test("camera clearance: tile runs are kept across frames for KEEP_MS (#787)", _test_tile_runs_kept)
	_run_test("camera clearance: #786 an overlapping cast (fraction 0) gives MIN_ARM, a safe fraction is used without RADIUS added back", _test_786_arm_from_fraction)
	_run_test("camera clearance: a still arm keeps its length for KEEP_MS, a moved or expired one reads again", _test_kept_arm)

func _pit() -> VoxelSlice:
	var v := _make_voxel()
	v._edit.brush_enabled = true
	for i in 40:
		v.mine_block(Vector3(AIM.x, _top(v), AIM.z), Vector3.UP, "")
	return v

func _basis(yaw_deg: float, pitch_deg: float) -> Basis:
	return Basis(Vector3.UP, deg_to_rad(yaw_deg)) * Basis(Vector3.RIGHT, deg_to_rad(pitch_deg))

func _top(v: VoxelSlice) -> float:
	var runs: Array = v.get_column_runs_at(Vector2(AIM.x, AIM.z))
	return float(runs[-1]["top"]) if not runs.is_empty() else -1000.0

func _test_pit() -> void:
	var v := _pit()
	var top := _top(v)
	assert_true(top < 1.0, "the dig made a pit (floor at %.2f m, ground 2 m)" % top)
	var runs_at := func(xz: Vector2) -> Array: return v.get_column_runs_at(xz)
	var pivot := Vector3(AIM.x, top + PlayerSlice.CAMERA_PIVOT_HEIGHT, AIM.z)
	var shortened := 0
	var bad := 0
	for yaw in range(0, 360, 15):
		for pitch in range(-60, 61, 15):
			var b := _basis(yaw, pitch)
			var len := CameraClearance.arm_length(runs_at, pivot, b.z, b.x, b.y, PlayerSlice.CAMERA_DISTANCE)
			if len < PlayerSlice.CAMERA_DISTANCE:
				shortened += 1
			if len > CameraClearance.MIN_ARM and not CameraClearance.clear_at(runs_at, pivot + b.z * len, b.x, b.y):
				bad += 1
	assert_eq(bad, 0, "no camera position or near-plane corner inside solid voxels")
	assert_true(shortened > 0, "the pit's walls pulled the arm in for some views")
	v.free()

func _test_fallback_without_collider() -> void:
	var v := _pit()   # a rig with no physics body: nothing for a cast to hit, only the voxel field
	var runs_at := func(xz: Vector2) -> Array: return v.get_column_runs_at(xz)
	# Looking down from 2 m above the floor, the arm would go through the ground: it stops short.
	var top := _top(v)
	var pivot := Vector3(AIM.x, top + 2.0, AIM.z)
	var b := _basis(0.0, 60.0)
	var len := CameraClearance.arm_length(runs_at, pivot, b.z, b.x, b.y, 24.0)
	assert_true(len < 24.0, "an arm into the ground is cut short (%.2f m)" % len)
	assert_true(not CameraClearance.point_solid(runs_at, pivot + b.z * len), "the camera point is clear")
	assert_true(CameraClearance.point_solid(runs_at, pivot + Vector3.DOWN * 40.0), "the solid query sees the ground below")
	v.free()

func _test_open_ground() -> void:
	var v := _make_voxel()
	var runs_at := func(xz: Vector2) -> Array: return v.get_column_runs_at(xz)
	var pivot := Vector3(AIM.x, 2.0 + PlayerSlice.CAMERA_PIVOT_HEIGHT, AIM.z)
	var b := _basis(40.0, PlayerSlice.CAMERA_PITCH)
	assert_eq(CameraClearance.arm_length(runs_at, pivot, b.z, b.x, b.y, PlayerSlice.CAMERA_DISTANCE), PlayerSlice.CAMERA_DISTANCE, "the default view keeps its 12 m")
	assert_eq(CameraClearance.arm_length(runs_at, pivot, b.z, b.x, b.y, PlayerSlice.CAMERA_DISTANCE_MAX), PlayerSlice.CAMERA_DISTANCE_MAX, "a full zoom keeps its distance")
	v.free()

func _test_smooth() -> void:
	assert_eq(CameraClearance.smooth(8.0, 3.0, 0.016), 3.0, "in at once")
	assert_true(CameraClearance.smooth(3.0, 12.0, 0.016) < 12.0, "out is eased")
	assert_true(CameraClearance.smooth(3.0, 12.0, 0.016) > 3.0, "and moves")
	assert_eq(CameraClearance.smooth(NAN, 12.0, 0.016), 12.0, "the first frame snaps")
	assert_eq(CameraClearance.smooth(3.0, 12.0, 100.0), 12.0, "never past the target")

func _test_shifted_origin() -> void:
	var v := _pit()
	var top := _top(v)
	var logical := Vector3(AIM.x, top + 2.0, AIM.z)
	var b := _basis(0.0, 60.0)
	var unshifted := CameraClearance.voxel_length(v, logical, b, 24.0, Vector3.ZERO)
	var shift := Vector3(-512.0, 0.0, -1024.0)   # scene = logical + shift, as after the scene origin moves out
	var shifted := CameraClearance.voxel_length(v, logical + shift, b, 24.0, shift)
	assert_true(unshifted < 24.0, "the pit pulls the arm in (%.2f m)" % unshifted)
	assert_eq(shifted, unshifted, "the same pit under a shifted origin gives the same arm")
	assert_eq(CameraClearance.voxel_length(null, logical, b, 24.0, Vector3.ZERO), 24.0, "no voxel slice: the zoom distance")
	v.free()

## #787 — a second read among the same tiles resolves no column again while the kept runs stand.
func _test_tile_runs_kept() -> void:
	var v := _pit()
	var top := _top(v)
	var logical := Vector3(AIM.x, top + 2.0, AIM.z)
	var b := _basis(0.0, 60.0)
	var reuse := {}
	var first := CameraClearance.voxel_length(v, logical, b, 24.0, Vector3.ZERO, reuse)
	var tiles: Dictionary = reuse["tile_runs"]
	assert_false(tiles.is_empty(), "the tiles the walk read are kept")
	var moved := CameraClearance.voxel_length(v, logical + Vector3(0.05, 0.0, 0.0), b, 24.0, Vector3.ZERO, reuse)
	assert_true(absf(moved - first) < 0.5, "a nudge inside the tiles gives about the same arm")
	assert_true(reuse["tile_runs"] == tiles, "and the same table stands")
	reuse["tile_runs_at"] = Time.get_ticks_msec() - CameraClearance.KEEP_MS - 5
	CameraClearance.voxel_length(v, logical, b, 24.0, Vector3.ZERO, reuse)
	assert_true(Time.get_ticks_msec() - int(reuse["tile_runs_at"]) < CameraClearance.KEEP_MS, "an expired table is read again and stamped anew")
	# #841: a surface drawn or changed (the generation moves) drops the kept table, so an edit is not read stale
	var kept: Dictionary = reuse["tile_runs"]
	ChunkSurface.generation += 1
	CameraClearance.voxel_length(v, logical, b, 24.0, Vector3.ZERO, reuse)
	assert_false(is_same(reuse["tile_runs"], kept), "#841 a new surface generation reads the tiles again")
	assert_eq(reuse["tile_runs_gen"], ChunkSurface.generation, "#841 the table is stamped with the generation")
	v.free()

## The cast and the voxel walk are kept while the arm holds still (a player crafting or fighting in place); the
## sphere query is made once per caller. A move, a zoom or KEEP_MS passing reads both again.
func _test_kept_arm() -> void:
	var v := _pit()
	var top := _top(v)
	var arm := Node3D.new()
	add_child(arm)
	arm.global_transform = Transform3D(_basis(0.0, 60.0), Vector3(AIM.x, top + 2.0, AIM.z))
	var fresh := CameraClearance.target_length(arm, 24.0, v, Vector3.ZERO, 0.3)
	assert_true(fresh < 24.0, "the pit pulls the arm in (%.2f m)" % fresh)
	var kept := {}
	assert_eq(CameraClearance.target_length(arm, 24.0, v, Vector3.ZERO, 0.3, kept), fresh, "kept: the same length as a fresh read")
	var params: Variant = kept.get("params")
	assert_true(params != null, "the sphere query is kept for the next read")
	kept["len"] = 5.5   # a marker: only a kept read returns it
	assert_eq(CameraClearance.target_length(arm, 24.0, v, Vector3.ZERO, 0.3, kept), 5.5, "a still arm reuses the kept length")
	arm.global_position += Vector3(0.0, 0.0, 1.0)
	assert_true(CameraClearance.target_length(arm, 24.0, v, Vector3.ZERO, 0.3, kept) != 5.5, "a moved arm reads again")
	assert_true(kept.get("params") == params, "with the same query object")
	kept["len"] = 5.5
	assert_true(CameraClearance.target_length(arm, 20.0, v, Vector3.ZERO, 0.3, kept) != 5.5, "a zoom reads again")
	kept["len"] = 5.5
	kept["at"] = int(kept["at"]) - CameraClearance.KEEP_MS - 1
	assert_true(CameraClearance.target_length(arm, 20.0, v, Vector3.ZERO, 0.3, kept) != 5.5, "so does a kept length older than KEEP_MS")
	arm.free()
	v.free()

func _test_786_arm_from_fraction() -> void:
	var c := CameraClearance
	assert_eq(c.arm_from_fraction(0.0, 12.0, 0.4), c.MIN_ARM, "an overlapping start clamps to MIN_ARM")
	assert_true(absf(c.arm_from_fraction(0.5, 12.0, 0.3) - 6.0) < 0.0001, "clearance equal to RADIUS: the safe fraction as it is")
	assert_true(absf(c.arm_from_fraction(0.5, 12.0, 0.4) - (6.0 - 0.1)) < 0.0001, "only the clearance beyond RADIUS is backed off")
	assert_eq(c.arm_from_fraction(1.0, 12.0, 0.0), 12.0, "never longer than the zoom distance")
