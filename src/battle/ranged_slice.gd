extends Node
## Phase 343 — bows, on the host. A client says what it does with its bow ("draw", "fire" with a direction,
## "cancel"); everything else is the host's: where the arrow leaves from, whether a bow with wear left is in hand and
## an arrow in the pack, how long it was drawn, the rate, the flight and what it meets. Arrows in the air are capped
## per shooter and in all, and each ends at its bow's range.

const ProjectileRules := preload("res://src/battle/projectile_rules.gd")
const EquipmentRules := preload("res://src/character/equipment_rules.gd")
const GearTiers := preload("res://src/character/gear_tiers.gd")
const SkillTiers := preload("res://src/core/skill_tiers.gd")

## Height above the shooter's feet an arrow leaves from.
const EYE_HEIGHT_M := 1.4
## How much shorter than `drawSeconds` a draw may look to the host (two packets' jitter).
const DRAW_SLACK_SEC := 0.1
## Longest step of the flight; a longer tick is walked in pieces.
const MAX_STEP_SEC := 0.05
## No arrow lives longer than this, whatever its speed.
const MAX_FLIGHT_SEC := 10.0
## A target that moved less than this while the arrow flew counts as standing still.
const STATIONARY_M := 0.25
## Shortest gap between two draws of one player; closer ones are dropped unanswered.
const MIN_DRAW_GAP_SEC := 0.15
## Most draws and last-shot times remembered.
const MAX_TRACKED := 256

## Callables the wiring supplies; a player id is the registry's, "player" never.
var shooter_fn: Callable   # (pid) -> exact position of its feet, {} when it may not shoot now
var pack_fn: Callable      # (pid) -> inventory
var held_fn: Callable      # (pid) -> the item in hand
var bodies_fn: Callable    # (exact origin, range) -> [{ id, feet (offset), radius, height }] of living wild creatures
var solid_fn: Callable     # (exact origin, offset) -> bool
var hit_fn: Callable       # (pid, creature id, damage, outcome)
var tier_fn: Callable      # (pid) -> Archery tier
var wind_fn: Callable      # (exact origin) -> km/h
var now_fn: Callable       # () -> seconds

var _arrows: Array = []
var _draws: Dictionary = {}   # pid -> { at, item }
var _last: Dictionary = {}    # pid -> seconds of its last shot
var _drawn: Dictionary = {}   # pid -> seconds of its last accepted draw
var _next_id := 0

static func rules() -> Dictionary:
	var res: Resource = GameData.WORLD_SYSTEMS.get("Ranged", null)
	var r: Variant = res.get("rules") if res != null else null
	return r if r is Dictionary else {}

static func bow_row(item: String) -> Dictionary:
	var row: Variant = (rules().get("bows", {}) as Dictionary).get(item, null)
	return row if row is Dictionary else {}

func in_flight() -> int:
	return _arrows.size()

func is_drawing(pid: String) -> bool:
	return _draws.has(pid)

## `pid` left: its draw, its clocks and its arrows in the air go. An arrow that landed later would pay its XP to a
## record the registry has already let go of.
func forget(pid: String) -> void:
	_draws.erase(pid)
	_last.erase(pid)
	_drawn.erase(pid)
	for arrow: Dictionary in _arrows.filter(func(a: Dictionary) -> bool: return a["pid"] == pid):
		_arrows.erase(arrow)
		GameBus.projectile_ended.emit({ "id": arrow["id"], "origin": arrow["origin"],
			"at": ProjectileRules.position_at(Vector3.ZERO, arrow["velocity"], arrow["gravity"], arrow["t"]), "hit": "" })

func _now() -> float:
	return float(now_fn.call()) if now_fn.is_valid() else Time.get_ticks_msec() / 1000.0

## Why `pid` may not draw or loose now: "" or a `ranged.refused.*` reason.
func refusal(pid: String) -> String:
	var origin: Variant = shooter_fn.call(pid)
	if not (origin is Dictionary) or (origin as Dictionary).is_empty():
		return "cannot"
	var item := str(held_fn.call(pid))
	if bow_row(item).is_empty():
		return "no_bow"
	var pack: Object = pack_fn.call(pid)
	if pack == null:
		return "cannot"
	if not GearTiers.has_wear_left(pack, item):
		return "broken_bow"
	if int(pack.get_item_count(str(rules().get("ammo", "")))) < 1:
		return "no_arrow"
	return ""

## One intent of `pid`'s. Returns "" or the reason it was refused; a refusal consumes nothing.
func intent(pid: String, action: String, direction: Vector3) -> String:
	if pid == "" or (action != "draw" and action != "fire"):
		_draws.erase(pid)
		return ""
	var why := refusal(pid)
	if why != "":
		_draws.erase(pid)
		return why
	var now := _now()
	var item := str(held_fn.call(pid))
	if action == "draw":
		if _drawn.has(pid) and now - float(_drawn[pid]) < MIN_DRAW_GAP_SEC:
			return "too_soon"
		_bound(_drawn)
		_drawn[pid] = now
		_bound(_draws)
		_draws[pid] = { "at": now, "item": item }
		return ""
	return _fire(pid, item, direction, now)

func _bound(table: Dictionary) -> void:
	if table.size() >= MAX_TRACKED:
		table.erase(table.keys()[0])

func _fire(pid: String, item: String, direction: Vector3, now: float) -> String:
	var all := rules()
	var row := bow_row(item)
	var draw: Dictionary = _draws.get(pid, {})
	_draws.erase(pid)
	if str(draw.get("item", "")) != item or now - float(draw.get("at", now)) < float(row["drawSeconds"]) - DRAW_SLACK_SEC:
		return "not_drawn"
	if _last.has(pid) and now - float(_last[pid]) < float(all["minIntervalSeconds"]):
		return "too_soon"
	var mine := _arrows.filter(func(a: Dictionary) -> bool: return a["pid"] == pid).size()
	if mine >= int(all["maxLivePerShooter"]) or _arrows.size() >= int(all["maxLive"]):
		return "too_many"
	if not direction.is_finite() or direction.length_squared() < 0.25 or direction.length_squared() > 4.0:
		return "bad_aim"
	var pack: Object = pack_fn.call(pid)
	if not pack.consume_items({ str(all["ammo"]): 1 }):
		return "no_arrow"
	pack.use_item(item, "use")
	_bound(_last)
	_last[pid] = now
	var origin: Dictionary = (shooter_fn.call(pid) as Dictionary).duplicate()
	origin["local"] = (origin["local"] as Vector3) + Vector3.UP * EYE_HEIGHT_M
	var tier := str(tier_fn.call(pid))
	var aim: Dictionary = all["aim"]
	var degrees := ProjectileRules.spread_degrees(aim, SkillTiers.rank(tier) >= SkillTiers.rank("apprentice"),
		float(wind_fn.call(origin)) if wind_fn.is_valid() else 0.0)
	var velocity := ProjectileRules.spread(direction.normalized(), degrees, randf(), randf()) * float(row["speedMps"])
	var stood := {}
	for body: Dictionary in bodies_fn.call(origin, float(row["rangeM"])):
		stood[str(body["id"])] = body["feet"]
	_next_id += 1
	var arrow := { "id": _next_id, "pid": pid, "origin": origin, "velocity": velocity, "gravity": float(row["gravityMps2"]),
		"range": float(row["rangeM"]), "travelled": 0.0, "t": 0.0, "stood": stood, "tier": tier,
		"damage": float(EquipmentRules.player_hit(item)["total"]) * float(row["damageMultiplier"]) }
	_arrows.append(arrow)
	GameBus.projectile_spawned.emit(spawn_payload(arrow))
	return ""

static func spawn_payload(arrow: Dictionary) -> Dictionary:
	return { "id": arrow["id"], "by": arrow["pid"], "origin": arrow["origin"], "velocity": arrow["velocity"],
		"gravity": arrow["gravity"], "range": arrow["range"] }

func _process(delta: float) -> void:
	tick(delta)

## Fly every arrow `delta` seconds further.
func tick(delta: float) -> void:
	var left := minf(delta, 0.5)
	while left > 0.0 and not _arrows.is_empty():
		var step := minf(left, MAX_STEP_SEC)
		left -= step
		for arrow: Dictionary in _arrows.duplicate():
			_step(arrow, step)

func _step(arrow: Dictionary, step: float) -> void:
	var from := ProjectileRules.position_at(Vector3.ZERO, arrow["velocity"], arrow["gravity"], arrow["t"])
	arrow["t"] = float(arrow["t"]) + step
	var to := ProjectileRules.position_at(Vector3.ZERO, arrow["velocity"], arrow["gravity"], arrow["t"])
	var length := from.distance_to(to)
	var room: float = float(arrow["range"]) - float(arrow["travelled"])
	var spent := length >= room
	if spent and length > 0.0:
		to = from.lerp(to, room / length)
	arrow["travelled"] = float(arrow["travelled"]) + length
	var origin: Dictionary = arrow["origin"]
	var solid := func(at: Vector3) -> bool: return solid_fn.is_valid() and bool(solid_fn.call(origin, at))
	var met := ProjectileRules.first_hit(from, to, bodies_fn.call(origin, float(arrow["range"])), solid)
	if str(met["kind"]) == "" and not spent and float(arrow["t"]) < MAX_FLIGHT_SEC:
		return
	_arrows.erase(arrow)
	var at := from.lerp(to, clampf(float(met["at"]), 0.0, 1.0))
	GameBus.projectile_ended.emit({ "id": arrow["id"], "origin": origin, "at": at, "hit": str(met["kind"]) })
	if str(met["kind"]) == "creature":
		_land(arrow, str(met["id"]))

func _land(arrow: Dictionary, creature: String) -> void:
	var aim: Dictionary = rules()["aim"]
	var chance := float(aim.get("critChance", 0.0))
	if SkillTiers.rank(str(arrow["tier"])) >= SkillTiers.rank("expert") and (arrow["stood"] as Dictionary).has(creature):
		for body: Dictionary in bodies_fn.call(arrow["origin"], float(arrow["range"])):
			if str(body["id"]) == creature and (body["feet"] as Vector3).distance_to(arrow["stood"][creature]) <= STATIONARY_M:
				chance += float(aim.get("expertStationaryCrit", 0.0))
	var damage := float(arrow["damage"]) * randf_range(0.85, 1.15)
	var critical := randf() < chance
	hit_fn.call(arrow["pid"], creature, damage * (2.0 if critical else 1.0), "critical" if critical else "hit")
