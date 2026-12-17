## Net harness step for the friends list (Phase 336), split out of `net_harness.gd` for its line cap. It runs right
## after `friend_request_received`, which leaves the host's body and the client's player friends (the harness runs one
## client process, so the host's own player is the other of the "two clients" in the roadmap criterion). The client sees the
## host in its synced list, online; it leaves, and the host's list shows it offline with a last-seen time; it comes
## back and removes the host, and both lists are empty.
extends RefCounted

const TAG := "friends_list_offline"
const DETAIL := "listed-offline-removed"
const LateSteps := preload("res://src/tests/net_harness_steps.gd")

func friends_list_offline(h: Node) -> void:
	var friends: Node = h._root._trade.friends
	if h._role == "host":
		var pid: String = h._live_bound_id()
		if pid == "" or not friends.are_friends("player", pid):
			h._report(TAG, "fail", "not_friends_after_request")
			return
		var offline: bool = await h._await_until(func() -> bool:
			# Both the host's projection and the list synced to the host's own UI show the client offline.
			var rows: Array = friends.list_for("player")
			var shown: Array = friends.synced_list
			return rows.size() == 1 and not bool(rows[0]["online"]) and float(rows[0]["last_seen"]) > 0.0 \
				and shown.size() == 1 and not bool(shown[0]["online"]),
			h._step_timeout() * 4.0)
		var removed: bool = offline and await h._await_until(func() -> bool:
			return friends.list_for("player").is_empty() and friends.synced_list.is_empty() and not friends.are_friends(pid, "player"),
			h._step_timeout() * 6.0)
		var ok := offline and removed
		h._report(TAG, h.verdict(ok, true), DETAIL if ok else "offline%d-removed%d" % [int(offline), int(removed)])
		return
	var net = h._root._networking
	var listed: bool = await h._await_until(func() -> bool:
		return friends.synced_list.size() == 1 and bool(friends.synced_list[0]["online"]), h._step_timeout() * 3.0)
	var handle: String = str(friends.synced_list[0]["handle"]) if listed else ""
	var me: String = str(net.own_character_id)
	# Leave long enough for the host to see it, then come back as the same character.
	net.disconnect_all()
	await h._await_settle(h.RECONNECT_WAIT_SECS * h._time_scale)
	net.chosen_character = me
	net.awaiting_character = false
	h._root._snapshot_pending = true
	h._root._handshake_elapsed = 0.0
	h._root._handshake_retries = 0
	h._root._snapshot_elapsed = 0.0
	var back := false
	if LateSteps.join_host(h) == OK:
		back = await h._await_until(func() -> bool: return not h._root._snapshot_pending, h._step_timeout() * 2.0)
	# The host resends the list on the rejoin; then the client removes the host and waits for the empty list.
	var relisted: bool = back and await h._await_until(func() -> bool: return friends.synced_list.size() == 1, h._step_timeout() * 2.0)
	if relisted:
		friends.remove("player", handle)
	var emptied: bool = relisted and await h._await_until(func() -> bool: return friends.synced_list.is_empty(), h._step_timeout() * 3.0)
	net.chosen_character = ""
	var ok := listed and handle != "" and back and relisted and emptied
	h._report(TAG, h.verdict(ok, true), DETAIL if ok else "listed%d-back%d-relisted%d-emptied%d" % [
		int(listed), int(back), int(relisted), int(emptied)])
