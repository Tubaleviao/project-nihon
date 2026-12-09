extends RefCounted
## Phase 319 — net harness steps split out of `net_harness.gd` for its line cap; `h` is the running harness.


static func run_gesture_synced(h: Node) -> void:
	if h._role == "host":
		var peers: PackedInt32Array = h._root.multiplayer.get_peers()
		var pid: String = h._root._networking.get_player_id(peers[0]) if peers.size() > 0 else ""
		if pid == "":
			h._report("gesture_synced", "fail", "no_connected_peer")
			return
		# A client that reaches this step after the rest heal has already topped the peer up sees no heal.
		if not await h._await_client_ready("gesture", pid):
			h._report("gesture_synced", "fail", "client_never_arrived")
			return
		await h._await_settle(1.0)
		# The host checks `requiresGround` against the terrain under the peer's last report; the harness
		# client reports from a fixed height, so stand its recorded position on the ground first.
		var seen: Vector3 = h._root._networking.get_last_known_state(peers[0])
		var floor_y: float = h._root._voxel.get_voxel_height_at(Vector2(seen.x, seen.z))
		h._root._networking._last_known_states[peers[0]] = Vector3(seen.x, floor_y, seen.z)
		h._root._registry.record_simulated_hp(pid, h._root._registry.max_hp_of(pid) * 0.5)   # the client starts hurt too
		h._root._gesture_wiring.seat_probe = func(_iid: String) -> float: return h.HARNESS_SEAT_LIFT
		GameBus.gesture_intent.emit("Sit", pid)
		var peer_seated: bool = h._root._gesture.held_id(pid) == "Sit"   # decided on the spot, by the host
		# Phase 196 — a pose now ends on a vertical move too, and the client keeps reporting from h.RENDEZVOUS'
		# height (out of the creatures' reach): anchor the pose there, not on the floor the check stood it on.
		if peer_seated:
			h._root._gesture._held[pid]["origin"] = seen
		await h._await_settle(2.0)
		# The listen host's own avatar of the peer wears the same lift (when this host draws one).
		var view: String = h._root._character.get_peer_character(peers[0])
		var host_lift: float = float(h._root._character._instances.get(view, {}).get("seat_lift", h.HARNESS_SEAT_LIFT))
		var lift_ok: bool = absf(host_lift - h.HARNESS_SEAT_LIFT) < 0.001
		# The host sits too, then the client "joins afterwards": the join handler hands it the host's pose.
		# The host's body has no floor under it in the harness, so its own ground check cannot be the subject here.
		h._root._gesture.request(h._root._gesture_wiring._local_id(), "SitGround", true, true, h._root._player.get_position())
		await h._await_settle(0.5)
		h._root._gesture_wiring._on_player_joined(peers[0], pid, true)
		await h._await_settle(6.0)   # the client reads both poses before this process (the last step) exits
		h._report("gesture_synced", h.verdict(peer_seated and lift_ok, true),
			"seated" if peer_seated and lift_ok else ("host_refused" if not peer_seated else "host_view_lift_%.2f" % host_lift))
		return
	var ch: Node = h._root._character
	var iid: String = ch.get_player_character()
	if iid == "":
		h._report("gesture_synced", "fail", "client_has_no_avatar")
		return
	h._root._player.set_hp(h._root._player.max_hp * 0.5)   # hurt, so the host's rest heal has room
	var hp0: float = h._root._player.get_hp()
	var loco = ch._instances[iid]["locomotion"]
	var announced := {}
	var own: bool = await h._await_until(func():
		h._announce_ready("gesture", announced)   # the host seats this peer only after this
		return loco.is_gesture_held() and loco.gesture_clip == "sit", h._step_timeout() * 4.0)
	var lift: float = float(ch._instances[iid].get("seat_lift", -1.0))
	var same_lift: bool = absf(lift - h.HARNESS_SEAT_LIFT) < 0.001
	var healed: bool = await h._await_until(func(): return h._root._player.get_hp() > hp0, h._step_timeout() * 4.0)   # the rest heal ticks on the host; a slow wan_bad runner needs the same slack as the seat wait
	var late: bool = await h._await_until(func(): return h._root._gesture_wiring._remote_poses.get(1, "") == "SitGround", h._step_timeout())
	var ok := own and same_lift and healed and late
	h._report("gesture_synced", h.verdict(ok, true), "seated" if ok else ("own_missing" if not own else (
		"lift_%.2f" % lift if not same_lift else ("not_healed" if not healed else "late_join_missing"))))
