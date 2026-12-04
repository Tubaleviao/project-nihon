extends "res://src/tests/test_support.gd"
## Phase 190 — coarse chunks beyond the near ring: the coarse build's heights and seams, and the chunk
## manager's level per ring, upgrade on entering the detail ring, and the cases that stay at full detail.
## Native/GDScript parity of the coarse build is in `native_tests.gd`.

const VoxelCoarse := preload("res://src/terrain/voxel_coarse.gd")
const VoxelMesh := preload("res://src/terrain/voxel_mesh.gd")
const NearRing := preload("res://src/terrain/near_ring.gd")
const ChunkBuildQueue := preload("res://src/terrain/chunk_build_queue.gd")
const VoxelLod := preload("res://src/terrain/voxel_lod.gd")
const TerrainWeights := preload("res://src/terrain/terrain_weights.gd")
const LodRingPolicy := preload("res://src/terrain/lod_ring_policy.gd")
const DistantTerrain := preload("res://src/terrain/distant_terrain.gd")
const VoxelConsts := preload("res://src/terrain/voxel_consts.gd")

## The largest amount a coarse level's mean top may stand above the full chunk's mean natural top, in
## metres. A cell stands at the highest of its tiles, so it is never below; on the probe chunks the
## measured bias is well under these.
const MEAN_TOLERANCE := { 2: 0.5, 4: 1.0 }

func register() -> void:
	_run_test("lod: a coarse chunk's mean height matches the full chunk's, never under a tile", _test_lod_mean_height)
	_run_test("lod: no gap at a seam between levels (full|coarse, coarse|coarse)", _test_lod_seams_closed)
	_run_test("lod: a coarse skirt reaches a smooth full neighbour's border ground", _test_lod_skirt_reaches_smooth_neighbour)
	_run_test("lod: a coarse chunk meshes fewer quads, with a conservative collision", _test_lod_coarse_fewer_quads)
	_run_test("lod: the level per ring around a walking body", _test_lod_walking_rings)
	_run_test("lod: a fast flyer stands on coarse ground, upgraded once it slows", _test_lod_flying_rings)
	_run_test("lod: a coarse chunk is upgraded when it enters the detail ring", _test_lod_upgrade_on_enter)
	_run_test("lod: edited ground, lod off and a dedicated server build full", _test_lod_full_cases)
	_run_test("lod: a coarse chunk's trees and creatures wait for its upgrade, a peer's window's do not", _test_lod_contents_wait_for_upgrade)
	_run_test("lod: after a landing the chunk under the body is first in the upgrade queue", _test_lod_landing_upgrade_first)
	_run_test("lod: a coarse cell at bedrock is still covered, natively too (#614)", _test_lod_bedrock_cell_covered)
	_run_test("lod: a record off the generator rebuilds the coarse chunks round it, a plain one does not (#614)", _test_lod_record_rebuilds_coarse)
	_run_test("lod: a dig tints its coarse cell by share, a placed block or filled hole does not (follow-up #793)", _test_lod_mark_edited_dug_share)
	_run_test("lod: the distant ring builds with one shared painter, and two builds of it are identical (follow-up #792)", _test_distant_shared_painter)

func _probe_chunks() -> Array:
	var pole := TerrainSlice.pole_chunks()
	return [Vector2i(3, 2), Vector2i(300, 7), Vector2i(-1234, -90), Vector2i(40, pole * 2 / 3),
		Vector2i(7, pole - 3), Vector2i(0, 0), Vector2i(2047, -2047)]

## `chunk`'s build input as the coarse dispatch gathers it (the biomes of the 3×3), plus the seed a full build reads.
func _coarse_input(chunk: Vector2i, seed_v: int) -> Dictionary:
	var biomes := {}
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var c := Vector2i(chunk.x + dx, chunk.y + dz)
			biomes[VoxelSlice._chunk_key(c)] = TerrainSlice.biome_for_chunk(c, seed_v)
	return { "biomes": biomes, "seed": seed_v, "depleted": {} }

## Phase 241 — the coarse build is smooth (triangles, not quads). The highest up-facing triangle of
## `arrays` over each point of a `count`×`count` grid starting at `origin` (x, z), `spacing` apart, or NAN.
static func _surface_grid(arrays: Dictionary, origin: Vector2, spacing: float, count: int) -> PackedFloat32Array:
	var points := PackedVector2Array()
	for iz in count:
		for ix in count:
			points.append(origin + Vector2(ix, iz) * spacing)
	return _surface_at(arrays, points)

## The highest up-facing triangle of `arrays` over each of `points` (x, z), or NAN.
static func _surface_at(arrays: Dictionary, points: PackedVector2Array) -> PackedFloat32Array:
	var v: PackedVector3Array = arrays["vertices"]
	var idx: PackedInt32Array = arrays["indices"]
	var out := PackedFloat32Array()
	out.resize(points.size())
	out.fill(NAN)
	for t in range(0, idx.size(), 3):
		var a := v[idx[t]]
		var b := v[idx[t + 1]]
		var c := v[idx[t + 2]]
		if (b - a).cross(c - a).y <= 0.0:
			continue
		var lo := Vector2(minf(a.x, minf(b.x, c.x)), minf(a.z, minf(b.z, c.z)))
		var hi := Vector2(maxf(a.x, maxf(b.x, c.x)), maxf(a.z, maxf(b.z, c.z)))
		for k in points.size():
			var pt := points[k]
			if pt.x < lo.x or pt.x > hi.x or pt.y < lo.y or pt.y > hi.y:
				continue
			var h := _tri_height(a, b, c, pt.x, pt.y)
			if not is_nan(h):
				out[k] = h if is_nan(out[k]) else maxf(out[k], h)
	return out

## The height of triangle (a, b, c) over (x, z), or NAN when the point is outside its projection.
static func _tri_height(a: Vector3, b: Vector3, c: Vector3, x: float, z: float) -> float:
	var d := (b.x - a.x) * (c.z - a.z) - (c.x - a.x) * (b.z - a.z)
	if absf(d) < 1e-9:
		return NAN
	var u := ((x - a.x) * (c.z - a.z) - (c.x - a.x) * (z - a.z)) / d
	var w := ((b.x - a.x) * (z - a.z) - (x - a.x) * (b.z - a.z)) / d
	if u < -1e-5 or w < -1e-5 or u + w > 1.0 + 1e-5:
		return NAN
	return a.y + u * (b.y - a.y) + w * (c.y - a.y)

func _test_lod_mean_height() -> void:
	var seed_v := 424242
	var noise := FastNoiseLite.new()
	TerrainSlice.configure_noise(noise, seed_v)
	ChunkRecordsScript.clear()
	for chunk: Vector2i in _probe_chunks():
		var hm := TerrainSlice.heightmap_for(chunk, seed_v, noise)
		var full := 0.0
		for h in hm:
			full += VoxelSlice._voxel_height(float(h))
		full /= float(hm.size())
		for step: int in VoxelCoarse.STEPS:
			var grid := _surface_grid(VoxelCoarse.build_coarse_arrays(chunk, hm, _coarse_input(chunk, seed_v), step, true),
				Vector2(0.25, 0.25), 0.5, 64)
			var mean := 0.0
			var holes := 0
			var dips := 0
			for k in grid.size():
				var h := grid[k]
				if is_nan(h):
					holes += 1
					continue
				mean += h
				if h < VoxelSlice._voxel_height(float(hm[k])) - 0.001:
					dips += 1
			mean /= float(maxi(grid.size() - holes, 1))
			assert_eq(holes, 0, "step %d at %s covers every tile centre" % [step, str(chunk)])
			assert_eq(dips, 0, "step %d at %s never dips under a true tile (conservative collision)" % [step, str(chunk)])
			assert_true(mean - full <= float(MEAN_TOLERANCE[step]), "step %d at %s: mean %.3f within %.2f m of the full chunk's %.3f" % [step, str(chunk), mean, MEAN_TOLERANCE[step], full])

## The upright triangles of `arrays` lying on the plane `axis` == `plane`, as (along, y) triangles.
static func _walls_on(arrays: Dictionary, axis: int, plane: float) -> Array:
	var v: PackedVector3Array = arrays["vertices"]
	var idx: PackedInt32Array = arrays["indices"]
	var other := 2 if axis == 0 else 0
	var out: Array = []
	for t in range(0, idx.size(), 3):
		var tri: Array = []
		for k in 3:
			var p := v[idx[t + k]]
			if absf(p[axis] - plane) > 0.001:
				break
			tri.append(Vector2(p[other], p.y))
		if tri.size() == 3:
			out.append(tri)
	return out

static func _covered(walls: Array, along: float, y: float) -> bool:
	for tri in walls:
		var a: Vector2 = tri[0]
		var b: Vector2 = tri[1]
		var c: Vector2 = tri[2]
		var d := (b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y)
		if absf(d) < 1e-9:
			continue
		var u := ((along - a.x) * (c.y - a.y) - (c.x - a.x) * (y - a.y)) / d
		var w := ((b.x - a.x) * (y - a.y) - (along - a.x) * (b.y - a.y)) / d
		if u >= -1e-4 and w >= -1e-4 and u + w <= 1.0 + 1e-4:
			return true
	return false

## Every point of the seam between `a` (the lower chunk on `axis`) and `b` (the next one), from the lower
## surface just either side of the plane to the higher one, is on a wall of either side (a coarse
## side's skirt): nothing can be seen through. Probed at every tile centre along the seam.
func _assert_seam_closed(label: String, a: Dictionary, b: Dictionary, axis: int, plane: float, from: float) -> void:
	var gaps := 0
	var eps := 0.05
	var walls := _walls_on(a, axis, plane) + _walls_on(b, axis, plane)
	var origin_a := Vector2(plane - eps, from + 0.25) if axis == 0 else Vector2(from + 0.25, plane - eps)
	var origin_b := Vector2(plane + eps, from + 0.25) if axis == 0 else Vector2(from + 0.25, plane + eps)
	var line_a := _surface_line(a, origin_a, axis)
	var line_b := _surface_line(b, origin_b, axis)
	for i in 64:
		var along := from + (float(i) + 0.5) * 0.5
		var ha := line_a[i]
		var hb := line_b[i]
		if is_nan(ha) or is_nan(hb):
			gaps += 1
			continue
		var y := minf(ha, hb) + 0.01
		while y < maxf(ha, hb) - 0.005:
			if not _covered(walls, along, y):
				gaps += 1
				break
			y += 0.03
	assert_eq(gaps, 0, "%s: the seam is closed at every tile (%d open)" % [label, gaps])

## The surface height of `arrays` at 64 points 0.5 m apart from `origin` along the seam.
static func _surface_line(arrays: Dictionary, origin: Vector2, axis: int) -> PackedFloat32Array:
	var points := PackedVector2Array()
	for i in 64:
		points.append(origin + (Vector2(0, i * 0.5) if axis == 0 else Vector2(i * 0.5, 0)))
	return _surface_at(arrays, points)

func _full_arrays(chunk: Vector2i, hm: Array, seed_v: int, noise: FastNoiseLite) -> Dictionary:
	var input := _coarse_input(chunk, seed_v)
	var neighbours := {}
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var c := Vector2i(chunk.x + dx, chunk.y + dz)
			if c != chunk:
				neighbours[VoxelSlice._chunk_key(c)] = TerrainSlice.heightmap_for(c, seed_v, noise)
	input["edits"] = {}
	input["neighbour_heightmaps"] = neighbours
	return VoxelSlice.build_chunk_arrays(chunk, hm, VoxelSlice.build_runs(chunk, hm, input), false)

func _test_lod_seams_closed() -> void:
	var seed_v := 424242
	var noise := FastNoiseLite.new()
	TerrainSlice.configure_noise(noise, seed_v)
	ChunkRecordsScript.clear()
	var m := TerrainSlice.CHUNK_METERS
	var relief := 0
	# Near enough to the origin that absolute float32 vertices are exact (a far chunk is meshed chunk-local).
	for base: Vector2i in [Vector2i(3, 2), Vector2i(300, 7), Vector2i(-1234, -90), Vector2i(-150, 60)]:
		var east := base + Vector2i(1, 0)
		var south := base + Vector2i(0, 1)
		var hm := TerrainSlice.heightmap_for(base, seed_v, noise)
		var hm_e := TerrainSlice.heightmap_for(east, seed_v, noise)
		var hm_s := TerrainSlice.heightmap_for(south, seed_v, noise)
		var full := _full_arrays(base, hm, seed_v, noise)
		var full_e := _full_arrays(east, hm_e, seed_v, noise)
		var full_s := _full_arrays(south, hm_s, seed_v, noise)
		var c2 := VoxelCoarse.build_coarse_arrays(base, hm, _coarse_input(base, seed_v), 2, false)
		var c2_e := VoxelCoarse.build_coarse_arrays(east, hm_e, _coarse_input(east, seed_v), 2, false)
		var c4_e := VoxelCoarse.build_coarse_arrays(east, hm_e, _coarse_input(east, seed_v), 4, false)
		var c4_s := VoxelCoarse.build_coarse_arrays(south, hm_s, _coarse_input(south, seed_v), 4, false)
		var x_plane := float(east.x) * m
		var z_plane := float(south.y) * m
		var x_from := float(base.y) * m
		var z_from := float(base.x) * m
		_assert_seam_closed("full | coarse 32 east of %s" % str(base), full, c2_e, 0, x_plane, x_from)
		_assert_seam_closed("coarse 32 | full east of %s" % str(base), c2, full_e, 0, x_plane, x_from)
		_assert_seam_closed("full | coarse 16 south of %s" % str(base), full, c4_s, 2, z_plane, z_from)
		_assert_seam_closed("coarse 32 | coarse 16 east of %s" % str(base), c2, c4_e, 0, x_plane, x_from)
		_assert_seam_closed("coarse 32 | full south of %s" % str(base), c2, full_s, 2, z_plane, z_from)
		for i in 64:
			var a := VoxelSlice._voxel_height(float(hm[i * 64 + 63]))
			var b := VoxelSlice._voxel_height(float(hm_e[i * 64]))
			if absf(a - b) >= 0.25:
				relief += 1
	assert_true(relief > 0, "the probe seams have height steps across them, so the closure is tested (%d)" % relief)

## `chunk`'s coarse input as the dispatch gathers it: the biomes and the ring's maps (whole maps here,
## where the worker fills one-tile strips for the unknown ones).
func _coarse_ring_input(chunk: Vector2i, seed_v: int, noise: FastNoiseLite) -> Dictionary:
	var input := _coarse_input(chunk, seed_v)
	var neighbours := {}
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var c := Vector2i(chunk.x + dx, chunk.y + dz)
			if c != chunk:
				neighbours[VoxelSlice._chunk_key(c)] = TerrainSlice.heightmap_for(c, seed_v, noise)
	input["neighbour_heightmaps"] = neighbours
	return input

## The game's full build (smooth natural ground) of `chunk`, in world coordinates.
func _full_smooth_arrays(chunk: Vector2i, hm: Array, seed_v: int, noise: FastNoiseLite) -> Dictionary:
	var input := _coarse_ring_input(chunk, seed_v, noise)
	input["edits"] = {}
	input["pad"] = VoxelMesh.terrain_pad()
	return VoxelMesh.build_terrain_arrays(chunk, hm, VoxelSlice.build_runs(chunk, hm, input), false)

## Phase 241 review — a full chunk east or south of a coarse one owns no wall on that edge, and its
## border vertices blend its first tile with ours, so they can stand above every coarse cell. The coarse
## skirt on the plane must reach each of them, or a slit opens under the full ground's edge.
func _test_lod_skirt_reaches_smooth_neighbour() -> void:
	var seed_v := 424242
	var noise := FastNoiseLite.new()
	TerrainSlice.configure_noise(noise, seed_v)
	ChunkRecordsScript.clear()
	var m := TerrainSlice.CHUNK_METERS
	var probed := 0
	var blind := 0   # border vertices a coarse build without the ring's maps leaves above its skirt
	for base: Vector2i in [Vector2i(3, 2), Vector2i(300, 7), Vector2i(-1234, -90), Vector2i(-150, 60)]:
		var hm := TerrainSlice.heightmap_for(base, seed_v, noise)
		for d: Vector2i in [Vector2i(1, 0), Vector2i(0, 1)]:
			var other := base + d
			var axis := 0 if d.x == 1 else 2
			var plane := float(other.x) * m if axis == 0 else float(other.y) * m
			var lo := float(base.y) * m if axis == 0 else float(base.x) * m
			var full := _full_smooth_arrays(other, TerrainSlice.heightmap_for(other, seed_v, noise), seed_v, noise)
			for step: int in VoxelCoarse.STEPS:
				var coarse := VoxelCoarse.build_coarse_arrays(base, hm, _coarse_ring_input(base, seed_v, noise), step, false)
				var walls := _walls_on(coarse, axis, plane)
				var blind_walls := _walls_on(VoxelCoarse.build_coarse_arrays(base, hm, _coarse_input(base, seed_v), step, false), axis, plane)
				var gaps := 0
				for p: Vector3 in (full["vertices"] as PackedVector3Array):
					var along := p.z if axis == 0 else p.x
					if absf(p[axis] - plane) > TerrainSlice.TILE_SIZE * 0.5 or along < lo + 0.01 or along > lo + m - 0.01:
						continue
					probed += 1
					if not _covered(blind_walls, along, p.y - 0.01):
						blind += 1
					if not _covered(walls, along, p.y - 0.01):
						gaps += 1
				assert_eq(gaps, 0, "step %d at %s: the skirt reaches the %s neighbour's border ground (%d short)" % [step, str(base), "east" if axis == 0 else "south", gaps])
	assert_true(probed > 0, "the full neighbours have border vertices to probe (%d)" % probed)
	assert_true(blind > 0, "without the neighbours' edge tiles some stand above the skirt, so the cap is tested (%d)" % blind)

func _test_lod_coarse_fewer_quads() -> void:
	var seed_v := 424242
	var noise := FastNoiseLite.new()
	TerrainSlice.configure_noise(noise, seed_v)
	var chunk := Vector2i(3, 2)
	var hm := TerrainSlice.heightmap_for(chunk, seed_v, noise)
	var full := _full_arrays(chunk, hm, seed_v, noise)
	var last := int(full["quad_count"])
	for step: int in VoxelCoarse.STEPS:
		var c := VoxelCoarse.build_coarse_arrays(chunk, hm, _coarse_input(chunk, seed_v), step, true)
		assert_eq((c["collision"] as PackedVector3Array).size(), (c["indices"] as PackedInt32Array).size(), "step %d collides with the triangles it draws" % step)
		assert_true(int(c["skirt_quads"]) > 0, "step %d skirts its edges" % step)
		assert_eq(int(c["lod"]), step, "step %d reports its level" % step)
		assert_true(int(c["quad_count"]) < last, "step %d meshes fewer quads (%d) than the level before (%d)" % [step, c["quad_count"], last])
		last = int(c["quad_count"])

## A build rig whose manager builds at the Phase 190 levels (the default).
func _lod_rig() -> Dictionary:
	return _make_chunk_build_rig()

func _free_rig(rig: Dictionary) -> void:
	for k in ["cm", "voxel", "terrain", "player", "creature", "tree"]:
		if rig.has(k) and is_instance_valid(rig[k]):
			rig[k].free()

func _build(cm: ChunkManager, chunks: Array) -> void:
	for c in chunks:
		cm.load_chunk(c)
	_wait_for_builds(cm)

func _stand(player: PlayerSlice, chunk: Vector2i) -> void:
	var m := TerrainSlice.CHUNK_METERS
	player.spawn_at(Vector3(float(chunk.x) * m + m * 0.5, 40.0, float(chunk.y) * m + m * 0.5))

func _test_lod_walking_rings() -> void:
	var rig := _lod_rig()
	var cm: ChunkManager = rig["cm"]
	var voxel: VoxelSlice = rig["voxel"]
	_build(cm, [Vector2i(0, 0), Vector2i(1, 1), Vector2i(2, -2), Vector2i(3, 0), Vector2i(4, 4)])
	assert_eq(cm.chunk_lod(Vector2i(0, 0)), VoxelCoarse.FULL, "the chunk under a walking body is full")
	assert_eq(cm.chunk_lod(Vector2i(1, 1)), VoxelCoarse.FULL, "its ring is full")
	assert_eq(cm.chunk_lod(Vector2i(2, -2)), VoxelCoarse.FULL, "two out (the 60 m reach) is full")
	assert_eq(cm.chunk_lod(Vector2i(3, 0)), 4, "three out is coarse (16×16)")
	assert_eq(cm.chunk_lod(Vector2i(4, 4)), 4, "four out is coarse (16×16)")
	assert_true(cm.is_chunk_built(Vector2i(3, 0)), "a coarse chunk counts as built (its ground is drawn)")
	assert_false(voxel.has_collision(Vector2i(3, 0)), "a coarse chunk out of reach has no collision attached")
	assert_true(voxel.has_parked_collision(Vector2i(3, 0)), "... and parks its coarse shape (Phase 189)")
	var root: Node3D = voxel._chunks[voxel._chunk_key(Vector2i(3, 0))]
	assert_true(root.get_child_count() > 0 and root.get_child(0) is MeshInstance3D, "a coarse chunk has its mesh")
	assert_eq(cm.chunk_lod(Vector2i(9, 9)), 0, "an unbuilt chunk has no level")
	cm.unload_chunk(Vector2i(3, 0))
	assert_eq(cm._near.lod_of(cm._chunk_key(Vector2i(3, 0))), VoxelCoarse.FULL, "an unload forgets the level")
	_free_rig(rig)

func _test_lod_flying_rings() -> void:
	var rig := _lod_rig()
	var cm: ChunkManager = rig["cm"]
	var voxel: VoxelSlice = rig["voxel"]
	var player: PlayerSlice = rig["player"]
	_stand(player, Vector2i(3, 0))
	player.flying = true
	var clock := [100000]
	cm.pump_clock_usec = func(): return clock[0] * 1000
	cm.note_local_crossing()
	clock[0] += 300
	cm.note_local_crossing()
	assert_true(cm.is_moving_fast(), "the body crosses chunks fast")
	_build(cm, [Vector2i(3, 0), Vector2i(4, 0), Vector2i(3, 1), Vector2i(5, 2), Vector2i(6, 0), Vector2i(7, -4)])
	assert_eq(cm.chunk_lod(Vector2i(3, 0)), 2, "the chunk below a fast flyer is coarse (32×32): nothing is upgraded at speed")
	assert_true(voxel.has_collision(Vector2i(3, 0)), "... and carries its conservative coarse collision")
	assert_eq(cm.chunk_lod(Vector2i(4, 0)), 2, "the next chunk is coarse (32×32)")
	assert_false(voxel.has_collision(Vector2i(4, 0)), "... without collision attached")
	assert_eq(cm.chunk_lod(Vector2i(5, 2)), 2, "two out is coarse (32×32)")
	assert_eq(cm.chunk_lod(Vector2i(6, 0)), 4, "three out is coarse (16×16)")
	assert_eq(cm.chunk_lod(Vector2i(7, -4)), 4, "four out is coarse (16×16)")
	cm._near.tick()
	assert_true(cm._builds.is_empty(), "a fast flyer's tick upgrades nothing")
	clock[0] += ChunkManager.FAST_HOLD_MSEC
	assert_false(cm.is_moving_fast(), "the flight slowed down")
	cm._near.tick()
	_wait_for_builds(cm)
	for c in [Vector2i(3, 0), Vector2i(4, 0), Vector2i(3, 1), Vector2i(5, 2)]:
		assert_eq(cm.chunk_lod(c), VoxelCoarse.FULL, "slowed down, %s in the reach ring is upgraded" % str(c))
	assert_true(voxel.has_collision(Vector2i(3, 0)), "the chunk below has its full collision")
	assert_eq(cm.chunk_lod(Vector2i(6, 0)), 4, "beyond the reach ring stays coarse")
	_free_rig(rig)

func _test_lod_upgrade_on_enter() -> void:
	var rig := _lod_rig()
	var cm: ChunkManager = rig["cm"]
	var voxel: VoxelSlice = rig["voxel"]
	var far := Vector2i(3, 0)
	_build(cm, [far, Vector2i(4, 0)])
	assert_eq(cm.chunk_lod(far), 4, "built coarse while the body is away")
	var heights_before := voxel.get_voxel_height_at(Vector2(3.0 * TerrainSlice.CHUNK_METERS + 5.0, 7.0))
	cm._near.tick()
	assert_true(cm._builds.is_empty(), "a tick with the body away upgrades nothing")
	_stand(rig["player"], Vector2i(2, 0))
	cm._near.tick()
	assert_eq(cm._builds.size(), 2, "entering the detail ring dispatches a full build for each coarse chunk it reaches")
	cm._near.tick()
	assert_eq(cm._builds.size(), 2, "a second tick does not dispatch them twice")
	assert_eq(cm.chunk_lod(far), 4, "the coarse mesh stays until the full one lands")
	_wait_for_builds(cm)
	assert_eq(cm.chunk_lod(far), VoxelCoarse.FULL, "the chunk is full detail now")
	assert_true(voxel.has_collision(far), "and has its collision (it is in the walking reach)")
	assert_eq(voxel.get_voxel_height_at(Vector2(3.0 * TerrainSlice.CHUNK_METERS + 5.0, 7.0)), heights_before, "height queries read the same map at either level")
	_stand(rig["player"], Vector2i(0, 0))
	cm._near.tick()
	assert_eq(cm.chunk_lod(far), VoxelCoarse.FULL, "leaving the ring does not downgrade a chunk in place")
	assert_true(cm._builds.is_empty(), "and dispatches nothing")
	_free_rig(rig)

func _test_lod_full_cases() -> void:
	var rig := _lod_rig()
	var cm: ChunkManager = rig["cm"]
	var voxel: VoxelSlice = rig["voxel"]
	var edited := Vector2i(3, 0)
	var top := voxel.get_voxel_height_at(Vector2(3.0 * TerrainSlice.CHUNK_METERS + 5.25, 5.25))
	voxel.apply_edits({ VoxelSlice._tile_key(Vector2i(3 * 64 + 10, 10)): [{ "op": "add", "bottom": top, "top": top + 0.5, "material": "Ferrite" }] })
	_build(cm, [edited, Vector2i(4, 0)])
	assert_eq(cm.chunk_lod(edited), VoxelCoarse.FULL, "a chunk with an edit is built full, so a placed block never vanishes")
	assert_eq(cm.chunk_lod(Vector2i(4, 0)), 4, "its unedited neighbour is coarse")
	_free_rig(rig)
	for case_i in range(3):
		var r := _lod_rig()
		var m: ChunkManager = r["cm"]
		match case_i:
			0: m.set_lod_enabled(false)
			1: m.set_near_ring_enabled(false)
			2: r["voxel"].attach_geometry = false
		_build(m, [Vector2i(4, 0)])
		assert_true(m.is_chunk_built(Vector2i(4, 0)), "case %d builds the chunk" % case_i)
		assert_eq(m.chunk_lod(Vector2i(4, 0)), VoxelCoarse.FULL, ["lod off", "the near ring off (the record flight)", "a process that draws nothing"][case_i] + " builds full detail")
		_free_rig(r)


## Phase 194 (#509) — a coarse cell stands at its highest tile, so a tree or a creature at its true height would
## sit buried under it: the chunk's contents wait for the full build. A peer's window is the peer's ground.
func _test_lod_contents_wait_for_upgrade() -> void:
	var rig := _lod_rig()
	var cm: ChunkManager = rig["cm"]
	var creature := CreatureSlice.new()
	add_child(creature)
	var tree := _make_tree_slice()
	cm.creature_slice = creature
	cm.tree_slice = tree
	rig["creature"] = creature
	rig["tree"] = tree
	var far := Vector2i(3, 0)
	_build(cm, [far])
	assert_eq(cm.chunk_lod(far), 4, "built coarse while the body is away")
	assert_true(cm._near.is_waiting(far), "its contents wait")
	assert_eq(tree.trees_in_chunk(far).size(), 0, "no tree stands on the coarse chunk")
	var creatures_here := func() -> int: return creature.get_all_instances().filter(func(i): return i["chunk"] == far).size()
	assert_eq(creatures_here.call(), 0, "and no creature")
	cm._near.tick()
	assert_true(cm._near.is_waiting(far), "a tick with the body away (and slow) still holds them")
	_stand(rig["player"], Vector2i(2, 0))
	cm._near.tick()
	_wait_for_builds(cm)
	assert_eq(cm.chunk_lod(far), VoxelCoarse.FULL, "the body came near: upgraded")
	assert_false(cm._near.is_waiting(far), "nothing waits any more")
	assert_true(tree.trees_in_chunk(far).size() + creatures_here.call() > 0, "the full chunk's contents stand")
	var peer_chunk := Vector2i(-6, 0)
	cm.set_peer_center(7, Vector2i(-8, 0), true)
	_build(cm, [peer_chunk])
	assert_true(cm.chunk_lod(peer_chunk) > VoxelCoarse.FULL, "two rings from the peer: coarse on this host")
	assert_false(cm._near.is_waiting(peer_chunk), "but in the peer's window its contents spawn: they are the peer's")
	assert_true(cm._contents_spawned.has(cm._chunk_key(peer_chunk)), "spawned once")
	_free_rig(rig)

## Phase 194 (#509) — landing after a fast flight, the body stands on coarse conservative collision until its chunk is
## upgraded, while the pool is full of the lane's builds: that upgrade goes to the head of the queue.
func _test_lod_landing_upgrade_first() -> void:
	var rig := _lod_rig()
	var cm: ChunkManager = rig["cm"]
	var player: PlayerSlice = rig["player"]
	var under := Vector2i(3, 0)
	_stand(player, under)
	player.flying = true
	var clock := [100000]
	cm.pump_clock_usec = func(): return clock[0] * 1000
	cm.note_local_crossing()
	clock[0] += 300
	cm.note_local_crossing()
	_build(cm, [under, Vector2i(4, 0), Vector2i(3, 1)])
	assert_eq(cm.chunk_lod(under), 2, "flown over: coarse")
	cm.max_builds_in_flight = 1
	cm.load_chunk(Vector2i(9, 9))   # the lane's build holds the only slot
	assert_eq(cm._m1.worker_builds(), 1, "the pool is full")
	cm._queue_rebuild(Vector2i(4, 0))
	cm._queue_rebuild(under)   # already waiting, at the back
	clock[0] += ChunkManager.FAST_HOLD_MSEC
	player.flying = false
	cm._near.tick()
	assert_eq(cm._rebuild_queue[0], under, "the chunk under the body is first")
	assert_eq(cm._rebuild_queue.count(under), 1, "once")
	assert_true(cm._near._want_full.has(cm._chunk_key(under)), "and its next build is the full one")
	cm._near.tick()
	assert_eq(cm._rebuild_queue[0], under, "a second tick leaves it at the head")
	cm.max_builds_in_flight = 4
	_wait_for_builds(cm)
	assert_eq(cm.chunk_lod(under), VoxelCoarse.FULL, "upgraded")
	_free_rig(rig)

## #614 — a coarse build makes no upright quads, so a cell with no run (its ground at or below bedrock) was a hole
## through the ground. It now keeps a floor one level thick, whose fan rises to the corners round it.
func _test_lod_bedrock_cell_covered() -> void:
	var chunk := Vector2i(3, 2)
	var input := _coarse_input(chunk, 424242)
	var cases: Array = []
	for step: int in VoxelCoarse.STEPS:
		var hm: Array = []
		hm.resize(64 * 64)
		hm.fill(4.0)
		for tz in range(32, 32 + step):   # one whole cell under bedrock
			for tx in range(32, 32 + step):
				hm[tz * 64 + tx] = VoxelCoarse.BEDROCK_DEPTH - 1.0
		cases.append([chunk, hm, input, step, true])
		var cell := TerrainSlice.TILE_SIZE * step
		var built := VoxelCoarse.build_coarse_arrays_gd(chunk, hm, input, step, true)
		assert_true(_soup_covers(built["collision"], Vector2(32 * TerrainSlice.TILE_SIZE + cell * 0.5, 32 * TerrainSlice.TILE_SIZE + cell * 0.5)),
			"step %d: the bedrock cell's middle is covered" % step)
	assert_native_parity("NativeChunkBuilder", "build_coarse_arrays", cases, VoxelCoarse.build_coarse_arrays_gd,
		VoxelCoarse.build_coarse_arrays, "build_coarse_arrays (bedrock cell)")

## Whether a triangle of `soup` covers `p` (x, z) seen from above.
func _soup_covers(soup: PackedVector3Array, p: Vector2) -> bool:
	for t in range(0, soup.size() - 2, 3):
		var a := Vector2(soup[t].x, soup[t].z)
		var b := Vector2(soup[t + 1].x, soup[t + 1].z)
		var c := Vector2(soup[t + 2].x, soup[t + 2].z)
		var d1 := (p - a).cross(b - a)
		var d2 := (p - b).cross(c - b)
		var d3 := (p - c).cross(a - c)
		if not ((d1 < 0.0 or d2 < 0.0 or d3 < 0.0) and (d1 > 0.0 or d2 > 0.0 or d3 > 0.0)):
			return true
	return false

## A stand-in for the chunk manager the build queue reads: every chunk built coarse, rebuilds counted.
class _CoarseManager extends Node:
	var terrain_slice: Node = null
	var tree_slice: Node = null
	var rebuilt: Array = []
	var built_lod := 2
	var _builds: Dictionary = {}
	func chunk_lod(_c: Vector2i) -> int:
		return built_lod
	func _chunk_key(c: Vector2i) -> String:
		return "%d,%d" % [c.x, c.y]
	func request_rebuild(c: Vector2i, _priority: int = 0) -> void:
		rebuilt.append(c)

class _Seeded extends Node:
	var seed_v := 0
	func get_world_seed() -> int:
		return seed_v

## #614 — a coarse chunk's edge corners read its neighbours' border tiles once, at build. A record whose corners
## differ from the plain generator (a frontier blend after a worldgen bump) rebuilds the 8 coarse chunks round it;
## a plain record, the common case, rebuilds nothing.
func _test_lod_record_rebuilds_coarse() -> void:
	var seed_v := 424242
	var mgr := _CoarseManager.new()
	var seeded := _Seeded.new()
	seeded.seed_v = seed_v
	mgr.terrain_slice = seeded
	var q := ChunkBuildQueue.new(mgr)
	var chunk := Vector2i(5, -3)
	var plain := TerrainSlice.generation_record(chunk, seed_v)
	assert_eq(q.rebuild_coarse_around(chunk, plain), 0, "a plain record rebuilds nothing")
	var moved := plain.duplicate(true)
	moved["h"][3] = float(moved["h"][3]) + 4.0
	assert_eq(q.rebuild_coarse_around(chunk, moved), 8, "a moved record rebuilds the 8 chunks round it")
	assert_true(mgr.rebuilt.has(chunk + Vector2i(1, 1)) and not mgr.rebuilt.has(chunk), "the neighbours, not the chunk itself")
	assert_eq(q.rebuild_coarse_around(chunk, {}), 0, "no record, no rebuild")
	var seen := {}
	q.rebuild_coarse_around(chunk, moved, seen)
	assert_eq(q.rebuild_coarse_around(chunk + Vector2i(1, 0), moved, seen), 4, "a second record next to it asks only the 4 chunks not asked yet")
	# A coarse build still on a worker read the old border: it is superseded too. A full one is left alone.
	mgr.built_lod = 0
	mgr._builds = { 1: { "key": mgr._chunk_key(chunk + Vector2i(0, 1)), "disk_lod": 2 }, 2: { "key": mgr._chunk_key(chunk + Vector2i(1, 0)), "disk_lod": 1 } }
	mgr.rebuilt.clear()
	assert_eq(q.rebuild_coarse_around(chunk, moved), 1, "only the coarse build in flight is asked again")
	assert_eq(mgr.rebuilt, [chunk + Vector2i(0, 1)], "the coarse one, south of the record")
	seeded.free()
	mgr.free()

## Max dug-layer weight over the vertices standing in cell (cx, cz) of a built LOD chunk (chunk-local metres).
func _max_dug_in_cell(built: Dictionary, level: int, cx: int, cz: int) -> float:
	var dug := int(TerrainWeights.table()["dug"])
	var cell := LodRingPolicy.cell_meters(level)
	var best := 0.0
	var verts: PackedVector3Array = built["vertices"]
	for i in verts.size():
		if clampi(floori(verts[i].x / cell), 0, LodRingPolicy.CELLS - 1) == cx and clampi(floori(verts[i].z / cell), 0, LodRingPolicy.CELLS - 1) == cz:
			best = maxf(best, float(TerrainWeights.unpack(built["custom0"], built["custom1"], i).get(dug, 0.0)))
	return best

func _test_lod_mark_edited_dug_share() -> void:
	ChunkRecordsScript.clear()
	assert_true(int(TerrainWeights.table()["dug"]) >= 0, "the fabric has a dug-ground material")
	var seed_v := 424242
	var level := 1
	var lchunk := Vector2i(1, 1)
	var cx := 5
	var cz := 6
	var per := int(round(LodRingPolicy.cell_meters(level) / VoxelConsts.TILE_SIZE))
	var span := LodRingPolicy.CELLS * per   # tiles across a LOD chunk
	var origin := lchunk * span + Vector2i(cx * per, cz * per)   # the cell's first tile
	var plain := VoxelLod.build_lod_arrays(level, lchunk, seed_v)
	assert_eq(_max_dug_in_cell(plain, level, cx, cz), 0.0, "no edits, no dug ground in the cell")
	# Realistic tops: the natural voxel ground of each tile, dug a step below it, filled to it, or raised a step above.
	var noise := FastNoiseLite.new()
	TerrainSlice.configure_noise(noise, seed_v)
	var wm := float(TerrainSlice.circumference_chunks()) * TerrainSlice.CHUNK_METERS
	var natural := func(tile: Vector2i) -> float:
		var px := (float(tile.x) + 0.5) * VoxelConsts.TILE_SIZE
		var pz := (float(tile.y) + 0.5) * VoxelConsts.TILE_SIZE
		return VoxelConsts.voxel_height(TerrainSlice.polar_ground(seed_v, TerrainSlice.shape_height_in({}, seed_v, px, pz, wm) + TerrainSlice.detail_of(noise, px, pz), px, pz, wm))
	var whole := {}
	var filled := {}
	var raised := {}
	for dz in per:
		for dx in per:
			var tile := origin + Vector2i(dx, dz)
			var nat: float = natural.call(tile)
			whole[tile] = nat - VoxelConsts.STEP_HEIGHT
			filled[tile] = nat
			raised[tile] = nat + VoxelConsts.STEP_HEIGHT
	var one := { origin: float(natural.call(origin)) - VoxelConsts.STEP_HEIGHT }
	var b_one := VoxelLod.build_lod_arrays(level, lchunk, seed_v, {}, one)
	var b_whole := VoxelLod.build_lod_arrays(level, lchunk, seed_v, {}, whole)
	var b_filled := VoxelLod.build_lod_arrays(level, lchunk, seed_v, {}, filled)
	var b_raised := VoxelLod.build_lod_arrays(level, lchunk, seed_v, {}, raised)
	var d_one := _max_dug_in_cell(b_one, level, cx, cz)
	var d_whole := _max_dug_in_cell(b_whole, level, cx, cz)
	assert_true(d_whole > 0.9, "a wholly dug cell is dug ground (%f)" % d_whole)
	assert_true(d_one > 0.0 and d_one < 0.1, "one dug tile of %d only tints its cell (%f)" % [per * per, d_one])
	assert_eq(_max_dug_in_cell(b_filled, level, cx, cz), 0.0, "a wholly filled cell (holes filled flush) is not dug ground")
	assert_eq(_max_dug_in_cell(b_raised, level, cx, cz), 0.0, "a wholly raised cell (placed blocks) is not dug ground")
	# A neighbouring cell is untouched by the dig.
	assert_eq(_max_dug_in_cell(b_whole, level, cx + 1, cz), 0.0, "the next cell is not dug")

func _test_distant_shared_painter() -> void:
	var w := 4.0e7
	var half := 4000.0
	var win := 200.0
	var wc := Vector2(20.0, 30.0)   # off-centre window: the ring cuts strips along its edge
	var a: ArrayMesh = DistantTerrain.build_mesh(5, w, Vector2.ZERO, half, win, wc)
	var b: ArrayMesh = DistantTerrain.build_mesh(5, w, Vector2.ZERO, half, win, wc)
	assert_true(a != null and a.get_surface_count() > 0, "the ring builds")
	var va: PackedVector3Array = a.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var vb: PackedVector3Array = b.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var ca: PackedColorArray = a.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
	var cb: PackedColorArray = b.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
	assert_true(va == vb and ca == cb, "two builds of the same ring are identical (the shared biome cache changes nothing)")
