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

## Phase 360 — the plain stone of `biome`'s stone boulders: its row's `host` (Ashite, Lumenfite in the twilight grove).
## Not `OreField.host_material`, which is Ferrite in most biomes (what a deep dig yields), so every boulder was ore.
static func stone_material(biome: String) -> String:
	var h: Variant = row(biome).get("host")
	return str(h) if h != null and str(h) != "" else "Ashite"

## Phase 360 — the fabric row of a boulder kind (`ore` or `stone`): size range (diameter), heightRatio, shape, jagSteps.
## An absent table falls back to the Phase 303 sizes, so a stripped test fixture still scatters.
static func kind(name: String) -> Dictionary:
	var r := _res()
	var k: Variant = r.get("kinds") if r != null else null
	if k is Dictionary and (k as Dictionary).get(name) is Dictionary:
		return (k as Dictionary)[name]
	return { "sizeMinMetres": 0.5, "sizeMaxMetres": 1.5, "heightRatio": 0.6, "shape": "round", "jagSteps": 0 }

## The largest diameter of either kind: the newcomer ring and the chunk edge keep this far.
static func size_max() -> float:
	return maxf(float(kind("ore")["sizeMaxMetres"]), float(kind("stone")["sizeMaxMetres"]))

static func _ore() -> String:
	var r := _res()
	var o: Variant = r.get("oreMaterial") if r != null else null
	return str(o) if o != null else "Ferrite"

## One planned boulder of kind `k` (`ore` / `stone`) at `p`: size rolled from the kind's range, height by its ratio,
## material Ferrite or the biome's `host` rock, its shape and jag, and a `seed` that fixes its jag and turn
## (from `rng`, so the same world seed gives the same boulder on every build).
static func _boulder(rng: RandomNumberGenerator, k: String, p: Vector2, host: String) -> Dictionary:
	var row := kind(k)
	var size := rng.randf_range(float(row["sizeMinMetres"]), float(row["sizeMaxMetres"]))
	return { "xz": p, "radius": size * 0.5, "height": size * float(row["heightRatio"]), "kind": k,
		"material": _ore() if k == "ore" else host, "shape": str(row.get("shape", "round")),
		"jag": int(row.get("jagSteps", 0)), "seed": rng.randi() }

## Phase 360 — how far from its centre a boulder's footprint reaches, in radii, by shape (the fabric `shapeReach`: a
## blocky superellipse |x|^4 + |y|^4 = 1 reaches 2^0.25 ≈ 1.19 radii along a diagonal).
static func shape_reach(shape: String) -> float:
	var r := _res()
	var m: Variant = r.get("shapeReach") if r != null else null
	if m is Dictionary and (m as Dictionary).get(shape) != null:
		return float((m as Dictionary)[shape])
	return 1.19 if shape == "blocky" else 1.0

## How far from its centre boulder `b`'s footprint reaches (its radius times its shape's reach).
static func reach(b: Dictionary) -> float:
	return float(b["radius"]) * shape_reach(str(b.get("shape", "round")))

static func _clear(out: Array, b: Dictionary) -> bool:
	for o in out:
		if (b["xz"] as Vector2).distance_to(o["xz"]) < reach(b) + reach(o) + 0.5:
			return false
	return true

## Phase 303 — the boulders laid round a newcomer's spawn `centre` (world XZ): `minCount` of them within
## `radiusMetres`, `minOreCount` of those Ferrite and the rest `host` rock (the biome's host rock). Pure and
## deterministic in `world_seed` and `player_id`; the footprints never overlap (the fabric's packing rule bounds the
## ring, so a seeded scatter always finds room). Each is `_boulder`'s `{ xz, radius, height, kind, material, shape, jag, seed }`.
## Phase 360: each kind keeps its own size range and shape (`kind`).
static func newcomer_plan(world_seed: int, player_id: String, centre: Vector2, host: String, _biome_row: Dictionary) -> Array:
	var n := newcomer()
	if n.is_empty():
		return []
	var count := int(n["minCount"])
	var ores := int(n["minOreCount"])
	var ring := float(n["radiusMetres"])
	var smax := size_max()
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%d#%s#boulders" % [world_seed, player_id])
	var out: Array = []
	var guard := 0
	while out.size() < count and guard < 4000:
		guard += 1
		var d := 2.0 + sqrt(rng.randf()) * (ring - 2.0 - smax * 0.5 * shape_reach("blocky"))   # not on top of the spawn point itself; the footprint stays in the ring
		var p := centre + Vector2.from_angle(rng.randf() * TAU) * d
		var b := _boulder(rng, "ore" if out.size() < ores else "stone", p, host)
		if _clear(out, b):
			out.append(b)
	return out

## Phase 303 — the boulders of one freshly recorded chunk: `density` per hectare of the biome's row, a fixed number
## from the seed and chunk (fractional part by a roll), each at least the largest size from the chunk's edge so the
## build never reaches a neighbour that is not loaded. `chunk_origin` and `extent` are world metres of the chunk.
## Phase 360: each boulder is ore by the row's `oreShare`, else plain stone (`stoneShare`, the rest), with its kind's
## size and shape. Pure and deterministic in `world_seed` and `chunk`. Each is `_boulder`'s dictionary.
static func chunk_plan(world_seed: int, chunk: Vector2i, chunk_origin: Vector2, extent: float, host: String, biome_row: Dictionary) -> Array:
	var density := float(biome_row.get("density", 0.0))
	if density <= 0.0:
		return []
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%d#%d,%d#chunk_boulders" % [world_seed, chunk.x, chunk.y])
	var expected := density * extent * extent / 10000.0
	var count := int(floor(expected)) + (1 if rng.randf() < expected - floor(expected) else 0)
	var smax := size_max()
	var ore_share := float(biome_row.get("oreShare", 0.0))
	var stone_share := float(biome_row.get("stoneShare", 1.0 - ore_share))
	var share := ore_share / (ore_share + stone_share) if ore_share + stone_share > 0.0 else 0.0
	var out: Array = []
	var guard := 0
	while out.size() < count and guard < count * 20 + 20:
		guard += 1
		var p := chunk_origin + Vector2(rng.randf_range(smax, extent - smax), rng.randf_range(smax, extent - smax))
		var b := _boulder(rng, "ore" if rng.randf() < share else "stone", p, host)
		if _clear(out, b):
			out.append(b)
	return out

## An integer mix of a boulder seed and a tile (the string `hash` leaves neighbouring tiles equal modulo small numbers).
## GDScript ints are 64-bit and their multiplication wraps, the same on every build, so the mix is deterministic; the
## host lays the result as edits, which clients receive rather than recompute.
static func _mix(seed: int, tile: Vector2i) -> int:
	var h := seed * 0x9E3779B1 + tile.x * 0x85EBCA77 + tile.y * 0xC2B2AE3D
	h = (h ^ (h >> 15)) * 0x2C1B3C6D
	return h ^ (h >> 12)

## Phase 360 — how many steps (`step` metres each) a boulder rises over the tile centred `d_xz` (world metres from its
## centre) away, 0 when the tile is outside it. `round`: a dome over a circle. `blocky`: a squarish footprint
## (a superellipse turned by the boulder's seed) with steep sides and a flat top, each tile's top jagged by up to
## `jag` steps (seeded by the boulder and the tile, so every build lays the same rock). The middle tile always holds
## at least one step, however small the boulder.
static func profile_steps(b: Dictionary, d_xz: Vector2, tile: Vector2i, middle: bool, step: float) -> int:
	var r := float(b["radius"])
	var h := float(b["height"])
	var q: float
	if str(b.get("shape", "round")) == "blocky":
		var turned := d_xz.rotated(float(int(b.get("seed", 0)) % 360) * PI / 180.0) / r
		q = pow(pow(absf(turned.x), 4.0) + pow(absf(turned.y), 4.0), 0.25)
		if middle:
			q = minf(q, 0.5)
		if q >= 1.0:
			return 0
		var steps := roundi(h * pow(1.0 - pow(q, 6.0), 1.0 / 6.0) / step)
		var jag := int(b.get("jag", 0))
		if jag > 0:
			steps += posmod(_mix(int(b.get("seed", 0)), tile) >> 8, 2 * jag + 1) - jag
		return maxi(1, steps)
	q = d_xz.length() / r
	if middle:
		q = minf(q, 0.5)
	if q >= 1.0:
		return 0
	return maxi(1, roundi(h * sqrt(1.0 - q * q) / step))
