extends RefCounted
## Phase 247 — one chunk's ground cover, from the chunk's built mesh. Pure and worker-safe: it reads the build's
## arrays (never a node), so `GroundCover` runs it on a worker and the main thread only uploads what it returns.
##
## Per tile of the chunk: the drawn surface under the tile's middle (`MeshSurface.sample_indexed` through a triangle
## grid built once per mesh) gives the tile's site (dominant vertex material, slope, altitude, whether a placed block
## is the highest thing there), `GroundCoverRules.ranked_plants` says what grows, and each plant is stood on the
## triangle under its own point. The transforms come back in `cells`: one per (mesh group, 16 m quadrant), the
## instances ordered by density level so a cell shows its first `visible_count(f)` instances at density share `f`.

const MeshSurface := preload("res://src/terrain/mesh_surface.gd")
const FreshWaterMesh := preload("res://src/terrain/fresh_water_mesh.gd")
const Rules := preload("res://src/terrain/ground_cover_rules.gd")

const CHUNK_TILES := 64
const TILE := 0.5
const QUAD_METRES := 16.0
const LEVELS := 16
const FLOATS := 16   ## a MultiMesh instance with colour: 12 transform floats, 4 colour floats
const GROUP_TUFT := 0   ## kinds that align to the surface
const GROUP_BUSH := 1   ## upright kinds
const DEFAULT_TINT := Color(0.4, 0.65, 0.25)

## `job`: vertices, normals, indices, custom0, custom1 (the build's arrays), natural (count of natural-ground vertices;
## the rest are placed blocks), local (vertices relative to the chunk corner), chunk, biome, seed, full (a full-detail
## chunk), table (the fabric kinds), layers (material name by weight layer), sea (sea level), cap (the densest share
## to emit, 0..1), tints ({ kind: Color }).
## Returns `{ cells: [{ group, quad, buffer, ends, count, aabb }], plants }`.
static func emit(job: Dictionary) -> Dictionary:
	var v: PackedVector3Array = job["vertices"]
	var n: PackedVector3Array = job["normals"]
	var idx: PackedInt32Array = job["indices"]
	var c0: PackedByteArray = job.get("custom0", PackedByteArray())
	var c1: PackedByteArray = job.get("custom1", PackedByteArray())
	var natural: int = job["natural"]
	var chunk: Vector2i = job["chunk"]
	var layers: Array = job["layers"]
	var table: Dictionary = job["table"]
	var tints: Dictionary = job.get("tints", {})
	var seed_v: int = job["seed"]
	var sea: float = job["sea"]
	var cap: float = job["cap"]
	var lod := "full" if bool(job["full"]) else "coarse"
	var biome: String = job["biome"]
	var extent := float(CHUNK_TILES) * TILE
	var origin := Vector2.ZERO if bool(job["local"]) else Vector2(chunk) * extent
	var out := { "cells": [], "plants": 0 }
	if v.is_empty() or idx.is_empty() or c0.size() < v.size() * 4 or cap <= 0.0:
		return out
	var wet := _wet_tiles(job.get("fresh", null), chunk, origin, bool(job["local"]), seed_v)
	var index := MeshSurface.build_index(v, idx, origin, TILE, CHUNK_TILES)
	var dominant := PackedInt32Array()
	dominant.resize(v.size())
	dominant.fill(-2)
	var groups := {}   # group * 4 + quad -> { levels: Array[PackedFloat32Array], ymin, ymax }
	var total := 0
	for tz in CHUNK_TILES:
		for tx in CHUNK_TILES:
			if wet[tz * CHUNK_TILES + tx] != 0:
				continue   # under a lake or river: the bed grows nothing
			var tile := Vector2i(chunk.x * CHUNK_TILES + tx, chunk.y * CHUNK_TILES + tz)
			var corner := Vector2(origin.x + float(tx) * TILE, origin.y + float(tz) * TILE)
			var hit := MeshSurface.sample_indexed(index, v, n, idx, corner + Vector2(TILE, TILE) * 0.5)
			if hit.is_empty():
				continue
			var t: int = hit["tri"]
			var w: Array = hit["w"]
			var best := 0
			if w[1] > w[best]:
				best = 1
			if w[2] > w[best]:
				best = 2
			var vi := idx[t + best]
			if dominant[vi] == -2:
				dominant[vi] = _dominant_layer(c0, c1, vi)
			var layer := dominant[vi]
			var site := {
				"biome": biome,
				"material": str(layers[layer]) if layer >= 0 and layer < layers.size() else "",
				"slope_deg": MeshSurface.slope_degrees(hit["normal"]),
				"altitude": float(hit["y"]) - sea,
				"lod": lod,
				"blocked": _is_block(idx, t, natural),
			}
			for p: Dictionary in Rules.ranked_plants(seed_v, tile, site, table, cap):
				var at: Vector2 = corner + (p["offset"] as Vector2)
				var s := MeshSurface.sample_indexed(index, v, n, idx, at)
				if s.is_empty() or _is_block(idx, int(s["tri"]), natural):
					continue
				_add(groups, p, Vector3(at.x, float(s["y"]), at.y), s["normal"], origin, tints)
				total += 1
	for key: int in groups:
		var g: Dictionary = groups[key]
		var buffer := PackedFloat32Array()
		var ends := PackedInt32Array()
		var count := 0
		for lv in LEVELS:
			var part: PackedFloat32Array = g["levels"][lv]
			buffer.append_array(part)
			count += part.size() / FLOATS
			ends.append(count)
		var quad := key % 4
		var lo := Vector3(origin.x + float(quad % 2) * QUAD_METRES, g["ymin"], origin.y + float(quad / 2) * QUAD_METRES)
		(out["cells"] as Array).append({ "group": key / 4, "quad": quad, "buffer": buffer, "ends": ends, "count": count,
			"aabb": AABB(lo - Vector3(1.0, 0.5, 1.0), Vector3(QUAD_METRES + 2.0, float(g["ymax"]) - float(g["ymin"]) + 2.0, QUAD_METRES + 2.0)) })
	out["plants"] = total
	return out

## One byte per tile of the chunk, 1 where lake or river water lies over it. `fresh` is the build's `fresh_water` mesh
## arrays (quads at the water level, `FreshWaterMesh`); a build that did not carry them (a disk-cache hit) has them
## made here, which is worker-safe.
static func _wet_tiles(fresh: Variant, chunk: Vector2i, origin: Vector2, local: bool, seed_v: int) -> PackedByteArray:
	var wet := PackedByteArray()
	wet.resize(CHUNK_TILES * CHUNK_TILES)
	var arrays: Array = fresh if fresh is Array else FreshWaterMesh.worker_arrays(chunk, seed_v, local)
	if arrays.is_empty() or not (arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array):
		return wet
	var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var q := 0
	while q + 3 < v.size():   # four vertices a quad: (x0, z0), (x1, z0), (x1, z1), (x0, z1)
		var x0 := clampi(floori((v[q].x - origin.x) / TILE + 0.001), 0, CHUNK_TILES)
		var x1 := clampi(ceili((v[q + 1].x - origin.x) / TILE - 0.001), 0, CHUNK_TILES)
		var z0 := clampi(floori((v[q].z - origin.y) / TILE + 0.001), 0, CHUNK_TILES)
		var z1 := clampi(ceili((v[q + 3].z - origin.y) / TILE - 0.001), 0, CHUNK_TILES)
		for tz in range(z0, z1):
			for tx in range(x0, x1):
				wet[tz * CHUNK_TILES + tx] = 1
		q += 4
	return wet

## How many of a cell's first instances show at density share `f` (0..1): the levels up to `ceil(f * LEVELS)`.
static func visible_count(ends: PackedInt32Array, f: float) -> int:
	if f <= 0.0 or ends.is_empty():
		return 0
	return ends[clampi(ceili(f * float(LEVELS)) - 1, 0, ends.size() - 1)]

static func _is_block(idx: PackedInt32Array, tri: int, natural: int) -> bool:
	return idx[tri] >= natural or idx[tri + 1] >= natural or idx[tri + 2] >= natural

## The weight layer with the most weight at vertex `vi` (-1 for a vertex with none: a placed block's).
static func _dominant_layer(c0: PackedByteArray, c1: PackedByteArray, vi: int) -> int:
	var best := -1
	var top := 0
	for k in 4:
		if c0[vi * 4 + k] > top:
			top = c0[vi * 4 + k]
			best = k
	if c1.size() >= (vi + 1) * 4:
		for k in 4:
			if c1[vi * 4 + k] > top:
				top = c1[vi * 4 + k]
				best = 4 + k
	return best

static func _add(groups: Dictionary, p: Dictionary, pos: Vector3, normal: Vector3, origin: Vector2, tints: Dictionary) -> void:
	var group := GROUP_TUFT if bool(p["align"]) else GROUP_BUSH
	var quad := (1 if pos.x - origin.x >= QUAD_METRES else 0) + (2 if pos.z - origin.y >= QUAD_METRES else 0)
	var key := group * 4 + quad
	if not groups.has(key):
		var levels: Array = []
		for _i in LEVELS:
			levels.append(PackedFloat32Array())
		groups[key] = { "levels": levels, "ymin": INF, "ymax": -INF }
	var g: Dictionary = groups[key]
	var b := Basis(Quaternion(Vector3.UP, normal.normalized())) if bool(p["align"]) else Basis.IDENTITY
	b = (b * Basis(Vector3.UP, float(p["yaw"]))) * float(p["scale"])
	var tint: Color = tints.get(str(p["kind"]), DEFAULT_TINT)
	var shade := 0.85 + 0.25 * (float(p["yaw"]) / TAU)
	var levels: Array = g["levels"]
	var lv := mini(LEVELS - 1, floori(float(p["thr"]) * float(LEVELS)))
	var part: PackedFloat32Array = levels[lv]
	levels[lv] = null   # taken out so the append edits it in place instead of copying it
	part.append_array(PackedFloat32Array([
		b.x.x, b.y.x, b.z.x, pos.x, b.x.y, b.y.y, b.z.y, pos.y, b.x.z, b.y.z, b.z.z, pos.z,
		tint.r * shade, tint.g * shade, tint.b * shade, 1.0]))
	levels[lv] = part
	g["ymin"] = minf(g["ymin"], pos.y)
	g["ymax"] = maxf(g["ymax"], pos.y + float(p["scale"]))
