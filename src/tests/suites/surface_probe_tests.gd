extends "res://src/tests/test_support.gd"
## Phase 305 — `SurfaceProbe`: the drawn surface's height and normal under a point.

const SurfaceProbe := preload("res://src/terrain/surface_probe.gd")

func register() -> void:
	_run_test("surface probe: the height under a point interpolates the covering triangle", _test_interpolates)
	_run_test("surface probe: a tree stands on the drawn mesh, follows a newer level and a dug surface, its logical position unchanged", _test_tree_on_drawn_ground)
	_run_test("surface probe: the drawn height matches the mesh at each level of detail and undoes the scene offset", _test_lod_levels_probe)
	_run_test("surface probe: a snapshot of nearby surfaces reads the same height as the whole group", _test_snapshot_matches_group)
	_run_test("surface probe: the cell index answers as the group walk and rebuilds only on a change (#787)", _test_cell_index)
	_run_test("surface probe: a far LOD surface holds no vertex grid and stays out of the drawn ground (#787)", _test_far_lod_no_grid)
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

# --- Phase 305: trees and loose items on the drawn ground ---------------------------------------

const ChunkSurface := preload("res://src/terrain/chunk_surface.gd")
const DrawnGround := preload("res://src/terrain/drawn_ground.gd")
const TreeGround := preload("res://src/world/tree_ground.gd")
const VoxelLod := preload("res://src/terrain/voxel_lod.gd")
const TreeSliceScript := preload("res://src/world/tree_slice.gd")

## A flat square surface of `size` m at height `y`, in a ChunkSurface at scene (x, z).
func _flat_surface(size: float, y: float, at: Vector2) -> ChunkSurface:
	var s := ChunkSurface.new()
	var v := PackedVector3Array([Vector3(0, y, 0), Vector3(size, y, 0), Vector3(size, y, size), Vector3(0, y, size)])
	var arrays := { "vertices": v, "normals": PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP]),
		"colors": PackedColorArray([Color.WHITE, Color.WHITE, Color.WHITE, Color.WHITE]), "indices": PackedInt32Array([0, 2, 1, 0, 3, 2]) }
	assert_true(s.setup(arrays, null), "the surface took its arrays")
	add_child(s)
	s.position = Vector3(at.x, 0.0, at.y)
	return s

func _tree_rig() -> Node:
	var t: Node = TreeSliceScript.new()
	add_child(t)
	return t

func _test_tree_on_drawn_ground() -> void:
	var trees := _tree_rig()
	var pos := Vector3(10.0, 3.0, 10.0)   # the generator's height, 0.7 m under the drawn mesh
	assert_eq(TreeGround.drawn_pos(trees, pos), pos, "no mesh drawn: the logical position")
	var s := _flat_surface(32.0, 3.7, Vector2(0, 0))
	var drawn := TreeGround.drawn_pos(trees, pos)
	assert_true(absf(drawn.y - 3.7) <= 0.05, "the base is within 0.05 m of the drawn surface (%.3f)" % drawn.y)
	assert_eq(pos, Vector3(10.0, 3.0, 10.0), "the logical position is unchanged")
	# Another level of detail is drawn over it (newer): the tree follows the one being faded in.
	var coarse := _flat_surface(32.0, 3.5, Vector2(0, 0))
	assert_true(absf(TreeGround.drawn_pos(trees, pos).y - 3.5) <= 0.05, "the newest surface wins")
	# The ground dug out from under the tree: the new, lower mesh is followed.
	var dug := _flat_surface(32.0, 1.2, Vector2(0, 0))
	assert_true(TreeGround.drawn_pos(trees, pos).y <= 1.2 + 0.001, "a dug surface is followed, no trunk base above it")
	for n in [s, coarse, dug, trees]:
		n.free()

func _test_lod_levels_probe() -> void:
	for level in [1, 2, 3]:
		var lchunk := Vector2i(2, -1)
		var built := VoxelLod.build_lod_arrays(level, lchunk, 12345)
		var surface := ChunkSurface.new()
		assert_true(surface.setup(built, null), "level %d built" % level)
		add_child(surface)
		var corner := VoxelLod.corner_m(level, lchunk)
		surface.position = Vector3(corner.x, 0.0, corner.y)
		var mid := corner + Vector2(33.3, 41.7)
		var direct := SurfaceProbe.sample(built["vertices"], built["indices"], Vector2(33.3, 41.7))
		var h := DrawnGround.height_at(get_tree(), Vector3.ZERO, mid)
		assert_false(direct.is_empty(), "level %d covers the point" % level)
		assert_true(absf(h - float(direct["y"])) < 0.001, "level %d: the drawn height is the mesh's (%.3f vs %.3f)" % [level, h, float(direct["y"])])
		var shifted := DrawnGround.height_at(get_tree(), Vector3(1000.0, 5.0, -500.0), mid - Vector2(1000.0, -500.0))
		assert_true(absf(shifted - (float(direct["y"]) - 5.0)) < 0.001, "level %d: the scene origin offset is undone" % level)
		surface.free()

func _test_snapshot_matches_group() -> void:
	var lchunk := Vector2i(2, -1)
	var built := VoxelLod.build_lod_arrays(1, lchunk, 12345)
	var surface := ChunkSurface.new()
	assert_true(surface.setup(built, null), "built")
	add_child(surface)
	var corner := VoxelLod.corner_m(1, lchunk)
	surface.position = Vector3(corner.x, 0.0, corner.y)
	var mid := corner + Vector2(33.3, 41.7)
	var origin := Vector3(1000.0, 5.0, -500.0)
	var xz := mid - Vector2(origin.x, origin.z)
	var snap := DrawnGround.surfaces_near(get_tree(), origin, xz, 16.0)
	assert_eq(snap.size(), 1, "the surface under the point is in the snapshot")
	assert_eq(DrawnGround.height_in(snap, origin, xz), DrawnGround.height_at(get_tree(), origin, xz), "same height as the group walk")
	assert_true(DrawnGround.surfaces_near(get_tree(), origin, xz + Vector2(5000.0, 0.0), 16.0).is_empty(), "a far point has no surfaces")
	assert_true(is_nan(DrawnGround.height_in([], origin, xz)), "an empty snapshot reads nothing")
	surface.free()

## #787 — `surface_at` reads the cell index and returns what the walk over the group returns, on a sample of points
## (inside, on an edge, between two surfaces, over one stacked on another, far off).
func _test_cell_index() -> void:
	var a := _flat_surface(100.0, 2.0, Vector2(0, 0))
	var b := _flat_surface(100.0, 3.0, Vector2(100, 0))
	var stacked := _flat_surface(40.0, 9.0, Vector2(30, 30))
	var far := _flat_surface(60.0, 1.0, Vector2(900, -700))
	var points := [Vector2(10, 10), Vector2(99.9, 50), Vector2(100.1, 50), Vector2(50, 50), Vector2(100, 100), Vector2(-5, 5), Vector2(930, -670), Vector2(500, 500), Vector2(35, 35)]
	for p in points:
		assert_true(DrawnGround.surface_at(get_tree(), p) == DrawnGround.surface_at_walk(get_tree(), p), "same surface as the group walk at %s" % str(p))
	assert_true(DrawnGround.surface_at(get_tree(), Vector2(35, 35)) == stacked, "the newest surface over a point wins")
	assert_true(DrawnGround.surface_at(get_tree(), Vector2(500, 500)) == null, "a point over nothing reads nothing")
	var rebuilds := DrawnGround.index_rebuilds
	for p in points:
		DrawnGround.surface_at(get_tree(), p)
	assert_eq(DrawnGround.index_rebuilds, rebuilds, "queries alone do not rebuild the index")
	a.position = Vector3(500, 0, 500)   # a surface that moves
	ChunkSurface.generation += 1   # the transform notification that does this is queued, and no frame elapses in the suite
	assert_true(DrawnGround.surface_at(get_tree(), Vector2(510, 510)) == a, "a moved surface is found at its new place")
	assert_true(DrawnGround.surface_at(get_tree(), Vector2(10, 10)) == null, "and no longer at the old one")
	a.free()
	assert_true(DrawnGround.surface_at(get_tree(), Vector2(510, 510)) == null, "a freed surface is gone")
	for n in [b, stacked, far]:
		n.free()

## #787 — an LOD ring's surface (`probe` false) keeps no triangles and no grid, and the drawn ground never sees it.
func _test_far_lod_no_grid() -> void:
	var lchunk := Vector2i(2, -1)
	var built := VoxelLod.build_lod_arrays(2, lchunk, 12345)
	var surface := ChunkSurface.new()
	assert_true(surface.setup(built, null, false), "built without a probe")
	add_child(surface)
	assert_true(surface.vertex_count() > 0, "it draws")
	assert_true(surface._verts.is_empty() and surface._grid.is_empty(), "it holds no vertex grid")
	assert_false(surface.is_in_group("drawn_ground"), "and is not in the drawn ground")
	assert_true(surface.ground_at(Vector2(10, 10)).is_empty(), "it answers no height")
	surface.free()
