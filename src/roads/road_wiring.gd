extends "res://src/core/wiring.gd"
## Phase 235 — roads and the host's speed cap. A road speeds the walk (`PlayerSlice.walking_speed`) and the ride; the
## host never takes a client's word for it. Its cap on a peer's reported travel reads the road under that peer from the
## HOST's own voxel data (`RoadRules.road_factor_at`), so a client claiming road speed off road is pulled back (the
## ledger and the teleport are `MotionGuard`'s).
##
## On foot the cap is `SPEED` x the stat's `moveSpeedFactor` (never under 1) x the host's road factor x `FOOT_SLACK` x the
## admin moves (`/speed`, `/fly`); mounted, the mount's own cap (`MountWiring.mounted_speed_cap`) multiplies in
## `mount_road_factor` instead. The road is read where the host last placed the peer, so the step onto a road is allowed
## by the ledger's one-second budget (and the slack), never by the road itself.

const AdminRules := preload("res://src/admin/admin_rules.gd")
const PlayerSlice := preload("res://src/player/player_slice.gd")
const RoadRules := preload("res://src/roads/road_rules.gd")
const BedStore := preload("res://src/world/bed_store.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")
const Hydrology := preload("res://src/terrain/hydrology.gd")
const MotionGuard := preload("res://src/networking/motion_guard.gd")
const TerrainSlice := preload("res://src/terrain/terrain_slice.gd")

## Slack over the exact walking speed: report batching and the step-up's advance (as `MountWiring.SPEED_SLACK`).
const FOOT_SLACK := 1.25
const STEP_TILES := 2   ## tiles around the body whose tops bound its height

## The road factor under `peer` as the host has it (1.0 off road, or for a peer with no known position).
func road_factor(peer: int, mounted: bool) -> float:
	if root == null or root._voxel == null or root._networking == null or not root._networking.has_last_known_state(peer):
		return 1.0
	var p: Vector3 = root._networking.get_last_known_state(peer)
	return RoadRules.road_factor_at(root._voxel, Vector2(p.x, p.z), mounted, p.y)

func mount_road_factor(peer: int) -> float:
	return road_factor(peer, true)

## The fastest horizontal speed (m/s) `peer` may move at on foot; 0 when it is mounted (the mount's cap applies) or the
## machine is not the host.
func foot_speed_cap(peer: int) -> float:
	if root == null or root._is_client or root._networking == null or root._registry == null:
		return 0.0
	var pid: String = root._networking.get_player_id(peer)
	if pid == "" or (root._mount_wiring.slice != null and root._mount_wiring.slice.is_mounted(pid)) or root._vehicle_wiring.is_afloat(pid):
		return 0.0
	var admin := { "speed": 1.0, "fly": false }
	if root._chat != null:
		admin = root._chat.admin_moves_of(pid)
	var at: Vector3 = root._networking.get_last_known_state(peer) if root._networking.has_last_known_state(peer) else Vector3.ZERO
	return foot_cap(root._voxel, at, float(root._registry.stat_of(pid, "moveSpeedFactor")), float(admin["speed"]), bool(admin["fly"]))

## The on-foot cap (pure): `SPEED` x `max(1, move_factor)` x the road under `at` on `slice` x the slack x the admin moves.
static func foot_cap(slice: Object, at: Vector3, move_factor: float, admin_speed: float = 1.0, fly: bool = false) -> float:
	var rate: float = PlayerSlice.SPEED * maxf(1.0, move_factor) * RoadRules.road_factor_at(slice, Vector2(at.x, at.z), false, at.y) * FOOT_SLACK
	return rate * admin_speed * (AdminRules.FLY_SPEED_FACTOR if fly else 1.0)

func _connect_all() -> void:
	if root != null and root._networking != null:
		root._networking._m2.motion.places_of = places_of
		root._networking._m2.motion.place_used = place_used
		root._networking._m2.motion.walked = walked
		root._networking._m2.motion.respawn_owed = respawn_owed
		root._networking._m2.motion.height_limit = height_limit
		root._networking._m1.reports_held = func() -> bool: return root._is_client and root._snapshot_pending

## Phase 385 — where `peer` may appear without a host teleport (`MotionGuard.places_of`): its bed, and its spawn (or, with
## none recorded, where it joined), which is where its client respawns it. Only after a death the host resolved (every
## hit on a peer, `/kill` and `/respawn` included, is the host's) and only once that respawn is due (#1018), and none
## while a mount or carried body binds it.
func places_of(peer: int) -> Array:
	if root == null or root._registry == null or root._mount_wiring.peer_speed_cap(peer) > 0.0:
		return []
	var out: Array = extra_places.duplicate()
	if respawn_owed(peer):
		out.append_array(_respawn_places(peer))
	return out

## The client starts its countdown when the hit reaches it, so it never respawns before the host's deadline but for the
## frame it counts in and the clocks' grain.
const RESPAWN_EARLY_SECS := 1.0

## Whether `peer` has a respawn jump to make now: a death the host resolved, whose delay has passed, not yet spent.
func respawn_owed(peer: int) -> bool:
	if root == null or root._registry == null:
		return false
	var due: float = root._registry.respawn_due_at(root._networking.get_player_id(peer))
	return due > 0.0 and Time.get_unix_time_from_system() >= due - RESPAWN_EARLY_SECS

## Where `peer`'s client respawns it: its bed, and its spawn or the place it joined at.
func _respawn_places(peer: int) -> Array:
	var out: Array = []
	var rec: Dictionary = root._registry.get_record(root._networking.get_player_id(peer))   # read only; a whole-record copy per report is waste
	var bed: Variant = BedStore.from_record(rec)
	if bed != null:
		out.append(WorldPos.to_scene(bed, Vector2i.ZERO))
	var joined: Dictionary = root._networking._m2.motion.joined_at.get(peer, {})
	if WorldPos.is_wire(rec.get("spawn", null)):
		out.append(WorldPos.from_wire(rec["spawn"]))
	elif not joined.is_empty():
		out.append(joined["pos"])
	return out

## The respawn jump was taken (`MotionGuard.place_used`): the next one needs another death.
func place_used(peer: int) -> void:
	root._registry.spend_respawn(root._networking.get_player_id(peer))

## A report past the respawn's due time that stood as travel AND is at a respawn place is from a body that needed no
## jump to get there: none is kept for walking away first (`MotionGuard.walked`). Anywhere else it may be a body whose
## fatal hit is still on the way (a stalled downlink), and its respawn is still to come (#1018).
func walked(peer: int, pos: Vector3) -> void:
	var due: float = root._registry.respawn_due_at(root._networking.get_player_id(peer))
	if due <= 0.0 or Time.get_unix_time_from_system() < due:
		return
	for place: Vector3 in _respawn_places(peer):
		if Vector2(pos.x - place.x, pos.z - place.z).length() <= MotionGuard.PLACE_SLACK_M:
			place_used(peer)
			return

## The network harness's own meeting point (its client reports it instead of a body). Never set by a shipped host.
var extra_places: Array = []

## Phase 385 — the highest `peer` may be at `pos` (`MotionGuard.height_limit`): the host's ground there, or the water a
## body floats on, plus `RISE_M`. Every column within a step counts, diagonals too: the body's capsule rests on a tile
## beside the one under its centre, and on a narrow wall that tile is the only high one.
func height_limit(peer: int, pos: Vector3) -> float:
	if root == null or root._voxel == null:
		return INF
	if root._chat != null and bool(root._chat.admin_moves_of(root._networking.get_player_id(peer))["fly"]):
		return INF
	for place: Vector3 in extra_places:
		if Vector2(pos.x - place.x, pos.z - place.z).length() <= MotionGuard.PLACE_SLACK_M:
			return place.y + MotionGuard.RISE_M
	var top: float = Hydrology.level_for(root._terrain, pos.x, pos.z)
	for dx in range(-STEP_TILES, STEP_TILES + 1):
		for dz in range(-STEP_TILES, STEP_TILES + 1):
			top = maxf(top, float(root._voxel.get_voxel_height_at(Vector2(pos.x, pos.z) + Vector2(dx, dz) * TerrainSlice.TILE_SIZE)))
	return top + MotionGuard.RISE_M

## The host's speed cap for `peer`: the lower of the on-foot, mounted and carried-body caps (0 = none applies).
func peer_speed_cap(peer: int) -> float:
	return _mount_wiring_combine(foot_speed_cap(peer), root._mount_wiring.peer_speed_cap(peer))

func _mount_wiring_combine(a: float, b: float) -> float:
	return root._mount_wiring.combine_caps(a, b)
