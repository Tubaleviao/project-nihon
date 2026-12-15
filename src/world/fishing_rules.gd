extends RefCounted
## Fishing rules (Phase 322) — pure reads of the fabric's `FishingWaters` world system: which work a cast needs, how
## far it reaches, the wait and the catch table of each water kind, and the roll that turns a table and a Fishing
## tier into a catch. No state: `FishingSlice` holds the host's casts.

const WorkSkills := preload("res://src/character/work_skills.gd")

static func rules() -> Resource:
	return GameData.WORLD_SYSTEMS.get("FishingWaters", null)

static func _field(name: String, fallback: Variant) -> Variant:
	var r := rules()
	var v: Variant = r.get(name) if r != null else null
	return fallback if v == null else v

## The work (an Equipment work) a cast needs: `fish`.
static func rod_work() -> String:
	return str(_field("rodWork", "fish"))

## Metres from the angler to the water a cast may target.
static func reach() -> float:
	return float(_field("reach", 6.0))

## Seconds between two casts of one player.
static func cooldown() -> float:
	return float(_field("cooldown", 1.5))

static func water_kinds() -> Array:
	return _field("waterKinds", []) as Array

## `{ wait: [min, max], catches: [...] }` of a water kind ({} for an unknown one).
static func water(kind: String) -> Dictionary:
	var w: Variant = (_field("waters", {}) as Dictionary).get(kind, {})
	return w if w is Dictionary else {}

## The wait of a cast at `kind` water for `roll` in [0, 1): between the table's min and max seconds (0 for no table).
static func wait_seconds(kind: String, roll: float) -> float:
	var w: Variant = water(kind).get("wait", [])
	if not (w is Array) or (w as Array).size() != 2:
		return 0.0
	var lo := float(w[0])
	return lo + (float(w[1]) - lo) * clampf(roll, 0.0, 0.999999)

## The catch `{ item, qty }` of one cast at `kind` water: a weighted pick of the table by `pick_roll`, the units
## raised by the Fishing tier's yield factor (`WorkSkills.yield_units`, with `bonus_roll`, independent of the quantity's `yield_roll`). `{}` for no table.
static func catch_of(kind: String, tier_factor: float, pick_roll: float, yield_roll: float, bonus_roll: float = 0.5) -> Dictionary:
	var rows: Variant = water(kind).get("catches", [])
	if not (rows is Array) or (rows as Array).is_empty():
		return {}
	var total := 0.0
	for c: Dictionary in rows:
		total += float(c.get("weight", 0))
	if total <= 0.0:
		return {}
	var at := clampf(pick_roll, 0.0, 0.999999) * total
	var chosen: Dictionary = rows[0]
	for c: Dictionary in rows:
		at -= float(c.get("weight", 0))
		if at < 0.0:
			chosen = c
			break
	var q: Array = chosen.get("quantity", [1, 1])
	var base := int(q[0]) + int(floor(float(int(q[1]) - int(q[0]) + 1) * clampf(yield_roll, 0.0, 0.999999)))
	return { "item": str(chosen.get("item", "")), "qty": maxi(1, WorkSkills.yield_units(base, tier_factor, clampf(bonus_roll, 0.0, 0.999999))) }

## The water kind at a point from what the world says there: `width` is `Hydrology.water_width_at` (INF for a lake,
## a finite width for a river, 0 when dry), `ground` the terrain height and `sea` the sea level.
static func kind_from(width: float, ground: float, sea: float) -> String:
	if width > 0.0:
		return "lake" if is_inf(width) else "river"
	return "sea" if ground < sea else ""
