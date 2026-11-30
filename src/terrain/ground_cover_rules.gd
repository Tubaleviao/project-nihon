class_name GroundCoverRules
extends RefCounted
## Phase 247 — the `GroundCover` fabric table (godot/world_systems/groundcover.tres) as the runtime reads it: which plants
## grow on a tile. Placement is a pure function of (seed, tile) and the tile's drawn surface (`site`), so every client
## puts the same tufts in the same places. Client-only: nothing here is synced or saved.
##
## `site` is `{ biome, material, slope_deg, altitude, lod, blocked }`:
##  - `material`: the terrain material the drawn vertex's dominant weight names (rock, snow, sand or the dug-ground
##    material are in no kind's list, so a dig, a fill or a flattened surface grows nothing),
##  - `lod`: "full" or "coarse", the detail of the chunk the tile is drawn in,
##  - `blocked`: a placed block or a mined tile (the cover there is removed).

const TILE_AREA_M2 := 0.25   ## a tile is 0.5 m x 0.5 m
const MAX_PER_TILE := 8

static func _res() -> Resource:
	return GameData.WORLD_SYSTEMS.get("GroundCover", null)

static func kinds() -> Dictionary:
	var r := _res()
	var k: Variant = r.get("kinds") if r != null else null
	return k if k is Dictionary else {}

## A stable value in [0, 1) from (seed, tile, salt): the same on every client and run.
static func unit(world_seed: int, tile: Vector2i, salt: int) -> float:
	var h := hash([world_seed, tile.x, tile.y, salt])
	return float(h & 0xFFFFFF) / 16777216.0

## True when `kind` (a fabric row) grows on `site` at all, before density.
static func grows(kind: Dictionary, site: Dictionary) -> bool:
	if bool(site.get("blocked", false)):
		return false
	if not (kind.get("materials", []) as Array).has(str(site.get("material", ""))):
		return false
	if not (kind.get("biomes", []) as Array).has(str(site.get("biome", ""))):
		return false
	var slope := float(site.get("slope_deg", 90.0))
	if slope < float(kind["slopeMinDegrees"]) or slope > float(kind["slopeMaxDegrees"]):
		return false
	var alt := float(site.get("altitude", -1e9))
	if alt < float(kind["altitudeMinMetres"]) or alt > float(kind["altitudeMaxMetres"]):
		return false
	# Grass only on full-detail chunks, bushes on coarse ones too.
	return str(site.get("lod", "full")) == "full" or str(kind.get("lod", "full")) == "coarse"

## The share of the full density kept at `distance` metres from the camera: 1 at the camera, 0 at `fade_metres`, falling
## smoothly (squared) in between.
static func density_factor(distance: float, fade_metres: float) -> float:
	if fade_metres <= 0.0 or distance >= fade_metres:
		return 0.0
	var t := 1.0 - maxf(distance, 0.0) / fade_metres
	return t * t

## The plants on `tile`: `[{ kind, offset: Vector2 (metres inside the tile), scale, yaw, align }]`, sorted by kind name so
## the result is stable. `distance` and `fade_metres` thin the density with distance from the camera.
static func plants_in_tile(world_seed: int, tile: Vector2i, site: Dictionary, distance: float, fade_metres: float) -> Array:
	var factor := density_factor(distance, fade_metres)
	if factor <= 0.0:
		return []
	return ranked_plants(world_seed, tile, site, kinds(), factor)

## The plants of `tile` at the density share `keep` (0..1), each with a `thr` in [0, 1]: it is drawn while the share
## in effect is at least `thr`, so a plant that shows at a far, thin share still shows when closer (the thinning
## removes plants, it never moves them), and the expected count at share f is f times the full density. `table` is the
## fabric `kinds` (a worker passes its own copy). Pure, so every client puts the same tufts in the same places.
static func ranked_plants(world_seed: int, tile: Vector2i, site: Dictionary, table: Dictionary, keep: float) -> Array:
	var out: Array = []
	if keep <= 0.0:
		return out
	var names: Array = table.keys()
	names.sort()
	for ki in names.size():
		var name := str(names[ki])
		var kind: Dictionary = table[name]
		if not grows(kind, site):
			continue
		var expect := float(kind["density"]) * TILE_AREA_M2
		var salt := (ki + 1) * 1000
		var smin := float(kind["scaleMin"])
		for i in mini(MAX_PER_TILE, ceili(expect)):
			var thr := (float(i) + unit(world_seed, tile, salt + 100 + i)) / expect
			if thr > keep:
				continue
			var s := salt + 1 + i * 4
			out.append({
				"kind": name,
				"thr": minf(thr, 1.0),
				"offset": Vector2(unit(world_seed, tile, s), unit(world_seed, tile, s + 1)) * 0.5,
				"scale": lerpf(smin, float(kind["scaleMax"]), unit(world_seed, tile, s + 2)),
				"yaw": unit(world_seed, tile, s + 3) * TAU,
				"align": bool(kind["alignToNormal"]),
			})
	return out
