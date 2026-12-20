## Net harness step for Phase 277 (other players' footsteps), split out of `net_harness.gd` for its line cap. The
## harness runs one client process, so the host's own body is the "first client" of the roadmap criterion: the host
## walks its body on the ground beside the client, and the client's audio wiring, fed only by the synced position
## (`remote_player_state`), traces that body's `footstep.<surface>` events. Both boots are headless, so `Sound` is
## off there: the client turns it on with tracing for the step alone and puts both back afterwards. The client
## reports the RENDEZVOUS point to the host, not its body, so for this step its body (the listener) is moved there
## locally (no report changes, so the host's speed guard sees nothing) and back home afterwards; the host walks
## beside the client's reported position.
extends RefCounted

const TAG := "remote_footsteps"
const DETAIL := "client_traced_host_steps"
const RemoteMotionRules := preload("res://src/networking/remote_motion_rules.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")
const PlayerSlice := preload("res://src/player/player_slice.gd")
const VoxelRay := preload("res://src/terrain/voxel_ray.gd")

## Host states sent, and the metres between two of them (a walk: well under `AudioWiring.SNAP_METRES`).
const WALK_STATES := 16
const WALK_STEP_M := 0.5
## Where the walk may start, from the client's last reported position (each inside the footstep's range), and the
## directions it may take: the first line whose ground no earlier step edited is walked (`_clean_line`).
const START_OFFSETS := [Vector3(2.0, 0.0, 2.0), Vector3(-2.0, 0.0, -2.0), Vector3(-6.0, 0.0, 4.0), Vector3(4.0, 0.0, -6.0)]
const DIRECTIONS := [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 0, -1)]
## Steps the client must trace: 8 m walked is five strides, two leaves room for a lossy link.
const STEPS_NEEDED := 2

func remote_footsteps(h: Node) -> void:
	if h._role == "host":
		await _host(h)
	else:
		await _client(h)


func _host(h: Node) -> void:
	var peers: PackedInt32Array = h._root.multiplayer.get_peers()
	var peer := peers[0] if peers.size() > 0 else 0
	var pid: String = h._root._networking.get_player_id(peer) if peer != 0 else ""
	if pid == "" or not h._root._networking.has_last_known_state(peer):
		h._report(TAG, "fail", "no_connected_peer")
		return
	var ready: bool = await h._await_client_ready("footsteps", pid)
	var interval: float = RemoteMotionRules.player_send_interval_s()
	var here: Vector3 = h._root._player.get_position()
	var line := _clean_line(h, h._root._networking.get_last_known_state(peer))
	if line.is_empty():
		h._report(TAG, "fail", "no_unedited_ground_near_client")
		return
	for i in WALK_STATES + 1:
		var at: Vector3 = line[0] + (line[1] as Vector3) * (WALK_STEP_M * float(i))
		at.y = float(h._root._voxel.get_voxel_height_at(Vector2(at.x, at.z)))   # on the ground, not floating
		_send(at)
		await h._await_settle(interval)
	await h._await_settle(3.0)
	_send(here)   # back where the body stands (a snap: no step), so later steps see the host where it is
	h._report(TAG, h.verdict(ready, true), DETAIL if ready else "client_never_arrived")


func _client(h: Node) -> void:
	var was_enabled: bool = Sound.enabled
	var was_tracing: bool = Sound.tracing
	Sound.enabled = true
	Sound.tracing = true
	Sound.trace.clear()
	var home: Dictionary = h._root._player.get_world_pos()
	var meet := WorldPos.from_world(h.RENDEZVOUS.x, h.RENDEZVOUS.y, h.RENDEZVOUS.z)
	GameBus.player_teleport.emit(meet)
	await h._await_until(func() -> bool: return h._root._chunk_manager.is_chunk_built(meet["chunk"]), h._step_timeout())
	var seen := { "n": 0 }
	var count := func(peer: int, _p: Vector3) -> void:
		if peer == h._root._networking.HOST_PEER_ID:
			seen["n"] = int(seen["n"]) + 1
	GameBus.remote_player_state.connect(count)
	var announced := {}
	var heard: bool = await h._await_until(func() -> bool:
		h._announce_ready("footsteps", announced)
		return _steps_traced() >= STEPS_NEEDED, h._step_timeout() * 3.0)
	var n := _steps_traced()
	GameBus.remote_player_state.disconnect(count)
	GameBus.player_teleport.emit(home)
	Sound.trace.clear()
	Sound.tracing = was_tracing
	Sound.enabled = was_enabled
	Sound.stop_all()
	h._report(TAG, h.verdict(heard, true), DETAIL if heard else "traced_%d_steps-%d_host_states" % [n, int(seen["n"])])


## `[start, direction]` of a walk beside `near` (world) over ground no earlier step edited, or [] when there is none.
## Earlier steps dig, flatten and build around the meeting point, and an edit there is not always on the client
## (out of its area when made); untouched ground is the generator's on both sides, so the client's support under
## the host's feet matches the height the host sends.
static func _clean_line(h: Node, near: Vector3) -> Array:
	for o in START_OFFSETS:
		for d in DIRECTIONS:
			var clean := true
			for i in WALK_STATES + 1:
				var at: Vector3 = near + (o as Vector3) + (d as Vector3) * (WALK_STEP_M * float(i))
				if h._root._voxel.has_edit_near(VoxelRay.tile_of(at, Vector3.ZERO), 2):
					clean = false
					break
			if clean:
				return [near + (o as Vector3), d]
	return []


static func _send(at: Vector3) -> void:
	GameBus.player_state_sync_requested.emit({ "position": at, "world_pos": WorldPos.from_world(at.x, at.y, at.z),
		"hp": float(PlayerSlice.MAX_HP), "max_hp": float(PlayerSlice.MAX_HP) })


## Positional footsteps the client's wiring played (its own player stands still, so these are the host's).
static func _steps_traced() -> int:
	var n := 0
	for p in Sound.trace:
		if str(p.get("event", "")).begins_with("footstep.") and str(p.get("spatial", "")) == "3d":
			n += 1
	return n
