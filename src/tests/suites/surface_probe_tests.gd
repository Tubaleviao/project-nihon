extends "res://src/tests/test_support.gd"
## Phase 305 — `SurfaceProbe`: the drawn surface's height and normal under a point.

const SurfaceProbe := preload("res://src/terrain/surface_probe.gd")

func register() -> void:
	_run_test("distant fill: #801 the lattice slope is atan of the gradient inside and on the edges", _test_fill_slope_801)
	_run_test("surface probe: the height under a point interpolates the covering triangle", _test_interpolates)
	_run_test("surface probe: a tree stands on the drawn mesh, follows a newer level and a dug surface, its logical position unchanged", _test_tree_on_drawn_ground)
	_run_test("surface probe: the drawn height matches the mesh at each level of detail and undoes the scene offset", _test_lod_levels_probe)
	_run_test("surface probe: a snapshot of nearby surfaces reads the same height as the whole group", _test_snapshot_matches_group)
	_run_test("surface probe: #786 a tree slice removed and re-added re-wires its ground_drawn handler, one connection", _test_786_rewire)
	_run_test("surface probe: #786 height_at is the surface's sample and an out-of-tree surface has no logical rect or re-place", _test_786_height_and_guards)
	_run_test("surface probe: the cell index answers as the group walk and rebuilds only on a change (#787)", _test_cell_index)
	_run_test("surface probe: a far LOD surface holds no vertex grid and stays out of the drawn ground (#787)", _test_far_lod_no_grid)
	_run_test("surface probe: a pending worker index reads nothing, is skipped and then answers; a node without index_pending is skipped (#789)", _test_pending_index)
	_run_test("surface probe: a second setup orphans a pending job and the orphan is reaped once complete (#789)", _test_orphan_job)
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

const DistantTerrain := preload("res://src/terrain/distant_terrain.gd")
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

## Gives `s` a worker job that has not finished (its task is a no-op: the suite starts no real workers).
func _fake_pending(s: ChunkSurface) -> void:
	s._job = ChunkSurface.IndexJob.new(s._verts, s._indices, s.get_instance_id())
	s._index_task = WorkerThreadPool.add_task(func() -> void: pass)

## #789 — a pending surface answers nothing (no blocking), is skipped by the lookups, and answers once indexed.
func _test_pending_index() -> void:
	var s := _flat_surface(32.0, 3.0, Vector2(0, 0))
	_fake_pending(s)
	assert_true(s.index_pending(), "pending")
	assert_true(s.ground_at(Vector2(5, 5)).is_empty(), "ground_at reads nothing while pending")
	assert_true(DrawnGround.surface_in([s], Vector2(5, 5)) == null, "surface_in skips it")
	assert_true(DrawnGround.surfaces_near(get_tree(), Vector3.ZERO, Vector2(5, 5), 8.0).is_empty(), "surfaces_near skips it")
	assert_true(is_nan(DrawnGround.height_at(get_tree(), Vector3.ZERO, Vector2(5, 5))), "height_at reads nothing")
	var j: ChunkSurface.IndexJob = s._job
	j.run()   # the worker's work, run here
	assert_false(s.index_pending(), "indexed")
	assert_true(absf(DrawnGround.height_at(get_tree(), Vector3.ZERO, Vector2(5, 5)) - 3.0) < 0.001, "now it answers")
	assert_true(is_nan(DrawnGround.height_at(get_tree(), Vector3.ZERO, Vector2(500, 500))), "a point off every surface is NAN, not an error")
	var plain := Node3D.new()   # a group node lacking the method
	add_child(plain)
	plain.add_to_group("drawn_ground")
	assert_true(DrawnGround.surface_in([plain], Vector2(5, 5)) == null, "surface_in skips a node without index_pending")
	assert_true(DrawnGround.surfaces_near(get_tree(), Vector3.ZERO, Vector2(5, 5), 8.0).size() == 1, "surfaces_near skips it too")
	assert_true(DrawnGround.logical_rect(plain, Vector3.ZERO) == Rect2(), "logical_rect is empty for it")
	plain.free()
	s.free()

## #789 — a second `setup` with a job in flight hands its task to the orphans, which are released once done.
func _test_orphan_job() -> void:
	var s := _flat_surface(32.0, 3.0, Vector2(0, 0))
	_fake_pending(s)
	var before := ChunkSurface._orphans.size()
	var arrays := { "vertices": s._verts, "normals": PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP]),
		"colors": PackedColorArray([Color.WHITE, Color.WHITE, Color.WHITE, Color.WHITE]), "indices": s._indices }
	s.setup(arrays, null)
	assert_eq(ChunkSurface._orphans.size(), before + 1, "the pending job was orphaned, not dropped")
	assert_true(s._job == null and s._index_task == -1, "the surface holds no task id")
	var waited := 0
	while not ChunkSurface._orphans.is_empty() and waited < 200:
		ChunkSurface._reap_orphans()
		OS.delay_msec(5)
		waited += 1
	assert_true(ChunkSurface._orphans.is_empty(), "the finished orphan was released")
	s.free()
	# a re-setup of an already-indexed surface with other vertices answers for the new mesh
	var t := _flat_surface(32.0, 3.0, Vector2(0, 0))
	assert_true(t.local_rect().size.x > 0.0 and absf(float(t.ground_at(Vector2(5, 5))["y"]) - 3.0) < 0.01, "the first mesh is indexed")
	var moved := _flat_surface(8.0, 7.0, Vector2(0, 0))
	t.set_meta("ground_rect", Rect2(0, 0, 1, 1))
	t.setup({ "vertices": moved._verts, "normals": PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP]),
		"colors": PackedColorArray([Color.WHITE, Color.WHITE, Color.WHITE, Color.WHITE]), "indices": moved._indices }, null)
	assert_true(not t.has_meta("ground_rect"), "the cached rect of the old mesh is dropped")
	assert_true(t.ground_at(Vector2(20, 20)).is_empty(), "the old mesh's area is no longer ground")
	assert_true(absf(float(t.ground_at(Vector2(5, 5))["y"]) - 7.0) < 0.01, "the new mesh answers")
	assert_true(absf(t.local_rect().size.x - 8.0) < 0.01, "local_rect reflects the new mesh")
	moved.free()
	t.free()

## #786 — the handler is connected in `_enter_tree`, so a slice taken out of the tree and put back still re-places.
func _test_786_rewire() -> void:
	var trees := _tree_rig()
	var handler := TreeGround.replace_under.bind(trees)
	assert_true(GameBus.ground_drawn.is_connected(handler), "wired on entering the tree")
	remove_child(trees)
	assert_false(GameBus.ground_drawn.is_connected(handler), "unwired on leaving")
	add_child(trees)
	assert_true(GameBus.ground_drawn.is_connected(handler), "wired again on re-entry")
	TreeGround.wire(trees)
	var n := 0
	for c in GameBus.ground_drawn.get_connections():
		if c["callable"] == handler:
			n += 1
	assert_eq(n, 1, "wiring twice keeps one connection")
	trees.free()

func _test_786_height_and_guards() -> void:
	var s := _flat_surface(32.0, 3.7, Vector2(0, 0))
	var origin := Vector3(100.0, 5.0, -50.0)
	s.position = Vector3(100.0, 0.0, -50.0)
	var xz := Vector2(10.0, 10.0)
	assert_true(absf(DrawnGround.height_at(get_tree(), origin, xz) - (3.7 - 5.0)) < 0.001, "height_at returns the sampled surface height in logical y")
	assert_eq(DrawnGround.height_at(get_tree(), origin, xz), DrawnGround.height_in(DrawnGround.surfaces_near(get_tree(), origin, xz, 8.0), origin, xz), "same as the snapshot read")
	remove_child(s)
	assert_false(DrawnGround.logical_rect(s, origin).has_area(), "a surface outside the tree has no logical rect")
	var trees := _tree_rig()
	TreeGround.replace_under(s, trees)   # must not read global_position of a detached node
	assert_true(true, "replace_under tolerates a detached surface")
	s.free()
	trees.free()

## #801 — pins the fill colour's slope intent: a plane rising 0.5 m per metre reads atan(0.5) at every lattice point.
func _test_fill_slope_801() -> void:
	var n := 5
	var cell := 2.0
	var heights := PackedFloat32Array()
	heights.resize(n * n)
	for j in n:
		for i in n:
			heights[j * n + i] = 0.5 * cell * float(i)
	var want := rad_to_deg(atan(0.5))
	for j in n:
		for i in n:
			assert_true(absf(DistantTerrain.lattice_slope_deg(heights, n, cell, i, j) - want) < 0.001, "point %d,%d reads %.2f degrees" % [i, j, want])
