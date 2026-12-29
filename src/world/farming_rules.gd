extends RefCounted
## Farming rules (Phase 338) — pure reads of the fabric's `Crops` world system: what tilling needs, the crop of a seed,
## the growth stage at a world time and what a ripe crop gives. No state: `FarmingSlice` holds the host's spots.

const WorkSkills := preload("res://src/character/work_skills.gd")

static func _field(name: String, fallback: Variant) -> Variant:
	var r: Resource = GameData.WORLD_SYSTEMS.get("Crops", null)
	var v: Variant = r.get(name) if r != null else null
	return fallback if v == null else v

## The work (an Equipment work) tilling needs: `till`.
static func till_work() -> String:
	return str(_field("tillWork", "till"))

static func reach() -> float:
	return float(_field("reach", 4.0))

## Seconds between two farming actions of one player.
static func cooldown() -> float:
	return float(_field("cooldown", 0.5))

## Seconds of work one tilled spot takes.
static func till_seconds() -> float:
	return float(_field("tillSeconds", 1.0))

## Side of one spot in metres (a spot holds one crop).
static func spot_metres() -> float:
	return float(_field("spotMetres", 1.0))

## In-game days an untended spot (bare, or ripe and not harvested) lasts before the ground takes it back.
static func fallow_days() -> float:
	return float(_field("fallowDays", 60.0))

static func max_spots(per_player: bool) -> int:
	return int(_field("spotsPerPlayer" if per_player else "spotsTotal", 64 if per_player else 4096))

static func tillable(material: String) -> bool:
	return (_field("tillable", []) as Array).has(material)

static func crops() -> Dictionary:
	return _field("crops", {}) as Dictionary

static func crop(id: String) -> Dictionary:
	var c: Variant = crops().get(id, {})
	return c if c is Dictionary else {}

## The crop `seed_item` grows into, "" when it is no seed.
static func crop_of_seed(seed_item: String) -> String:
	if seed_item != "":
		for id: String in crops():
			if str(crops()[id]["seed"]) == seed_item:
				return id
	return ""

static func grows_in(id: String, biome: String, material: String) -> bool:
	var c := crop(id)
	return (c.get("biomes", []) as Array).has(biome) and (c.get("soils", []) as Array).has(material)

static func last_stage(id: String) -> int:
	return maxi((crop(id).get("stages", []) as Array).size() - 1, 0)

## The stage of a crop planted at `planted` (in-game days) at the time `now`: one more every `stageDays`, up to ripe.
static func stage_at(id: String, planted: float, now: float) -> int:
	var days := float(crop(id).get("stageDays", 0.0))
	if days <= 0.0:
		return 0
	# The epsilon keeps a stage due exactly now from being lost to a rounded sum.
	return clampi(floori((now - planted) / days + 1e-9), 0, last_stage(id))

static func stage_name(id: String, stage: int) -> String:
	var stages: Array = crop(id).get("stages", [])
	return str(stages[clampi(stage, 0, stages.size() - 1)]) if not stages.is_empty() else ""

static func is_ripe(id: String, stage: int) -> bool:
	return id != "" and stage >= last_stage(id)

## The asset key of a crop's mesh at a stage.
static func mesh_key(id: String, stage: int) -> String:
	return "models/crops/%s_%s.glb.raw" % [id, stage_name(id, stage)]

static func _between(range_v: Variant, roll: float) -> int:
	var a: Array = range_v if range_v is Array and (range_v as Array).size() == 2 else [1, 1]
	return int(a[0]) + mini(floori(roll * (int(a[1]) - int(a[0]) + 1)), int(a[1]) - int(a[0]))

## `{ item: units }` of one ripe crop: the produce raised by `factor` (the Farming tier's yield bonus) and seeds, from
## three rolls in [0, 1).
static func harvest_of(id: String, factor: float, produce_roll: float, bonus_roll: float, seed_roll: float) -> Dictionary:
	var c := crop(id)
	if c.is_empty():
		return {}
	return { str(c["produce"]): WorkSkills.yield_units(_between(c["yield"], produce_roll), factor, bonus_roll),
		str(c["seed"]): _between(c["seeds"], seed_roll) }
