extends Node
## Fishing slice (Phase 322) — the host's casts. A player with a rod in the hand casts at water within reach; after
## a wait the host rolls a catch from the water kind's table and the angler's Fishing tier, puts it in the pack and
## grows Fishing. The client names only an offset (dx, dz) from where it stands: the host reads where the player is,
## checks the water there itself, the rod in the hand, the reach and the rate, and refuses with a code in REASONS
## (`fish.refused.<code>` in the catalog). Moving away or letting go of the rod cancels a cast.

const FishingRules := preload("res://src/world/fishing_rules.gd")
const WorkSkills := preload("res://src/character/work_skills.gd")

const REASONS := ["not_host", "bad_args", "no_player", "no_rod", "far", "no_water", "busy", "rate", "full"]
## A cast is cancelled when its angler moves this far from where they cast.
const MOVE_CANCEL_M := 1.5

## Set by the wiring (host). `registry`: inventories and skill tiers; `position_of(pid) -> Variant` the player's
## float position (Vector3) or null; `water_kind_of(x, z) -> String` the water kind at a point ("" for none).
var registry: Object = null
var is_host: bool = true
var position_of: Callable = Callable()
var water_kind_of: Callable = Callable()
## Test seams: `() -> float` monotonic seconds, and `() -> float` in [0, 1).
var mono_sec: Callable = Callable()
var roll: Callable = Callable()

var _casts: Dictionary = {}
var _last_cast: Dictionary = {}
var _rng := RandomNumberGenerator.new()

func _now() -> float:
	return float(mono_sec.call()) if mono_sec.is_valid() else Time.get_ticks_msec() / 1000.0

func _roll() -> float:
	return float(roll.call()) if roll.is_valid() else _rng.randf()

func _pos_of(pid: String) -> Variant:
	return position_of.call(pid) if position_of.is_valid() else null

func casting(pid: String) -> bool:
	return _casts.has(pid)

## Seconds left of `pid`'s cast (0 for none).
func seconds_left(pid: String) -> float:
	return float((_casts.get(pid, {}) as Dictionary).get("remaining", 0.0))

## Start a cast for `pid` at the offset (`dx`, `dz`) metres from them. Returns "" or a REASONS code.
func cast(pid: String, dx: Variant, dz: Variant) -> String:
	if not is_host:
		return "not_host"
	if not ((dx is float or dx is int) and (dz is float or dz is int)) or not is_finite(float(dx)) or not is_finite(float(dz)):
		return "bad_args"
	if pid == "" or registry == null:
		return "no_player"
	var now := _now()
	if _last_cast.has(pid) and now - float(_last_cast[pid]) < FishingRules.cooldown():
		return "rate"
	_last_cast[pid] = now
	if _casts.has(pid):
		return "busy"
	var here: Variant = _pos_of(pid)
	if not (here is Vector3):
		return "no_player"
	var inv: Object = registry.get_inventory(pid) if registry.has_method("get_inventory") else null
	var rod := str(inv.held_for_work(FishingRules.rod_work())) if inv != null and inv.has_method("held_for_work") else ""
	if rod == "":
		return "no_rod"
	if Vector2(float(dx), float(dz)).length() > FishingRules.reach():
		return "far"
	var p := here as Vector3
	var kind := _kind_along(p, Vector2(float(dx), float(dz)))
	if kind == "" or FishingRules.water(kind).is_empty():
		return "no_water"
	_casts[pid] = { "kind": kind, "remaining": FishingRules.wait_seconds(kind, _roll()), "origin": p, "rod": rod }
	GameBus.fish_cast_started.emit(pid, kind, float(_casts[pid]["remaining"]))
	return ""

## The water kind of the first water cell along the offset from `from`, sampled every metre (the offset's end last);
## "" when there is none. A cast at the shore reaches the nearest water in front of the angler.
func _kind_along(from: Vector3, off: Vector2) -> String:
	if not water_kind_of.is_valid():
		return ""
	var steps := maxi(1, ceili(off.length()))
	for i in range(1, steps + 1):
		var at := off * (float(i) / float(steps))
		var kind := str(water_kind_of.call(from.x + at.x, from.z + at.y))
		if kind != "":
			return kind
	return ""

func cancel(pid: String, reason: String) -> void:
	if _casts.erase(pid):
		GameBus.fish_resolved.emit(pid, "", 0, reason)

func tick(delta: float) -> void:
	for pid: String in _casts.keys():
		var c: Dictionary = _casts[pid]
		var here: Variant = _pos_of(pid)
		if not (here is Vector3) or (here as Vector3).distance_to(c["origin"]) > MOVE_CANCEL_M:
			cancel(pid, "moved")
			continue
		var inv: Object = registry.get_inventory(pid) if registry != null else null
		if inv == null or str(inv.held_for_work(FishingRules.rod_work())) == "":
			cancel(pid, "no_rod")
			continue
		c["remaining"] = float(c["remaining"]) - delta
		if float(c["remaining"]) <= 0.0:
			_land(pid, c, inv)

func _land(pid: String, c: Dictionary, inv: Object) -> void:
	_casts.erase(pid)
	var skill := WorkSkills.bonus_skill(FishingRules.rod_work(), "yield")
	var tier := str(registry.get_skill_tier(pid, skill)) if skill != "" and registry.has_method("get_skill_tier") else ""
	var factor := WorkSkills.bonus_factor(skill, tier) if skill != "" else 1.0
	var got := FishingRules.catch_of(str(c["kind"]), factor, _roll(), _roll())
	if got.is_empty():
		GameBus.fish_resolved.emit(pid, "", 0, "no_water")
		return
	if not inv.add_item(str(got["item"]), int(got["qty"])):
		GameBus.fish_resolved.emit(pid, "", 0, "full")
		return
	WorkSkills.grant(registry, pid, WorkSkills.gather_row("fish"))
	GameBus.fish_resolved.emit(pid, str(got["item"]), int(got["qty"]), "")

func _on_intent(action: String, args: Dictionary, player_id: String) -> void:
	if not is_host or action != "cast":
		return
	var reason := cast(player_id, args.get("dx", null), args.get("dz", null))
	if reason != "":
		GameBus.fish_resolved.emit(player_id, "", 0, reason)

func _ready() -> void:
	_rng.randomize()
	if not GameBus.fish_intent.is_connected(_on_intent):
		GameBus.fish_intent.connect(_on_intent)

func _exit_tree() -> void:
	if GameBus.fish_intent.is_connected(_on_intent):
		GameBus.fish_intent.disconnect(_on_intent)
