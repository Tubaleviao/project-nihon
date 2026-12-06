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

## How much faster than swimming a vehicle of `kind` moves: waterSpeed / swimSpeed (0 when unknown).
static func speed_factor(kind: String) -> float:
	var swim := swim_speed()
	if swim <= 0.0 or spec(kind).is_empty():
		return 0.0
	return float(spec(kind).get("waterSpeed", 0.0)) / swim

## Depth of water (metres) over a point: `level` is the water surface, `natural` the natural ground, `ground_top`
## the ground as it stands now (a dug pit lowers it). Water only lies where the natural ground is below the level;
## anything NaN, or dry, is 0.
static func water_depth(level: float, natural: float, ground_top: float) -> float:
	if is_nan(level) or is_nan(natural) or is_nan(ground_top):
		return 0.0
	if natural >= level:
		return 0.0
	return maxf(0.0, level - ground_top)
