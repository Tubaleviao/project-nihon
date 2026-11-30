extends "res://src/tests/test_support.gd"
## Phase 247 / 305 — the drawn-surface sampler.

const MeshSurface := preload("res://src/terrain/mesh_surface.gd")

func register() -> void:
	_run_test("mesh surface: height and normal come from the triangle under the point", _test_sample)
	_run_test("mesh surface: a point off the mesh finds nothing and the highest layer wins", _test_edges)

func _quad(y0: float, y1: float) -> Array:
	var v := PackedVector3Array([Vector3(0, y0, 0), Vector3(4, y1, 0), Vector3(0, y0, 4), Vector3(4, y1, 4)])
	var n := PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP])
	return [v, n, PackedInt32Array([0, 2, 1, 1, 2, 3])]

func _test_sample() -> void:
	var q := _quad(0.0, 4.0)   # a ramp rising along x
	var s := MeshSurface.sample(q[0], q[1], q[2], Vector2(1.0, 1.0))
	assert_true(not s.is_empty(), "a covered point is found")
	assert_true(absf(float(s["y"]) - 1.0) < 0.001, "the height interpolates the triangle (got %s)" % str(s.get("y")))
	assert_true(absf(MeshSurface.slope_degrees(Vector3.UP)) < 0.001, "flat is 0 degrees")
	assert_true(absf(MeshSurface.slope_degrees(Vector3(1, 1, 0)) - 45.0) < 0.001, "a 45 degree normal")

func _test_edges() -> void:
	var q := _quad(0.0, 0.0)
	assert_true(MeshSurface.sample(q[0], q[1], q[2], Vector2(9.0, 9.0)).is_empty(), "off the mesh: nothing")
	var v: PackedVector3Array = q[0]
	var n: PackedVector3Array = q[1]
	var idx: PackedInt32Array = q[2]
	var base := v.size()
	for p in [Vector3(0, 5, 0), Vector3(4, 5, 0), Vector3(0, 5, 4), Vector3(4, 5, 4)]:
		v.append(p); n.append(Vector3.UP)
	idx.append_array(PackedInt32Array([base, base + 2, base + 1, base + 1, base + 2, base + 3]))
	var s := MeshSurface.sample(v, n, idx, Vector2(2.0, 1.0))
	assert_true(absf(float(s["y"]) - 5.0) < 0.001, "the higher of two layers wins")
