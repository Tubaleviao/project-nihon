extends RefCounted
## Phase 306 — the distant ground's colour from the material rule the near and LOD chunks use
## (`TerrainWeights.weights`): the chunk's biome, the altitude and the full-detail slope, as one flat
## colour per vertex (a low-mip stand-in for the terrain textures). An instance paints a ring's or a
## band's vertices: `height_at` is the ground a vertex stands for (x, z -> metres), read again a
## `SLOPE_STEP` over for the slope.

const TerrainWeights := preload("res://src/terrain/terrain_weights.gd")
const TerrainSlice := preload("res://src/terrain/terrain_slice.gd")
const VoxelSlice := preload("res://src/terrain/voxel_slice.gd")
const CHUNK_METERS := 32.0
const LAND_COLOR := Color(0.36, 0.5, 0.28)
const ROCK_COLOR := Color(0.5, 0.48, 0.45)
const SNOW_COLOR := Color(0.95, 0.97, 0.98)
const SEA_FLOOR_COLOR := Color(0.2, 0.32, 0.5)

## Phase 306 — the ground's slope is read over this step, the full-detail cell (a tile), from the
## generator, never from a coarse mesh's normals.
const SLOPE_STEP := 0.5
static var _layer_colors: Dictionary = {}
static var _layer_mutex := Mutex.new()

## The slope in degrees of ground that is `h` at a point, `hx` a `SLOPE_STEP` along x and `hz` along z.
static func slope_deg(h: float, hx: float, hz: float) -> float:
	return rad_to_deg(atan(sqrt((hx - h) * (hx - h) + (hz - h) * (hz - h)) / SLOPE_STEP))

## The flat colour a terrain-material layer stands for: rock and snow their own, a biome's layer its
## surface tint (low-mip stand-in for the texture), anything else the land colour.
static func layer_color(t: Dictionary, layer: int) -> Color:
	_layer_mutex.lock()
	if not _layer_colors.has(layer):
		var c := LAND_COLOR
		if layer == int(t["rock"]):
			c = ROCK_COLOR
		elif layer == int(t["snow"]):
			c = SNOW_COLOR
		else:
			var biomes: Dictionary = t["biome_layer"]
			var names := biomes.keys()
			names.sort()
			for b in names:
				if int(biomes[b]) == layer:
					var style := VoxelSlice.surface_style(str(b))
					if not style.is_empty():
						c = style["top"]
					break
		_layer_colors[layer] = c
	var out: Color = _layer_colors[layer]
	_layer_mutex.unlock()
	return out

## Phase 306 — the material rule the near and LOD chunks use (`TerrainWeights.weights`) as one flat
## colour: the chunk's `biome`, the altitude and the full-detail `slope` (degrees), whitened at the poles.
## The rule is read once per biome, whole metre of altitude and whole degree of slope (`_rule_cache`): a fill
## patch paints its 81 vertices on the main thread, and the weights' dictionaries for each made a patch ~3 ms.
static func rule_color(biome: String, alt: float, slope: float, z: float) -> Color:
	if alt < 0.0:
		return VoxelSlice.icy(SEA_FLOOR_COLOR, z)
	var key := "%s|%d|%d" % [biome, roundi(alt), roundi(slope)]
	_rule_mutex.lock()
	var hit: Variant = _rule_cache.get(key)
	_rule_mutex.unlock()
	if hit != null:
		return VoxelSlice.icy(hit as Color, z)
	var c := rule_color_raw(biome, float(roundi(alt)), float(roundi(slope)))
	_rule_mutex.lock()
	if _rule_cache.size() >= RULE_CACHE_MAX:
		_rule_cache.clear()
	_rule_cache[key] = c
	_rule_mutex.unlock()
	return VoxelSlice.icy(c, z)

const RULE_CACHE_MAX := 65536
static var _rule_cache: Dictionary = {}
static var _rule_mutex := Mutex.new()

## `rule_color` before the polar whitening, uncached.
static func rule_color_raw(biome: String, alt: float, slope: float) -> Color:
	var t := TerrainWeights.table()
	var w := TerrainWeights.weights(t, { biome: 1.0 }, slope, alt, INF)
	var c := Color(0.0, 0.0, 0.0, 1.0)
	for layer in w:
		var lc := layer_color(t, int(layer))
		var f := float(w[layer])
		c.r += lc.r * f
		c.g += lc.g * f
		c.b += lc.b * f
	return c

## The biome under (x, z): the recorded chunk's where `snap` holds one, else the generator's; `cache` is
## the caller's `{ chunk: biome }` so a build asks once per chunk.
static func biome_at(x: float, z: float, snap: Dictionary, cache: Dictionary) -> String:
	var c := Vector2i(floori(x / CHUNK_METERS), floori(z / CHUNK_METERS))
	if not cache.has(c):
		var rec: Dictionary = snap.get(TerrainSlice.wrap_chunk(c), {})
		cache[c] = str(rec["b"]) if not rec.is_empty() else TerrainSlice.generated_biome_for_chunk(c)
	return cache[c]

var height_at: Callable
var snap: Dictionary
var sea: float
var cache := {}
var _colors := {}   ## { Vector2(x, z): Color } — quads share corners, so each vertex is read and painted once

func _init(h: Callable, s: Dictionary, sea_level: float) -> void:
	height_at = h
	snap = s
	sea = sea_level

## Paint (x, z), where the ground is `h`, with a `slope` (degrees) the caller already knows (a fill patch reads
## it off its own height lattice); `color` then returns it without reading the ground again.
func prime(x: float, z: float, h: float, slope: float) -> void:
	_colors[Vector2(x, z)] = rule_color(biome_at(x, z, snap, cache), h - sea, slope if h > sea else 0.0, z)

## The colour at (x, z) where the ground is `h`.
func color(x: float, z: float, h: float) -> Color:
	var key := Vector2(x, z)
	if _colors.has(key):
		return _colors[key]
	var slope := 0.0
	if h > sea:
		slope = slope_deg(h, float(height_at.call(x + SLOPE_STEP, z)), float(height_at.call(x, z + SLOPE_STEP)))
	var c := rule_color(biome_at(x, z, snap, cache), h - sea, slope, z)
	_colors[key] = c
	return c
