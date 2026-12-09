class_name GroundCoverRules
extends RefCounted
## Phase 247 — ground cover placement. A pure function of (world seed, chunk, tile) and the chunk's built mesh:
## which tufts and bushes grow where on natural ground. Client-only decoration, never synced, never saved: a
## rebuilt chunk (a mined tile, a placed block) re-emits from its new mesh, so nothing grows on a fresh dig or a
## placed block (the dug-ground layer is on no kind's material list, placed blocks lie past `smooth_vertex_count`).
##
## The height and normal come from the triangle of the drawn mesh under the point, so a tuft never floats or sinks
## where the smooth surface sits off the run top. Table: the `GroundCover` fabric entity.

const TerrainWeights := preload("res://src/terrain/terrain_weights.gd")
const VoxelConsts := preload("res://src/terrain/voxel_consts.gd")
const WorldShape := preload("res://src/terrain/world_shape.gd")

## Plans started so far (a counter the suite reads to see that a far chunk is not planned; workers add to it too, so only a delta on one thread means anything).
static var plans_made := 0
const MAX_PER_TILE := 4
## A tuft grows only where the allowed layers carry at least this share of the blended surface weight under it.
const MIN_LAYER_SHARE := 0.6
const MIN_UP := 0.2   # a triangle whose normal leans under this (an overhang or wall) carries no cover

static var _table_memo: Dictionary = {}   # fabric data is constant for a run: one instance, so `plan_signature` can use its hash
static var _table_hash: int = 0           # str(_table_memo).hash(), set with it
static var _sig_mutex := Mutex.new()      # guards `_table_memo` and `_table_hash`: `table()` runs on build workers and the main thread

static func table() -> Dictionary:
	_sig_mutex.lock()
	if _table_memo.is_empty():
		var r: Resource = GameData.WORLD_SYSTEMS.get("GroundCover", null)
		if r != null:
			_table_memo = { "tile": float(r.get("tileMetres")), "fade": r.get("fade"), "kinds": r.get("kinds") }
			_table_hash = str(_table_memo).hash()
	var t := _table_memo
	_sig_mutex.unlock()
	return t

## The fabric's base draw distance (`fade.baseMetres`), the "normal" graphics choice.
static func fade_base(t: Dictionary = {}) -> float:
	return float((t if not t.is_empty() else table()).get("fade", {}).get("baseMetres", 60.0))

## Draw distance in metres: the fabric base, or the graphics option `nihon/graphics/ground_cover_distance`,
## clamped to the fabric's range. 0 in the option switches ground cover off.
static func fade_metres(t: Dictionary = {}) -> float:
	var f: Dictionary = (t if not t.is_empty() else table()).get("fade", {})
	var base := float(f.get("baseMetres", 60.0))
	var v := float(ProjectSettings.get_setting("nihon/graphics/ground_cover_distance", base))
	if v <= 0.0:
		return 0.0
	return clampf(v, float(f.get("minMetres", 20.0)), float(f.get("maxMetres", 160.0)))

## Share of candidate plants that survive at `distance` from the camera for draw distance `fade`: 1 in the near
## third, easing down to `falloff` at the fade edge, 0 beyond it. Three steps, because the cover is drawn in three
## distance bands (`band_range_end`).
static func density_at(distance: float, fade: float, falloff: float) -> float:
	if fade <= 0.0 or distance > fade:
		return 0.0
	if distance <= fade / 3.0:
		return 1.0
	if distance <= fade * 2.0 / 3.0:
		return (1.0 + falloff) * 0.5
	return falloff

## The band (0 near, 1 middle, 2 far) a plant of keep-rank `rank` (0..1) belongs to: band 0 is kept everywhere
## within the fade distance, band 1 up to two thirds of it, band 2 only in the near third.
static func band_of(rank: float, falloff: float) -> int:
	if rank < falloff:
		return 0
	if rank < (1.0 + falloff) * 0.5:
		return 1
	return 2

## Fade margin (metres) of a band's visibility range: the cover dithers out over it instead of popping with its chunk.
static func band_margin(fade: float) -> float:
	return clampf(fade * 0.15, 2.0, 12.0)

## Phase 319 — true when a chunk `ring` chunks from the player (Chebyshev) can show cover at draw distance `fade`: the
## nearest edge of a chunk that far is `(ring - 1)` chunks out. Cover of a chunk past it is never planned.
static func ring_in_range(ring: int, fade: float) -> bool:
	return float(maxi(ring - 1, 0)) * float(VoxelConsts.CHUNK_SIZE) * VoxelConsts.TILE_SIZE <= fade + band_margin(fade)

## Visibility range end (metres) of band `band` for draw distance `fade`.
static func band_range_end(band: int, fade: float) -> float:
	return fade * (1.0 - float(band) / 3.0)

## Integer hash of (seed, x, z, salt) -> 0..1. Pure and platform independent (no RNG state).
static func hash01(seed_v: int, x: int, z: int, salt: int) -> float:
	var h := (seed_v * 374761393 + x * 668265263 + z * 2147483647 + salt * 1274126177) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
	h = (h ^ (h >> 16)) & 0x7fffffff
	h = ((h ^ (h >> 11)) * 668265263) & 0x7fffffff
	return float(h & 0xffffff) / float(0x1000000)

## Terrain material layers a kind grows on.
static func layers_of(kind: Dictionary, t_weights: Dictionary) -> Dictionary:
	var out := {}
	var names: Array = kind.get("materials", [])
	for l in (t_weights.get("layers", []) as Array):
		if names.has(str((l as Dictionary).get("name", ""))):
			out[int((l as Dictionary)["layer"])] = true
	return out

## The dominant terrain layer of vertex `i`.
static func dominant_layer(w0: PackedByteArray, w1: PackedByteArray, i: int) -> int:
	var best := -1
	var best_w := 0.0
	var w := TerrainWeights.unpack(w0, w1, i)
	for layer in w:
		if float(w[layer]) > best_w:
			best_w = float(w[layer])
			best = int(layer)
	return best

## Phase 319 (#779) — the share (0..1) of the surface weight under the point that belongs to `layers`: the three corner
## weights blended by the barycentric `bary`, so a tuft is not placed where a dug-ground or neighbouring layer carries more
## than `1 - MIN_LAYER_SHARE` of the blend, whatever the nearest corner's dominant layer says.
static func layer_share(w0: PackedByteArray, w1: PackedByteArray, corners: Array, bary: Vector3, layers: Dictionary) -> float:
	var share := 0.0
	var total := 0.0
	for i in 3:
		var b := bary[i]
		var w := TerrainWeights.unpack(w0, w1, int(corners[i]))
		for layer in w:
			total += float(w[layer]) * b
			if layers.has(int(layer)):
				share += float(w[layer]) * b
	return share / total if total > 0.0 else 0.0

## What a plan depends on besides the mesh: a stored plan is used only when this matches (disk-cached builds outlive fabric edits).
static func plan_signature(seed_v: int, biome: String, t: Dictionary) -> int:
	# The fabric table (one constant instance) has its hash made once; any other dictionary is hashed now, so a table changed in place never reads a stale hash.
	_sig_mutex.lock()
	var fabric := not _table_memo.is_empty() and is_same(t, _table_memo)
	var th := _table_hash
	_sig_mutex.unlock()
	if not fabric:
		th = str(t).hash()
	return [seed_v, biome, th].hash()

## Plants for one chunk from its built `arrays` (`vertices`, `normals`, `indices`, `custom0/1`, `smooth_vertex_count`,
## `local`, `lod`). Returns `[{ kind, pos (vertex space), normal, scale, yaw, rank }]` sorted for a stable order.
## `biome` is the chunk's own biome; `t` the table (default: the fabric one).
static func plan(arrays: Dictionary, chunk_pos: Vector2i, seed_v: int, biome: String, t: Dictionary = {}, tw: Dictionary = {}) -> Array:
	var out: Array = []
	var tab := t if not t.is_empty() else table()
	if tab.is_empty():
		return out
	plans_made += 1
	var verts: PackedVector3Array = arrays.get("vertices", PackedVector3Array())
	var idx: PackedInt32Array = arrays.get("indices", PackedInt32Array())
	var w0: PackedByteArray = arrays.get("custom0", PackedByteArray())
	var w1: PackedByteArray = arrays.get("custom1", PackedByteArray())
	var natural := mini(int(arrays.get("smooth_vertex_count", verts.size())), verts.size())
	if natural < 3 or idx.size() < 3 or w0.size() < natural * 4:
		return out
	var lod := int(arrays.get("lod", 1))
	var local := bool(arrays.get("local", false))
	var extent := float(VoxelConsts.CHUNK_SIZE) * VoxelConsts.TILE_SIZE
	var tile := float(tab["tile"])
	var per_edge := int(round(extent / tile))
	var corner := Vector2.ZERO if local else Vector2(chunk_pos) * extent
	var tweights := tw if not tw.is_empty() else TerrainWeights.table()
	var sea := WorldShape.sea_level()
	var kinds: Dictionary = tab["kinds"]
	# Which kinds grow in this biome at this detail, and on which layers.
	var live := {}
	for name in kinds:
		var k: Dictionary = kinds[name]
		var dens := float((k.get("biomes", {}) as Dictionary).get(biome, 0.0))
		if dens <= 0.0:
			continue
		if str(k.get("detail", "full")) == "full" and lod > 1:
			continue
		live[name] = layers_of(k, tweights)
	if live.is_empty():
		return out
	# Bin the upward smooth triangles into tile cells by their XZ box.
	var cells := {}
	var t_i := 0
	while t_i + 2 < idx.size():
		var a := idx[t_i]
		var b := idx[t_i + 1]
		var c := idx[t_i + 2]
		t_i += 3
		if a >= natural or b >= natural or c >= natural:
			continue
		var va := verts[a]
		var vb := verts[b]
		var vc := verts[c]
		var n := (vb - va).cross(vc - va)
		if n.length_squared() < 1e-12:
			continue
		n = n.normalized()
		if n.y < 0.0:
			n = -n   # winding may face either way: the walkable side is the one that points up
		if n.y < MIN_UP:
			continue
		var minx := minf(va.x, minf(vb.x, vc.x)) - corner.x
		var maxx := maxf(va.x, maxf(vb.x, vc.x)) - corner.x
		var minz := minf(va.z, minf(vb.z, vc.z)) - corner.y
		var maxz := maxf(va.z, maxf(vb.z, vc.z)) - corner.y
		for cz in range(maxi(0, int(floor(minz / tile))), mini(per_edge - 1, int(floor(maxz / tile))) + 1):
			for cx in range(maxi(0, int(floor(minx / tile))), mini(per_edge - 1, int(floor(maxx / tile))) + 1):
				var key := cz * per_edge + cx
				if not cells.has(key):
					cells[key] = []
				(cells[key] as Array).append([a, b, c, n])
	var tx0 := chunk_pos.x * per_edge
	var tz0 := chunk_pos.y * per_edge
	var kind_names := kinds.keys()
	for name in live:
		var kind_i := kind_names.find(name)   # the kind's place in the fabric table, so a biome's live set never shifts the hashes
		var k: Dictionary = kinds[name]
		var layers: Dictionary = live[name]
		var dens := float((k["biomes"] as Dictionary)[biome])
		var expect := dens * tile * tile / 100.0
		for cz in per_edge:
			for cx in per_edge:
				var tris: Array = cells.get(cz * per_edge + cx, [])
				if tris.is_empty():
					continue
				var wx := tx0 + cx
				var wz := tz0 + cz
				var count := mini(MAX_PER_TILE, int(floor(expect)) + (1 if hash01(seed_v, wx, wz, 1 + kind_i * 32) < expect - floor(expect) else 0))
				for j in count:
					var salt := 2 + kind_i * 32 + j * 5
					var px := (float(cx) + hash01(seed_v, wx, wz, salt)) * tile
					var pz := (float(cz) + hash01(seed_v, wx, wz, salt + 1)) * tile
					var hit := _surface_at(verts, tris, px + corner.x, pz + corner.y)
					if hit.is_empty():
						continue
					var nrm: Vector3 = hit["normal"]
					var slope := rad_to_deg(acos(clampf(nrm.y, -1.0, 1.0)))
					var y: float = hit["y"]
					if slope < float(k["slopeMin"]) or slope > float(k["slopeMax"]):
						continue
					var alt := y - sea
					if alt < float(k["altitudeMin"]) or alt > float(k["altitudeMax"]):
						continue
					if layer_share(w0, w1, hit["corners"], hit["bary"], layers) < MIN_LAYER_SHARE:
						continue
					var f := hash01(seed_v, wx, wz, salt + 2)
					out.append({
						"kind": str(name), "pos": Vector3(px + corner.x, y, pz + corner.y),
						"normal": nrm if bool(k["alignToNormal"]) else Vector3.UP,
						"scale": lerpf(float(k["scaleMin"]), float(k["scaleMax"]), f),
						"yaw": hash01(seed_v, wx, wz, salt + 3) * TAU,
						"rank": hash01(seed_v, wx, wz, salt + 4),
					})
	return out

## The highest upward triangle of `tris` under (x, z): `{ y, normal, vertex }` (vertex = the nearest corner), or {}.
static func _surface_at(verts: PackedVector3Array, tris: Array, x: float, z: float) -> Dictionary:
	var best := {}
	for tri in tris:
		var a := verts[tri[0]]
		var b := verts[tri[1]]
		var c := verts[tri[2]]
		var d := (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z)
		if absf(d) < 1e-9:
			continue
		var l1 := ((b.z - c.z) * (x - c.x) + (c.x - b.x) * (z - c.z)) / d
		var l2 := ((c.z - a.z) * (x - c.x) + (a.x - c.x) * (z - c.z)) / d
		var l3 := 1.0 - l1 - l2
		if l1 < -0.0001 or l2 < -0.0001 or l3 < -0.0001:
			continue
		var y := l1 * a.y + l2 * b.y + l3 * c.y
		if best.is_empty() or y > float(best["y"]):
			var v: int = tri[0]
			if l2 >= l1 and l2 >= l3:
				v = tri[1]
			elif l3 >= l1 and l3 >= l2:
				v = tri[2]
			best = { "y": y, "normal": tri[3], "vertex": v, "corners": [tri[0], tri[1], tri[2]], "bary": Vector3(l1, l2, l3) }
	return best
