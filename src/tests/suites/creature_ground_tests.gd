extends "res://src/tests/test_support.gd"
## Phase 324 — creatures stand on the drawn ground: a body's height is the smooth mesh's surface at its exact
## position (`CreatureSurface.ground_at`, `GroundPatch`), not the column top at the tile's centre.

const VoxelSmooth := preload("res://src/terrain/voxel_smooth.gd")
const GroundPatch := preload("res://src/terrain/ground_patch.gd")
const CreatureSurface := preload("res://src/creature/creature_surface.gd")
const SurfaceProbe := preload("res://src/terrain/surface_probe.gd")
const Bot := preload("res://src/tests/playtest_bot.gd")

const TOL := CreatureSurface.SINK_TOLERANCE
const CS := 64
const TS := 0.5
const CHUNK_M := CS * TS

func register() -> void:
	_run_test("creature ground: on a slope of the pinned seed a body stands on the drawn surface, not the tile-centre top", _test_slope_regression, true)
	_run_test("creature ground: on flat ground, slopes and chunk borders no body is below the drawn surface", _test_sample_sweep, true)
	_run_test("creature ground: after a dig under a creature its height follows the edited surface", _test_follows_edit, true)
	_run_test("creature ground: a creature spawned before its chunk was built stands on the ground once it is", _test_prespawn_restands, true)
	_run_test("creature ground: the patch probe reads the chunk mesh's own triangles", _test_patch_matches_mesh, true)
	_run_test("creature ground: spawn, wander, chase, attack and knockback read the ground through ground_at", _test_source_audit)

# --- rig ---------------------------------------------------------------------------------------------

func _noise(seed_v: int) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	TerrainSlice.configure_noise(n, seed_v)
	return n

## A chunk of the pinned seed with more than `relief` m between its lowest and highest tile, near the spawn.
func _hilly_chunk(seed_v: int, noise: FastNoiseLite, relief: float) -> Vector2i:
	var start := TerrainSlice.spawn_point(0.0)
	var c0 := Vector2i(floori(start.x / TerrainSlice.CHUNK_METERS), floori(start.z / TerrainSlice.CHUNK_METERS))
	for i in range(400):
		var c := c0 + Vector2i(i * 7 % 41 - 20, i * 13 % 37 - 18)
		var hm := TerrainSlice.heightmap_for(c, seed_v, noise)
		var lo := INF
		var hi := -INF
		for h in hm:
			lo = minf(lo, float(h))
			hi = maxf(hi, float(h))
		if hi - lo > relief and lo > 0.0:
			return c
	return Vector2i(2147483647, 0)

## A voxel slice holding the pinned seed's heightmaps round `c` and a creature slice standing on it.
func _rig(c: Vector2i, seed_v: int, noise: FastNoiseLite, built: Dictionary = { "on": true }) -> Dictionary:
	ChunkRecordsScript.clear()
	var voxel := VoxelSlice.new()
	add_child(voxel)
	for dz in range(-2, 3):
		for dx in range(-2, 3):
			var k := c + Vector2i(dx, dz)
			voxel._heightmaps[VoxelSlice._chunk_key(k)] = TerrainSlice.heightmap_for(k, seed_v, noise)
	var terrain := TerrainSlice.new()   # the creature slice's tile and chunk sizes
	add_child(terrain)
	var creatures := CreatureSlice.new()
	creatures.terrain_slice = terrain
	creatures.use_surface(voxel, func(_chunk: Vector2i) -> bool: return bool(built["on"]))
	add_child(creatures)
	return { "voxel": voxel, "creature": creatures, "terrain": terrain }

func _free_rig(r: Dictionary) -> void:
	(r["creature"] as Node).free()
	(r["terrain"] as Node).free()
	(r["voxel"] as Node).free()

## The pinned seed's build input for `chunk` with the two-tile ring the smooth mesher reads.
func _build_input(chunk: Vector2i, seed_v: int, noise: FastNoiseLite, edits: Dictionary = {}) -> Dictionary:
	var neighbours := {}
	var biomes := {}
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var k := Vector2i(chunk.x + dx, chunk.y + dz)
			biomes[VoxelSlice._chunk_key(k)] = TerrainSlice.biome_for_chunk(k, seed_v)
			if dx != 0 or dz != 0:
				neighbours[VoxelSlice._chunk_key(k)] = TerrainSlice.heightmap_for(k, seed_v, noise)
	return { "edits": edits, "neighbour_heightmaps": neighbours, "biomes": biomes, "seed": seed_v, "depleted": {}, "pad": 2 }

## The triangles the production build draws for `chunks` (their natural meshes, chunk-local, moved into
## `base`'s frame), bucketed by the tile of `base` their xz box covers: tile → unindexed PackedVector3Array.
func _drawn_buckets(base: Vector2i, chunks: Array, seed_v: int, noise: FastNoiseLite, edits: Dictionary = {}) -> Dictionary:
	var buckets := {}
	for c: Vector2i in chunks:
		var hm := TerrainSlice.heightmap_for(c, seed_v, noise)
		var built := VoxelSmooth.build_natural_arrays(c, hm, VoxelSlice.build_runs(c, hm, _build_input(c, seed_v, noise, edits)), true)
		var off := Vector3(float(c.x - base.x) * CHUNK_M, 0.0, float(c.y - base.y) * CHUNK_M)
		var v: PackedVector3Array = built["vertices"]
		var idx: PackedInt32Array = built["indices"]
		for t in range(0, idx.size(), 3):
			var p := [v[idx[t]] + off, v[idx[t + 1]] + off, v[idx[t + 2]] + off]
			var x0 := floori(minf(p[0].x, minf(p[1].x, p[2].x)) / TS)
			var x1 := floori(maxf(p[0].x, maxf(p[1].x, p[2].x)) / TS)
			var z0 := floori(minf(p[0].z, minf(p[1].z, p[2].z)) / TS)
			var z1 := floori(maxf(p[0].z, maxf(p[1].z, p[2].z)) / TS)
			for tz in range(maxi(z0, -1), mini(z1, CS) + 1):
				for tx in range(maxi(x0, -1), mini(x1, CS) + 1):
					var key := Vector2i(tx, tz)
					var tris: PackedVector3Array = buckets.get(key, PackedVector3Array())
					tris.append_array(PackedVector3Array(p))
					buckets[key] = tris   # a packed array is a value: store the grown copy
	return buckets

## The drawn height at chunk-local `xz` (NAN when nothing is drawn there).
func _drawn_at(buckets: Dictionary, xz: Vector2) -> float:
	var tris: Variant = buckets.get(Vector2i(floori(xz.x / TS), floori(xz.y / TS)))
	if tris == null:
		return NAN
	var r := SurfaceProbe.sample(tris, PackedInt32Array(), xz)
	return float(r["y"]) if not r.is_empty() else NAN

func _place(creatures: Node, iid: String, c: Vector2i, xz: Vector2) -> float:
	creatures.set_instance_pos(iid, { "chunk": c, "local": Vector3(xz.x, 0.0, xz.y) })
	return float((creatures.get_instance_pos(iid)["local"] as Vector3).y)

## Column top of tile (tx, tz) of chunk `c` at the tile's centre (what a body stood on before this phase).
func _tile_top(voxel: Node, c: Vector2i, tx: int, tz: int) -> float:
	return float(voxel.column_top_at_tile(Vector2i(c.x * CS + tx, c.y * CS + tz)))

# --- tests -------------------------------------------------------------------------------------------

func _test_slope_regression() -> void:
	var seed_v := Bot.WORLD_SEED
	var noise := _noise(seed_v)
	var c := _hilly_chunk(seed_v, noise, 4.0)
	assert_true(c.x != 2147483647, "a hilly chunk on the pinned seed")
	var r := _rig(c, seed_v, noise)
	var buckets := _drawn_buckets(c, [c], seed_v, noise)
	# The steepest point on the uphill side of an interior tile: where the drawn ground rises most above the top.
	var best := { "gap": 0.0 }
	for tz in range(4, CS - 4, 3):
		for tx in range(4, CS - 4, 3):
			var top := _tile_top(r["voxel"], c, tx, tz)
			for f: Vector2 in [Vector2(0.05, 0.05), Vector2(0.45, 0.05), Vector2(0.05, 0.45), Vector2(0.45, 0.45)]:
				var xz := Vector2(tx * TS, tz * TS) + f
				var d := _drawn_at(buckets, xz)
				if not is_nan(d) and d - top > float(best["gap"]):
					best = { "gap": d - top, "xz": xz, "tile": Vector2i(tx, tz), "drawn": d, "top": top }
	assert_true(float(best["gap"]) > TOL * 2.0, "the pinned seed has a slope where the drawn ground stands above the tile-centre top (%.3f m)" % float(best["gap"]))
	if not best.has("xz"):
		_free_rig(r)
		return
	var creatures: Node = r["creature"]
	var iid: String = creatures._spawn("ForestBoar", c, 0)
	var y := _place(creatures, iid, c, best["xz"])
	assert_true(absf(y - float(best["drawn"])) <= TOL, "the boar stands on the drawn surface at tile %s (%.3f vs drawn %.3f, tile-centre top %.3f)" % [best["tile"], y, float(best["drawn"]), float(best["top"])])
	assert_true(y > float(best["top"]) + TOL, "not at the tile-centre top, which is inside the ground there")
	assert_true(creatures._surface.sunk_instances().is_empty(), "no creature counts as sunk")
	_free_rig(r)

func _test_sample_sweep() -> void:
	var seed_v := Bot.WORLD_SEED
	var noise := _noise(seed_v)
	var c := _hilly_chunk(seed_v, noise, 4.0)
	var r := _rig(c, seed_v, noise)
	var buckets := _drawn_buckets(c, [c, c + Vector2i(1, 0), c + Vector2i(0, 1), c + Vector2i(1, 1),
		c + Vector2i(-1, 0), c + Vector2i(0, -1)], seed_v, noise)
	var creatures: Node = r["creature"]
	var iid: String = creatures._spawn("ForestBoar", c, 0)
	var rng := RandomNumberGenerator.new()
	rng.seed = 324
	var kinds := { "flat": 0, "slope": 0, "border": 0 }
	var worst := 0.0
	var off := 0
	var compared := 0
	for i in range(360):
		var tx := rng.randi_range(0, CS - 1)
		var tz := rng.randi_range(0, CS - 1)
		if i % 3 == 0:   # a third on a chunk border row or column
			if rng.randi() % 2 == 0:
				tx = [0, CS - 1][rng.randi() % 2]
			else:
				tz = [0, CS - 1][rng.randi() % 2]
		var xz := Vector2(tx * TS + rng.randf_range(0.01, 0.49), tz * TS + rng.randf_range(0.01, 0.49))
		var drawn := _drawn_at(buckets, xz)
		if is_nan(drawn):
			continue
		var top := _tile_top(r["voxel"], c, tx, tz)
		var flat := true
		for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			if absf(_tile_top(r["voxel"], c, tx + d.x, tz + d.y) - top) > 0.01:
				flat = false
		if tx == 0 or tz == 0 or tx == CS - 1 or tz == CS - 1:
			kinds["border"] += 1
		kinds["flat" if flat else "slope"] += 1
		var y := _place(creatures, iid, c, xz)
		compared += 1
		worst = maxf(worst, drawn - y)
		if absf(y - drawn) > TOL:
			off += 1
	assert_true(compared >= 300, "the sample was compared (%d)" % compared)
	for k in kinds:
		assert_true(int(kinds[k]) >= 10, "the sample holds %s positions (%d)" % [k, int(kinds[k])])
	assert_true(worst <= TOL, "no body below the drawn surface by more than %.2f m (worst %.3f)" % [TOL, worst])
	assert_eq(off, 0, "every body stands within the tolerance of the drawn surface")
	_free_rig(r)

func _test_follows_edit() -> void:
	var seed_v := Bot.WORLD_SEED
	var noise := _noise(seed_v)
	var c := _hilly_chunk(seed_v, noise, 4.0)
	var r := _rig(c, seed_v, noise)
	var voxel: Node = r["voxel"]
	var creatures: Node = r["creature"]
	var iid: String = creatures._spawn("ForestBoar", c, 0)
	var tile := Vector2i(20, 20)
	var xz := Vector2(tile.x * TS + 0.3, tile.y * TS + 0.2)
	var before := _place(creatures, iid, c, xz)
	var top := _tile_top(voxel, c, tile.x, tile.y)
	var g := Vector2i(c.x * CS + tile.x, c.y * CS + tile.y)
	# Dig the creature's own tile and the one beside it: the drawn ground there drops.
	for t: Vector2i in [g, g + Vector2i(1, 0)]:
		var t_top := float(voxel.column_top_at_tile(t))
		var res: Dictionary = voxel.mine_block(Vector3((t.x + 0.5) * TS, t_top - 0.1, (t.y + 0.5) * TS), Vector3.UP, "")
		assert_true(bool(res.get("success", false)), "dug tile %s" % t)
	assert_true(float(voxel.column_top_at_tile(g)) < top, "the column is lower")
	var after := float((creatures.get_instance_pos(iid)["local"] as Vector3).y)
	var fresh := GroundPatch.height_in_tile(voxel.get_runs_at_tile, g, Vector2(0.3, 0.2))
	assert_true(after < before - TOL, "the creature went down with the ground (%.3f → %.3f) without moving" % [before, after])
	assert_true(absf(after - fresh) <= 1e-4, "it stands on the edited surface (%.3f vs %.3f)" % [after, fresh])
	assert_true(creatures._surface.sunk_instances().is_empty(), "and is not sunk")
	_free_rig(r)

func _test_prespawn_restands() -> void:
	var seed_v := Bot.WORLD_SEED
	var noise := _noise(seed_v)
	var c := _hilly_chunk(seed_v, noise, 4.0)
	var built := { "on": false }
	var r := _rig(c, seed_v, noise, built)
	var creatures: Node = r["creature"]
	var iid: String = creatures._spawn("ForestBoar", c, 0)   # the join prespawn: no ground built yet
	var pos: Dictionary = creatures.get_instance_pos(iid)
	var y0 := float((pos["local"] as Vector3).y)
	var tile: Vector2i = creatures.tile_of_pos(pos)
	var local: Vector3 = pos["local"]
	var frac := Vector2(local.x - float(tile.x - c.x * CS) * TS, local.z - float(tile.y - c.y * CS) * TS)
	var drawn := GroundPatch.height_in_tile((r["voxel"] as Node).get_runs_at_tile, tile, frac)
	assert_true(absf(y0 - drawn) > TOL, "before the build it stands at the generator's height (%.3f vs drawn %.3f)" % [y0, drawn])
	built["on"] = true
	creatures.spawn_for_chunk(c)   # the chunk's contents once its ground exists
	var y1 := float((creatures.get_instance_pos(iid)["local"] as Vector3).y)
	assert_true(absf(y1 - drawn) <= 1e-4, "once built it stands on the drawn ground (%.3f vs %.3f)" % [y1, drawn])
	_free_rig(r)

func _test_patch_matches_mesh() -> void:
	var seed_v := Bot.WORLD_SEED
	var noise := _noise(seed_v)
	var c := _hilly_chunk(seed_v, noise, 4.0)
	var r := _rig(c, seed_v, noise)
	var buckets := _drawn_buckets(c, [c], seed_v, noise)
	var voxel: Node = r["voxel"]
	var worst := 0.0
	var n := 0
	for tz in range(2, CS - 2, 5):
		for tx in range(2, CS - 2, 5):
			var tris := GroundPatch.tile_triangles(voxel.get_runs_at_tile, Vector2i(c.x * CS + tx, c.y * CS + tz))
			for f: Vector2 in [Vector2(0.1, 0.1), Vector2(0.25, 0.4), Vector2(0.4, 0.15)]:
				var d := _drawn_at(buckets, Vector2(tx * TS, tz * TS) + f)
				var p := GroundPatch.height_on(tris, f)
				if is_nan(d) or is_nan(p):
					continue
				n += 1
				worst = maxf(worst, absf(d - p))
	assert_true(n > 300, "points compared (%d)" % n)
	assert_true(worst < 1e-3, "the patch's height is the chunk mesh's (worst %.5f m)" % worst)
	_free_rig(r)

func _test_source_audit() -> void:
	var slice := FileAccess.get_file_as_string("res://src/creature/creature_slice.gd")
	var surface := FileAccess.get_file_as_string("res://src/creature/creature_surface.gd")
	assert_false(slice.contains("get_height_at("), "the slice never reads the generator's height itself")
	assert_true(_body_of(slice, "func set_instance_pos(").contains("ground_at(pos)"), "every mover (wander, chase, flee, attack, knockback, mount) stands a body through ground_at")
	assert_false(_body_of(slice, "func set_instance_pos(").contains("surface_at_tile"), "not the tile-centre column top")
	assert_true(_body_of(slice, "func _spawn(").contains("_surface.spawn_ground("), "the spawn reads spawn_ground")
	assert_true(_body_of(surface, "func spawn_ground(").contains("ground_at(exact)"), "which reads ground_at first")
	assert_true(_body_of(slice, "func move_instance(").contains("set_instance_pos("), "a step goes through set_instance_pos")
	var ai := FileAccess.get_file_as_string("res://src/creature/creature_ai.gd")
	assert_false(ai.contains("_store_pos(") or ai.contains("[\"position\"] =") or ai.contains("[\"pos\"] ="), "the AI never writes a position itself")
	var combat := FileAccess.get_file_as_string("res://src/battle/combat_wiring.gd")
	assert_false(combat.contains("_store_pos("), "the knockback goes through set_instance_pos")

## The text of the function starting at `header` up to the next top-level `func`.
func _body_of(src: String, header: String) -> String:
	var at := src.find(header)
	if at < 0:
		return ""
	var end := src.find("\nfunc ", at + header.length())
	return src.substr(at, (end if end >= 0 else src.length()) - at)
