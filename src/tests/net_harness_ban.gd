## Net harness step for Phase 344 (moderation), split out of `net_harness.gd` for its line cap. The host makes the
## harness client an admin. The client process opens a second connection with a key of its own (a stress bot's slice, the
## shipped client wire), bans it by its handle, sees it told and dropped, sees the same key refused at the join
## handshake, lifts the ban and sees it join again.
extends RefCounted

const NetAddress := preload("res://src/networking/net_address.gd")
const PlayerKey := preload("res://src/networking/player_key.gd")
const TAG := "ban_second_client"
const DETAIL := "dropped-refused-back"

class Banned:
	extends "res://src/tests/stress_bot_slice.gd"
	var kicked_key := ""
	var refused_reason := ""
	var left_s := -1.0

	func _route_h2c(payload: Dictionary) -> void:
		match str(payload.get("type", "")):
			"kicked":
				kicked_key = str(payload.get("key", ""))
			"key_refused":   # not the shipped handler: it would end the harness client's own join on the shared bus
				refused_reason = str(payload.get("reason", ""))
				left_s = float(payload.get("left_s", -1.0))
			_:
				super._route_h2c(payload)

func ban_second_client(h: Node) -> void:
	await h._await_settle(1.0 * h._time_scale)
	if h._role == "host":
		await _host(h)
	else:
		await _client(h)

func _host(h: Node) -> void:
	var pid: String = h._live_bound_id()
	var chat: Node = h._root._chat
	if pid == "":
		h._report(TAG, "fail", "no_owner")
		return
	chat._admins[pid] = true
	var store: RefCounted = chat.moderation.store
	var banned: bool = await h._await_until(func() -> bool: return store.entries("bans").size() == 1, h._step_timeout() * 6.0)
	var key := str(store.entries("bans")[0]["key"]) if banned else ""
	var lifted: bool = banned and await h._await_until(func() -> bool: return store.entries("bans").is_empty(), h._step_timeout() * 6.0)
	var reg: Node = h._root._registry
	var back: bool = lifted and await h._await_until(func() -> bool:
		return reg.get_online_player_ids().any(func(id: String) -> bool: return reg.roster.key_of(reg.accounts.account_of(id)) == key),
		h._step_timeout() * 4.0)
	chat._admins.erase(pid)
	var logged: int = store.audit_lines().size()
	var ok := key != "" and back and logged >= 2
	h._report(TAG, h.verdict(ok, true), DETAIL if ok else "banned%d-key%d-lifted%d-back%d-logged%d" % [int(banned), int(key != ""), int(lifted), int(back), logged])

func _client(h: Node) -> void:
	var a := NetAddress.parse(str(h._root._host_address))
	var holder := Node.new()
	holder.name = "banned_client"
	h.add_child(holder)
	h.get_tree().set_multiplayer(SceneMultiplayer.new(), holder.get_path())
	var game := Node.new()
	game.name = "Node"
	holder.add_child(game)
	var root := Node.new()
	root.name = "GameRoot"
	game.add_child(root)
	var bot := Banned.new()
	bot.name = "networking_slice"
	root.add_child(bot)
	bot._m3.player_key = PlayerKey.ephemeral()
	var joined: bool = await _join(h, bot, a, func() -> bool: return bot.joined)
	var handle: String = bot.claimed_handle
	var tries := 0
	while joined and bot.kicked_key == "" and tries < 10:   # the host may not have made us an admin yet
		tries += 1
		GameBus.chat_intent.emit("/ban %s 1h harness" % handle, "")
		await h._await_until(func() -> bool: return bot.kicked_key != "", 2.0)
	var dropped: bool = bot.kicked_key.begins_with("moderation.refused.banned") and await h._await_until(func() -> bool:
		return bot._peer == null or bot._peer.get_connection_status() == MultiplayerPeer.CONNECTION_DISCONNECTED, h._step_timeout())
	bot.disconnect_all()
	await h._await_settle(1.0)
	var refused: bool = dropped and await _join(h, bot, a, func() -> bool: return bot.refused_reason != "" or bot.joined) \
		and bot.refused_reason == "banned" and bot.left_s > 0.0 and not bot.joined
	bot.disconnect_all()
	GameBus.chat_intent.emit("/unban %s" % handle, "")
	await h._await_settle(2.0 * h._time_scale)
	var back: bool = refused and await _join(h, bot, a, func() -> bool: return bot.joined)
	await h._await_settle(2.0 * h._time_scale)   # the host sees the player online before it goes
	bot.leave()
	await h._await_settle(1.0)
	bot.disconnect_all()
	holder.queue_free()
	var ok := joined and dropped and refused and back
	h._report(TAG, h.verdict(ok, true), DETAIL if ok else "joined%d-dropped%d-refused%d-back%d-why_%s" % [
		int(joined), int(dropped), int(refused), int(back), bot.refused_reason])

## Dial the host and drive the handshake until `done`.
func _join(h: Node, bot: Node, a: Dictionary, done: Callable) -> bool:
	bot.refused_reason = ""
	bot._m3.key_accepted = false
	if bot.connect_to(str(a["host"]), int(a["port"])) != OK:
		return false
	var asked := [false]
	return await h._await_until(func() -> bool:
		if not asked[0] and bot._peer != null and bot._peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
			asked[0] = true
			bot.request_handshake()
		return done.call(), h._step_timeout() * 3.0)
