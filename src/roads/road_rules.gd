class_name RoadRules
extends RefCounted
## Phase 235 — the `Roads` fabric table (godot/world_systems/roads.tres) as the runtime reads it, and the ONE function
## host and client share to turn the ground under a body into a speed factor.
##
## A road is a tile whose top voxel layer is a road material (`surfaces.<name>.material`), laid by the shovel's `pave`
## work (`RoadLaying`). Off road every factor is 1.0. `road_factor_at` reads only the voxel slice's own run data: the
## host calls it on its own copy (never a client's claim), the client on its copy, so the two agree wherever their
## edits do.

const VoxelConsts := preload("res://src/terrain/voxel_consts.gd")

## The ground op / work name a road is laid with (`shovel_mode`, `WorkHost`, the `block_edit_intent` action).
const OP := "pave"
## A road is never slower than open ground.
const NO_ROAD := 1.0

static func _res() -> Resource:
	return GameData.WORLD_SYSTEMS.get("Roads", null)

## `{ <surface>: row }` ({} when the table is absent).
static func surfaces() -> Dictionary:
	var r := _res()
	var s: Variant = r.get("surfaces") if r != null else null
	return s if s is Dictionary else {}

## The catalog key of a road notice: "noItem", "notGround", "needsShovel" or "laid".
static func key(which: String) -> String:
	var r := _res()
	var k: Variant = r.get("keys") if r != null else null
	return str((k as Dictionary).get(which, "")) if k is Dictionary else ""

## The surface name whose material is `material`, or "" (a natural or placed non-road material).
static func surface_for_material(material: String) -> String:
	if material == "":
		return ""
	var all := surfaces()
	for name: String in all:
		if str((all[name] as Dictionary).get("material", "")) == material:
			return name
	return ""

static func is_road_material(material: String) -> bool:
	return surface_for_material(material) != ""

## The fabric row of the surface made of `material` ({} for a non-road one).
static func row_for_material(material: String) -> Dictionary:
	var n := surface_for_material(material)
	return (surfaces()[n] as Dictionary) if n != "" else {}

## The walking multiplier of a tile whose top layer is `material` (1.0 off road; never below 1).
static func walk_multiplier(material: String) -> float:
	return maxf(float(row_for_material(material).get("walkMultiplier", NO_ROAD)), NO_ROAD)

## The mount multiplier of a tile whose top layer is `material` (1.0 off road; never below 1).
static func mount_multiplier(material: String) -> float:
	return maxf(float(row_for_material(material).get("mountMultiplier", NO_ROAD)), NO_ROAD)

## The road materials, fastest surface first (what a pave spends when the pack holds several).
static func materials_best_first() -> Array:
	var all := surfaces()
	var names: Array = all.keys()
	names.sort_custom(func(a, b): return int((all[a] as Dictionary).get("tier", 0)) > int((all[b] as Dictionary).get("tier", 0)))
	var out: Array = []
	for n in names:
		out.append(str((all[n] as Dictionary).get("material", "")))
	return out

## The material of the top solid run of `slice`'s tile at `xz`, "" when the column is empty or natural. Only a tile with
## edits can hold a road, so an unedited column answers at once without resolving its natural runs.
static func top_material_at(slice: Object, xz: Vector2) -> String:
	if slice == null or not slice.has_method("get_runs_at_tile") or not ("_edits" in slice):
		return ""
	var tile: Vector2i = slice._world_to_tile(xz)
	if not (slice._edits as Dictionary).has(slice._tile_key(tile)):
		return ""
	var runs: Array = slice.get_runs_at_tile(tile)
	return str((runs[-1] as Dictionary).get("material", "")) if not runs.is_empty() else ""

## The speed factor of the road under `xz` for a walker (`mounted` false) or a rider: 1.0 off road. The same function
## on the host (its own voxel data) and on the client (prediction).
static func road_factor_at(slice: Object, xz: Vector2, mounted: bool) -> float:
	var m := top_material_at(slice, xz)
	if m == "":
		return NO_ROAD
	return mount_multiplier(m) if mounted else walk_multiplier(m)
