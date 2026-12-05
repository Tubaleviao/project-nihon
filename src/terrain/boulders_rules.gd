class_name BouldersRules
extends RefCounted
## Phase 303 — the `Boulders` fabric table (godot/world_systems/boulders.tres) as the runtime reads it.
##
## Rocky mountains: above a biome's `rockyAboveMetres` the topsoil is zero deep, so the surface is host rock a
## pick mines directly (`topsoil_depth`). Only a pick takes natural rock or ore (`needs_pick_key` is the notice the
## host sends and the client renders through I18n).

const VoxelConsts := preload("res://src/terrain/voxel_consts.gd")
const ChunkRecords := preload("res://src/terrain/chunk_records.gd")
const TerrainSliceScript := preload("res://src/terrain/terrain_slice.gd")

## The first worldgen version whose chunks have no topsoil in the rocky band (#774): a chunk recorded earlier keeps its soil.
const THINNING_VERSION := 19

static func _res() -> Resource:
	return GameData.WORLD_SYSTEMS.get("Boulders", null)

static func needs_pick_key() -> String:
	var r := _res()
	var k: Variant = r.get("needsPickKey") if r != null else null
	return str(k) if k != null else "hold.needs_pick"

## The fabric row of `biome` (`{}` for an unknown one).
static func row(biome: String) -> Dictionary:
	var r := _res()
	var b: Variant = r.get("biomes") if r != null else null
	if b is Dictionary and (b as Dictionary).get(biome) is Dictionary:
		return (b as Dictionary)[biome]
	return {}

## True when `world_y` lies in `biome`'s rocky band (its topsoil is zero).
static func is_rocky(biome: String, world_y: float) -> bool:
	var above: Variant = row(biome).get("rockyAboveMetres")
	return above != null and world_y >= float(above)

## The topsoil depth that applies at `world_y`: the biome's own, thinned to zero in its rocky band.
static func topsoil_depth(biome: String, world_y: float, own_depth: float) -> float:
	return 0.0 if is_rocky(biome, world_y) else own_depth

## True when the chunk holding `world_xz` thins its rocky-band soil: unrecorded land, or recorded at THINNING_VERSION or later.
## A chunk recorded before keeps its old topsoil (#774: the stable-world rule).
static func thins_at(world_xz: Vector2, memo: Dictionary = {}) -> bool:
	var extent := float(VoxelConsts.CHUNK_SIZE) * VoxelConsts.TILE_SIZE
	var chunk := TerrainSliceScript.wrap_chunk(Vector2i(floori(world_xz.x / extent), floori(world_xz.y / extent)))
	if memo.has(chunk):
		return memo[chunk]
	var rec := ChunkRecords.get_record(chunk)
	var thins := rec.is_empty() or int(rec.get("v", THINNING_VERSION)) >= THINNING_VERSION
	memo[chunk] = thins   # #808: `memo` (a caller's per-pass dictionary) spares the mutex-locked lookup per tile
	return thins

## `topsoil_depth` at a world position: thinned only where `thins_at` says so. `memo`: see `thins_at`.
static func topsoil_depth_at(biome: String, world_y: float, own_depth: float, world_xz: Vector2, memo: Dictionary = {}) -> float:
	if not is_rocky(biome, world_y) or not thins_at(world_xz, memo):
		return own_depth
	return 0.0

## The lowest altitude at which any biome's topsoil thins to zero (INF when none), a cheap gate for the per-run pass.
static func lowest_rocky() -> float:
	var r := _res()
	var low := INF
	var b: Variant = r.get("biomes") if r != null else null
	if b is Dictionary:
		for name in b:
			var a: Variant = (b[name] as Dictionary).get("rockyAboveMetres")
			if a != null:
				low = minf(low, float(a))
	return low

## Phase 303 — the native `build_runs` knows no altitude rule: thin the soil line of every run that lies in its
## shown biome's rocky band. `shown_fn(xz) -> String` names the biome a tile wears; the GDScript build does the same
## in `_apply_topsoil`, both by the run's own top and the same chunk-version gate, so the two stay equal.
static func thin_runs(runs: Dictionary, shown_fn: Callable) -> void:
	var low := lowest_rocky()
	if is_inf(low):
		return
	var memo := {}
	for key in runs:
		for entry in runs[key]:
			if float(entry.get("soil_depth", 0.0)) <= 0.0 or float(entry["top"]) < low:
				continue
			var parts := str(key).split(",")
			var xz := (Vector2(float(parts[0]), float(parts[1])) + Vector2(0.5, 0.5)) * VoxelConsts.TILE_SIZE
			entry["soil_depth"] = topsoil_depth_at(str(shown_fn.call(xz)), float(entry["top"]), float(entry["soil_depth"]), xz, memo)

## The newcomer minimum (`newcomer`: minCount, minOreCount, radiusMetres) as a Dictionary.
static func newcomer() -> Dictionary:
	var r := _res()
	var n: Variant = r.get("newcomer") if r != null else null
	return n if n is Dictionary else {}

## Phase 303 — the boulders laid round a newcomer's spawn `centre` (world XZ): `minCount` of them within
## `radiusMetres`, `minOreCount` of those Ferrite and the rest `host` rock (the biome's host rock). Pure and
## deterministic in `world_seed` and `player_id`; the footprints never overlap (the fabric's packing rule bounds the
## ring, so a seeded scatter always finds room). Each is `{ xz: Vector2, radius: float, height: float, material }`.
static func newcomer_plan(world_seed: int, player_id: String, centre: Vector2, host: String, biome_row: Dictionary) -> Array:
	var n := newcomer()
	if n.is_empty():
		return []
	var count := int(n["minCount"])
	var ores := int(n["minOreCount"])
	var ring := float(n["radiusMetres"])
	var smin := float(biome_row.get("sizeMinMetres", 0.5))
	var smax := float(biome_row.get("sizeMaxMetres", 1.5))
	var ore := str((_res().get("oreMaterial")) if _res() != null else "Ferrite")
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%d#%s#boulders" % [world_seed, player_id])
	var out: Array = []
	var guard := 0
	while out.size() < count and guard < 4000:
		guard += 1
		var d := 2.0 + sqrt(rng.randf()) * (ring - 2.0 - smax * 0.5)   # not on top of the spawn point itself
		var p := centre + Vector2.from_angle(rng.randf() * TAU) * d
		var size := rng.randf_range(smin, smax)
		var clear := true
		for b in out:
			if p.distance_to(b["xz"]) < (size + float(b["radius"]) * 2.0) * 0.5 + 0.5:
				clear = false
				break
		if not clear:
			continue
		out.append({ "xz": p, "radius": size * 0.5, "height": size * 0.6,
			"material": ore if out.size() < ores else host })
	return out

## Phase 303 — the boulders of one freshly recorded chunk: `density` per hectare of the biome's row, a fixed number
## from the seed and chunk (fractional part by a roll), each at least `sizeMax` from the chunk's edge so the build
## never reaches a neighbour that is not loaded. `chunk_origin` and `extent` are world metres of the chunk.
## Pure and deterministic in `world_seed` and `chunk`. Each is `{ xz, radius, height, material }`.
static func chunk_plan(world_seed: int, chunk: Vector2i, chunk_origin: Vector2, extent: float, host: String, biome_row: Dictionary) -> Array:
	var density := float(biome_row.get("density", 0.0))
	if density <= 0.0:
		return []
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%d#%d,%d#chunk_boulders" % [world_seed, chunk.x, chunk.y])
	var expected := density * extent * extent / 10000.0
	var count := int(floor(expected)) + (1 if rng.randf() < expected - floor(expected) else 0)
	var smin := float(biome_row.get("sizeMinMetres", 0.5))
	var smax := float(biome_row.get("sizeMaxMetres", 1.5))
	var share := float(biome_row.get("oreShare", 0.0))
	var ore := str((_res().get("oreMaterial")) if _res() != null else "Ferrite")
	var out: Array = []
	var guard := 0
	while out.size() < count and guard < count * 20 + 20:
		guard += 1
		var p := chunk_origin + Vector2(rng.randf_range(smax, extent - smax), rng.randf_range(smax, extent - smax))
		var size := rng.randf_range(smin, smax)
		var clear := true
		for b in out:
			if p.distance_to(b["xz"]) < (size + float(b["radius"]) * 2.0) * 0.5 + 0.5:
				clear = false
				break
		if clear:
			out.append({ "xz": p, "radius": size * 0.5, "height": size * 0.6, "material": ore if rng.randf() < share else host })
	return out
