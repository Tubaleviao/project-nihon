extends "res://src/core/wiring.gd"
## Phase 385 — what the motion guard (`motion_guard.gd`) asks the host about a peer: where it may appear without a host
## teleport, whether a respawn is owed to it, and how high its ground lets it stand. The speed cap is the road system's
## (`RoadWiring.peer_speed_cap`).

const BedStore := preload("res://src/world/bed_store.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")
const Hydrology := preload("res://src/terrain/hydrology.gd")
const MotionGuard := preload("res://src/networking/motion_guard.gd")
const TerrainSlice := preload("res://src/terrain/terrain_slice.gd")

const STEP_TILES := 2   ## tiles around the body whose tops bound its height

func _connect_all() -> void:
	if root != null and root._networking != null:
		var guard: MotionGuard = root._networking._m2.motion
		guard.places_of = places_of
		guard.place_used = place_used
		guard.walked = walked
		guard.respawn_owed = respawn_owed
		guard.height_limit = height_limit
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
