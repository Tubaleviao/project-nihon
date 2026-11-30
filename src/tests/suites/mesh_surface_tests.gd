extends "res://src/tests/test_support.gd"
## Phase 247 / 305 — the drawn-surface sampler.

const MeshSurface := preload("res://src/terrain/mesh_surface.gd")

func register() -> void:
	_run_test("mesh surface: height and normal come from the triangle under the point", _test_sample)
	_run_test("mesh surface: a point off the mesh finds nothing and the highest layer wins", _test_edges)
	_run_test("mesh surface: the triangle grid answers like the full scan", _test_indexed)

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

func _test_indexed() -> void:
	# A rolling 8 m x 8 m grid with a placed slab above part of it and one vertical wall.
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var idx := PackedInt32Array()
	for j in 9:
		for i in 9:
			v.append(Vector3(float(i), 2.0 * sin(float(i) * 0.7) + cos(float(j) * 0.5), float(j)))
			n.append(Vector3(0.2 * sin(float(j)), 1.0, 0.1).normalized())
	for j in 8:
		for i in 8:
			var a := j * 9 + i
			idx.append_array(PackedInt32Array([a, a + 9, a + 1, a + 1, a + 9, a + 10]))
	var base := v.size()
	for p in [Vector3(2, 9, 2), Vector3(5, 9, 2), Vector3(2, 9, 5), Vector3(5, 9, 5)]:
		v.append(p)
		n.append(Vector3.UP)
	idx.append_array(PackedInt32Array([base, base + 2, base + 1, base + 1, base + 2, base + 3]))
	v.append_array(PackedVector3Array([Vector3(6, 0, 6), Vector3(6, 5, 6), Vector3(6, 0, 7)]))   # vertical: no footprint
	n.append_array(PackedVector3Array([Vector3.RIGHT, Vector3.RIGHT, Vector3.RIGHT]))
	idx.append_array(PackedInt32Array([base + 4, base + 5, base + 6]))
	var index := MeshSurface.build_index(v, idx, Vector2.ZERO, 0.5, 16)
	var rng := RandomNumberGenerator.new()
	rng.seed = 247
	var mismatches := 0
	for _k in 400:
		var p := Vector2(rng.randf_range(-1.0, 9.0), rng.randf_range(-1.0, 9.0))
		var a := MeshSurface.sample(v, n, idx, p)
		var b := MeshSurface.sample_indexed(index, v, n, idx, p)
		if a.is_empty() != b.is_empty():
			mismatches += 1
		elif not a.is_empty() and (absf(float(a["y"]) - float(b["y"])) > 1e-5 or int(a["tri"]) != int(b["tri"]) or (a["normal"] as Vector3).distance_to(b["normal"]) > 1e-5):
			mismatches += 1
	assert_eq(mismatches, 0, "400 random points answer the same through the grid")
	assert_true(absf(float(MeshSurface.sample_indexed(index, v, n, idx, Vector2(3.5, 3.5))["y"]) - 9.0) < 1e-4, "the slab above wins in its cell")
	assert_true(MeshSurface.sample_indexed(index, v, n, idx, Vector2(-0.5, 3.0)).is_empty(), "outside the grid: nothing")
	var tris := 0
	for b: Variant in index["buckets"]:
		if b != null:
			tris += (b as PackedInt32Array).size()
	assert_true(tris > 0 and not (index["buckets"] as Array).is_empty(), "the grid holds the triangles")
	var vertical := 0
	for b: Variant in index["buckets"]:
		if b != null and (b as PackedInt32Array).has((idx.size() - 3)):
			vertical += 1
	assert_eq(vertical, 0, "a vertical triangle is in no cell")
