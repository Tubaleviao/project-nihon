extends RefCounted
## Vehicle rules (Phase 234) — pure reads of the fabric's `Vehicles` world system: each vehicle kind's item, seats,
## speeds, draft and durability, the boarding reach, the refusal and label keys, and the water depth rule. No state:
## `VehicleSlice` holds the placed vehicles.

static func data() -> Resource:
	return GameData.WORLD_SYSTEMS.get("Vehicles", null)

static func _vehicles() -> Dictionary:
	var res: Resource = data()
	var v: Variant = res.get("vehicles") if res != null else null
	return v if v is Dictionary else {}

static func _dict(name: String) -> Dictionary:
	var res: Resource = data()
	var v: Variant = res.get(name) if res != null else null
	return v if v is Dictionary else {}

## Every vehicle kind the table names, sorted.
static func kinds() -> Array:
	var out: Array = _vehicles().keys()
	out.sort()
	return out

## One kind's row ({} for an unknown kind).
static func spec(kind: String) -> Dictionary:
	var row: Variant = _vehicles().get(kind, {})
	return row if row is Dictionary else {}

## The vehicle kind the item places, or "" when it is no vehicle item.
static func kind_for_item(item_id: String) -> String:
	if item_id == "":
		return ""
	var all := _vehicles()
	for k: String in all:
		if all[k] is Dictionary and str((all[k] as Dictionary).get("item", "")) == item_id:
			return k
	return ""

static func is_vehicle_item(item_id: String) -> bool:
	return kind_for_item(item_id) != ""

## How close (metres) a player stands to board a vehicle, or to pick one up.
static func board_reach() -> float:
	var res: Resource = data()
	return float(res.get("boardReachMetres")) if res != null else 4.0

## The swimming speed (metres per second) of a player on foot in water.
static func swim_speed() -> float:
	var res: Resource = data()
	return float(res.get("swimSpeed")) if res != null else 2.7

## A refusal code's catalog key ("" for an unknown code).
static func refusal_key(code: String) -> String:
	return str(_dict("refusals").get(code, ""))

## A label name's catalog key ("" for an unknown name).
static func label_key(name: String) -> String:
	return str(_dict("labels").get(name, ""))

## Depth of water (metres) over a point: `level` is the water surface, `natural` the natural ground, `ground_top`
## the ground as it stands now (a dug pit lowers it). Water only lies where the natural ground is below the level;
## anything NaN, or dry, is 0.
static func water_depth(level: float, natural: float, ground_top: float) -> float:
	if is_nan(level) or is_nan(natural) or is_nan(ground_top):
		return 0.0
	if natural >= level:
		return 0.0
	return maxf(0.0, level - ground_top)

## Water depth (metres) under a body at `p` (scene frame of `terrain`): `ground_top` is `(xz, natural) -> float`, the
## ground as it stands now. 0 with no terrain (a rig).
static func depth_under(terrain: Object, p: Vector3, ground_top: Callable) -> float:
	if terrain == null or not terrain.has_method("get_height_at"):
		return 0.0
	var xz := Vector2(p.x, p.z)
	var natural := float(terrain.get_height_at(xz))
	var level := float(preload("res://src/terrain/hydrology.gd").level_for(terrain, p.x, p.z))
	return water_depth(level, natural, float(ground_top.call(xz, natural)))

## Horizontal speed of a body aboard a vehicle: the vehicle's water speed when there is water under it, `on_foot` (its
## own walking or swimming speed) otherwise, so a beached rider walks at the speed the host caps on foot. Pure.
static func aboard_speed(on_foot: float, vehicle_speed: float, over_water: bool) -> float:
	return vehicle_speed if over_water and vehicle_speed > 0.0 else on_foot
