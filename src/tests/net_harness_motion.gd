extends RefCounted
## Phase 385 — a client reports a body 400 m up, then 500 m away, and asks to mine through a 4000-length normal. The
## host refuses all three: its copy of the body never leaves the meeting point, the client is pulled back for each of
## the two moves, and no edit is recorded.

const DETAIL := "height-and-jump-pulled-back-edit-refused"
const NEAR_M := 40.0
const SECS := 6.0

func forged_motion_refused(h: Node) -> void:
	var ok := false
	var why := ""
	var net: Node = h._root._networking
	if h._role == "host":
		var peer: int = h._peer_id()
		# An earlier step left the client on `/fly`, which has no height limit: judged as a walker here.
		var bound: String = h._live_bound_id()
		var moves: Dictionary = h._root._chat.admin_moves_of(bound).duplicate()
		h._root._chat._send_moves(bound, 1.0, false)
		net._teleport_pending.erase(peer)
		var edits: int = h._root._voxel._edits.size()
		var worst := [0.0, 0]
		var on_state := func(from_peer: int, pos: Vector3) -> void:
			if from_peer == peer:
				worst[0] = maxf(worst[0], pos.distance_to(h.RENDEZVOUS))
				worst[1] += 1
		GameBus.remote_player_state.connect(on_state)
		var pulled: bool = await h._await_until(func() -> bool: return net._teleport_pending.has(peer), h._step_timeout() * 3.0)
		await h._await_settle(SECS * 2.0 * h._time_scale)
		GameBus.remote_player_state.disconnect(on_state)
		h._root._chat._send_moves(bound, float(moves["speed"]), bool(moves["fly"]))
		var made: int = h._root._voxel._edits.size() - edits
		ok = pulled and worst[1] > 0 and worst[0] < NEAR_M and made == 0
		why = "pulled=%s worst=%.1fm reports=%d edits=%d" % [pulled, worst[0], worst[1], made]
	else:
		var player: Node = h._root._player
		await h._await_until(func() -> bool: return not player.flying and is_equal_approx(player.admin_speed_factor, 1.0), h._step_timeout())
		await h._await_settle(1.0 * h._time_scale)
		var at: Vector3 = h.RENDEZVOUS
		GameBus.packet_send_requested.emit(1, { "type": "block_edit_intent", "action": "mine",
			"position": [at.x, 2.0, at.z], "normal": [4000.0, 0.0, 0.0] })
		var high: bool = await _pulled_back(h, at + Vector3(0.0, 400.0, 0.0))
		var far: bool = await _pulled_back(h, at + Vector3(500.0, 0.0, 0.0))
		# The host let the jump go as far as one second's walk: stand the body back at the meeting point for the next step.
		await h._await_settle(net.TELEPORT_PENDING_MSEC / 1000.0 + 0.5)
		var ground: float = h._root._voxel.get_voxel_height_at(Vector2(at.x, at.z))
		player.place_at_world_pos(h.WorldPos.from_world(at.x, ground + 1.0, at.z))
		h._report_position()
		ok = high and far
		why = "height=%s jump=%s" % [high, far]
	h._report("forged_motion_refused", h.verdict(ok, true), DETAIL if ok else why)

## Send the forged report until the host's teleport comes back (one may be lost behind an earlier pull-back's pause).
func _pulled_back(h: Node, forged: Vector3) -> bool:
	await h._await_settle(1.0 * h._time_scale)   # past the last pull-back
	var seen: int = h._teleports_seen.size()
	for i in 8:
		GameBus.packet_send_requested.emit(1, { "type": "player_moved", "position": [forged.x, forged.y, forged.z] })
		if await h._await_until(func() -> bool: return h._teleports_seen.size() > seen, 0.5 * h._time_scale):
			return true
	return false
