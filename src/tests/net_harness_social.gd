## Net harness step for blocking and letters (Phase 345). It runs right after `friends_list_offline`, with the client
## as player A and the host's own player as B. A blocks B and B's whisper and trade request are refused; A unblocks,
## they are friends again, B writes while A is disconnected and A receives the letter on reconnect.
extends RefCounted

const TAG := "block_and_letter"
const DETAIL := "refused-then-letter"
const LateSteps := preload("res://src/tests/net_harness_steps.gd")
const BlockRules := preload("res://src/social/block_rules.gd")
## The host's cue to the client that it has tried its refused intents (any catalog key the client can wait for).
const CUE := "social.letter.sent"
const LETTER := "meet me at the ford"

func block_and_letter(h: Node) -> void:
	if h._role == "host":
		await _host(h)
	else:
		await _client(h)

func _host(h: Node) -> void:
	var friends: Node = h._root._trade.friends
	# `friends_list_offline` reconnected the client, so the peer is read from the live connections.
	var bound := func() -> String:
		var peers: PackedInt32Array = h._root.multiplayer.get_peers()
		return str(h._root._networking.get_player_id(peers[0])) if peers.size() > 0 else ""
	await h._await_until(func() -> bool: return bound.call() != "", h._step_timeout() * 4.0)
	var pid: String = bound.call()
	if pid == "":
		h._report(TAG, "fail", "no_connected_peer")
		return
	_befriend(friends, pid)
	var blocked: bool = await h._await_until(func() -> bool: return friends.social.is_blocked(pid, "player"), h._step_timeout() * 4.0)
	var said: Array = []
	var cb := func(key: String, _args: Array, _target: String) -> void: said.append(key)
	GameBus.system_message.connect(cb)
	var handle: String = str(friends.handle_of.call(pid))
	var me: String = friends._canon("player")
	h._root._chat.handle_intent("/msg %s hello" % handle, me)
	var whisper_refused := said.has(BlockRules.UNAVAILABLE)
	var trade_refused: bool = str(h._root._trade.request_trade("player", pid).get("reason", "")) == BlockRules.UNAVAILABLE
	GameBus.system_message.disconnect(cb)
	GameBus.system_message.emit(CUE, [""], pid)
	var unblocked: bool = blocked and await h._await_until(func() -> bool: return not friends.social.is_blocked(pid, "player"), h._step_timeout() * 4.0)
	if unblocked:
		_befriend(friends, pid)
	var away: bool = unblocked and await h._await_until(func() -> bool: return not friends.store.is_online(pid), h._step_timeout() * 4.0)
	var left := false
	if away:
		h._root._chat.handle_intent("/msg %s %s" % [handle, LETTER], me)
		left = friends.store.letters_of(pid).size() == 1
	var delivered: bool = left and await h._await_until(func() -> bool:
		return friends.store.is_online(pid) and friends.store.letters_of(pid).is_empty(), h._step_timeout() * 6.0)
	# The client ends the friendship, so later steps start as before.
	var cleared: bool = delivered and await h._await_until(func() -> bool: return friends.friends_of(pid).is_empty(), h._step_timeout() * 4.0)
	var ok := blocked and whisper_refused and trade_refused and unblocked and left and delivered and cleared
	h._report(TAG, h.verdict(ok, true), DETAIL if ok else "blocked%d-whisper%d-trade%d-unblocked%d-left%d-delivered%d-cleared%d" % [
		int(blocked), int(whisper_refused), int(trade_refused), int(unblocked), int(left), int(delivered), int(cleared)])

func _client(h: Node) -> void:
	var friends: Node = h._root._trade.friends
	var cued := [false]
	var letters: Array = []
	var cue_cb := func(key: String, _args: Array, _target: String) -> void:
		if key == CUE:
			cued[0] = true
	var letter_cb := func(rows: Array) -> void: letters.append_array(rows)
	GameBus.system_message.connect(cue_cb)
	GameBus.letters_delivered.connect(letter_cb)
	var listed: bool = await h._await_until(func() -> bool: return friends.synced_list.size() == 1, h._step_timeout() * 4.0)
	var handle: String = str(friends.synced_list[0]["handle"]) if listed else ""
	if listed:
		friends.social.set_block("player", handle, true)
	var blocked: bool = listed and await h._await_until(func() -> bool:
		return friends.social.synced_blocked.size() == 1 and friends.synced_list.is_empty(), h._step_timeout() * 3.0)
	var tried: bool = blocked and await h._await_until(func() -> bool: return cued[0], h._step_timeout() * 4.0)
	if tried:
		await h._await_settle(1.5 * h._time_scale)   # past the host's per-party intent interval
		friends.social.set_block("player", handle, false)
	var again: bool = tried and await h._await_until(func() -> bool:
		return friends.social.synced_blocked.is_empty() and friends.synced_list.size() == 1, h._step_timeout() * 4.0)
	var back := false
	var got := false
	if again:
		var net = h._root._networking
		var me: String = str(net.own_character_id)
		net.disconnect_all()
		await h._await_settle(h.RECONNECT_WAIT_SECS * h._time_scale)
		net.chosen_character = me
		net.awaiting_character = false
		h._root._snapshot_pending = true
		h._root._handshake_elapsed = 0.0
		h._root._handshake_retries = 0
		h._root._snapshot_elapsed = 0.0
		if LateSteps.join_host(h) == OK:
			back = await h._await_until(func() -> bool: return not h._root._snapshot_pending, h._step_timeout() * 2.0)
		got = back and await h._await_until(func() -> bool:
			return letters.size() == 1 and str(letters[0]["text"]) == LETTER, h._step_timeout() * 3.0)
		net.chosen_character = ""
	var relisted: bool = got and await h._await_until(func() -> bool: return friends.synced_list.size() == 1, h._step_timeout() * 2.0)
	if relisted:
		friends.remove("player", handle)
	var cleared: bool = relisted and await h._await_until(func() -> bool: return friends.synced_list.is_empty(), h._step_timeout() * 3.0)
	GameBus.system_message.disconnect(cue_cb)
	GameBus.letters_delivered.disconnect(letter_cb)
	var ok := blocked and tried and again and back and got and cleared
	h._report(TAG, h.verdict(ok, true), DETAIL if ok else "listed%d-blocked%d-cued%d-again%d-back%d-got%d-cleared%d" % [
		int(listed), int(blocked), int(tried), int(again), int(back), int(got), int(cleared)])

## The host's player and `pid` become friends, without the range rule (the dedicated host has no body).
func _befriend(friends: Node, pid: String) -> void:
	var range_fn: Callable = friends.position_of
	friends.position_of = Callable()
	var made: Dictionary = friends.request("player", pid)
	friends.answer(str(made.get("id", "")), pid, true)
	friends.position_of = range_fn
