extends RefCounted
## Phase 350 — pure reads of the fabric's `Lights` world system, and the arithmetic of burning. A placed light is a
## station record with `until`: the world time (days) it goes out, -1 for one that never does, 0 for one never lit.

const NEVER := -1.0
const UNLIT := 0.0

static func _world() -> Resource:
	return GameData.WORLD_SYSTEMS.get("Lights", null)

static func lights() -> Dictionary:
	var r := _world()
	var v: Variant = r.get("lights") if r != null else null
	return v if v is Dictionary else {}

static func max_fuel_hours() -> float:
	var r := _world()
	var v: Variant = r.get("maxFuelHours") if r != null else null
	return 48.0 if v == null else float(v)

## The light row of station type `type`, {} when the type gives no light.
static func of(type: String) -> Dictionary:
	var row: Variant = lights().get(type, {})
	return row if row is Dictionary else {}

## The light row whose item is `item_id`, {} for none.
static func of_item(item_id: String) -> Dictionary:
	for type: String in lights():
		if str(of(type).get("item", "")) == item_id:
			return of(type)
	return {}

## A torch: it burns in the hand, and a placed one is used up.
static func is_consumable(row: Dictionary) -> bool:
	return bool(row.get("burns", false)) and not bool(row.get("refuel", false))

## In-game hours one `item` gives a light of this row, 0 when it is no fuel of it.
static func hours_of(row: Dictionary, item: String) -> float:
	return float((row.get("fuel", {}) as Dictionary).get(item, 0.0))

## The `until` a light of this row gets when it is placed at world time `now` with `used` days already burnt.
static func placed_until(row: Dictionary, now: float, used: float = 0.0) -> float:
	if not bool(row.get("burns", false)):
		return NEVER
	if bool(row.get("refuel", false)):
		return UNLIT
	return now + maxf(hours_of(row, str(row.get("item", ""))) / 24.0 - used, 0.0)

static func is_lit(until: float, now: float) -> bool:
	return until < 0.0 or now < until

## `until` after `hours` of fuel are added at `now`, or -2 when the fire cannot take them.
static func fuelled(until: float, now: float, hours: float) -> float:
	var left := maxf(until - now, 0.0)
	if left + hours / 24.0 > max_fuel_hours() / 24.0 + 1.0e-6:
		return -2.0
	return now + left + hours / 24.0

## A saved or wired `until`: anything that is no sensible world time reads as unlit.
static func clean_until(v: Variant) -> float:
	if not (v is float or v is int) or not is_finite(float(v)) or float(v) > 1.0e9:
		return UNLIT
	return NEVER if float(v) < 0.0 else float(v)
