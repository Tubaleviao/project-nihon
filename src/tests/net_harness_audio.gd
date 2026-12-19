## Net harness step for Phase 277 (other players' footsteps), split out of `net_harness.gd` for its line cap. The
## harness runs one client process, so the host's own body is the "first client" of the roadmap criterion: the host
## walks its body on the ground beside the client, and the client's audio wiring, fed only by the synced position
## (`remote_player_state`), traces that body's `footstep.<surface>` events. Both boots are headless, so `Sound` is
## off there: the client turns it on with tracing for the step alone and puts both back afterwards.
extends RefCounted

const TAG := "remote_footsteps"
const DETAIL := "client_traced_host_steps"
const RemoteMotionRules := preload("res://src/networking/remote_motion_rules.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")
const PlayerSlice := preload("res://src/player/player_slice.gd")

## Host states sent, and the metres between two of them (a walk: well under `AudioWiring.SNAP_METRES`).
const WALK_STATES := 16
const WALK_STEP_M := 0.5
## Where the walk starts, from the client's last reported position (inside the footstep's range).
const START_OFFSET := Vector3(2.0, 0.0, 2.0)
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
	var start: Vector3 = h._root._networking.get_last_known_state(peer) + START_OFFSET
	for i in WALK_STATES + 1:
		var at := start + Vector3(WALK_STEP_M * float(i), 0.0, 0.0)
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
	var announced := {}
	var heard: bool = await h._await_until(func() -> bool:
		h._announce_ready("footsteps", announced)
		return _steps_traced() >= STEPS_NEEDED, h._step_timeout() * 3.0)
	var n := _steps_traced()
	Sound.trace.clear()
	Sound.tracing = was_tracing
	Sound.enabled = was_enabled
	Sound.stop_all()
	h._report(TAG, h.verdict(heard, true), DETAIL if heard else "traced_%d_steps" % n)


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
