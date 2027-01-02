extends RefCounted
## Phase 348 — pure reads of the fabric's `CreatureActivity`: how much an activity (diurnal, nocturnal, crepuscular,
## always) spawns at a sun elevation, and how much farther a nocturnal hunter notices a player at night.

const ALWAYS := "always"
const NOCTURNAL := "nocturnal"
const HUNTER_AGGRESSION := 2   ## AggressionLevel from which a creature is a hunter (aggressive, territorial)

static func _field(name: String, fallback: Variant) -> Variant:
	var r: Resource = GameData.WORLD_SYSTEMS.get("CreatureActivity", null)
	var v: Variant = r.get(name) if r != null else null
	return fallback if v == null else v

static func activity_of(res: Resource) -> String:
	var v: Variant = res.get("activity") if res != null else null
	return ALWAYS if v == null or str(v) == "" else str(v)

## The activity's spawn multiplier with the sun `elevation_deg` above the horizon: piecewise linear over the fabric
## curve, flat past its ends, 1 for an activity with no curve.
static func multiplier(activity: String, elevation_deg: float) -> float:
	var curve: Variant = (_field("curves", {}) as Dictionary).get(activity, null)
	if not (curve is Array) or (curve as Array).is_empty():
		return 1.0
	var pts: Array = curve
	if elevation_deg <= float(pts[0][0]):
		return float(pts[0][1])
	for i in range(1, pts.size()):
		if elevation_deg <= float(pts[i][0]):
			var t := inverse_lerp(float(pts[i - 1][0]), float(pts[i][0]), elevation_deg)
			return lerpf(float(pts[i - 1][1]), float(pts[i][1]), t)
	return float(pts[pts.size() - 1][1])

static func is_night(elevation_deg: float) -> bool:
	return elevation_deg <= float(_field("nightElevation", -6.0))

static func night_aggro_factor() -> float:
	return float(_field("nightAggroFactor", 1.4))

## The alert-radius factor: above 1 only for a nocturnal hunter at night.
static func aggro_factor(activity: String, aggression: int, elevation_deg: float) -> float:
	if activity != NOCTURNAL or aggression < HUNTER_AGGRESSION or not is_night(elevation_deg):
		return 1.0
	return night_aggro_factor()
