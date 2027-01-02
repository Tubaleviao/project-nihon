extends Node
## Creature AI — per-frame state machine driver for all live creature instances.
##
## Reads instance data from creature_slice and moves bodies toward their
## patrol/chase targets using kinematic stepping (direct vector math; no
## NavigationAgent3D scene-tree dependency required for this prototype).
##
## Per-creature alert/attack radii and flee threshold are read from
## GameData.CREATURES so the fabric is the single source of truth.
##
## State machine per creature:
##   idle        — patrol waypoints around spawn position
##   alert       — face player; aggro if player enters attackRadius
##   aggressive  — chase + attack cycle every ATTACK_INTERVAL seconds
##   fleeing     — run away from player until safe distance or dead
##   dead        — static; CreatureSlice handles respawn
##   respawning  — CreatureSlice brings instance back to idle
##   tamed       — a companion (Phase 35): never aggros, follows its owner
##
## Plug contract (GameBus signals consumed / emitted):
##   IN  : creature_died(entity_id, position, killer_id)
##         creature_respawned(instance_id, creature_id)
##         player_damaged(damage, attacker_id, target_id) — ignored (bus parity)
##   OUT : creature_alert(instance_id)
##         creature_aggressive(instance_id)
##         creature_fleeing(instance_id)
##         combat_round_requested(attacker_id, defender_id)
##
## Public API:
##   get_state(instance_id) -> String
##   force_state(instance_id, state)   -- test helper
##   on_companion_tamed(instance_id, player_id)  -- Phase 35: enter the tamed state

const WorldPos := preload("res://src/terrain/world_pos.gd")
const TickProbe := preload("res://src/core/tick_probe.gd")
## Seconds between creature melee strikes while aggressive.
const ATTACK_INTERVAL  := 1.5
## Patrol waypoint spread around the spawn origin.
const PATROL_RADIUS    := 6.0
## Patrol waypoint reached tolerance.
const PATROL_TOLERANCE := 1.2
## Movement speeds (m/s).
const SPEED_IDLE       := 1.2
const SPEED_ALERT      := 0.0   # alert = stationary, watching
const SPEED_AGGRESSIVE := 3.5
const SPEED_FLEE       := 4.5
## Companion (Phase 35): a tamed creature keeps pace with its owner and stops
## short of them instead of climbing inside the player's body.
const SPEED_COMPANION  := 4.0
const HusbandryRules := preload("res://src/creature/husbandry_rules.gd")
const COMPANION_FOLLOW_STOP := 2.0
## AI state name for a tamed companion.
const STATE_TAMED := "tamed"

## Group coordination (pack/herd) — fabric `groupBehavior` enum values (Phase 30).
##   0 NONE — solitary; no cross-creature coordination
##   1 PACK — members share alert/aggressive (predators coordinate an attack)
##   2 HERD — members share flee (prey stampede together)
const GROUP_NONE := 0
const GROUP_PACK := 1
const GROUP_HERD := 2

## Phase 136 — ground movement. Creatures follow a bounded A* path over the voxel columns
## (`CreaturePath`) and stand on the column top; with no voxel surface wired (isolated tests) they keep
## the straight 3D step.
const CreaturePath := preload("res://src/creature/creature_path.gd")
## A river narrower than this (metres) is forded by a creature that cannot swim (#573); wider rivers and
## every lake still stop it. Rivers run 4–16 m wide (WorldSystem riverWidthMin/Max), so streams near their
## source are crossed and the lower course is not.
const FORD_WIDTH_M := 6.0
## Phase 192 — creature footprints: overlapping bodies are pushed apart once per tick.
const CreatureBody := preload("res://src/creature/creature_body.gd")
const CreatureSlice := preload("res://src/creature/creature_slice.gd")
const ActivityRules := preload("res://src/creature/activity_rules.gd")
## Creatures farther than this from every player skip the push (nobody is there to see them overlap).
const BODY_ACTIVE_RANGE := 96.0
const SeamWrap := preload("res://src/terrain/seam_wrap.gd")
const WorldShape := preload("res://src/terrain/world_shape.gd")
## Path searches the whole population may start in one tick; the rest wait their turn in a FIFO queue.
const PATH_BUDGET_PER_TICK := 8
## Phase 183 — and at most this much main-thread time per tick (µs), past the first search: a wave of
## new creatures asking at once (a chunk ring loading) used to spend 20+ ms on searches in one frame.
const PATH_BUDGET_USEC := 2000
## Phase 183 — the expansion cap of an idle creature's search. A patrol leg is at most `PATROL_RADIUS`
## (12 tiles), so a reachable waypoint is found well inside it; an unreachable one (in the water, up a
## cliff) used to spend the full `CreaturePath` cap, ~10 ms of one frame, on a walk nobody asked for.
const PATROL_MAX_EXPANSIONS := 150
## Phase 183 — one search's wall-clock cap (µs, `CreaturePath` `max_usec`): an unreachable goal inside the
## window (across water) still costs the expansion cap otherwise, ~20 ms of GDScript in one frame.
const PATH_MAX_USEC := 3000
## Phase 183 — searches read column heights through a shared cache (`_cached_surface`): one search asks for
## the same tile up to ~10 times (neighbours and corner checks) and every creature nearby asks for the same
## ground, while a `surface_at_tile` read costs a chunk-key lookup and a voxel column walk. The cache is
## dropped on any block change, chunk load or unload, and at least this often (s), so ground that changes
## without an event (a test's drained lake) is seen within a retry interval.
const SURFACE_CACHE_SECS := 1.0
const SURFACE_CACHE_MAX := 40000   ## tiles kept before the cache is dropped (bounded memory)
## A path is recomputed once its goal tile has moved more than this many tiles (Chebyshev).
const PATH_REPATH_TILES := 2
## Phase 149 — a creature stopped at the end of a partial path (the goal was out of reach) searches again
## after this many seconds, so it does not stand there for good once a way opens.
const PATH_RETRY_SECONDS := 2.0
## How far ahead of itself (metres) a fleeing creature aims.
const FLEE_LEAD := 4.0
## Fabric defaults when a creature resource lacks the Phase 136 fields.
const DEFAULT_MAX_STEP := 0.75
const DEFAULT_PATH_RADIUS := 24
## Phase 183 — AI level of detail. A creature that is idle (patrolling), wild and farther than
## `far_range()` from every player cannot change state this frame, so it is ticked once every
## `FAR_STRIDE` frames, round robin, with the time it missed. Everything else ticks every frame.
const FAR_STRIDE := 4
## Metres past the widest reach a state change needs (1.5 × the largest `alertRadius`): a player moving
## fast closes this before a far creature's next tick.
const FAR_MARGIN := 16.0
## A far creature never steps more than this many seconds at once (a long hitch is not one giant stride).
const FAR_MAX_STEP_SECS := 0.25

## Searches started this tick, the busiest tick seen and the lifetime total (test counters).
var path_searches_this_tick := 0
var path_searches_peak := 0
var path_searches_total := 0
## Instances waiting for a search, oldest first.
var _path_queue: Array = []
var path_budget := PATH_BUDGET_PER_TICK
var path_budget_usec := PATH_BUDGET_USEC
var _path_usec_this_tick := 0

## Per-instance AI state: { "state", "attack_timer", "patrol_target", "spawn_pos" }
var _ai: Dictionary = {}
var _frame := 0   ## Phase 183: frames ticked, for the far round robin
var _next_bucket := 0
var _far_range := -1.0   ## cached `far_range()`, -1 before the first call
var _rules_cache: Dictionary = {}   ## creature id -> `_path_rules` dictionary (fabric data, fixed for a run)
var _surface_cache: Dictionary = {}   ## Vector2i tile -> float height (unknown tiles are never kept)
var _surface_age := 0.0
var _surface_fn := Callable()   ## `_cached_surface`, made once
## Phase 183 — creatures ticked last frame at full rate and at the far rate (probe and tests).
var ticked_full := 0
var ticked_far := 0

## aggressionLevel from fabric drives the idle→next-state branch:
##   0 PASSIVE    — flee immediately when player enters alertRadius
##   1 NEUTRAL    — stop and watch (alert state), then chase if player closes further
##   2 AGGRESSIVE — chase immediately, no alert pause
##   3 TERRITORIAL — like AGGRESSIVE but alertRadius × 1.5

## References wired by game_root before _ready.
var creature_slice: Node = null
var player_slice:   Node = null
var battle_slice:   Node = null

## Phase 129 — the host's `StatusEffects` and a `() -> float` clock in seconds: an immobilized creature
## neither moves nor attacks, and its attack wind-up restarts when it recovers (a stagger cancels the
## action). Null / invalid: no effects.
var status_effects: RefCounted = null
var now_fn: Callable = Callable()

## Whether the creature `iid` is held by a status effect right now.
func is_held(iid: String) -> bool:
	return status_effects != null and now_fn.is_valid() \
		and status_effects.is_immobilized(iid, float(now_fn.call()))

## Set by game_root (Phase 35): resolves where a companion's owner is, so a tamed
## creature follows instead of patrolling. Left null in isolated tests — a
## companion then simply holds position.
var taming_slice:   Node = null

## Phase 36 — every player the host can place on THIS machine, as
## { target_id: Vector3 }: the local player's body under the id "player" (the
## defender id `combat_round_requested` has always used for it) plus each remote
## peer's last recorded position under its player id. Wired by game_root, which is
## the only place that knows both the networking slice's last-known states and the
## registry's peer → player mapping; unwired (an isolated test, or a client, where
## the local body is all there is) the local player alone is the target set.
var player_targets: Callable = Callable()
## Phase 195 — `() -> { target_id: {chunk, local} }`: the same players at their exact positions, so a chase or
## a flight far from the origin is steered from an exact offset, not two float32 world points (#464). Unwired,
## or a target missing from it, falls back to splitting the Vector3 `player_targets` gives.
var player_exact_targets: Callable = Callable()

## Authority mode (Phase 18): creature AI runs on the host only. On a client
## the creature bodies are driven by host state broadcasts, never local AI.
var is_authoritative: bool = true
## Phase 350 — `() -> [{ position, radius }]` of the lit fires a night hunter stays out of (LightWiring).
var fires: Callable = Callable()
var _fires: Array = []   ## `fires`, read once a tick

func _ready() -> void:
	GameBus.creature_died.connect(_on_creature_died)
	GameBus.creature_respawned.connect(_on_creature_respawned)
	GameBus.creature_spawned.connect(_on_creature_spawned)
	GameBus.block_changed.connect(_on_block_changed)
	GameBus.chunk_loaded.connect(_drop_surface_cache.unbind(1))
	GameBus.chunk_unloaded.connect(_drop_surface_cache.unbind(1))

func _process(delta: float) -> void:
	TickProbe.begin("creature_ai")   # Phase 162 — the stress run's per-phase tick cost
	# A tile's surface is read once per tick (see `CreatureSlice.begin_surface_memo`).
	var memo := creature_slice != null and creature_slice.has_method("begin_surface_memo")
	if memo:
		creature_slice.begin_surface_memo()
	_tick_all(delta)
	if memo:
		creature_slice.end_surface_memo()
	TickProbe.end()

var _tick_delta := 0.0

func _tick_all(delta: float) -> void:
	if not is_authoritative:
		return
	_tick_delta = delta
	begin_tick()
	if creature_slice == null:
		return
	var targets := _player_targets()
	if targets.is_empty():
		return
	var exact_targets := _player_exact_targets()   # read once per tick, passed down (no hidden per-tick state)
	# Phase 37 — the cached READ-ONLY view, not `get_all_instances()`: the latter builds
	# a fresh dictionary per instance on every call, and this loop runs once per frame.
	# The view is rebuilt only when the population's membership changes (see
	# CreatureSlice.instances_view), and the records in it are the live ones.
	var instances: Array = creature_slice.instances_view()
	_fires = fires.call() if fires.is_valid() else []
	var near: Array = []
	var far_r := far_range()
	_frame += 1
	ticked_full = 0
	ticked_far = 0
	for inst in instances:
		var iid: String = inst["instance_id"]
		var c_state: String = inst["state"]
		if c_state == "dead" or c_state == "respawning":
			continue
		_ensure_ai_record(iid, inst["position"], CreatureSlice.exact_of_record(inst))
		if _is_companion(iid):
			_tick_companion(iid, inst, delta, exact_targets)
			near.append(inst)
			ticked_full += 1
			continue
		# Phase 36 — the NEAREST of every player, not only the host's own body: a
		# creature used to stand still while a remote peer walked through its
		# territory, because the only position it ever looked at was this machine's.
		var target := _nearest_target(inst["position"], targets)
		var dist := float(target["distance"])
		var ai: Dictionary = _ai[iid]
		if dist > far_r and ai["state"] == "idle" and not is_held(iid):
			# Phase 183 — far and patrolling: its turn comes once every FAR_STRIDE frames.
			var acc: float = float(ai.get("far_dt", 0.0)) + delta
			if (_frame + int(ai["bucket"])) % FAR_STRIDE != 0:
				ai["far_dt"] = acc
			else:
				ai["far_dt"] = 0.0
				_tick_instance(iid, inst, target["position"], minf(acc, FAR_MAX_STEP_SECS), str(target["id"]), exact_targets.get(target["id"], {}))
				ticked_far += 1
		else:
			var missed: float = float(ai.get("far_dt", 0.0))
			ai["far_dt"] = 0.0
			_tick_instance(iid, inst, target["position"], delta + minf(missed, FAR_MAX_STEP_SECS), str(target["id"]), exact_targets.get(target["id"], {}))
			ticked_full += 1
		if dist <= BODY_ACTIVE_RANGE:
			near.append(inst)
	TickProbe.begin("creature_ai:bodies")
	separate_bodies(near, targets)
	TickProbe.end()

## Phase 183 — the distance beyond which an idle creature is ticked at the far rate: 1.5 × the largest
## fabric `alertRadius` (the territorial alert reach, and the safe radius past which a chase gives up)
## plus `FAR_MARGIN`.
func far_range() -> float:
	if _far_range < 0.0:
		var widest := 12.0
		for id in GameData.CREATURES:
			var res: Resource = GameData.CREATURES[id]
			var r: Variant = res.get("alertRadius") if res != null else null
			if r != null:
				widest = maxf(widest, float(r))
		_far_range = widest * 1.5 * ActivityRules.night_aggro_factor() + FAR_MARGIN
	return _far_range

## The player targets on this machine (see `player_targets`).
func _player_targets() -> Dictionary:
	if player_targets.is_valid():
		var provided = player_targets.call()
		if provided is Dictionary:
			return provided
	if player_slice == null:
		return {}
	return { "player": player_slice.get_position() }

## The exact target positions on this machine (see `player_exact_targets`); empty when unwired.
func _player_exact_targets() -> Dictionary:
	if player_exact_targets.is_valid():
		var provided = player_exact_targets.call()
		if provided is Dictionary:
			return provided
	if player_targets.is_valid() or player_slice == null or not player_slice.has_method("get_world_pos"):
		return {}
	return { "player": player_slice.get_world_pos() }

## `target_exact` when the caller has it, else the world-metres `fallback` split (a test, or an unwired provider).
static func _target_exact(target_exact: Dictionary, fallback: Vector3) -> Dictionary:
	if not target_exact.is_empty():
		return target_exact
	return WorldPos.from_world(fallback.x, fallback.y, fallback.z)


## The target nearest to `from`, as { id, position }. A dictionary's iteration order
## is insertion order, so the strict `<` keeps the first target on a tie — which, for
## a tie between the local player and a peer, means the local one, the same
## preference an un-wired slice had.
func _nearest_target(from: Vector3, targets: Dictionary) -> Dictionary:
	var best := {}
	for id in targets:
		var pos: Vector3 = targets[id]
		var d: float = from.distance_to(pos)
		if best.is_empty() or d < float(best["distance"]):
			best = { "id": str(id), "position": pos, "distance": d }
	return best

# ---------------------------------------------------------------------------
# Companion (Phase 35)
# ---------------------------------------------------------------------------

## Called by TamingSlice the moment an instance becomes a player's companion.
## Idempotent, and the state is re-asserted every tick anyway (see _tick_companion)
## so a restore or a respawn cannot leave a companion in a hostile state.
func on_companion_tamed(instance_id: String, _player_id: String) -> void:
	var pos := Vector3.ZERO
	if creature_slice != null:
		pos = creature_slice.get_instance_position(instance_id)
	_ensure_ai_record(instance_id, pos)
	_ai[instance_id]["state"] = STATE_TAMED

## A companion never aggros, never attacks and never patrols: it walks toward its
## owner and stops just short of them. The owner's position comes from TamingSlice,
## which resolves the local player's body or a remote peer's recorded position;
## when neither is knowable the companion holds position rather than guessing.
func _tick_companion(iid: String, inst: Dictionary, delta: float, exact_targets: Dictionary = {}) -> void:
	if _ai[iid]["state"] != STATE_TAMED:
		_transition(iid, STATE_TAMED, inst)
	if inst.has("stay"):   # Phase 352: told to stay, it holds within a small radius of that spot
		var held: Vector3 = WorldPos.to_scene(inst["stay"], Vector2i.ZERO)
		if (inst["position"] as Vector3).distance_to(held) > HusbandryRules.num("stayRadius"):
			_move_instance(iid, inst, held, SPEED_COMPANION, delta, inst["stay"])
		return
	if taming_slice == null or not taming_slice.has_method("companion_target"):
		return
	if creature_slice == null or not creature_slice.has_method("get_tamed_by"):
		return
	var owner_id := str(creature_slice.get_tamed_by(iid))
	if owner_id == "":
		return
	var target = taming_slice.companion_target(owner_id)
	if not (target is Vector3):
		return
	var tgt: Vector3 = target
	var pos: Vector3 = inst["position"]
	if pos.distance_to(tgt) <= COMPANION_FOLLOW_STOP:
		return
	_move_instance(iid, inst, tgt, SPEED_COMPANION, delta, _owner_exact(owner_id, tgt, exact_targets))

## The exact position of a companion's owner: the entry for `owner_id`, else the exact target standing where
## `tgt` (the owner's world metres) is, else empty (split from `tgt`).
static func _owner_exact(owner_id: String, tgt: Vector3, exact_targets: Dictionary) -> Dictionary:
	var by_id: Variant = exact_targets.get(owner_id)
	if by_id is Dictionary and not (by_id as Dictionary).is_empty():
		return by_id
	for tid in exact_targets:
		if WorldPos.to_scene(exact_targets[tid], Vector2i.ZERO).distance_to(tgt) < 0.01:
			return exact_targets[tid]
	return {}

## Whether an instance is somebody's companion (CreatureSlice owns the binding).
func _is_companion(iid: String) -> bool:
	if creature_slice == null or not creature_slice.has_method("is_tamed"):
		return false
	return bool(creature_slice.is_tamed(iid))

# ---------------------------------------------------------------------------
# Per-instance tick
# ---------------------------------------------------------------------------

## `target_id` is the identity of the player `player_pos` belongs to: "player" for
## this machine's own (the defender id the bus has always carried for it), or a
## remote peer's player id (Phase 36). It defaults to "player" so a caller that only
## has a position — every isolated test — keeps the single-player behaviour.
func _tick_instance(iid: String, inst: Dictionary, player_pos: Vector3, delta: float, target_id: String = "player", target_exact: Dictionary = {}) -> void:
	var ai: Dictionary     = _ai[iid]
	var pos: Vector3       = inst["position"]
	var ai_state: String   = ai["state"]
	if is_held(iid):
		ai["attack_timer"] = 0.0
		return
	var dist: float        = pos.distance_to(player_pos)
	# Read combat HP from battle_slice so the flee threshold reflects actual damage
	# taken; inst["hp"] is only written at spawn/death and stays at max during combat.
	var _combat_hp: float = battle_slice.get_hp(iid) if battle_slice != null else -1.0
	var hp: float = _combat_hp if _combat_hp >= 0.0 else inst["hp"]
	var res: Resource      = GameData.CREATURES.get(inst["creature_id"], null)
	var max_hp: float      = float(res.get("baseHp")) if res else 100.0
	# Per-creature AI parameters from the fabric (GameData.CREATURES).
	# aggressionLevel: 0=PASSIVE, 1=NEUTRAL, 2=AGGRESSIVE, 3=TERRITORIAL
	var aggression: int    = int(res.get("aggressionLevel")) if res else 1
	var alert_r: float     = float(res.get("alertRadius")) if res else 12.0
	var attack_r: float    = float(res.get("attackRadius")) if res else 3.0
	var flee_thr: float    = float(res.get("fleeThreshold")) if res else 0.20
	# TERRITORIAL creatures claim a wider alert area than their base alertRadius.
	# safe_r is always alertRadius * 1.5, computed before the territorial scaling
	# so it doesn't compound to alertRadius * 2.25.
	var safe_r: float      = float(res.get("alertRadius")) * 1.5 if res else alert_r * 1.5
	if aggression == 3:
		alert_r *= 1.5
	if creature_slice != null and "hours" in creature_slice:
		alert_r *= creature_slice.hours.aggro_factor(inst)   # Phase 348: a nocturnal hunter at night
		safe_r = maxf(safe_r, alert_r)
		if inst.get("retiring", false) and ai_state != "aggressive":   # hours over: to cover, until despawned out of sight
			if ai_state != "fleeing":
				_transition(iid, "fleeing", inst)
			_flee(iid, inst, player_pos, delta, target_exact)
			return
	if not _fires.is_empty() and ActivityRules.activity_of(res) == ActivityRules.NOCTURNAL:
		for fire: Dictionary in _fires:   # Phase 350: out of the firelight, before anything else
			var at: Vector3 = fire["position"]
			if Vector2(pos.x - at.x, pos.z - at.z).length() < float(fire["radius"]):
				_transition(iid, "fleeing", inst)
				_flee(iid, inst, at, delta)
				return

	match ai_state:
		"idle":
			if dist <= alert_r:
				match aggression:
					0: # PASSIVE — flee immediately, never attack
						_transition(iid, "fleeing", inst)
					1: # NEUTRAL — pause and watch before committing
						_transition(iid, "alert", inst)
					2, 3: # AGGRESSIVE / TERRITORIAL — attack without warning
						_transition(iid, "aggressive", inst)
				return
			_patrol(iid, inst, delta)

		"alert":
			if dist <= attack_r:
				_transition(iid, "aggressive", inst)
				return
			if dist > alert_r:
				_transition(iid, "idle", inst)
				return

		"aggressive":
			if flee_thr > 0.0 and hp / max_hp < flee_thr:
				_transition(iid, "fleeing", inst)
				return
			if dist > safe_r:
				_transition(iid, "idle", inst)
				return
			_chase(iid, inst, player_pos, delta, target_exact)
			ai["attack_timer"] += delta
			if ai["attack_timer"] >= ATTACK_INTERVAL:
				ai["attack_timer"] = 0.0
				if dist <= attack_r:
					# Phase 37 — the round is routed by the TARGET the creature engaged,
					# remote peers included. Phase 36 chased a peer but opened no round
					# against it ("damage to a peer belongs to that peer's own client"),
					# which left a creature that had closed on a remote player swinging at
					# nothing at all. The id the round carries is the one the battle slice
					# routes on: the literal "player" for this machine's own body, or the
					# peer's player id, which the host forwards to that peer's own client as
					# a damage event (see CombatWiring._on_player_damaged) — the machine that
					# simulates that body is the one that applies the hit, because the host
					# holds no verifiable HP for a peer (PlayerRegistry.record_hp).
					GameBus.combat_round_requested.emit(iid, target_id)

		"fleeing":
			if hp <= 0.0:
				_transition(iid, "dead", inst)
				return
			if dist > safe_r:
				_transition(iid, "idle", inst)
				return
			_flee(iid, inst, player_pos, delta, target_exact)

# ---------------------------------------------------------------------------
# Movement helpers
# ---------------------------------------------------------------------------

func _patrol(iid: String, inst: Dictionary, delta: float) -> void:
	var ai: Dictionary = _ai[iid]
	var pos: Vector3   = inst["position"]
	var target: Vector3 = ai["patrol_target"]

	if pos.distance_to(target) < PATROL_TOLERANCE:
		_new_patrol_target(ai)
		# The goal just reached is still this tick's heading.
	# #531 — the heading is the exact offset to the waypoint (spawn's exact position plus the small waypoint
	# offset) when the record carries it for this very target; a target set by hand falls back to a split.
	var goal: Dictionary = {}
	if ai.get("patrol_exact_for") == target:
		goal = ai["patrol_exact"]
	_move_instance(iid, inst, target, SPEED_IDLE, delta, goal)

## Pick a new patrol waypoint around the spawn point, keeping its exact form beside the world-metres one.
func _new_patrol_target(ai: Dictionary) -> void:
	var off := _random_offset()
	var origin: Vector3 = ai["spawn_pos"]
	ai["patrol_target"] = origin + off
	var spawn_exact: Dictionary = ai.get("spawn_exact", {})
	if spawn_exact.is_empty():
		ai.erase("patrol_exact_for")
		return
	ai["patrol_exact_for"] = ai["patrol_target"]
	ai["patrol_exact"] = WorldPos.normalized({"chunk": spawn_exact["chunk"], "local": (spawn_exact["local"] as Vector3) + off})

func _chase(iid: String, inst: Dictionary, player_pos: Vector3, delta: float, target_exact: Dictionary = {}) -> void:
	# Phase 192 — a chaser stops when its body meets the player's instead of walking into it.
	# Phase 195 — measured on the exact offset, as the step is.
	var goal := _target_exact(target_exact, player_pos)
	var gap := WorldPos.offset_between(CreatureSlice.exact_of_record(inst), goal)
	var reach := CreatureBody.radius_of(str(inst["creature_id"])) + CreatureBody.PLAYER_RADIUS
	if Vector2(gap.x, gap.z).length() <= reach:
		return
	_move_instance(iid, inst, player_pos, SPEED_AGGRESSIVE, delta, goal)

## Phase 195 — the way out is the exact offset from the player, and the point fled to is the creature's own
## exact position plus `FLEE_LEAD` that way (#464): two float32 world points far out are a metre apart.
func _flee(iid: String, inst: Dictionary, player_pos: Vector3, delta: float, target_exact: Dictionary = {}) -> void:
	var here := CreatureSlice.exact_of_record(inst)
	var away: Vector3 = -WorldPos.offset_between(here, _target_exact(target_exact, player_pos)).normalized()
	var goal := WorldPos.normalized({"chunk": here["chunk"], "local": (here["local"] as Vector3) + away * FLEE_LEAD})
	_move_instance(iid, inst, WorldPos.to_scene(goal, Vector2i.ZERO), SPEED_FLEE, delta, goal)

## `target_exact` is the exact form of `target` when the caller has it (a chase or a flight); empty, it is
## split from the world-metres `target` (a patrol waypoint or a companion's owner, both near the creature).
func _move_instance(iid: String, inst: Dictionary, target: Vector3, speed: float, delta: float, target_exact: Dictionary = {}) -> void:
	if creature_slice.has_method("has_surface") and creature_slice.has_surface():
		_walk_path(iid, inst, target, speed, delta, target_exact)
		return
	_step_toward(inst, iid, target, speed, delta, target_exact)

## The straight step toward `target` (3D when there is no surface to snap to). Phase 195 — the heading is the
## exact offset from the creature's `{chunk, local}` to the target's (#464), so it is the same at chunk
## 312,500 as at the origin.
func _step_toward(inst: Dictionary, iid: String, target: Vector3, speed: float, delta: float, target_exact: Dictionary = {}) -> void:
	var goal: Dictionary = target_exact if not target_exact.is_empty() else WorldPos.from_world(target.x, target.y, target.z)
	var dir: Vector3 = WorldPos.offset_between(CreatureSlice.exact_of_record(inst), goal)
	if dir.length_squared() < 0.001:
		return
	dir = dir.normalized()
	# Phase 171 — the step is a metre-sized delta added to the exact position, so it is the same size
	# at x = 2e7 as at the origin (a float32 `pos + step` would round to the 2 m grid there).
	creature_slice.move_instance(iid, dir * speed * delta)

# ---------------------------------------------------------------------------
# Body contact (Phase 192)
# ---------------------------------------------------------------------------

## Push overlapping bodies apart: each pair of live creatures in `insts` splits its overlap, and a
## creature standing in a player is moved out of them (a player is never moved by a creature). A push
## that would carry a ground creature up or down a ledge taller than it can step is dropped, so a crowd
## against a cliff does not climb it.
func separate_bodies(insts: Array, targets: Dictionary) -> void:
	if insts.is_empty():
		return
	var by_id := {}
	for inst in insts:
		by_id[inst["instance_id"]] = inst
	var shoves := {}
	for inst in insts:
		var iid: String = inst["instance_id"]
		var pos: Vector3 = inst["position"]
		var exact := CreatureSlice.exact_of_record(inst)
		var chunk: Vector2i = exact["chunk"]
		var local: Vector3 = exact["local"]
		var r := CreatureBody.radius_of(str(inst["creature_id"]))
		for nid in creature_slice.creatures_in_radius(exact, r + CreatureBody.MAX_RADIUS):
			# Each pair once (the lower id leads), and only with live neighbours in range.
			if str(nid) <= iid or not by_id.has(nid):
				continue
			var other: Dictionary = by_id[nid]
			# Phase 195 — the pair is pushed on its exact offset (the neighbour placed relative to this body),
			# not on two float32 world points a metre apart far from the origin. Inlined (this runs per pair
			# per frame): the local difference, plus the integer chunk step only when they straddle an edge.
			var there := CreatureSlice.exact_of_record(other)
			var oc: Vector2i = there["chunk"]
			var gap: Vector3 = (there["local"] as Vector3) - local
			if oc != chunk:
				gap = WorldPos.offset_between(exact, there)
			var push := CreatureBody.pair_push(pos, r, pos + gap,
					CreatureBody.radius_of(str(other["creature_id"])), iid + "|" + str(nid))
			if push == Vector3.ZERO:
				continue
			shoves[iid] = (shoves.get(iid, Vector3.ZERO) as Vector3) + push * 0.5
			shoves[nid] = (shoves.get(nid, Vector3.ZERO) as Vector3) - push * 0.5
		for tid in targets:
			var out := CreatureBody.push_out(pos, r, targets[tid], CreatureBody.PLAYER_RADIUS, iid + "|" + str(tid))
			if out != Vector3.ZERO:
				shoves[iid] = (shoves.get(iid, Vector3.ZERO) as Vector3) + out
	for iid in shoves:
		_shove(iid, (shoves[iid] as Vector3).limit_length(CreatureBody.MAX_SHOVE))

## Move `iid` by a contact push, unless it would step a ground creature over a ledge it cannot climb.
func _shove(iid: String, push: Vector3) -> void:
	if push.length_squared() < 1e-8:
		return
	var ground: bool = not creature_slice.has_method("movement_of") or creature_slice.movement_of(iid) == creature_slice.MOVE_GROUND
	if ground and creature_slice.has_method("has_surface") and creature_slice.has_surface():
		var pos: Vector3 = creature_slice.get_instance_position(iid)
		var here: Vector2i = creature_slice.tile_of(pos)
		var there: Vector2i = creature_slice.tile_of(pos + push)
		if there != here:
			var lap := _lap_tiles()
			var h_here: float = creature_slice.surface_at_tile(here)
			var h_there: float = creature_slice.surface_at_tile(_canon(there, lap))
			if is_nan(h_there) or absf(h_there - h_here) > float(_path_rules(iid)["max_step"]):
				return
	creature_slice.move_instance(iid, push)

# ---------------------------------------------------------------------------
# Path following (Phase 136)
# ---------------------------------------------------------------------------

## Start a tick: the search budget refills and queued searches run oldest first.
func begin_tick() -> void:
	_surface_age += _tick_delta
	if _surface_age >= SURFACE_CACHE_SECS or _surface_cache.size() > SURFACE_CACHE_MAX:
		_drop_surface_cache()
	path_searches_this_tick = 0
	_path_usec_this_tick = 0
	_service_path_queue()

func _lap_tiles() -> int:
	return creature_slice.lap_tiles() if creature_slice.has_method("lap_tiles") else 0

## The search rules of `iid`'s creature type (cached per type: they are fabric data and the world's lap).
## Callers read the dictionary and never write it.
func _path_rules(iid: String) -> Dictionary:
	var cid: String = str(creature_slice.get_instance_creature_id(iid))
	var cached: Variant = _rules_cache.get(cid)
	if cached != null:
		return cached
	var rules := _path_rules_of(cid)
	_rules_cache[cid] = rules
	return rules

## `_path_rules` with the idle expansion cap (cached per type the same way).
func _patrol_rules(iid: String) -> Dictionary:
	var cid: String = "patrol:" + str(creature_slice.get_instance_creature_id(iid))
	var cached: Variant = _rules_cache.get(cid)
	if cached != null:
		return cached
	var rules := _path_rules(iid).duplicate()
	rules["max_expansions"] = PATROL_MAX_EXPANSIONS
	_rules_cache[cid] = rules
	return rules

func _path_rules_of(cid: String) -> Dictionary:
	var res: Resource = GameData.CREATURES.get(cid, null)
	var rules := {
		"max_step": DEFAULT_MAX_STEP, "can_swim": false, "radius": DEFAULT_PATH_RADIUS,
		"sea_level": WorldShape.sea_level(), "lap_tiles": _lap_tiles(), "max_usec": PATH_MAX_USEC,
	}
	if creature_slice != null and creature_slice.has_method("fresh_water_width"):
		rules["fresh_water"] = Callable(creature_slice, "fresh_water_width")
		rules["ford_width_m"] = FORD_WIDTH_M
	if res != null:
		var step: Variant = res.get("maxStepMetres")
		var swim: Variant = res.get("canSwim")
		var radius: Variant = res.get("pathRadiusTiles")
		if step != null:
			rules["max_step"] = float(step)
		if swim != null:
			rules["can_swim"] = bool(swim)
		if radius != null:
			rules["radius"] = int(radius)
	return rules

## Follow the creature's path to `target`, asking for a new one when it has none for this goal. A creature
## whose own chunk is not loaded stays where it is.
func _walk_path(iid: String, inst: Dictionary, target: Vector3, speed: float, delta: float, target_exact: Dictionary = {}) -> void:
	var pos: Vector3 = inst["position"]
	# Phase 171 — the creature's own tile comes from its exact position (float32 `pos` is on a 2 m grid far out).
	var here: Vector2i = creature_slice.tile_of_pos(creature_slice.get_instance_pos(iid)) \
			if creature_slice.has_method("tile_of_pos") and not creature_slice.get_instance_pos(iid).is_empty() \
			else creature_slice.tile_of(pos)
	if is_nan(creature_slice.surface_at_tile(here)):
		return
	var goal: Vector2i = creature_slice.tile_of_pos(target_exact) if not target_exact.is_empty() and creature_slice.has_method("tile_of_pos") \
			else creature_slice.tile_of(target)
	var ai: Dictionary = _ai[iid]
	var lap := _lap_tiles()
	if here == goal:
		_step_toward(inst, iid, target, speed, delta, target_exact)
		return
	var has_path: bool = ai.has("path_goal") and not ai.get("path_stale", false)
	if has_path:
		var pg: Vector2i = ai["path_goal"]
		var dx := SeamWrap.delta(goal.x, pg.x, lap) if lap > 0 else goal.x - pg.x
		if maxi(absi(dx), absi(goal.y - pg.y)) > PATH_REPATH_TILES:
			_request_path(iid, goal)
	else:
		if ai.get("path_stale", false):
			_clear_path(ai)
		_request_path(iid, goal)
	var path: Array = ai.get("path", [])
	var idx: int = ai.get("path_idx", 0)
	if idx >= path.size():
		# At the end of the path: walk the last stretch only when the goal was reached.
		if bool(ai.get("path_reached", false)):
			_step_toward(inst, iid, target, speed, delta, target_exact)
			return
		if bool(ai.get("path_window", false)):
			# Phase 183 — the path ran to the edge of the search window: plan the next stretch from here.
			_clear_path(ai)
			_request_path(iid, goal)
			return
		ai["path_retry"] = float(ai.get("path_retry", 0.0)) + delta
		if float(ai["path_retry"]) >= PATH_RETRY_SECONDS:
			_clear_path(ai)   # clears the retry timer too
			_request_path(iid, goal)
		return
	var wp: Vector2i = path[idx]
	var dtx: int = SeamWrap.delta(wp.x, here.x, lap) if lap > 0 else wp.x - here.x
	var next_tile := Vector2i(here.x + dtx, wp.y)
	if next_tile != here:
		var rules := _path_rules(iid)
		var h_here: float = creature_slice.surface_at_tile(here)
		var h_next: float = creature_slice.surface_at_tile(_canon(next_tile, lap))
		if is_nan(h_next) or absf(h_next - h_here) > float(rules["max_step"]):
			# The column changed under the path (a block placed or mined): plan again.
			_clear_path(ai)
			_request_path(iid, goal)
			return
	var ts: float = creature_slice.tile_size()
	var cs: int = creature_slice._chunk_size()
	var ctile := Vector2i(here.x + dtx, wp.y)
	var cchunk := Vector2i(floori(float(ctile.x) / cs), floori(float(ctile.y) / cs))
	var center_pos := {"chunk": cchunk, "local": Vector3(
		(float(ctile.x - cchunk.x * cs) + 0.5) * ts, pos.y, (float(ctile.y - cchunk.y * cs) + 0.5) * ts)}
	var from_pos: Dictionary = creature_slice.get_instance_pos(iid)
	var flat: Vector3 = WorldPos.offset_between(from_pos, center_pos)
	flat.y = 0.0
	var step := speed * delta
	if flat.length() <= step:
		# A move, not a snap: the step goes through the newcomer-ground edge check (Phase 261) like any other.
		creature_slice.move_instance(iid, flat)
		ai["path_idx"] = idx + 1
	else:
		creature_slice.move_instance(iid, flat.normalized() * step)

static func _canon(tile: Vector2i, lap: int) -> Vector2i:
	return Vector2i(SeamWrap.wrap_i(tile.x, lap), tile.y) if lap > 0 else tile

## #726: drop an instance's planned path (it was moved by something other than its own walk, e.g. a
## knock-back), so the next tick re-plans from where it now stands.
func forget_path(iid: String) -> void:
	if _ai.has(iid):
		_clear_path(_ai[iid])

func _clear_path(ai: Dictionary) -> void:
	ai.erase("path")
	ai.erase("path_goal")
	ai["path_stale"] = false
	ai["path_idx"] = 0
	ai["path_reached"] = false
	ai["path_window"] = false
	ai["path_retry"] = 0.0

## Queue a search to `goal` for `iid` (once) and run what the budget allows.
func _request_path(iid: String, goal: Vector2i) -> void:
	var ai: Dictionary = _ai[iid]
	ai["path_want"] = goal
	if not ai.get("path_wait", false):
		ai["path_wait"] = true
		_path_queue.append(iid)
	_service_path_queue()

func _service_path_queue() -> void:
	while path_searches_this_tick < path_budget and not _path_queue.is_empty() \
			and (path_searches_this_tick == 0 or _path_usec_this_tick < path_budget_usec):
		var iid: String = _path_queue.pop_front()
		if not _ai.has(iid):
			continue
		var ai: Dictionary = _ai[iid]
		ai["path_wait"] = false
		if not ai.has("path_want") or creature_slice == null or not creature_slice.has_surface():
			continue
		var pos: Vector3 = creature_slice.get_instance_position(iid)
		var from: Vector2i = creature_slice.tile_of(pos)
		var goal: Vector2i = ai["path_want"]
		TickProbe.begin("creature_ai:path_search")
		var t0 := Time.get_ticks_usec()
		var rules := _patrol_rules(iid) if ai["state"] == "idle" else _path_rules(iid)
		if not _surface_fn.is_valid():
			_surface_fn = _cached_surface
		var res := CreaturePath.search(from, goal, rules, _surface_fn)
		_path_usec_this_tick += Time.get_ticks_usec() - t0
		TickProbe.end()
		path_searches_this_tick += 1
		path_searches_total += 1
		path_searches_peak = maxi(path_searches_peak, path_searches_this_tick)
		ai["path"] = res["path"]
		ai["path_idx"] = 0
		ai["path_goal"] = goal
		ai["path_reached"] = bool(res["reached"])
		ai["path_window"] = bool(res.get("window", false))
		ai["path_stale"] = false

## `creature_slice.surface_at_tile` through the shared cache (see `SURFACE_CACHE_SECS`).
func _cached_surface(tile: Vector2i) -> float:
	var h: Variant = _surface_cache.get(tile)
	if h != null:
		return h
	var v: float = creature_slice.surface_at_tile(tile)
	if not is_nan(v):
		_surface_cache[tile] = v
	return v

func _drop_surface_cache() -> void:
	_surface_cache.clear()
	_surface_age = 0.0

## A block changed: any creature whose remaining path crosses that column (or touches it) plans again.
func _on_block_changed(_action: String, position: Vector3, _normal: Vector3, _material: String) -> void:
	_drop_surface_cache()
	if creature_slice == null or not creature_slice.has_method("tile_of"):
		return
	var tile: Vector2i = creature_slice.tile_of(position)
	var lap := _lap_tiles()
	for iid in _ai:
		var ai: Dictionary = _ai[iid]
		var path: Array = ai.get("path", [])
		for i in range(ai.get("path_idx", 0), path.size()):
			var p: Vector2i = path[i]
			var dx: int = SeamWrap.delta(p.x, tile.x, lap) if lap > 0 else p.x - tile.x
			if absi(dx) <= 1 and absi(p.y - tile.y) <= 1:
				ai["path_stale"] = true
				break

# ---------------------------------------------------------------------------
# State transition
# ---------------------------------------------------------------------------

func _transition(iid: String, new_state: String, inst: Dictionary = {}, propagate: bool = true) -> void:
	var old_state: String = _ai[iid]["state"]
	if old_state == new_state:
		return
	_ai[iid]["state"] = new_state
	_ai[iid]["attack_timer"] = 0.0
	match new_state:
		"alert":
			GameBus.creature_alert.emit(iid)
		"aggressive":
			GameBus.creature_aggressive.emit(iid)
		"fleeing":
			GameBus.creature_fleeing.emit(iid)
		"idle":
			# Reset patrol waypoint toward spawn when calming down.
			_new_patrol_target(_ai[iid])
	# Pack/herd threat escalation: when a member enters a threat state, pull
	# nearby same-species members into the same state (non-recursive — see
	# _escalate_neighbor).
	if propagate and not inst.is_empty():
		_propagate_group_state(iid, inst, new_state)

# ---------------------------------------------------------------------------
# Pack / herd coordination (Phase 30)
# ---------------------------------------------------------------------------

## groupBehavior (enum int) for a creature resource; GROUP_NONE when the field
## is absent or the resource is null. Solitary creatures omit the field entirely.
func _group_behavior(res: Resource) -> int:
	if res == null:
		return GROUP_NONE
	var gb: Variant = res.get("groupBehavior")
	return int(gb) if gb != null else GROUP_NONE

## packRadius (metres) for a creature resource; 0.0 when absent or null.
func _pack_radius(res: Resource) -> float:
	if res == null:
		return 0.0
	var pr: Variant = res.get("packRadius")
	return float(pr) if pr != null else 0.0

## Propagate a threat-state transition to nearby same-species members. Only
## escalation spreads (alert/aggressive/fleeing); calm-down (idle) and death are
## per-creature. `pack` shares alert + aggressive; `herd` shares fleeing only.
func _propagate_group_state(iid: String, inst: Dictionary, new_state: String) -> void:
	if new_state != "alert" and new_state != "aggressive" and new_state != "fleeing":
		return
	var res: Resource = GameData.CREATURES.get(inst["creature_id"], null)
	var group_behavior: int = _group_behavior(res)
	if group_behavior == GROUP_NONE:
		return
	var pack_r: float = _pack_radius(res)
	if pack_r <= 0.0:
		return
	# pack shares alert + aggressive; herd shares fleeing only.
	if group_behavior == GROUP_PACK and new_state == "fleeing":
		return
	if group_behavior == GROUP_HERD and new_state != "fleeing":
		return
	var neighbors: Array = creature_slice.creatures_in_radius(CreatureSlice.exact_of_record(inst), pack_r)
	for nid in neighbors:
		if nid == iid:
			continue
		if creature_slice.get_instance_creature_id(nid) != inst["creature_id"]:
			continue
		_escalate_neighbor(nid, new_state)

## Escalate a same-species neighbour toward `new_state` without downgrading it.
## Propagated transitions never re-propagate (propagate=false), so a pack flood
## is bounded and longer chains resolve over subsequent frames as each member
## ticks its own state machine.
func _escalate_neighbor(nid: String, new_state: String) -> void:
	if not _ai.has(nid):
		return
	# A companion is not a pack member any more (Phase 35): a wolf that joined a
	# player must not be dragged into its former pack's alert or flee.
	if _is_companion(nid):
		return
	var cur: String = _ai[nid]["state"]
	if cur == "dead" or cur == "respawning":
		return
	match new_state:
		"fleeing":
			if cur != "fleeing":
				_transition(nid, "fleeing", {}, false)
		"aggressive":
			if cur == "idle" or cur == "alert":
				_transition(nid, "aggressive", {}, false)
		"alert":
			if cur == "idle":
				_transition(nid, "alert", {}, false)

# ---------------------------------------------------------------------------
# Public API (test helper)
# ---------------------------------------------------------------------------

func get_state(instance_id: String) -> String:
	if not _ai.has(instance_id):
		return ""
	return _ai[instance_id]["state"]

func force_state(instance_id: String, state: String) -> void:
	var spawn_pos := Vector3.ZERO
	if creature_slice != null:
		for inst in creature_slice.get_all_instances():
			if inst["instance_id"] == instance_id:
				spawn_pos = inst["position"]
				break
	_ensure_ai_record(instance_id, spawn_pos)
	_ai[instance_id]["state"] = state

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _ensure_ai_record(iid: String, spawn_pos: Vector3, spawn_exact: Dictionary = {}) -> void:
	if not _ai.has(iid):
		_ai[iid] = {
			"state":         "idle",
			"attack_timer":  0.0,
			"spawn_pos":     spawn_pos,
			"spawn_exact":   spawn_exact,
			"patrol_target": spawn_pos,
			"bucket":        _next_bucket,   # Phase 183: its turn in the far round robin
		}
		_new_patrol_target(_ai[iid])
		_next_bucket = (_next_bucket + 1) % FAR_STRIDE

func _random_offset() -> Vector3:
	var angle := randf_range(0.0, TAU)
	var r     := randf_range(PATROL_RADIUS * 0.4, PATROL_RADIUS)
	return Vector3(cos(angle) * r, 0.0, sin(angle) * r)


func _on_creature_spawned(instance_id: String, _creature_id: String, position: Vector3) -> void:
	_ensure_ai_record(instance_id, position)

func _on_creature_died(entity_id: String, _position: Vector3, _killer_id: String, _landing: Vector3) -> void:
	if _ai.has(entity_id):
		_ai[entity_id]["state"] = "dead"

func _on_creature_respawned(instance_id: String, _creature_id: String) -> void:
	if _ai.has(instance_id):
		_transition(instance_id, "idle")
