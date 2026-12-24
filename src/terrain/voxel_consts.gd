extends RefCounted
const TerrainSlice := preload("res://src/terrain/terrain_slice.gd")
const SeamWrap := preload("res://src/terrain/seam_wrap.gd")

## Numeric constants the voxel slice and its extracted modules share (Phase 154). `VoxelSlice` re-exports each under its old name.
const CHUNK_SIZE  := 64        # the authoritative copy lives in TerrainSlice
const TILE_SIZE   := 0.5       # world units per tile (XZ) — half the former 1.0 size
const STEP_HEIGHT := 0.125     # world units per quantised height step (smooth, walkable — no jumps)
const BEDROCK_DEPTH := -96.0   # cannot mine below this — the world's floor
## Phase 211 — the fabric's `buildCeiling` default (9,400 m); `build_ceiling()` is what placement reads.
const MAX_HEIGHT    := 9400.0
## Phase 398 — the heights an edit read from a save or a packet may name: the world's floor to its ceiling, with room to
## spare. The smooth mesher samples a column over its whole span, so an unchecked height from a damaged file asked for
## a buffer of any size.
const EDIT_MIN_Y := -100.0
const EDIT_MAX_Y := 10000.0
const FALLBACK_TERRAIN_COLOR := Color(0.35, 0.60, 0.28)

## Phase 398 — true when `v` is a number an edit's height can be.
static func edit_height_ok(v: Variant) -> bool:
	return (v is float or v is int) and float(v) >= EDIT_MIN_Y and float(v) <= EDIT_MAX_Y   # false for NAN too

## Tile X wrapped into [-C*CHUNK_SIZE/2, C*CHUNK_SIZE/2) where C is the circumference in chunks.
static func canonical_tile(tile: Vector2i) -> Vector2i:
	var w := TerrainSlice.circumference_chunks() * CHUNK_SIZE
	return Vector2i(SeamWrap.wrap_i(tile.x, w), tile.y)

static func tile_key(tile: Vector2i) -> String:
	# Phase 63: canonical across the seam, so an edit east of it is the edit west of it.
	var t := canonical_tile(tile)
	return "%d,%d" % [t.x, t.y]

## Phase 211 — the build cap: no block may reach above the fabric's `WorldSystem.buildCeiling`.
static func build_ceiling() -> float:
	return TerrainSlice.WorldShape.build_ceiling()

static func voxel_height(raw_height: float) -> float:
	return floor(raw_height / STEP_HEIGHT) * STEP_HEIGHT
