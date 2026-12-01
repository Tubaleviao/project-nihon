extends "res://src/tests/test_support.gd"
## Phase 305 — `SurfaceProbe`: the drawn surface's height and normal under a point.

const SurfaceProbe := preload("res://src/terrain/surface_probe.gd")

func register() -> void:
	_run_test("surface probe: the height under a point interpolates the covering triangle", _test_interpolates)
	_run_test("surface probe: a point off the mesh reads nothing, the highest of stacked surfaces wins", _test_off_and_stacked)

func _test_interpolates() -> void:
	# One quad as two triangles, a plane rising 1 m per metre along x.
	var v := PackedVector3Array([Vector3(0, 0, 0), Vector3(4, 4, 0), Vector3(4, 4, 4), Vector3(0, 0, 4)])
	var idx := PackedInt32Array([0, 2, 1, 0, 3, 2])
	var r := SurfaceProbe.sample(v, idx, Vector2(1.5, 2.0))
	assert_false(r.is_empty(), "the point is covered")
	assert_true(absf(float(r["y"]) - 1.5) < 1.0e-5, "height 1.5 m on the slope (%s)" % str(r.get("y")))
	assert_true(Vector3(r["normal"]).y > 0.0, "the normal faces up")
	assert_true(absf(Vector3(r["normal"]).length() - 1.0) < 1.0e-5, "and is a unit vector")
	var flat := SurfaceProbe.sample(PackedVector3Array([Vector3(0, 2, 0), Vector3(0, 2, 4), Vector3(4, 2, 0)]), PackedInt32Array(), Vector2(1, 1))
	assert_true(absf(float(flat["y"]) - 2.0) < 1.0e-5, "an unindexed triangle works")

func _test_off_and_stacked() -> void:
	var tri := PackedVector3Array([Vector3(0, 1, 0), Vector3(0, 1, 4), Vector3(4, 1, 0), Vector3(0, 5, 0), Vector3(0, 5, 4), Vector3(4, 5, 0)])
	assert_true(SurfaceProbe.sample(tri, PackedInt32Array(), Vector2(9, 9)).is_empty(), "off the mesh: nothing")
	assert_true(absf(float(SurfaceProbe.sample(tri, PackedInt32Array(), Vector2(1, 1))["y"]) - 5.0) < 1.0e-5, "the upper surface wins")
