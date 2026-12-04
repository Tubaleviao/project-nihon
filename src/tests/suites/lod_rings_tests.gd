extends "res://src/tests/test_support.gd"
## Phase 243 — the LOD rings past the window: an LOD chunk's heights against the full chunks', edits
## summarised to the cell, the ring boxes (nesting, even alignment, the neighbouring rule), skirts, the
## haze fitted to the outer radius, and the level-change cross-fade.

const LodRingPolicy := preload("res://src/terrain/lod_ring_policy.gd")
const VoxelLod := preload("res://src/terrain/voxel_lod.gd")
const LodFade := preload("res://src/terrain/lod_fade.gd")
const LodTerrain := preload("res://src/terrain/lod_terrain.gd")
const ChunkSurface := preload("res://src/terrain/chunk_surface.gd")
const WeatherWiring := preload("res://src/world/weather_wiring.gd")
const DistantTerrain := preload("res://src/terrain/distant_terrain.gd")
const TerrainWeights := preload("res://src/terrain/terrain_weights.gd")
const DistantPaint := preload("res://src/terrain/distant_paint.gd")
const TerrainLodTests := preload("res://src/tests/suites/terrain_lod_tests.gd")

const SEED := 424242

func register() -> void:
	_run_test("lod rings: an LOD chunk's heights match the full chunks' within its cell", _test_lod_rings_heights)
	_run_test("lod rings: an edited tile's top shows in the LOD mesh", _test_lod_rings_edit_summary)
	_run_test("lod rings: boxes are even-aligned, square and keep the neighbouring rule", _test_lod_rings_boxes)
	_run_test("lod rings: rings nest with no overlap and no gap", _test_lod_rings_nest)
	_run_test("lod rings: a viewer pacing over a chunk border keeps the plan", _test_lod_rings_hysteresis)
	_run_test("lod rings: every LOD chunk skirts its border, render only", _test_lod_rings_skirt)
	_run_test("lod rings: clear haze reaches 90% at the outer LOD radius", _test_lod_rings_haze)
	_run_test("lod rings: a level change cross-fades, complementary, then frees the old surface", _test_lod_rings_fade)
	_run_test("lod rings: the node queues each ring's chunks and the distant hole is the outer box", _test_lod_rings_node)
	_run_test("lod rings: the distant square covers an LOD hole off the viewer", _test_lod_rings_hole_cover)
	_run_test("lod rings: a rebase moves a held-back chunk once", _test_lod_rings_shift_once)
	_run_test("lod rings: the material at every level is the full-detail material (Phase 306)", _test_lod_rings_materials)
	_run_test("lod rings: the distant ring's material follows the same rule (Phase 306)", _test_lod_rings_distant_material)
	_run_test("lod rings: an edited cell draws the dug-ground material at its level (Phase 306)", _test_lod_rings_dug_material)
	_run_test("lod rings: a build started before a reset is dropped and queued again", _test_lod_rings_stale_build)

## The full chunks' surface heights over the LOD chunk, at each tile middle: `{ Vector2i(tile x, z) local: h }`.
func _full_heights(level: int, lchunk: Vector2i) -> Dictionary:
	var noise := FastNoiseLite.new()
	TerrainSlice.configure_noise(noise, SEED)
	var span := 1 << level
	var n := VoxelSlice.CHUNK_SIZE
	var out := {}
	for dz in span:
		for dx in span:
			var c := lchunk * span + Vector2i(dx, dz)
			var hm := TerrainSlice.heightmap_for(c, SEED, noise)
			for tz in n:
				for tx in n:
					out[Vector2i(dx * n + tx, dz * n + tz)] = VoxelSlice._voxel_height(float(hm[tz * n + tx]))
	return out

func _test_lod_rings_heights() -> void:
	ChunkRecordsScript.clear()
	for probe in [[1, Vector2i(1, 1)], [1, Vector2i(150, 3)], [2, Vector2i(-300, 20)]]:
		var level: int = probe[0]
		var lchunk: Vector2i = probe[1]
		var cell := LodRingPolicy.cell_meters(level)
		var built := VoxelLod.build_lod_arrays(level, lchunk, SEED)
		var full := _full_heights(level, lchunk)
		var tiles := int(LodRingPolicy.chunk_meters(level) / VoxelSlice.TILE_SIZE)
		var stride := maxi(tiles / 32, 1)
		var points := PackedVector2Array()
		var keys: Array = []
		for tz in range(0, tiles, stride):
			for tx in range(0, tiles, stride):
				points.append(Vector2((tx + 0.5) * VoxelSlice.TILE_SIZE, (tz + 0.5) * VoxelSlice.TILE_SIZE))
				keys.append(Vector2i(tx, tz))
		var got := TerrainLodTests._surface_at(built, points)
		var sum := 0.0
		var counted := 0
		var holes := 0
		for k in points.size():
			if is_nan(got[k]):
				holes += 1
				continue
			sum += absf(got[k] - float(full[keys[k]]))
			counted += 1
		assert_eq(holes, 0, "level %d chunk %s: the surface covers every point" % [level, lchunk])
		var mean := sum / maxf(float(counted), 1.0)
		assert_true(mean <= cell, "level %d chunk %s: mean height error %.2f m within the %.0f m cell" % [level, lchunk, mean, cell])

func _test_lod_rings_edit_summary() -> void:
	ChunkRecordsScript.clear()
	var level := 1
	var lchunk := Vector2i(1, 1)
	var plain := VoxelLod.build_lod_arrays(level, lchunk, SEED)
	var tile := lchunk * (1 << level) * VoxelSlice.CHUNK_SIZE + Vector2i(40, 70)   # a tile inside the LOD chunk
	var corner := VoxelLod.corner_m(level, lchunk)
	var at := Vector2((tile.x + 0.5) * VoxelSlice.TILE_SIZE, (tile.y + 0.5) * VoxelSlice.TILE_SIZE) - corner
	var ground := float(TerrainLodTests._surface_at(plain, PackedVector2Array([at]))[0])
	var top := ground + 30.0
	var edited := VoxelLod.build_lod_arrays(level, lchunk, SEED, {}, { tile: top })
	var raised := float(TerrainLodTests._surface_at(edited, PackedVector2Array([at]))[0])
	assert_true(raised > ground + 20.0, "the edited tower raises its cell (%.1f → %.1f, top %.1f)" % [ground, raised, top])
	var far := at + Vector2(LodRingPolicy.cell_meters(level) * 4.0, 0.0)
	assert_true(absf(float(TerrainLodTests._surface_at(edited, PackedVector2Array([far]))[0])
		- float(TerrainLodTests._surface_at(plain, PackedVector2Array([far]))[0])) < 0.01, "a cell four over is untouched")

func _windows() -> Array:
	var out: Array = []
	for v in [Vector2(10.0, 10.0), Vector2(-1000.3, 517.9), Vector2(33333.0, -4444.4), Vector2(95.0, -31.0)]:
		var pc := Vector2i(floori(v.x / 32.0), floori(v.y / 32.0))
		var r := LodRingPolicy.WINDOW_RADIUS
		out.append([v, Rect2i(pc - Vector2i(r, r), Vector2i(2 * r + 1, 2 * r + 1))])
	return out

func _test_lod_rings_boxes() -> void:
	for pair in _windows():
		var b := LodRingPolicy.boxes(pair[0], pair[1], 5)
		assert_eq(b.size(), 6, "one box per level, the window's first")
		for k in range(1, b.size()):
			var box: Rect2i = b[k]
			assert_true(posmod(box.position.x, 2) == 0 and posmod(box.position.y, 2) == 0
				and posmod(box.end.x, 2) == 0 and posmod(box.end.y, 2) == 0, "level %d box is even-aligned" % k)
			assert_eq(box.size.x, box.size.y, "level %d box is square" % k)
			assert_true(box.encloses(LodRingPolicy.minimal_parent_box(b[k - 1])), "level %d keeps one chunk round level %d" % [k, k - 1])
			var viewer := LodRingPolicy.level_chunk(pair[0], k)
			var d := LodRingPolicy.distance(k, LodRingPolicy.WINDOW_RADIUS)
			assert_true(box.encloses(Rect2i(viewer - Vector2i(d, d), Vector2i(2 * d + 1, 2 * d + 1))), "level %d reaches its distance" % k)
		assert_true(Rect2i(b[1].position * 2, b[1].size * 2).encloses(pair[1]), "ring 1 holds the window")

## Every 4 m point of the outer box lies in exactly one of: the window, or one ring chunk (minus ring 1's
## cut over the window).
func _test_lod_rings_nest() -> void:
	var rings := 3
	for pair in _windows():
		var window: Rect2i = pair[1]
		var b := LodRingPolicy.boxes(pair[0], window, rings)
		var drawn: Array = []   # [level, Rect2 metres]
		for k in range(1, rings + 1):
			var m := LodRingPolicy.chunk_meters(k)
			for c in LodRingPolicy.ring_chunks(b, k, window):
				drawn.append([k, Rect2(Vector2(c) * m, Vector2(m, m))])
		var win_m := LodRingPolicy.box_rect_m(window, 0)
		var outer := LodRingPolicy.box_rect_m(b[rings], rings)
		var bad := 0
		var step := 16.0
		var x := outer.position.x + 2.0
		while x < outer.end.x:
			var z := outer.position.y + 2.0
			while z < outer.end.y:
				var p := Vector2(x, z)
				var covers := 1 if win_m.has_point(p) else 0
				for d in drawn:
					var r: Rect2 = d[1]
					if r.has_point(p) and not (int(d[0]) == 1 and win_m.has_point(p)):
						covers += 1
				if covers != 1:
					bad += 1
				z += step
			x += step
		assert_eq(bad, 0, "viewer %s: every point drawn exactly once" % pair[0])
		var counts: Array = []
		for k in range(1, rings + 1):
			counts.append(LodRingPolicy.ring_chunks(b, k, window).size())
		# Ring 1 draws its whole box (the window is cut by the shader), so it holds the most; past it the
		# count stays about flat as the cell doubles.
		var outer_counts := counts.slice(1)
		assert_true(outer_counts.max() <= 2 * outer_counts.min(), "the chunks per ring stay about flat: %s" % [counts])
		assert_true(counts[0] <= 16 * 16, "ring 1 stays within its box: %s" % [counts])

func _test_lod_rings_hysteresis() -> void:
	var r := LodRingPolicy.WINDOW_RADIUS
	var win := func(p: Vector2) -> Rect2i:
		var pc := Vector2i(floori(p.x / 32.0), floori(p.y / 32.0))
		return Rect2i(pc - Vector2i(r, r), Vector2i(2 * r + 1, 2 * r + 1))
	var a := Vector2(31.0, 31.0)
	var plan := LodRingPolicy.boxes(a, win.call(a), 5)
	assert_true(LodRingPolicy.still_holds(plan, a, win.call(a)), "a fresh plan holds")
	for p in [Vector2(33.0, 31.0), Vector2(31.0, 33.0), Vector2(-1.0, -1.0), Vector2(33.0, 33.0)]:
		assert_true(LodRingPolicy.still_holds(plan, p, win.call(p)), "a step over the border at %s keeps the plan" % p)
	var far := Vector2(31.0 + 64.0 * 4.0, 31.0)
	assert_false(LodRingPolicy.still_holds(plan, far, win.call(far)), "four ring-1 chunks on, a new plan")

func _test_lod_rings_skirt() -> void:
	ChunkRecordsScript.clear()
	for level in [1, 3]:
		var built := VoxelLod.build_lod_arrays(level, Vector2i(2, -3), SEED)
		assert_true(int(built.get("skirt_quads", 0)) > 0, "level %d chunk skirts its border" % level)
		assert_false(built.has("collision"), "level %d chunk carries no collision" % level)
		var v: PackedVector3Array = built["vertices"]
		var low := INF
		for p in v:
			low = minf(low, p.y)
		assert_true(low <= VoxelSlice.BEDROCK_DEPTH + 0.01, "level %d skirts reach bedrock" % level)
		assert_eq((built["custom0"] as PackedByteArray).size(), v.size() * 4, "level %d carries terrain weights" % level)

func _test_lod_rings_haze() -> void:
	for rings in range(1, LodRingPolicy.MAX_RINGS + 1):
		var r := LodRingPolicy.outer_radius_m(rings, LodRingPolicy.WINDOW_RADIUS)
		var d := WeatherWiring.haze_density_for(rings)
		assert_true(1.0 - exp(-d * r) >= 0.9 - 1e-6, "%d rings: clear fog %.3f at the outer radius %.0f m" % [rings, 1.0 - exp(-d * r), r])
		assert_true(1.0 - exp(-d * r * 0.25) < 0.5, "%d rings: the first quarter stays mostly clear" % rings)
	assert_eq(WeatherWiring.haze_density_for(0), WeatherWiring.HAZE_DENSITY, "no rings: the old haze")
	assert_true(absf(WeatherWiring.weather_fog_density(1.0) - WeatherWiring.haze_density()) < 1e-12, "clear weather is the fitted haze")
	assert_true(WeatherWiring.weather_fog_density(0.5) > WeatherWiring.haze_density(), "weather still thickens it")
	assert_true(LodRingPolicy.outer_radius_m(2, 4) > LodRingPolicy.outer_radius_m(1, 4), "more rings reach further")

class FadeProbe extends Node3D:
	var fades: Array = []
	func set_fade(f: float) -> void:
		fades.append(f)

func _test_lod_rings_fade() -> void:
	var fade := LodFade.new()
	var holder := Node3D.new()
	var old := FadeProbe.new()
	var fresh := FadeProbe.new()
	holder.add_child(old)
	fade.cross_fade([old], [fresh])
	assert_eq(old.get_parent(), fade, "the old surface is handed to the fade")
	assert_eq(fade.active(), 1, "one fade in flight")
	assert_eq(fresh.fades.back(), 0.0, "the new surface starts hidden")
	assert_eq(old.fades.back(), 2.0, "the old one starts whole")
	fade.step(LodFade.FADE_SEC * 0.5)
	assert_true(absf(float(fresh.fades.back()) - 0.5) < 1e-6 and absf(float(old.fades.back()) - 2.5) < 1e-6,
		"half way: the two dithers are complementary at the same progress")
	fade.step(LodFade.FADE_SEC)
	assert_eq(fade.active(), 0, "the fade ends")
	assert_eq(fresh.fades.back(), 1.0, "the new surface is drawn whole")
	assert_true(old.is_queued_for_deletion(), "the old surface is freed")
	old.free()
	fresh.free()
	holder.free()
	fade.free()

func _test_lod_rings_node() -> void:
	ChunkRecordsScript.clear()
	var lod := LodTerrain.new()
	lod.ring_count = 3
	lod.world_seed = SEED
	var pair: Array = _windows()[0]
	assert_true(lod.update(pair[0], pair[1]), "the first update plans the rings")
	assert_false(lod.update(pair[0], pair[1]), "the same viewer plans nothing new")
	var expected := 0
	for k in range(1, 4):
		expected += LodRingPolicy.ring_chunks(lod.boxes(), k, pair[1]).size()
	assert_eq(lod.pending_count(), expected, "every ring chunk is queued")
	assert_eq(lod.outer_rect_m(), Rect2(), "nothing drawn yet: the distant ring keeps the window's hole")
	var outer := lod.planned_outer_rect_m()
	assert_eq(outer, LodRingPolicy.box_rect_m(lod.boxes()[3], 3), "the planned hole is the outer box")
	assert_eq(outer.size.x, outer.size.y, "a square hole")
	assert_true(outer.has_point(pair[0]), "round the viewer")
	var h := lod.hole_rect()
	assert_eq(h, Vector4(pair[1].position.x * 32.0, pair[1].position.y * 32.0, pair[1].end.x * 32.0, pair[1].end.y * 32.0),
		"ring 1's cut is the window")
	lod.free()

func _test_lod_rings_hole_cover() -> void:
	# A 12 km hole centred 4.5 km off the viewer on each axis (the box grows on its far side).
	var hole := Rect2(Vector2(-5000.0, -5000.0), Vector2(12000.0, 12000.0))
	var viewer := Vector2(-3500.0, -3500.0)
	var half := DistantTerrain.lod_ring_half(hole, viewer)
	var cell := half * 2.0 / float(DistantTerrain.GRID)
	var o := Vector2(floorf(viewer.x / cell), floorf(viewer.y / cell)) * cell
	var square := Rect2(o - Vector2(half, half), Vector2(half, half) * 2.0)
	assert_true(square.encloses(hole), "the ring's square encloses the hole")
	assert_eq(DistantTerrain.lod_ring_half(hole, viewer + Vector2(10.0, 0.0)), half, "a small step keeps the square")
	var r := DistantTerrain.Request.new()
	r.hole = hole
	r.half = half
	assert_false(r.same_target(r.origin, r.window, r.radius, r.world_seed, r.circ, hole.grow(1024.0), half),
		"a resized hole round the same centre is a new request")
	assert_true(r.same_target(r.origin, r.window, r.radius, r.world_seed, r.circ, hole, half), "the same hole is not")

func _test_lod_rings_shift_once() -> void:
	var lod := LodTerrain.new()
	var fresh := Node3D.new()
	var old := Node3D.new()
	lod._chunks[Vector3i(1, 0, 0)] = fresh
	lod._fresh.append(fresh)
	lod._retiring.append(old)
	lod.shift_scene(Vector3(10.0, 0.0, 0.0))
	assert_eq(fresh.position.x, 10.0, "a held-back chunk (in both lists) moves once")
	assert_eq(old.position.x, 10.0, "a retiring chunk moves once")
	lod._chunks.clear()
	lod._fresh.clear()
	lod._retiring.clear()
	fresh.free()
	old.free()
	lod.free()

func _test_lod_rings_stale_build() -> void:
	ChunkRecordsScript.clear()
	var lod := LodTerrain.new()
	lod.ring_count = 3
	var key := Vector3i(3, 0, 0)
	lod._build_task(key, SEED, {}, {}, lod._gen)   # started in the old world
	lod.reset()
	lod._wanted[key] = true
	var task := WorkerThreadPool.add_task(func() -> void: pass)
	lod._in_flight[key] = task
	while not WorkerThreadPool.is_task_completed(task):
		OS.delay_msec(1)
	lod._collect()
	assert_eq(lod.drawn_count(), 0, "the old world's build is not drawn")
	assert_true(lod._queue.has(key), "the chunk is queued to build again")
	assert_true(lod._in_flight.is_empty(), "nothing left in flight")
	lod.free()

func _dominant(w: Dictionary) -> int:
	var best := -1
	var top := -1.0
	for k in w:
		if float(w[k]) > top:
			top = float(w[k])
			best = int(k)
	return best

## Phase 306 — a sample of LOD chunks across the world (every level, several biomes): each vertex's dominant material
## is the one the full-detail rule gives at that point, and ground flatter than the rock threshold is never rock.
func _test_lod_rings_materials() -> void:
	ChunkRecordsScript.clear()
	var t := TerrainWeights.table()
	var rock := int(t["rock"])
	var noise := FastNoiseLite.new()
	TerrainSlice.configure_noise(noise, SEED)
	var wrap := float(TerrainSlice.circumference_chunks()) * TerrainSlice.CHUNK_METERS
	var sea := WorldShape.sea_level()
	var total := 0
	var same := 0
	var rock_on_flat := 0
	var biomes_seen := {}
	for probe in [[1, Vector2i(1, 1)], [1, Vector2i(150, 3)], [2, Vector2i(-300, 20)], [2, Vector2i(40, -90)], [3, Vector2i(500, 200)], [3, Vector2i(-77, 31)]]:
		var level: int = probe[0]
		var lchunk: Vector2i = probe[1]
		var built := VoxelLod.build_lod_arrays(level, lchunk, SEED)
		var corner := VoxelLod.corner_m(level, lchunk)
		var verts: PackedVector3Array = built["vertices"]
		var biomes := {}
		var at := PackedVector2Array()
		for v in verts:
			at.append(Vector2(v.x + corner.x, v.z + corner.y))
		VoxelLod.gather_biomes_at(at, {}, biomes)
		var stride := maxi(verts.size() / 400, 1)
		for i in range(0, verts.size(), stride):
			var p := at[i]
			var h := DistantTerrain.ground_at(noise, SEED, p.x, p.y, wrap, {})
			var slope := DistantPaint.slope_deg(h, DistantTerrain.ground_at(noise, SEED, p.x + DistantPaint.SLOPE_STEP, p.y, wrap, {}),
				DistantTerrain.ground_at(noise, SEED, p.x, p.y + DistantPaint.SLOPE_STEP, wrap, {}))
			var want := _dominant(TerrainWeights.weights(t, TerrainWeights.biome_weights(p, biomes), slope, verts[i].y - sea, INF))
			var got := _dominant(TerrainWeights.unpack(built["custom0"], built["custom1"], i))
			total += 1
			if got == want:
				same += 1
			if got == rock and slope < float(t["rock_slope"]) - TerrainWeights.SLOPE_BAND:
				rock_on_flat += 1
			biomes_seen[str(biomes.get(VoxelSlice._chunk_key(Vector2i(floori(p.x / 32.0), floori(p.y / 32.0))), ""))] = true
	assert_true(total > 1000, "the sample is large (%d points)" % total)
	assert_true(float(same) >= 0.95 * float(total), "the dominant material matches the full-detail one in %d of %d samples" % [same, total])
	assert_eq(rock_on_flat, 0, "no far ground flatter than the rock threshold is drawn as rock")
	assert_true(biomes_seen.size() >= 2, "the sample spans biomes (%s)" % [biomes_seen.keys()])

## The layer whose flat colour is nearest `c`.
func _nearest_layer(t: Dictionary, c: Color) -> int:
	var best := -1
	var d := INF
	for entry in t["layers"]:
		var lc := DistantPaint.layer_color(t, int(entry["layer"]))
		var dist := Vector3(lc.r - c.r, lc.g - c.g, lc.b - c.b).length()
		if dist < d:
			d = dist
			best = int(entry["layer"])
	return best

func _test_lod_rings_distant_material() -> void:
	var t := TerrainWeights.table()
	var rock := int(t["rock"])
	var grass_biome := "TemperateForest"
	# Flat, low ground is never rock; steep ground is; below the sea is the sea floor.
	var flat := DistantPaint.rule_color(grass_biome, 50.0, 2.0, 0.0)
	var steep := DistantPaint.rule_color(grass_biome, 50.0, 70.0, 0.0)
	assert_true(_nearest_layer(t, flat) != rock, "flat ground at the distant ring is not rock")
	assert_eq(_nearest_layer(t, steep), rock, "steep ground at the distant ring is rock")
	assert_eq(DistantPaint.rule_color(grass_biome, -5.0, 0.0, 0.0), DistantPaint.SEA_FLOOR_COLOR, "under the sea is the sea floor")
	# The ring's painter agrees with the rule at a point.
	var noise := FastNoiseLite.new()
	TerrainSlice.configure_noise(noise, SEED)
	var wrap := float(TerrainSlice.circumference_chunks()) * TerrainSlice.CHUNK_METERS
	var sea := WorldShape.sea_level()
	var painter := DistantPaint.new(func(x: float, z: float) -> float: return DistantTerrain.ground_at(noise, SEED, x, z, wrap, {}), {}, sea)
	var total := 0
	var same := 0
	for i in 200:
		var x := float(i) * 977.0 - 50000.0
		var z := float(i % 17) * 1311.0 - 9000.0
		var h := DistantTerrain.ground_at(noise, SEED, x, z, wrap, {})
		var slope := DistantPaint.slope_deg(h, DistantTerrain.ground_at(noise, SEED, x + DistantPaint.SLOPE_STEP, z, wrap, {}),
			DistantTerrain.ground_at(noise, SEED, x, z + DistantPaint.SLOPE_STEP, wrap, {}))
		var biome := DistantPaint.biome_at(x, z, {}, {})
		var want := DistantPaint.rule_color(biome, h - sea, slope if h > sea else 0.0, z)
		total += 1
		if painter.color(x, z, h).is_equal_approx(want):
			same += 1
	assert_true(float(same) >= 0.95 * float(total), "the painter matches the rule in %d of %d samples" % [same, total])

func _test_lod_rings_dug_material() -> void:
	ChunkRecordsScript.clear()
	var t := TerrainWeights.table()
	var dug := int(t["dug"])
	assert_true(dug >= 0, "the fabric has a dug-ground material")
	var level := 1
	var lchunk := Vector2i(1, 1)
	var tile := lchunk * (1 << level) * VoxelSlice.CHUNK_SIZE + Vector2i(40, 70)
	var corner := VoxelLod.corner_m(level, lchunk)
	var plain := VoxelLod.build_lod_arrays(level, lchunk, SEED)
	var per := int(round(LodRingPolicy.cell_meters(level) / VoxelSlice.TILE_SIZE))
	var origin := Vector2i(floori(float(tile.x) / per) * per, floori(float(tile.y) / per) * per)
	var dug_tops := {}
	for dz in per:
		for dx in per:
			dug_tops[origin + Vector2i(dx, dz)] = -1000.0   # the whole cell dug far below the natural top
	var edited := VoxelLod.build_lod_arrays(level, lchunk, SEED, {}, dug_tops)
	var at := Vector2((tile.x + 0.5) * VoxelSlice.TILE_SIZE, (tile.y + 0.5) * VoxelSlice.TILE_SIZE) - corner
	var count_plain := 0
	var count_edited := 0
	for i in (edited["vertices"] as PackedVector3Array).size():
		var v: Vector3 = edited["vertices"][i]
		if Vector2(v.x, v.z).distance_to(at) < LodRingPolicy.cell_meters(level) and _dominant(TerrainWeights.unpack(edited["custom0"], edited["custom1"], i)) == dug:
			count_edited += 1
	for i in (plain["vertices"] as PackedVector3Array).size():
		var v: Vector3 = plain["vertices"][i]
		if Vector2(v.x, v.z).distance_to(at) < LodRingPolicy.cell_meters(level) and _dominant(TerrainWeights.unpack(plain["custom0"], plain["custom1"], i)) == dug:
			count_plain += 1
	assert_true(count_edited > 0 and count_plain == 0, "the edited cell is dug ground (%d vs %d vertices)" % [count_edited, count_plain])
