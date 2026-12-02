extends Node
## Creature slice — spawns and manages creature instances in the world.
## Planned split: suggested, no phase yet: spawn rules to a creature_spawns.gd.
## Stats (baseHp, baseDamage) come exclusively from GameData.CREATURES so the
## fabric is the single source of truth. Only ForestBoar is spawned in the
## playable demo area; the full roster is available via GameData.CREATURES.
##
## Plug contract (GameBus signals consumed / emitted):
##   IN  : creature_died(entity_id, position, killer_id)
##   OUT : creature_spawned(instance_id, creature_id, position)
##
## Public API:
##   nearest_creature(from_pos: Vector3 | {chunk, local}, radius: float) -> String   (instance_id or "")
##   get_instance_creature_id(instance_id: String)      -> String   (fabric key)
##   get_all_instances()                                -> Array[Dictionary]  (a COPY)
##   instances_view()                                   -> Array  (Phase 37: cached,
##                                                        READ-ONLY live records)
##   get_snapshot_creatures()                           -> Array    (Phase 33: + hp, respawn_at)
##   apply_snapshot_creatures(list)                     -> void     (Phase 33)
##   apply_recorded_creature_states(list)               -> void     (Phase 33, host: no new ids)
##   spawn_for_chunk(chunk_pos: Vector2i)               -> void     (Phase 17)
##   despawn_for_chunk(chunk_pos: Vector2i)             -> void     (Phase 17)
##   get_instance_position(instance_id)                 -> Vector3  (Phase 35)
##   mark_tamed(instance_id, player_id)                 -> bool     (Phase 35)
##   is_tamed(instance_id) / get_tamed_by(instance_id)  -> bool / String
##   companions_of(player_id)                           -> Array    (Phase 35)
##   has_defeated_species(creature_id)                  -> bool     (Phase 35, alpha-down gate)
##
## Respawn deadlines are WALL-CLOCK (Phase 33): `respawn_at` is a Unix-epoch
## second from Time.get_unix_time_from_system(), the same convention the market
## listings and tree regrowth use, so a deadline persisted in the world record
## still means what it says after a restart. (It used to be process uptime via
## Time.get_ticks_msec(), which is meaningless in a new process.)
const NewcomerGrounds := preload("res://src/world/newcomer_grounds.gd")
const SpawnFinder := preload("res://src/world/spawn_finder.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")
const Hydrology := preload("res://src/terrain/hydrology.gd")
const Diag := preload("res://src/core/diag.gd")
const TickProbe := preload("res://src/core/tick_probe.gd")

## CHUNK_SIZE and BIOME_KEYS live in TerrainSlice (single source of truth).
## Spawning uses _chunk_biome() which delegates to terrain_slice, so no local
## copy of these constants is needed here.

## Instance record: { "creature_id", "position", "chunk", "state", "hp", "respawn_at", "mi" }.
## `mi` is an opaque MultiMesh instance index, never a live Node3D — a headless
## server keeps the same records with no rendering attached.
const MultimeshPool := preload("res://src/core/multimesh_pool.gd")
const ExactSpatialHash := preload("res://src/core/exact_spatial_hash.gd")
const SpawnRoll      := preload("res://src/world/spawn_roll.gd")
const WorldClock     := preload("res://src/world/world_clock.gd")
const TerrainSlice   := preload("res://src/terrain/terrain_slice.gd")
const SeamWrap       := preload("res://src/terrain/seam_wrap.gd")
const CreatureVisuals := preload("res://src/creature/creature_visuals.gd")
const RemoteMotionRules := preload("res://src/networking/remote_motion_rules.gd")
const CreatureMotion := preload("res://src/creature/creature_motion.gd")

## Global cap on live instances (0 = unbounded). Host-only; see `set_population_cap`.
var _population_cap: int = 0

var _instances: Dictionary = {}

## Phase 49 — chunk -> Array of instance ids spawned there by `_spawn`, so
## `spawn_for_chunk` / `despawn_for_chunk` / the deferred-pack retry touch one chunk's
## creatures instead of scanning every instance. Written only by `_spawn` and
## `despawn_for_chunk`; client-side (`_instances` filled from host broadcasts) never uses it.
var _by_chunk: Dictionary = {}

## Phase 37 — the cached read-only view of `_instances` (see `instances_view`) plus the
## staleness flag that guards it. Only MEMBERSHIP changes invalidate the view; the
## records it holds are the live ones, so a moved or state-changed creature is already
## visible through it.
var _instances_view: Array = []
var _view_stale: bool = true

## Death records for creatures that are NOT currently resident: instance_id →
## { creature_id, respawn_at, position }. A despawn erases the instance (and frees
## its body slot) but the death is the creature's STATE, not scenery: without this,
## walking out of a chunk and back respawned the creature alive, ignoring the
## recorded death entirely. Entries are consumed when the chunk streams again
## (`_spawn` re-applies the death) or dropped once the deadline has passed (it would
## respawn alive anyway). `get_snapshot_creatures()` carries them, so the world
## record holds a death for a chunk that is not in view.
var _dead_state: Dictionary = {}

## Spatial hash over the live population so nearest-creature / neighbour queries
## are O(radius²) cells, not an O(N) scan (Phase 28). Kept in lockstep with
## _instances: insert on spawn, update on move, remove on despawn. Phase 195 — keyed on the exact
## `{chunk, local}` (`inst["pos"]`), so a query far from the origin is not on the float32 metre grid.
var _spatial := ExactSpatialHash.new()

## Shared MultiMesh pool for creature bodies; null when render_visuals is false
## (headless server) so the simulation runs with no visual nodes.
var _pool: Node = null
## Phase 143 — rigged models for creatures near the camera; null when render_visuals is false.
var _visuals: CreatureVisuals = null
## When false (headless server), no pool is built and transform/colour writes
## are no-ops — the same data model drives a bare simulation.
var render_visuals: bool = true

## Set by game_root before the slices enter the tree so creatures can spawn on
## the terrain surface instead of a fixed height.
var terrain_slice: Node = null

## Authority mode (Phase 18). When true (host / single-player), this slice owns
## the creature simulation (spawning, AI, respawn) and broadcasts state deltas.
## When false (client), spawn_for_chunk is a no-op and creature bodies are
## created/updated from host creature_state_changed broadcasts instead.
var is_authoritative: bool = true

var _sync_accum: float = 0.0

## Last broadcast { state, position } per instance, so the sync tick ships only
## changed instances (dirty tracking) instead of the whole population every tick.
var _last_broadcast: Dictionary = {}

## Phase 294 — the creatures' remote motion (client tracks, far-creature hold on the host): `creature_motion.gd`.
var _motion := CreatureMotion.new(self)
## `() -> Dictionary` of player positions (world metres) on the host; unset means every creature counts as near.
var player_positions: Callable = Callable()

func _ready() -> void:
	GameBus.creature_died.connect(_on_creature_died)
	GameBus.creature_state_changed.connect(_on_creature_state_changed)
	if render_visuals:
		_build_pool()
		_build_visuals()

func _process(delta: float) -> void:
	TickProbe.begin("creature_sync")   # Phase 162 — the stress run's per-phase tick cost
	_tick_respawn()
	if not is_authoritative:
		_motion.tick(delta)
	_tick_visuals(delta)
	if is_authoritative:
		_deferred_accum += delta
		if _deferred_accum >= DEFERRED_RETRY_INTERVAL:
			_deferred_accum = 0.0
			_retry_deferred_packs()
		_sync_accum += delta
		if _sync_accum >= delta_interval:
			_sync_accum = 0.0
			_broadcast_creature_states()
	TickProbe.end()

## Phase 135/150 — seconds between creature delta broadcasts. The two-client harness raises it to
## `THROTTLED_SYNC_INTERVAL` under a bandwidth-capped profile: at the full rate wandering creatures alone
## exceed 256 kbit/s per client, so the link would fall ever further behind and no step could converge.
## Deltas still flow, only rarely, so creature sync is exercised on a capped link.
var delta_interval: float = RemoteMotionRules.creature_send_interval_s()
const THROTTLED_SYNC_INTERVAL := 2.0

## Return the instance_id of the nearest live creature within radius, or "".
## Routed through the spatial hash (Phase 28) so the scan is bounded by the
## query footprint, not the total population. TAMED instances are skipped
## (Phase 35): a companion is not a target, so an attack input aimed at the
## nearest creature must not swing at the player's own wolf.
func nearest_creature(from_pos: Variant, radius: float) -> String:
	var from := _exact_of(from_pos)
	var best_id := ""
	var best_dist := radius + 1.0
	for iid in _spatial.query_radius(from, radius):
		var inst: Dictionary = _instances[iid]
		if inst["state"] == "dead":
			continue
		if str(inst.get("tamed_by", "")) != "":
			continue
		var d: float = WorldPos.offset_between(from, inst["pos"]).length()
		if d < best_dist:
			best_dist = d
			best_id = iid
	return best_id

## The nearest living creature within `radius` of `from_pos` that is a tamed companion of `player_id`, "" when none.
func nearest_tamed_by(from_pos: Variant, radius: float, player_id: String) -> String:
	if player_id == "":
		return ""
	var from := _exact_of(from_pos)
	var best_id := ""
	var best_dist := radius + 1.0
	for iid in _spatial.query_radius(from, radius):
		var inst: Dictionary = _instances[iid]
		if inst["state"] == "dead" or str(inst.get("tamed_by", "")) != player_id:
			continue
		var d: float = WorldPos.offset_between(from, inst["pos"]).length()
		if d < best_dist:
			best_dist = d
			best_id = iid
	return best_id

## Instance ids within `radius` of `pos` (any state). The AI's neighbour /
## proximity queries route through the hash via this (Phase 28). Phase 195 — `pos` is an exact
## `{chunk, local}` (what the AI holds) or a world-metres Vector3 (split here, coarse far out).
func creatures_in_radius(pos: Variant, radius: float) -> Array:
	return _spatial.query_radius(_exact_of(pos), radius)

## An exact `{chunk, local}` for a query point given either way.
static func _exact_of(pos: Variant) -> Dictionary:
	if pos is Dictionary:
		return pos
	if not (pos is Vector3):
		push_error("CreatureSlice: a query position must be a {chunk, local} Dictionary or a Vector3, got %s" % type_string(typeof(pos)))
		return WorldPos.from_world(0.0, 0.0, 0.0)
	var v: Vector3 = pos
	return WorldPos.from_world(v.x, v.y, v.z)

## A live record's exact position (`pos`), or its world metres split when a test's record has none.
static func exact_of_record(inst: Dictionary) -> Dictionary:
	var exact: Variant = inst.get("pos")
	if exact is Dictionary and not (exact as Dictionary).is_empty():
		return exact
	var v: Vector3 = inst["position"]
	return WorldPos.from_world(v.x, v.y, v.z)

# ---------------------------------------------------------------------------
# Taming (Phase 35)
# ---------------------------------------------------------------------------

## Bind an instance to its owner. Returns false when the instance is unknown or
## already tamed by somebody else (a companion is not re-tameable — the taming
## slice's cooldown covers the yield case, this covers the companion case).
func mark_tamed(instance_id: String, player_id: String) -> bool:
	if not _instances.has(instance_id) or player_id == "":
		return false
	var cur: String = str(_instances[instance_id].get("tamed_by", ""))
	if cur != "" and cur != player_id:
		return false
	_instances[instance_id]["tamed_by"] = player_id
	return true

func is_tamed(instance_id: String) -> bool:
	return get_tamed_by(instance_id) != ""

## Phase 226 — a deleted character's companions go wild. Returns how many.
func release_tamed_by(player_id: String) -> int:
	var n := 0
	for iid in _instances:
		if player_id != "" and str(_instances[iid].get("tamed_by", "")) == player_id:
			_instances[iid]["tamed_by"] = ""
			n += 1
	return n

## The owner of a tamed instance, or "" when it is wild (or unknown).
func get_tamed_by(instance_id: String) -> String:
	if not _instances.has(instance_id):
		return ""
	return str(_instances[instance_id].get("tamed_by", ""))

## Every instance currently tamed by `player_id`, ordered by instance id so the
## list is stable (it is persisted on the player record).
func companions_of(player_id: String) -> Array:
	var out: Array = []
	if player_id == "":
		return out
	for iid in _instances:
		if str(_instances[iid].get("tamed_by", "")) == player_id:
			out.append(str(iid))
	out.sort()
	return out

## True when an instance of `creature_id` is dead (or held dead) anywhere the
## slice knows about — live population, or a death retained for a chunk that is
## not streamed right now. This is the pack's alpha-down gate for taming: the
## fabric rule is "tame a surviving pup AFTER defeating the alpha wolf", and the
## runtime models a pack as N instances of one creature id, so "the alpha is
## down" is "one of them is dead".
func has_defeated_species(creature_id: String) -> bool:
	if creature_id == "":
		return false
	for iid in _instances:
		var inst: Dictionary = _instances[iid]
		if str(inst.get("creature_id", "")) == creature_id and inst["state"] == "dead":
			return true
	for iid in _dead_state:
		if str(_dead_state[iid].get("creature_id", "")) == creature_id:
			return true
	return false

## Whether a tamed instance of this creature is exempt from respawning — the
## fabric's `tame.suppressRespawn` ("pup does not respawn if tamed"). Read from
## GameData, never hardcoded, so the fabric stays the single source of truth.
func _suppresses_respawn(inst: Dictionary) -> bool:
	if str(inst.get("tamed_by", "")) == "":
		return false
	var res: Resource = GameData.CREATURES.get(str(inst.get("creature_id", "")), null)
	if res == null:
		return false
	var tame = res.get("tame")
	if tame is String and tame != "":
		tame = JSON.parse_string(tame)
	if not (tame is Dictionary):
		return false
	return bool(tame.get("suppressRespawn", false))

## Return the fabric creature key for an instance (e.g. "ForestBoar").
func get_instance_creature_id(instance_id: String) -> String:
	if not _instances.has(instance_id):
		return ""
	return str(_instances[instance_id]["creature_id"])

## The instance's current world position, or Vector3.ZERO when it is unknown.
## Public so per-player interactions (taming, Phase 35) can range-check a target.
func get_instance_position(instance_id: String) -> Vector3:
	if not _instances.has(instance_id):
		return Vector3.ZERO
	return _instances[instance_id]["position"]

## Phase 136 — the voxel columns creatures stand on, and `(chunk: Vector2i) -> bool`, true once a chunk's
## ground is built. Both unwired (isolated tests): there is no surface and creatures keep moving in 3D.
var voxel_slice: Node = null
var chunk_built: Callable = Callable()

## Walk on `voxel`'s columns; `built` is `(chunk: Vector2i) -> bool`, true once a chunk's ground exists.
func use_surface(voxel: Node, built: Callable) -> void:
	voxel_slice = voxel
	chunk_built = built

## Whether creatures have a voxel surface to walk on.
func has_surface() -> bool:
	return voxel_slice != null

## Phase 217 / #573 — how wide the fresh water at the tile's centre is (metres): 0 dry, INF a lake
## (`Hydrology.water_width_at`). A creature's path treats it as water unless it fords it.
func fresh_water_width(tile: Vector2i) -> float:
	var ts := _tile_size()
	return Hydrology.water_width_at(_world_seed(), (float(tile.x) + 0.5) * ts, (float(tile.y) + 0.5) * ts)

## The walkable height (column top) of `tile`, or NAN when there is no surface or the chunk is not loaded.
func surface_at_tile(tile: Vector2i) -> float:
	if voxel_slice == null:
		return NAN
	if chunk_built.is_valid():
		var cs := _chunk_size()
		var chunk := Vector2i(floori(float(tile.x) / float(cs)), floori(float(tile.y) / float(cs)))
		if not bool(chunk_built.call(chunk)):
			return NAN
	var ts := _tile_size()
	return float(voxel_slice.get_voxel_height_at(Vector2((float(tile.x) + 0.5) * ts, (float(tile.y) + 0.5) * ts)))

## Tiles in one lap of the world (the seam), 0 when unwired.
func lap_tiles() -> int:
	return SeamWrap.world_tiles(TerrainSlice.circumference_chunks(), _chunk_size())

## Tile side in metres.
func tile_size() -> float:
	return _tile_size()

## Phase 149 — fabric `movement` enum order (see `MOVEMENT_KINDS` in fabric/world/creatures/shared.js).
const MOVE_GROUND := 0
const MOVE_FLYING := 1
const MOVE_SWIMMING := 2

## How the creature occupies the world (a `MOVE_*` value); ground when unknown.
func movement_of(instance_id: String) -> int:
	var res: Resource = GameData.CREATURES.get(get_instance_creature_id(instance_id), null)
	var kind: Variant = res.get("movement") if res != null else null
	return int(kind) if kind != null else MOVE_GROUND

## Height above the surface the instance holds: the fabric `hoverMetres` of a flyer, 0 for the rest.
func hover_of(instance_id: String) -> float:
	return hover_for_creature(get_instance_creature_id(instance_id))

## `hover_of` for a fabric creature key (a spawn has no instance yet).
static func hover_for_creature(creature_id: String) -> float:
	var res: Resource = GameData.CREATURES.get(creature_id, null)
	if res == null or int(res.get("movement")) != MOVE_FLYING:
		return 0.0
	return maxf(float(res.get("hoverMetres")), 0.0)

## The tile holding a world position.
func tile_of(pos: Vector3) -> Vector2i:
	var ts := _tile_size()
	return Vector2i(floori(pos.x / ts), floori(pos.z / ts))

## An instance's state ("idle", "dead", …), "" when there is no such instance.
func get_instance_state(instance_id: String) -> String:
	return str(_instances[instance_id]["state"]) if _instances.has(instance_id) else ""

## Phase 171 — the exact `{chunk, local}` position of an instance (empty when unknown). `inst["position"]` is
## the world-metres Vector3 derived from it: exact near the origin, float32-coarse far from it.
func get_instance_pos(instance_id: String) -> Dictionary:
	if not _instances.has(instance_id):
		return {}
	return (_instances[instance_id]["pos"] as Dictionary).duplicate()   # a copy: edits must go through set_instance_pos

## Store an exact position on a record and refresh the derived Vector3. Phase 195 — the ONE writer of a
## record's `pos` / `position` (an audit test holds every other line of the slice to it): `position` is the
## read-only world-metres view of `pos`, so nothing can move one without the other.
static func _store_pos(inst: Dictionary, pos: Dictionary) -> void:
	inst["pos"] = pos.duplicate()   # own copy: spawn_exact / _last_broadcast must not alias a record that is edited in place
	inst["position"] = WorldPos.to_scene(pos, Vector2i.ZERO)

## The spawn point's exact position and its derived Vector3, written together (as `_store_pos` does).
static func _store_spawn(inst: Dictionary, pos: Dictionary) -> void:
	inst["spawn_exact"] = pos.duplicate()
	inst["spawn_pos"] = WorldPos.to_scene(pos, Vector2i.ZERO)

## The tile holding an exact position, with no float32 world metre in between.
func tile_of_pos(pos: Dictionary) -> Vector2i:
	var ts := _tile_size()
	var cs := _chunk_size()
	var chunk: Vector2i = pos["chunk"]
	var local: Vector3 = pos["local"]
	return Vector2i(chunk.x * cs + floori(local.x / ts), chunk.y * cs + floori(local.z / ts))

## Move an instance to a new world position, keeping body and record in sync. With a surface the position
## is set on it (a mined pit or a placed block counts), so a mover cannot leave a creature floating.
## A Vector3 is split into `{chunk, local}` here; a mover far from the origin uses `move_instance`.
func set_instance_position(instance_id: String, pos: Vector3) -> void:
	set_instance_pos(instance_id, WorldPos.from_world(pos.x, pos.y, pos.z))

## `set_instance_position` for an exact `{chunk, local}` position; `on_ground` false keeps `pos.y` as given.
func set_instance_pos(instance_id: String, pos: Dictionary, on_ground: bool = true) -> void:
	if not _instances.has(instance_id):
		return
	if voxel_slice != null and on_ground:
		var h := surface_at_tile(tile_of_pos(pos))
		if not is_nan(h):
			var l: Vector3 = pos["local"]
			l.y = h + hover_of(instance_id)   # a flyer keeps its hover band above the surface
			pos = {"chunk": pos["chunk"], "local": l}
	var inst: Dictionary = _instances[instance_id]
	_store_pos(inst, pos)
	_spatial.update(instance_id, inst["pos"])
	_place_box(instance_id, inst["position"])

## Phase 216 — file an instance under the chunk it stands in now. An instance stays indexed under the chunk it
## spawned in (`_by_chunk`, `inst["chunk"]`), so `despawn_for_chunk` drops it when that chunk streams out. A ridden
## mount is carried away from its spawn chunk and would be despawned under its rider (PR #563: about 170 m into
## the playtest bot's ride). Returns whether the index changed.
func rehome_instance(instance_id: String) -> bool:
	if not _instances.has(instance_id):
		return false
	var inst: Dictionary = _instances[instance_id]
	var now: Vector2i = inst["pos"]["chunk"]
	var was: Vector2i = inst["chunk"]
	if now == was:
		return false
	if _by_chunk.has(was):
		var held: Array = _by_chunk[was]
		held.erase(instance_id)
		if held.is_empty():
			_by_chunk.erase(was)
	if not _by_chunk.has(now):
		_by_chunk[now] = []
	(_by_chunk[now] as Array).append(instance_id)
	inst["chunk"] = now
	_invalidate_view()
	return true

## Move an instance by `delta` metres. The offset is added to `local` and carried into the chunk index, so a
## 0.1 m step is 0.1 m at any distance from the origin.
func move_instance(instance_id: String, delta: Vector3) -> void:
	if not _instances.has(instance_id):
		return
	var cur: Dictionary = _instances[instance_id]["pos"]
	if _turned_back_at_ground(instance_id, cur, delta):
		return
	set_instance_pos(instance_id, WorldPos.normalized({"chunk": cur["chunk"], "local": (cur["local"] as Vector3) + delta}))

## Phase 261 — a wild creature whose aggression a newcomer ground does not tolerate turns back at its edge:
## a step from outside to inside is refused (one already inside may leave). A tamed creature is not wild.
func _turned_back_at_ground(instance_id: String, cur: Dictionary, delta: Vector3) -> bool:
	var seed_v := _world_seed()
	var inst0: Dictionary = _instances[instance_id]
	if not safe_starts.is_empty() and str(inst0.get("tamed_by", "")) == "" and _is_hostile(creature_table.get(str(inst0.get("creature_id", "")), null)):
		# Phase 308: a hostile wanderer turns back at the edge of a first spawn's safe radius.
		var mm := WorldPos.CHUNK_METERS
		var lc: Vector3 = cur["local"]
		var fx := float((cur["chunk"] as Vector2i).x) * mm + lc.x
		var fz := float((cur["chunk"] as Vector2i).y) * mm + lc.z
		if not in_safe_start(Vector2(fx, fz)) and in_safe_start(Vector2(fx + delta.x, fz + delta.z)):
			return true
	if not NewcomerGrounds.has_grounds(seed_v):
		return false
	var inst: Dictionary = _instances[instance_id]
	if str(inst.get("tamed_by", "")) != "":
		return false
	var res: Resource = creature_table.get(str(inst.get("creature_id", "")), null)
	if res == null or NewcomerGrounds.aggression_allowed(NewcomerGrounds.LEVELS[clampi(int(res.get("aggressionLevel")), 0, 3)]):
		return false
	var m := WorldPos.CHUNK_METERS
	var local: Vector3 = cur["local"]
	var from_x := float((cur["chunk"] as Vector2i).x) * m + local.x
	var from_z := float((cur["chunk"] as Vector2i).y) * m + local.z
	if NewcomerGrounds.inside(seed_v, from_x, from_z):
		return false
	return NewcomerGrounds.inside(seed_v, from_x + delta.x, from_z + delta.z)

## Return a snapshot of all active instances (for HUD / minimap use).
##
## A COPY, deliberately: every entry is a fresh dictionary. That is what a UI or a
## test wants (nobody can write through it), and it is also why it is NOT the per-frame
## accessor — see `instances_view()`.
## Phase 156 — animate a swing / a flinch on a creature's model (an instance id, or its type). False
## when no model answers (far away, a dedicated server, or a type that keeps its box).
func trigger_attack_animation(id: String) -> bool:
	return _visuals != null and _visuals.trigger_attack(id)

func trigger_hit_animation(id: String, clip: String = "hit") -> bool:
	return _visuals != null and _visuals.trigger_hit(id, clip)

func get_all_instances() -> Array:
	var out: Array = []
	for iid in _instances:
		var inst: Dictionary = _instances[iid]
		out.append({
			"instance_id": iid,
			"creature_id": inst["creature_id"],
			"position":    inst["position"],
			"state":       inst["state"],
			"hp":          inst["hp"],
			"chunk":       inst.get("chunk", Vector2i.ZERO),
			"tamed_by":    str(inst.get("tamed_by", "")),
		})
	return out

## Phase 37 — the cached, READ-ONLY view of the live population, for per-frame
## consumers (CreatureAI).
##
## `get_all_instances()` builds N fresh dictionaries on every call, and the AI called
## it once per frame just to iterate — an allocation per creature per tick, for data
## the slice already holds. The view is the same information without the copies: the
## array holds the slice's OWN instance records (each carries its `instance_id`), so
## it is LIVE — a writer that mutates a record through it mutates the world — and it is
## only rebuilt when the population's MEMBERSHIP changes (spawn / despawn / first
## sight), which is what `_view_stale` tracks. Positions and states change constantly
## and need no rebuild: the records are shared.
##
## READ-ONLY BY CONTRACT: consumers iterate it. Nothing outside this slice may add,
## remove, or re-key an instance through it — membership is this slice's to decide.
func instances_view() -> Array:
	if _view_stale:
		_instances_view = []
		for iid in _instances:
			_instances_view.append(_instances[iid])
		_view_stale = false
	return _instances_view

## Mark the cached view stale. Called from every place `_instances` gains or loses a
## key, so membership changes are visible to the next `instances_view()`.
func _invalidate_view() -> void:
	_view_stale = true

## Serialize the live creature population for the world snapshot (host → client)
## and for the world record (Phase 33). Each entry is
## { instance_id, creature_id, state, position:[x,y,z], hp, respawn_at }.
## `hp` and `respawn_at` are what make a death/respawn round-trip exact: a dead
## instance comes back dead, with the same wall-clock respawn deadline.
##
## Non-resident deaths (`_dead_state` — creatures whose chunk was despawned while
## they were dead) are carried TOO, at the position they will respawn at: the world
## record is the only thing that outlives the process, so a death in a chunk that is
## not in the view window has to be in it or it is lost on the next boot.
func get_snapshot_creatures() -> Array:
	var out: Array = []
	for iid in _instances:
		var inst: Dictionary = _instances[iid]
		out.append({
			"instance_id": iid,
			"creature_id": inst["creature_id"],
			"state":       inst["state"],
			"position":    WorldPos.pos_to_wire(inst["pos"]),
			"hp":          float(inst.get("hp", 0.0)),
			"respawn_at":  float(inst.get("respawn_at", -1.0)),
		})
	for iid in _dead_state:
		if _instances.has(iid):
			continue
		var dead: Dictionary = _dead_state[iid]
		var held := {
			"instance_id": iid,
			"creature_id": str(dead.get("creature_id", "")),
			"state":       "dead",
			"hp":          0.0,
			"respawn_at":  float(dead.get("respawn_at", -1.0)),
		}
		if dead.has("position"):   # a death held from an entry whose position was refused has none (Phase 195)
			held["position"] = dead["position"]
		out.append(held)
	return out

# ---------------------------------------------------------------------------
# Private
# ---------------------------------------------------------------------------

## Spawn this chunk's creature packs: for every creature whose biome matches the chunk's
## biome, a seeded chance roll and density multiplier (`SpawnRoll.pack_size`) decide
## whether a pack arrives and how large it is, and `spawnCount` is the pack's base size —
## NOT a per-chunk count. The pack is placed around ONE deterministic centre. The roll is
## a pure function of (world seed, chunk, creature), so a client recomputes the same
## pack; only the host admits it, and only if the global population cap allows.
## When terrain_slice is not wired (isolated unit tests) there is no world: chunk_biome is
## "" and every creature spawns at its full pack size, whatever its chance.
## Accounts for engaged (aggressive/fleeing) survivors from a previous despawn so that
## a chunk reload never exceeds the pack size.
## Phase 54 — the world clock: a pack's spawn chance is scaled by the season (fabric
## `seasonSpawn`) for the chunk's biome and latitude. Null (an isolated rig) leaves it flat.
var world_clock: RefCounted = null

## The creature spawn-chance multiplier for `chunk_pos` right now (1.0 without a clock).
func season_spawn_multiplier(chunk_pos: Vector2i, chunk_biome: String) -> float:
	if world_clock == null:
		return 1.0
	var w: float = world_clock.warmth_at(TerrainSlice.latitude_of(chunk_pos.y))
	return WorldClock.spawn_multiplier(GameData.BIOMES.get(chunk_biome, null), w)

## The creature table `spawn_for_chunk` walks; a test swaps in a scratch table (`GameData.CREATURES` is const).
var creature_table: Dictionary = GameData.CREATURES

## `spawnChance` / `spawnDensity` of a creature resource (null for a missing field). Static and
## allocation-free: `spawn_for_chunk` asks for each once per species per chunk.
static func spawn_chance_of(res: Resource) -> Variant:
	return res.get("spawnChance")

static func spawn_density_of(res: Resource) -> Variant:
	return res.get("spawnDensity")

## A resource lacking either field warns once per species and spawns without a roll.
func _warn_missing_spawn_fields(creature_id: String, chance: Variant, density: Variant) -> void:
	if (chance == null or density == null) and not _warned_spawn_fields.has(creature_id):
		_warned_spawn_fields[creature_id] = true
		Diag.warn("CreatureSlice: '%s' has no spawnChance/spawnDensity; spawning without a roll" % creature_id)

func spawn_for_chunk(chunk_pos: Vector2i) -> void:
	if not is_authoritative:
		return   # clients receive creatures from host broadcasts
	if terrain_slice != null and terrain_slice.has_method("get_height_at"):
		SpawnFinder.prime_grounds(_world_seed(), terrain_slice.get_height_at)   # Phase 261
	var chunk_biome := _chunk_biome(chunk_pos)
	var biome_keys: Array = _biome_keys()
	# Survivors per species come from this chunk's index alone; the live count the cap is
	# judged against is only worth a table scan when a cap is set.
	var surviving_by_species: Dictionary = {}
	for iid in _by_chunk.get(chunk_pos, []):
		if not _instances.has(iid):
			continue   # index entry outlived its record (a direct table edit)
		var cid: String = str(_instances[iid].get("creature_id"))
		surviving_by_species[cid] = int(surviving_by_species.get(cid, 0)) + 1
	var live: int = live_population() if _population_cap > 0 else 0
	var season_mult: float = season_spawn_multiplier(chunk_pos, chunk_biome)
	var half_chunk := WorldPos.CHUNK_METERS * 0.5
	var in_ground := NewcomerGrounds.inside(_world_seed(), float(chunk_pos.x) * WorldPos.CHUNK_METERS + half_chunk, float(chunk_pos.y) * WorldPos.CHUNK_METERS + half_chunk)
	for creature_id in creature_table:
		var res: Resource = creature_table[creature_id]
		if res == null:
			continue
		var biome_idx: int = int(res.get("biome"))
		var biome_key: String = biome_keys[biome_idx] if biome_idx < biome_keys.size() else biome_keys[0]
		# Phase 261 — inside a newcomer ground only its allowed creatures spawn, whatever the chunk's biome,
		# and they roll a pack every time so the first hunt is never short of one.
		var ground_chunk := in_ground
		if ground_chunk and not NewcomerGrounds.creature_allowed(str(creature_id)):
			continue
		if not ground_chunk and chunk_biome != "" and biome_key != chunk_biome:
			continue
		var pack: int = int(res.get("spawnCount"))
		if chunk_biome != "" and not ground_chunk:
			# A resource lacking the Phase 44 fields keeps spawning (always, no noise)
			# rather than silently vanishing from the world; it warns once.
			var chance: Variant = spawn_chance_of(res)
			var amp: Variant = spawn_density_of(res)
			_warn_missing_spawn_fields(creature_id, chance, amp)
			pack = SpawnRoll.pack_size(_world_seed(), chunk_pos, creature_id, pack,
					1.0 if chance == null else float(chance) * season_mult, 0.0 if amp == null else float(amp))
		if not safe_starts.is_empty() and in_safe_start(Vector2(float(chunk_pos.x) * WorldPos.CHUNK_METERS + half_chunk, float(chunk_pos.y) * WorldPos.CHUNK_METERS + half_chunk)):
			# Phase 308: a reduced density round a first spawn point (a pack may drop to nothing).
			pack = int(floor(float(pack) * float(NewcomerGrounds.rule().get("newcomerSafeDensity", 1.0))))
		pack = mini(pack, MAX_PACK_MEMBERS)
		var to_spawn: int = pack - int(surviving_by_species.get(creature_id, 0))
		if to_spawn <= 0:
			continue
		# World content therefore depends on visit order under a cap: a pack refused on the
		# first visit can be admitted on a later one, once other creatures have despawned or
		# died. That is accepted and intended (the cap bounds the population, not the layout);
		# the pack's SIZE and CENTRE stay a pure function of (seed, chunk) either way.
		# Solitary species take the same path as packs, a pack of `spawnCount` clustered around
		# one centre, because the roll is per species per chunk; a species that should never
		# cluster sets `spawnCount` to 1.
		# A pack the cap cannot hold is refused whole and never streamed: the cap is a
		# host-only quantity, so a refusal is simply an absent pack. It is remembered and
		# retried as the population falls, instead of waiting for the chunk to reload.
		if _population_cap > 0 and live + to_spawn > _population_cap:
			_deferred_packs[[chunk_pos, creature_id]] = pack
			continue
		_deferred_packs.erase([chunk_pos, creature_id])
		var blocked: int = _spawn_members(creature_id, chunk_pos, to_spawn)
		live += to_spawn - blocked
		# Members a circle kept out are retried like a capped pack, so a building taken down
		# while the chunk stays streamed in gives the pack back without a reload.
		if blocked > 0:
			_deferred_packs[[chunk_pos, creature_id]] = pack

## Spawn `count` more members of a pack, skipping indices a surviving (engaged) member
## already holds so a reload never overwrites its record. A member whose spot lies inside
## a structure's circle (Phase 206) is not spawned but keeps its index, so a retry fills the
## same spot. Returns how many were kept out.
func _spawn_members(creature_id: String, chunk_pos: Vector2i, count: int) -> int:
	var idx: int = 0
	var spawned: int = 0
	var blocked: int = 0
	while spawned < count:
		if not _instances.has(_instance_id(chunk_pos, creature_id, idx)):
			var spot := _deterministic_chunk_local(chunk_pos, creature_id, 0) + _pack_member_offset(idx)
			if _spawn_blocked_at(chunk_pos, spot):
				blocked += 1
			elif _outside_ground_list(creature_id, chunk_pos, spot):
				pass
			elif _hostile_in_safe_start(creature_id, chunk_pos, spot):
				pass   # Phase 308: no hostile creature spawns in a first spawn's safe radius   # Phase 261: a member whose spot falls inside a ground it is not allowed in is never spawned
			else:
				_spawn(creature_id, chunk_pos, idx)
			spawned += 1
		idx += 1
	return blocked

## Phase 308 — the first spawn points of new characters (world X/Z), host side. Round each one no hostile creature
## spawns, the density is reduced, and a hostile wanderer turns back at the edge. A respawn at a bed is not noted.
var safe_starts: Array = []

## Note a new character's first spawn point (a repeat of one already noted is ignored).
func note_first_spawn(xz: Vector2) -> void:
	for p in safe_starts:
		if (p as Vector2).distance_squared_to(xz) < 1.0:
			return
	safe_starts.append(xz)

func safe_starts_to_data() -> Array:
	var out: Array = []
	for p in safe_starts:
		out.append([(p as Vector2).x, (p as Vector2).y])
	return out

func safe_starts_from_data(data: Variant) -> void:
	safe_starts.clear()
	if data is Array:
		for e in data:
			if e is Array and (e as Array).size() >= 2 and (e[0] is float or e[0] is int) and (e[1] is float or e[1] is int):
				safe_starts.append(Vector2(float(e[0]), float(e[1])))

## Whether world X/Z `xz` is inside the safe radius of a noted first spawn point.
func in_safe_start(xz: Vector2) -> bool:
	if safe_starts.is_empty():
		return false
	var r := float(NewcomerGrounds.rule().get("newcomerSafeRadius", 0.0))
	for p in safe_starts:
		if NewcomerGrounds.wrapped_distance(p as Vector2, xz) <= r:
			return true
	return false

## Whether `res` is a creature a newcomer ground does not tolerate (hostile to a newcomer).
func _is_hostile(res: Resource) -> bool:
	return res != null and not NewcomerGrounds.aggression_allowed(NewcomerGrounds.LEVELS[clampi(int(res.get("aggressionLevel")), 0, 3)])

## Phase 206 — `(world_xz: Vector2) -> bool`: true where no creature may spawn (inside a structure's circle).
## Set on the host by the structure wiring; unset, nothing is blocked. A creature that walks in is not removed.
var spawn_blocked: Callable = Callable()

## Phase 261 — whether `creature_id` may not spawn at `local` (metres from `chunk`'s corner): the spot lies inside a
## newcomer ground and the creature is not on its allowed list (a chunk whose centre is outside the ground can still
## reach over its edge, and a pack's offsets can carry a member in).
func _outside_ground_list(creature_id: String, chunk: Vector2i, local: Vector2) -> bool:
	if NewcomerGrounds.creature_allowed(creature_id):
		return false
	var m := WorldPos.CHUNK_METERS
	return NewcomerGrounds.inside(_world_seed(), float(chunk.x) * m + local.x, float(chunk.y) * m + local.y)

func _hostile_in_safe_start(creature_id: String, chunk: Vector2i, local: Vector2) -> bool:
	if safe_starts.is_empty() or not _is_hostile(creature_table.get(creature_id, null)):
		return false
	var m := WorldPos.CHUNK_METERS
	return in_safe_start(Vector2(float(chunk.x) * m + local.x, float(chunk.y) * m + local.y))

## Whether the spot `local` (metres from `chunk`'s origin corner) is inside a circle.
func _spawn_blocked_at(chunk: Vector2i, local: Vector2) -> bool:
	if not spawn_blocked.is_valid():
		return false
	var m := WorldPos.CHUNK_METERS
	return bool(spawn_blocked.call(Vector2(float(chunk.x) * m + local.x, float(chunk.y) * m + local.y)))

## Packs the cap refused or a circle kept members of, { [chunk, creature_id]: pack size },
## retried on a timer while their chunk is still streamed in (`despawn_for_chunk` drops the
## chunk's entries).
var _deferred_packs: Dictionary = {}
var _deferred_accum: float = 0.0
const DEFERRED_RETRY_INTERVAL := 5.0
var _warned_spawn_fields: Dictionary = {}

func _retry_deferred_packs() -> void:
	if _deferred_packs.is_empty():
		return
	var live: int = live_population() if _population_cap > 0 else 0
	for key in _deferred_packs.keys():
		var chunk_pos: Vector2i = key[0]
		var creature_id: String = key[1]
		var surviving: int = 0
		for iid in _by_chunk.get(chunk_pos, []):
			if _instances.has(iid) and _instances[iid].get("creature_id") == creature_id:
				surviving += 1
		var to_spawn: int = int(_deferred_packs[key]) - surviving
		if to_spawn <= 0:
			_deferred_packs.erase(key)
		elif _population_cap <= 0 or live + to_spawn <= _population_cap:
			var blocked: int = _spawn_members(creature_id, chunk_pos, to_spawn)
			live += to_spawn - blocked
			if blocked == 0:
				_deferred_packs.erase(key)

## Cap on live creature instances (0 = unbounded). Enforced host-only, at admission.
func set_population_cap(cap: int) -> void:
	_population_cap = maxi(0, cap)

func get_population_cap() -> int:
	return _population_cap

## Creatures alive right now, counted from the instance table every call: a despawn
## returns its budget by construction (nothing is decremented and forgotten), and a dead
## creature awaiting respawn does not occupy a slot.
func live_population() -> int:
	var n: int = 0
	for iid in _instances:
		if _instances[iid].get("state", "") != "dead":
			n += 1
	return n

## The world seed the spawn roll derives from; 0 when no terrain slice is wired.
func _world_seed() -> int:
	if terrain_slice != null and terrain_slice.has_method("get_world_seed"):
		return int(terrain_slice.get_world_seed())
	return 0

## Despawn creatures belonging to `chunk_pos` that are not engaged in combat.
## Engaged (aggressive / fleeing) creatures are kept so an in-progress fight is
## not torn away; idle/alert instances are removed and their bodies freed.
##
## A DEAD instance is erased too (its body slot is freed with it), but its death is
## retained in `_dead_state` first: the death and its wall-clock respawn deadline are
## the creature's persisted state, so dropping them meant walking out of a chunk and
## back respawned the creature ALIVE — the record was silently ignored.
func despawn_for_chunk(chunk_pos: Vector2i) -> void:
	for key in _deferred_packs.keys():
		if key[0] == chunk_pos:
			_deferred_packs.erase(key)
	var kept: Array = []
	for iid in (_by_chunk.get(chunk_pos, []) as Array):
		if not _instances.has(iid):
			continue
		var inst: Dictionary = _instances[iid]
		if inst["state"] == "aggressive" or inst["state"] == "fleeing":
			kept.append(iid)
			continue
		if inst["state"] == "dead":
			_remember_death(iid, inst)
		if _pool != null and inst.has("mi") and int(inst["mi"]) >= 0:
			_pool.release(int(inst["mi"]))
		if _visuals != null:
			_visuals.detach_silently(iid)
		_instances.erase(iid)
		_last_broadcast.erase(iid)
		_spatial.remove(iid)
	if kept.is_empty():
		_by_chunk.erase(chunk_pos)
	else:
		_by_chunk[chunk_pos] = kept
	_invalidate_view()

## Phase 145 — a polar or antimeridian fold of the local player: every held creature is re-keyed
## through the same fold (`TerrainSlice.fold_world_pos_like`) instead of being despawned with the
## window and respawned fresh. Id, state, hp, tame and respawn clock stay; the position, spawn point
## and chunk are the fold's image of the old ones. Call BEFORE `ChunkManager.restream()` (so the old
## chunk keys are empty when the window unloads) and `place_after_fold()` after the scene rebase.
## `spawn_for_chunk` then counts a carried member against its new chunk's pack, so no duplicate spawns.
## Host state stays canonical on the host: only the crossing peer calls this, on its own view.
func fold_contents(turned: bool, pole_sign: int) -> void:
	_deferred_packs.clear()
	_by_chunk.clear()
	last_fold_ids = _instances.keys()
	for iid in _instances.keys():
		var inst: Dictionary = _instances[iid]
		# Phase 195 — the exact pair is folded (#464), never the float32 world metres derived from it.
		_store_pos(inst, TerrainSlice.fold_world_pos_like(inst["pos"], turned, pole_sign))
		_store_spawn(inst, TerrainSlice.fold_world_pos_like(inst["spawn_exact"], turned, pole_sign))
		var chunk: Vector2i = inst["pos"]["chunk"]
		inst["chunk"] = chunk
		if not _by_chunk.has(chunk):
			_by_chunk[chunk] = []
		(_by_chunk[chunk] as Array).append(iid)
		_spatial.update(iid, inst["pos"])
		if _last_broadcast.has(iid):
			# The wire carries no fold: other peers keep the frame they have, so the carried
			# creature is not re-sent as a move.
			_last_broadcast[iid]["position"] = inst["pos"]
	# Held death records re-apply at their chunk's next spawn and are saved: keep them in the same frame.
	for iid in _dead_state:
		var rec: Dictionary = _dead_state[iid]
		if not rec.has("position"):
			continue
		var held := WorldPos.pos_from_wire(rec["position"])
		if held.is_empty():   # a legacy `[x, y, z]` record: no exact chunk to fold
			var w := WorldPos.from_wire(rec["position"])
			held = WorldPos.from_world(w.x, w.y, w.z)
		rec["position"] = WorldPos.pos_to_wire(TerrainSlice.fold_world_pos_like(held, turned, pole_sign))
	if not is_authoritative:
		# A client's later host deltas arrive in the host's frame: replay this fold on them.
		_log_fold(turned, pole_sign)
		_motion.clear()   # Phase 294 — the tracks were in the old frame
	_invalidate_view()

## Append a fold to `_fold_log`, kept minimal: a pole fold is its own inverse (crossing the same pole
## back cancels it), and an antimeridian fold only wraps x, which every later fold does too.
func _log_fold(turned: bool, pole_sign: int) -> void:
	if not turned:
		if _fold_log.is_empty():
			_fold_log.append([false, pole_sign])
		return
	if not _fold_log.is_empty() and not bool(_fold_log.back()[0]):
		_fold_log.pop_back()
	if not _fold_log.is_empty() and bool(_fold_log.back()[0]) and int(_fold_log.back()[1]) == pole_sign:
		_fold_log.pop_back()
	else:
		_fold_log.append([true, pole_sign])

## A new session (the host connection ended) starts in the host's frame again: forget the folds.
func reset_fold_log() -> void:
	_fold_log.clear()

## Folds this client has crossed, oldest first: [turned, pole_sign]. A host position (`apply_creature_state`)
## is replayed through them so it lands in this peer's frame.
var _fold_log: Array = []

## Phase 195 — replayed on the exact `{chunk, local}` (#464), so a far creature lands on its own spot.
func _to_local_frame(pos: Dictionary) -> Dictionary:
	for f in _fold_log:
		pos = TerrainSlice.fold_world_pos_like(pos, bool(f[0]), int(f[1]))
	return pos

## Put every carried creature's body at its folded position (after the scene rebase moved the pool).
func place_after_fold() -> void:
	for iid in _instances:
		var inst: Dictionary = _instances[iid]
		if inst["state"] != "dead":
			_place_box(iid, inst["position"])

## Drop carried creatures whose chunk the folded window does not cover (`covered(chunk)`): nothing
## would ever despawn them. Engaged ones go too; they belong to a chunk that is no longer streamed.
## Total released by `prune_carried` (the playtest bot tells these from a despawn).
var fold_pruned := 0
## The ids the latest `fold_contents` carried.
var last_fold_ids: Array = []

func prune_carried(covered: Callable) -> int:
	var dropped := 0
	for chunk in _by_chunk.keys():
		if covered.call(chunk):
			continue
		var held: Array = _by_chunk[chunk]
		for iid in held:
			if _instances.has(iid) and _instances[iid]["state"] == "dead":
				_remember_death(iid, _instances[iid])
			_release_instance(iid)
			dropped += 1
		_by_chunk.erase(chunk)
	fold_pruned += dropped
	if dropped > 0:
		_invalidate_view()
	return dropped

## Phase 150 — remove one live instance outright (engaged or not), leaving no death record. For a body a
## caller spawned for itself and is done with (the playtest bot's fight target).
func despawn_instance(iid: String) -> void:
	if not _instances.has(iid):
		return
	for chunk in _by_chunk.keys():
		var held: Array = _by_chunk[chunk]
		if held.has(iid):
			held.erase(iid)
			if held.is_empty():
				_by_chunk.erase(chunk)
	_release_instance(iid)
	_invalidate_view()

func _release_instance(iid: String) -> void:
	var inst: Dictionary = _instances.get(iid, {})
	if inst.is_empty():
		return
	if _pool != null and inst.has("mi") and int(inst["mi"]) >= 0:
		_pool.release(int(inst["mi"]))
	if _visuals != null:
		_visuals.detach_silently(iid)
	_instances.erase(iid)
	_last_broadcast.erase(iid)
	_spatial.remove(iid)

## Keep a non-resident death record for `iid` from its live instance record. Only a
## still-pending death is worth keeping: a deadline that has already passed means the
## creature would come back alive, so remembering it would freeze a corpse forever.
func _remember_death(iid: String, inst: Dictionary) -> void:
	var deadline := float(inst.get("respawn_at", -1.0))
	if deadline <= Time.get_unix_time_from_system():
		_dead_state.erase(iid)
		return
	_dead_state[iid] = {
		"creature_id": str(inst.get("creature_id", "")),
		"respawn_at":  deadline,
		"position":    WorldPos.pos_to_wire(inst.get("pos", WorldPos.from_world(0.0, 0.0, 0.0))),
	}

func _spawn(creature_id: String, chunk_pos: Vector2i, spawn_index: int = 0) -> String:
	var res: Resource = GameData.CREATURES.get(creature_id, null)
	if res == null:
		Diag.error("CreatureSlice: unknown creature '%s' in GameData.CREATURES" % creature_id)
		return ""

	var hp: float = float(res.get("baseHp"))
	var xz: Vector2
	# A spawn is a PACK (Phase 44): its members cluster around a single deterministic
	# centre, which is also what lets pack/herd coordination (alert / flee) fire in
	# practice instead of being scattered out of packRadius.
	# Phase 171 — the member's place is the chunk plus a small local offset, never a float32 world metre.
	xz = _deterministic_chunk_local(chunk_pos, creature_id, 0) + _pack_member_offset(spawn_index)
	var exact: Dictionary = WorldPos.normalized({"chunk": chunk_pos, "local": Vector3(xz.x, 0.0, xz.y)})
	var pos: Vector3 = WorldPos.to_scene(exact, Vector2i.ZERO)

	# Sit the creature on the terrain surface instead of a fixed height.
	if terrain_slice != null and terrain_slice.has_method("get_height_at"):
		pos.y = terrain_slice.get_height_at(Vector2(pos.x, pos.z)) + hover_for_creature(creature_id)
		exact["local"] = Vector3(exact["local"].x, pos.y, exact["local"].z)

	var iid := _instance_id(chunk_pos, creature_id, spawn_index)

	# Build a visible body so the creature can be seen in the world. Headless
	# (no pool) allocates no visual — the record carries the instance index only.
	var mi := _alloc_visual(creature_id, pos)

	_instances[iid] = {
		# The record carries its own id (Phase 37) so the cached read-only view
		# (`instances_view()`) can hand per-frame consumers a record without rebuilding
		# a projection dictionary per instance per tick. `get_all_instances()` still
		# projects it back out for callers that want a copy.
		"instance_id": iid,
		"creature_id": creature_id,
		"chunk":       chunk_pos,
		"state":       "idle",
		"hp":          hp,
		"respawn_at":  -1.0,
		"mi":          mi,
		"tamed_by":    "",
	}
	_store_pos(_instances[iid], exact)
	_store_spawn(_instances[iid], exact)
	if not _by_chunk.has(chunk_pos):
		_by_chunk[chunk_pos] = []
	if not (_by_chunk[chunk_pos] as Array).has(iid):
		(_by_chunk[chunk_pos] as Array).append(iid)
	_invalidate_view()

	# A creature that died before its chunk was despawned (or before this process
	# ever streamed that chunk) comes back DEAD, with the same wall-clock deadline,
	# instead of respawning alive and ignoring the record. The record is consumed
	# here either way: a deadline already in the past means the respawn just happened.
	var pending: Variant = _dead_state.get(iid, null)
	if pending != null:
		_dead_state.erase(iid)
		if float(pending["respawn_at"]) > Time.get_unix_time_from_system():
			_instances[iid]["state"]      = "dead"
			_instances[iid]["hp"]         = 0.0
			_instances[iid]["respawn_at"] = float(pending["respawn_at"])
			if _pool != null and mi >= 0:
				_pool.hide(mi)

	_spatial.insert(iid, _instances[iid]["pos"])

	GameBus.creature_spawned.emit(iid, creature_id, pos)
	return iid

## Deterministic instance id: derived from the chunk it belongs to, the creature
## it is, and its spawn index — the same inputs _deterministic_chunk_position()
## uses. A counter id was NOT stable: two peers that streamed chunks in a
## different order named the same creature differently, and every chunk
## unload/reload (which respawns the budget from scratch) renamed survivors.
## Since phase 33 persists and replicates creature state by instance id, the id
## has to be a property of the creature, not of the order it happened to spawn in.
##
## Caveat: spawn_for_chunk() keeps engaged (aggressive/fleeing) survivors across
## a despawn and indexes new spawns after them, so a chunk reloaded while one of
## its creatures is mid-fight can hand a fresh spawn the next index. The
## persisted state is still re-attachable for every unengaged creature, which is
## what the world record needs.
func _instance_id(chunk_pos: Vector2i, creature_id: String, spawn_index: int) -> String:
	return "creature_%d_%d_%s_%d" % [chunk_pos.x, chunk_pos.y, creature_id, spawn_index]

## Deterministic world XZ inside the chunk footprint (inset one tile from the edge).
## The position is derived from chunk_pos, creature_id, and spawn_index so the same
## creature always lands at the same spot regardless of frame rate or call order.
## Tile-aware: converts the global tile index to world units via TILE_SIZE (0.5).
func _deterministic_chunk_position(chunk_pos: Vector2i, creature_id: String, spawn_index: int) -> Vector2:
	var cm := float(_chunk_size()) * _tile_size()
	return Vector2(float(chunk_pos.x) * cm, float(chunk_pos.y) * cm) + _deterministic_chunk_local(chunk_pos, creature_id, spawn_index)

## The same centre as an offset in metres from the chunk's origin corner (small, so float32 is exact).
func _deterministic_chunk_local(chunk_pos: Vector2i, creature_id: String, spawn_index: int) -> Vector2:
	var cs: int = _chunk_size()
	var ts: float = _tile_size()
	# Tiles kept clear on every side: the 1-tile border plus the farthest member offset,
	# so every member of a pack lands inside the chunk. A chunk too small for that keeps
	# a one-tile-wide band at its middle rather than a negative range.
	var inset: int = 1 + int(ceil(PACK_MAX_EXTENT / ts))
	var inner: int = maxi(cs - 2 * inset, 1)
	var seed_x: int = (chunk_pos.x * 73856093) ^ (chunk_pos.y * 19349663) ^ (creature_id.hash() * 83492791) ^ (spawn_index * 1000003)
	var seed_z: int = (chunk_pos.x * 19349663) ^ (chunk_pos.y * 83492791) ^ (creature_id.hash() * 1000003) ^ (spawn_index * 73856093)
	var local_x: int = (abs(seed_x) % inner) + inset
	var local_z: int = (abs(seed_z) % inner) + inset
	return Vector2(float(local_x) * ts + ts * 0.5, float(local_z) * ts + ts * 0.5)

## Small deterministic offsets for pack members around the pack centre. Kept
## well inside a typical packRadius (20 m) so every member stays in coordination
## range of every other member.
const PACK_MEMBER_OFFSETS: Array[Vector2] = [
	Vector2(0.0, 0.0),
	Vector2(2.5, 0.0),
	Vector2(-2.5, 0.0),
	Vector2(0.0, 2.5),
	Vector2(0.0, -2.5),
	Vector2(2.5, 2.5),
	Vector2(-2.5, -2.5),
	Vector2(-2.5, 2.5),
	Vector2(2.5, -2.5),
]

## A pack never exceeds this many members: the table above plus two outer rings of its
## eight non-centre offsets, scaled out so no member shares a spot with another.
const MAX_PACK_MEMBERS := 25
## Farthest a member can sit from the pack centre (m): the outermost ring's scale
## (3x) times the table's 2.5 m reach, per axis.
const PACK_MAX_EXTENT := 7.5

## The cluster offset for the Nth member of a pack. Members past the table go on
## outer rings (the table's eight surrounding offsets, scaled 2x then 3x), so a
## larger pack spreads out instead of stacking on a wrapped offset.
func _pack_member_offset(spawn_index: int) -> Vector2:
	var n: int = PACK_MEMBER_OFFSETS.size()
	if spawn_index < n:
		return PACK_MEMBER_OFFSETS[spawn_index]
	@warning_ignore("integer_division")
	var ring: int = 2 + (spawn_index - n) / (n - 1)
	var idx: int = 1 + (spawn_index - n) % (n - 1)
	return PACK_MEMBER_OFFSETS[idx] * float(mini(ring, 3))

## The biome key for a chunk, or "" when no terrain_slice is wired (isolated tests).
func _chunk_biome(chunk_pos: Vector2i) -> String:
	if terrain_slice != null and terrain_slice.has_method("get_biome_at_chunk"):
		return str(terrain_slice.get_biome_at_chunk(chunk_pos))
	return ""

## Chunk side length from TerrainSlice; falls back to 32 when unwired (tests).
func _chunk_size() -> int:
	if terrain_slice != null and terrain_slice.has_method("world_to_chunk"):
		return terrain_slice.CHUNK_SIZE
	return 32

## Tile world size from TerrainSlice; falls back to 1.0 when unwired (tests).
func _tile_size() -> float:
	if terrain_slice != null and "TILE_SIZE" in terrain_slice:
		return float(terrain_slice.TILE_SIZE)
	return 1.0

## Canonical biome key list from TerrainSlice; falls back to the hard list when unwired.
func _biome_keys() -> Array:
	if terrain_slice != null and "BIOME_KEYS" in terrain_slice:
		return terrain_slice.BIOME_KEYS
	return ["TemperateForest", "TemperateGrassland", "VolcanicBadlands", "TwilightGrove", "VoidRift", "Ocean", "Beach", "Desert", "Tundra", "Alpine", "Taiga", "Savanna"]

func _on_creature_died(entity_id: String, _position: Vector3, _killer_id: String, landing: Vector3) -> void:
	if entity_id == "player":
		return
	# entity_id may be either a fabric key or an instance_id.
	# Mark matching instance(s) dead and schedule respawn using per-creature respawnSeconds.
	for iid in _instances:
		var inst: Dictionary = _instances[iid]
		if inst["creature_id"] == entity_id or iid == entity_id:
			if inst["state"] != "dead":
				var cid: String = inst["creature_id"]
				var res: Resource = GameData.CREATURES.get(cid, null)
				var respawn_secs: float = float(res.get("respawnSeconds")) if res else 300.0
				inst["state"]      = "dead"
				inst["hp"]         = 0.0
				# Phase 157 — the host's death push: the body's authoritative position becomes the landing.
				# Only the instance the blow named moves (a type id matches every instance of it), and it
				# goes through set_instance_position so the spatial index and the box follow.
				if landing != Vector3.ZERO and iid == entity_id:
					set_instance_position(iid, landing)
					# A corpse rests on the ground: drop the flyer's hover band the move just added.
					if hover_of(iid) > 0.0:
						var rest_pos: Dictionary = (inst["pos"] as Dictionary).duplicate()
						var rest: Vector3 = rest_pos["local"]
						rest_pos["local"] = Vector3(rest.x, minf(rest.y, landing.y), rest.z)
						_store_pos(inst, rest_pos)
						_spatial.update(iid, inst["pos"])
						_place_box(iid, inst["position"])
				# WALL-CLOCK deadline (Phase 33) — a saved deadline must still mean
				# the same moment in a new process, so this is Unix-epoch seconds,
				# not process uptime.
				inst["respawn_at"] = Time.get_unix_time_from_system() + respawn_secs
				if _pool != null and inst.has("mi") and int(inst["mi"]) >= 0:
					_pool.hide(int(inst["mi"]))

func _tick_respawn() -> void:
	var now := Time.get_unix_time_from_system()
	# The live count the cap is judged against is read once, lazily (only when a creature is
	# actually due and a cap is set) and kept up to date as this pass revives creatures. It
	# used to be re-counted from the whole table for every creature that came due.
	var live: int = -1
	for iid in _instances:
		var inst: Dictionary = _instances[iid]
		if inst["state"] == "dead" and float(inst["respawn_at"]) > 0.0 and now >= float(inst["respawn_at"]):
			# A TAMED companion whose fabric tame spec says it does not respawn
			# stays dead: the fabric rule is "pup does not respawn if tamed", and
			# bringing the wolf back would hand its owner a second body for the
			# same companion id (the tamed_by binding outlives the death).
			if _suppresses_respawn(inst):
				_dead_state.erase(iid)
				inst["respawn_at"] = -1.0
				continue
			# Phase 206 — a spawn point a structure's circle now covers holds the creature dead
			# (record and deadline kept) until the structure goes. A tamed companion is not wild
			# spawn: it comes back even at its owner's base.
			var spawn_at: Dictionary = inst["spawn_exact"]
			var spawn_local: Vector3 = spawn_at["local"]
			if str(inst.get("tamed_by", "")) == "" and _spawn_blocked_at(spawn_at["chunk"], Vector2(spawn_local.x, spawn_local.z)):
				continue
			# A respawn re-admits a creature, so it obeys the cap like a spawn does: held
			# dead (record and deadline kept) until a slot frees up.
			if _population_cap > 0:
				if live < 0:
					live = live_population()
				if live >= _population_cap:
					continue
				live += 1
			_dead_state.erase(iid)
			var creature_id: String = inst["creature_id"]
			var res: Resource = GameData.CREATURES.get(creature_id, null)
			var max_hp: float = float(res.get("baseHp"))
			inst["state"]      = "idle"
			inst["hp"]         = max_hp
			inst["respawn_at"] = -1.0
			_store_pos(inst, inst["spawn_exact"])
			_spatial.update(iid, inst["pos"])
			_place_box(iid, inst["position"])
			GameBus.creature_respawned.emit(iid, creature_id)
	# Sweep non-resident death records whose deadline has passed: they no longer
	# describe anything (the creature is due alive), and keeping them would grow the
	# map without bound for chunks that are never streamed again.
	for iid in _dead_state.keys():
		if float(_dead_state[iid]["respawn_at"]) <= now:
			_dead_state.erase(iid)

## Host → clients: emit a creature_state_changed delta for instances whose
## state or position changed since the last broadcast. Unchanged instances are
## skipped so the sync tick ships only genuine deltas, not the whole population.
##
## Phase 294 — a creature farther than `farDistanceM` from every player whose state is unchanged is sent at most
## once per `farSendIntervalMs` (its motion is played back over the longer gap); a change of state always goes.
func _broadcast_creature_states(now_ms: float = -1.0) -> void:
	if now_ms < 0.0:
		now_ms = float(Time.get_ticks_msec())
	var far := _motion.far_context(player_positions)
	for iid in _instances:
		var inst: Dictionary = _instances[iid]
		var state: String = inst["state"]
		var pos: Dictionary = inst["pos"]
		var prev = _last_broadcast.get(iid, null)
		if prev != null and prev["state"] == state and prev["position"] == pos:
			continue
		if CreatureMotion.far_hold(far, prev, state, inst["position"], now_ms):
			continue
		_last_broadcast[iid] = { "state": state, "position": pos, "at": now_ms }
		GameBus.creature_state_changed.emit(iid, inst["creature_id"], state, pos)

## Phase 294 — see `creature_motion.gd`: play the client tracks back, the clock they use, one creature's track.
func tick_motion(delta: float, now_ms: float = -1.0) -> void: _motion.tick(delta, now_ms)
func motion_now_ms() -> float: return _motion.now_ms()
## The motion track of a client creature (null when none); the suite reads it.
func motion_of(iid: String) -> RefCounted: return _motion.track_of(iid)

## Client-side application of a host-authoritative creature state delta. Creates
## the instance record (and a visual body) on first sight, then updates its
## state and position on subsequent updates.
func _on_creature_state_changed(instance_id: String, creature_id: String, state: String, position: Dictionary) -> void:
	if is_authoritative:
		return   # the host already owns this instance
	apply_creature_pos(instance_id, creature_id, state, position)

## Client-side application of a single authoritative creature state (see
## _on_creature_state_changed). Public so the snapshot loader can seed the
## world from the host's get_snapshot_creatures() output — including the `hp`
## and wall-clock `respawn_at` a dead instance carries (Phase 33).
##
## Both optional fields are SENTINELS, not defaults: `hp < 0` and `respawn_at < 0`
## each mean "unchanged", exactly as `hp` already did. A respawn deadline has no
## legitimate value at or below zero (it is Unix-epoch seconds), so a 4-argument
## caller — the per-tick state delta, which carries neither field — must leave the
## existing deadline alone. Assigning the -1.0 default unconditionally wiped a dead
## instance's respawn_at on every delta, so the creature never came back.
func apply_creature_state(instance_id: String, creature_id: String, state: String, position: Vector3, hp: float = -1.0, respawn_at: float = -1.0) -> void:
	apply_creature_pos(instance_id, creature_id, state, WorldPos.from_world(position.x, position.y, position.z), hp, respawn_at)

## `apply_creature_state` with an exact `{chunk, local}` position (Phase 171): what the wire and the save carry.
## Phase 195 — an empty `pos` leaves a known instance where it is and still applies the other fields (a
## snapshot entry whose position was refused keeps its hp, state and death, #493); an unknown one is skipped.
func apply_creature_pos(instance_id: String, creature_id: String, state: String, pos: Dictionary, hp: float = -1.0, respawn_at: float = -1.0) -> void:
	if pos.is_empty():
		if not _instances.has(instance_id):
			return
		pos = _instances[instance_id]["pos"]   # already in this peer's frame: no fold replay
	elif not _fold_log.is_empty():
		pos = _to_local_frame(pos)
	var position: Vector3 = WorldPos.to_scene(pos, Vector2i.ZERO)
	if not is_authoritative:
		_motion.note(instance_id, state, pos, _motion.now_ms())
	if _instances.has(instance_id):
		var inst: Dictionary = _instances[instance_id]
		if creature_id != "":
			inst["creature_id"] = creature_id
		inst["state"]    = state
		_store_pos(inst, pos)
		if hp >= 0.0:
			inst["hp"] = hp
		if respawn_at >= 0.0:
			inst["respawn_at"] = respawn_at
		_spatial.update(instance_id, inst["pos"])
		if _pool != null and inst.has("mi") and int(inst["mi"]) >= 0:
			if state == "dead":
				_pool.hide(int(inst["mi"]))
			elif not _motion.tracks.has(instance_id):
				_place_box(instance_id, position)
		return
	# First sight: create a record + visual body without touching GameData counts.
	# The creature_id is preserved from the host so the body gets the correct
	# colour; fall back to instance_id (still a non-empty node name) when absent.
	var visual_id: String = creature_id if creature_id != "" else instance_id
	var mi := _alloc_visual(visual_id, position)
	if state == "dead" and _pool != null and mi >= 0:
		_pool.hide(mi)
	_instances[instance_id] = {
		"instance_id": instance_id,
		"creature_id": creature_id,
		"chunk":       Vector2i.ZERO,
		"state":       state,
		"hp":          maxf(hp, 0.0),
		"respawn_at":  respawn_at,
		"mi":          mi,
		"tamed_by":    "",
	}
	_store_pos(_instances[instance_id], pos)
	_store_spawn(_instances[instance_id], pos)
	_invalidate_view()
	_spatial.insert(instance_id, _instances[instance_id]["pos"])

## Seed the client's creature population from a host snapshot list
## (see get_snapshot_creatures), carrying hp and the wall-clock respawn deadline.
## CLIENT path: an unknown instance id is created on first sight.
func apply_snapshot_creatures(list: Array) -> void:
	_apply_creature_entries(list, true)

## Host path — re-apply the creature half of a saved world record over the
## population chunk streaming just spawned. Unlike the client path this NEVER
## creates an instance: an instance id absent from `_instances` belongs to a chunk
## that is not in the current view window, and creating it here would fabricate a
## record with no chunk (Vector2i.ZERO) whose visual body nothing ever releases —
## and whose id, being deterministic, would then be silently overwritten by the
## real spawn when that chunk streams, losing the restored state anyway. Skipping
## is also the safe answer to the spawn-index caveat in `_instance_id()`.
##
## A recorded DEATH for such an id is not skipped, though: it is held in
## `_dead_state` so the death survives until the chunk streams (see `_spawn`).
## Otherwise a death in a chunk outside the boot view window was lost outright and
## walking back respawned the creature alive.
func apply_recorded_creature_states(list: Array) -> void:
	_apply_creature_entries(list, false)

func _apply_creature_entries(list: Array, create_missing: bool) -> void:
	for entry in list:
		if entry is not Dictionary:
			continue
		var iid := str(entry.get("instance_id", ""))
		# Phase 195 — a refused position (empty) drops only the position: hp, state and death still apply
		# to a known instance, and a held death is kept without one (#493).
		var pos := _entry_pos(entry)
		if not create_missing and not _instances.has(iid):
			_hold_death_record(iid, entry, pos)
			continue
		apply_creature_pos(
			iid,
			str(entry.get("creature_id", "")),
			str(entry.get("state", "idle")),
			pos,
			float(entry.get("hp", -1.0)),
			float(entry.get("respawn_at", -1.0))
		)

## The exact position of a snapshot / world-record entry: the `{chunk, local}` form keeps its chunk, a legacy
## `[x, y, z]` float array is split (Phase 171). Empty when the entry holds no plausible position (a huge
## chunk or a NaN local from a hand-edited save, #464). Phase 195 — both forms pass the wire validator
## (`WorldPos.is_wire`, which also checks every element is a finite number) and then `is_plausible_pos`.
static func _entry_pos(entry: Dictionary) -> Dictionary:
	var data: Variant = entry.get("position", null)
	var exact: Dictionary = {}
	if data is Dictionary:
		exact = WorldPos.pos_from_wire(data)   # {} unless `is_wire` accepts it
	elif data is Array and WorldPos.is_wire(data):
		var w := WorldPos.from_wire(data)
		exact = WorldPos.from_world(w.x, w.y, w.z)
	return exact if not exact.is_empty() and WorldPos.is_plausible_pos(exact) else {}

## Hold an unstreamed id's recorded death so it re-applies when its chunk streams
## (see _spawn). Only a pending death is held; a live entry, an entry whose deadline
## has passed, or a malformed one is ignored. `pos` is the entry's validated position
## (`_entry_pos`); an empty one holds the death with no position (the spawn supplies it).
func _hold_death_record(iid: String, entry: Dictionary, pos: Dictionary) -> void:
	if iid.is_empty() or str(entry.get("state", "")) != "dead":
		return
	var deadline := float(entry.get("respawn_at", -1.0))
	if deadline <= Time.get_unix_time_from_system():
		return
	_dead_state[iid] = {
		"creature_id": str(entry.get("creature_id", "")),
		"respawn_at":  deadline,
	}
	if not pos.is_empty():
		_dead_state[iid]["position"] = WorldPos.pos_to_wire(pos)

# ---------------------------------------------------------------------------
# Visuals
# ---------------------------------------------------------------------------

## Build the shared MultiMesh pool for all creature bodies (one draw call).
## The box mesh is shared; the per-creature tint lives in the per-instance
## colour, and the 0.5 half-height offset is baked into each instance transform.
## Phase 63: the scene-origin offset a client rebase has applied (see `shift_scene`).
const SceneOffset := preload("res://src/core/scene_offset.gd")
var _origin: SceneOffset = SceneOffset.new()

## Shift the creature pool (every creature's mesh) by `shift`. Instance records keep world positions.
func shift_scene(shift: Vector3) -> void:
	_origin.value += shift
	if _pool != null:
		_pool.shift_scene(shift)
	if _visuals != null:
		_visuals.shift_scene(shift)

func scene_offset() -> Vector3:
	return _origin.value

func _build_pool() -> void:
	var box := BoxMesh.new()
	box.size = Vector3(0.8, 1.0, 1.2)
	_pool = MultimeshPool.new()
	_pool.name = "CreaturePool"
	_pool.setup(box, true)
	add_child(_pool)

func _build_visuals() -> void:
	_visuals = CreatureVisuals.new()
	_visuals.name = "CreatureModels"
	_visuals.tint_of = _creature_color
	_visuals.model_attached.connect(_on_model_attached)
	_visuals.model_detached.connect(_on_model_detached)
	_visuals.corpse_handoff = func(cid: String, node: Node3D) -> bool:
		return corpse_handoff.is_valid() and bool(corpse_handoff.call(cid, node))
	add_child(_visuals)

func _tick_visuals(delta: float) -> void:
	if _visuals == null:
		return
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	var cam_world := Vector3.ZERO
	var cam_pos := {}
	if cam != null:
		cam_world = cam.global_position - _visuals.position
		cam_pos = _visuals.pos_of_scene(cam.global_position)
	_visuals.body_points = player_points
	_visuals.tick(_instances, cam_world, cam != null, delta, cam_pos)

## Phase 192 — `() -> Array` of player feet positions in scene coordinates, for the models to squash
## against (set by game_root; unset in tests and on a dedicated server).
var player_points: Callable = Callable()

## `(creature_id, node) -> bool`: a landed corpse model is offered to the carcass that stands for it (set by
## the carcass wiring); see `CreatureVisuals.corpse_handoff`.
var corpse_handoff: Callable = Callable()

## A `creature_id` body in its death pose for a carcass with no dying model to adopt; null without visuals or
## a usable model.
func build_corpse_model(creature_id: String) -> Node3D:
	return _visuals.corpse_model(creature_id) if _visuals != null else null

## A model took over from the box: hide it.
func _on_model_attached(iid: String) -> void:
	if _pool != null and _instances.has(iid) and int(_instances[iid].get("mi", -1)) >= 0:
		_pool.hide(int(_instances[iid]["mi"]))

## A model left (out of range, over the cap, or a spent corpse): the box returns unless it is dead.
func _on_model_detached(iid: String) -> void:
	if _pool == null or not _instances.has(iid):
		return
	var inst: Dictionary = _instances[iid]
	if inst["state"] != "dead" and int(inst.get("mi", -1)) >= 0:
		var draw: Variant = inst.get("draw", null)   # Phase 294 — where a client draws it, not the newest state
		_pool.set_transform(int(inst["mi"]), _visual_transform(WorldPos.to_scene(draw["pos"], Vector2i.ZERO) if draw is Dictionary else inst["position"]))

## Move an instance's box, unless a model stands in for it.
func _place_box(iid: String, pos: Vector3) -> void:
	if _pool == null or not _instances.has(iid) or not _instances[iid].has("mi"):
		return
	if int(_instances[iid]["mi"]) < 0 or (_visuals != null and _visuals.has_model(iid)):
		return
	_pool.set_transform(int(_instances[iid]["mi"]), _visual_transform(pos))

## True when `iid` is drawn as a rigged model (not a pool box).
func has_model(iid: String) -> bool:
	return _visuals != null and _visuals.has_model(iid)

func visuals() -> CreatureVisuals:
	return _visuals

## Allocate a visual instance for a creature, tinted by type. Returns the
## MultiMesh instance index, or -1 when headless (no pool).
func _alloc_visual(creature_id: String, pos: Vector3) -> int:
	if _pool == null:
		return -1
	var idx: int = _pool.alloc()
	_pool.set_color(idx, _creature_color(creature_id))
	_pool.set_transform(idx, _visual_transform(pos))
	return idx

## World surface position → instance transform, raised half a box so the base
## rests on the terrain.
func _visual_transform(pos: Vector3) -> Transform3D:
	return Transform3D(Basis(), pos + Vector3(0.0, 0.5, 0.0))

func _creature_color(creature_id: String) -> Color:
	match creature_id:
		"ForestBoar":     return Color(0.55, 0.35, 0.20)
		"GraywolfPack":   return Color(0.42, 0.42, 0.48)
		"SteppeBison":    return Color(0.60, 0.45, 0.25)
		"RidgeHawk":      return Color(0.70, 0.55, 0.30)
		"LavaSlug":       return Color(0.85, 0.25, 0.10)
		"CinderGargoyle": return Color(0.30, 0.15, 0.10)
		"GlimmerFox":     return Color(0.90, 0.80, 0.40)
		"VeilStalker":    return Color(0.25, 0.20, 0.35)
		"VoidSerpent":    return Color(0.10, 0.05, 0.25)
		"RiftWarden":     return Color(0.50, 0.00, 0.50)
		_:                return Color(0.80, 0.80, 0.80)
