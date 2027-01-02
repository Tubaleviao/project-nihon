## Net harness step for moderation (Phase 344), split out of `net_harness.gd` for its line cap. It runs last, when the
## harness client is off the host: the client rejoins as an admin, a second player joins from the same process with a key
## of its own, and the admin bans it, sees it refused, and lets it in again.
extends RefCounted

const NetAddress := preload("res://src/networking/net_address.gd")
const PlayerKey := preload("res://src/networking/player_key.gd")
const Rules := preload("res://src/admin/moderation_rules.gd")

const TAG := "moderation_ban"
const DETAIL := "banned-dropped-refused-unbanned"
const ADMINS := "user://net_harness_admins_344.json"

## The second player: the stress bot's slice, keeping what the host said when it was removed or refused.
class Second:
	extends "res://src/tests/stress_bot_slice.gd"
	var removed_key := ""
	var refused_reason := ""

	func _route_h2c(payload: Dictionary) -> void:
		match str(payload.get("type", "")):
			"removed":
				removed_key = str(payload.get("key", "")).left(64)
			"key_refused":
				refused_reason = str(payload.get("reason", "")).left(32)
			_:
				super._route_h2c(payload)

## The second player in its own multiplayer branch, laid out as the main tree's slice (the RPC path must match).
static func _make_second(h: Node) -> Array:
	var holder := Node.new()
	holder.name = "second_player"
	h.add_child(holder)
	h.get_tree().set_multiplayer(SceneMultiplayer.new(), holder.get_path())
	var game := Node.new()
	game.name = "Node"
	holder.add_child(game)
	var root := Node.new()
	root.name = "GameRoot"
	game.add_child(root)
	var slice := Second.new()
	slice.name = "networking_slice"
	root.add_child(slice)
	slice._m3.player_key = PlayerKey.ephemeral()
	return [holder, slice]

func moderation_ban(h: Node) -> void:
	if h._role == "host":
		await _host(h)
	else:
		await _client(h)

func _host(h: Node) -> void:
	var chat: Node = h._root._chat
	var net: Node = h._root._networking
	var joined: Array = []
	var on_joined := func(_peer: int, player: String, _re: bool) -> void: joined.append(player)
	GameBus.player_joined.connect(on_joined)
	var refusals: int = net._m2.join_auth.refusals_total
	# The first to join is the harness client: list its account as an admin, as an operator would.
	var first: bool = await h._await_until(func(): return joined.size() >= 1, h._step_timeout() * 4.0)
	if first:
		var f := FileAccess.open(ADMINS, FileAccess.WRITE)
		f.store_string(JSON.stringify([h._root._registry.accounts.account_of(str(joined[0]))]))
		f.close()
		chat.admins_path = ADMINS
		chat._admins_mtime = -1
		chat.poll_admins_file()
	var banned: bool = first and await h._await_until(func(): return chat.moderation.store.bans().size() == 1, h._step_timeout() * 6.0)
	var refused: bool = banned and await h._await_until(func(): return net._m2.join_auth.refusals_total > refusals, h._step_timeout() * 4.0)
	var joined_at_refusal: int = joined.size()
	var lifted: bool = refused and await h._await_until(func(): return chat.moderation.store.bans().is_empty(), h._step_timeout() * 4.0)
	var back: bool = lifted and await h._await_until(func(): return joined.size() == 3 and joined[2] == joined[1], h._step_timeout() * 4.0)
	GameBus.player_joined.disconnect(on_joined)
	# This is the last step, so the host quits after it. On an emulated link the answer to the last rejoin is still
	# queued here when the host counts the join: stay until both players have left, which they do once they have it.
	if back:
		await h._await_until(func(): return h._root.multiplayer.get_peers().is_empty(), h._step_timeout() * 4.0)
	DirAccess.remove_absolute(ADMINS)
	var ok := back and joined_at_refusal == 2
	h._report(TAG, h.verdict(ok, true), DETAIL if ok else "first%d-banned%d-refused%d-joinedthen%d-lifted%d-back%d" % [int(first), int(banned),
		int(refused), joined_at_refusal, int(lifted), int(back)])

func _client(h: Node) -> void:
	await h._await_settle(2.0 * h._time_scale)
	var a := NetAddress.parse(str(h._root._host_address))
	h._root._snapshot_pending = true
	h._root._handshake_elapsed = 0.0
	h._root._handshake_retries = 0
	h._root._snapshot_elapsed = 0.0
	var admin: bool = h._root._networking.join(str(a["host"]), int(a["port"])) == OK and await h._await_until(func():
		return not h._root._snapshot_pending and h._root._ui != null and h._root._ui.is_admin, h._step_timeout() * 4.0)
	var made := _make_second(h)
	var holder: Node = made[0]
	var second: Node = made[1]
	var came: bool = admin and await _join(h, second, a, func() -> bool: return second.joined and second.claimed_handle != "")
	var dropped := false
	var refused := false
	var back := false
	if came:
		h._root._chat.submit("/ban %s 1h harness" % second.claimed_handle)
		dropped = await h._await_until(func(): return second.removed_key == Rules.key("banned") \
			and (second._peer == null or second._peer.get_connection_status() == MultiplayerPeer.CONNECTION_DISCONNECTED), h._step_timeout() * 3.0)
	if dropped:
		second.disconnect_all()
		refused = await _join(h, second, a, func() -> bool: return second.refused_reason != "" or second.joined) \
			and second.refused_reason == "banned" and not second.joined
	if refused:
		second.disconnect_all()
		h._root._chat.submit("/unban %s" % second.claimed_handle)
		var told: bool = await h._await_until(func(): return not h._chat_line("system", "key:" + Rules.key("didUnban"), "").is_empty(), h._step_timeout() * 3.0)
		back = told and await _join(h, second, a, func() -> bool: return second.joined)
		await h._await_settle(1.0 * h._time_scale)
	second.disconnect_all()
	holder.queue_free()
	h._root._networking.disconnect_all()
	h._report(TAG, h.verdict(back, true), DETAIL if back else "admin%d-came%d-dropped%d-refused%d-back%d" % [int(admin), int(came), int(dropped),
		int(refused), int(back)])

## Connect the second player and ask again, as a client's handshake retry does, until `done`.
func _join(h: Node, second: Node, a: Dictionary, done: Callable) -> bool:
	if second.connect_to(str(a["host"]), int(a["port"])) != OK:
		return false
	var asked := [Time.get_ticks_msec()]
	return await h._await_until(func():
		if not done.call() and second._peer != null and second._peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED \
				and Time.get_ticks_msec() - int(asked[0]) > 1000:
			asked[0] = Time.get_ticks_msec()
			second.request_handshake()
		return done.call(), h._step_timeout() * 4.0)
