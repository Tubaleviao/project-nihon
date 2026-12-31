## Net harness step for the connection limits (Phase 389), split out of `net_harness.gd` for its line cap. It runs last,
## when the harness client is off the host.
extends RefCounted

const NetAddress := preload("res://src/networking/net_address.gd")

const TAG := "connection_limits"
const DETAIL := "one-address-thinned-idle-dropped-junk-bounded-one-join"
## Connections that say nothing: every slot of a default host.
const IDLE := 64
const JUNK := 150
## The handshake deadline while the step runs, in seconds.
const DEADLINE := 12.0

## A connection that talks and never proves a key: it answers nothing the host sends.
class Talker:
	extends "res://src/tests/stress_bot_slice.gd"

	func _route_h2c(_payload: Dictionary) -> void:
		pass

	func request_handshake() -> void:
		pass

## The talker in its own multiplayer branch, laid out as the main tree's slice (the RPC path must match).
static func _make_talker(h: Node) -> Array:
	var holder := Node.new()
	holder.name = "junk_talker"
	h.add_child(holder)
	h.get_tree().set_multiplayer(SceneMultiplayer.new(), holder.get_path())
	var game := Node.new()
	game.name = "Node"
	holder.add_child(game)
	var root := Node.new()
	root.name = "GameRoot"
	game.add_child(root)
	var slice := Talker.new()
	slice.name = "networking_slice"
	root.add_child(slice)
	return [holder, slice]

## Host side, before the client can dial: watch the peers and shorten the deadline.
static func arm(h: Node) -> void:
	if h._role == "host":
		h._root._networking._m2.gate.handshake_seconds = DEADLINE * h._time_scale

func connection_limits(h: Node) -> void:
	if h._role == "host":
		await _host(h)
	else:
		await _client(h)

## The receive channels of peers that proved no key. The client of the step before may still be leaving when this one
## starts, and a joined player's channels are not what the step measures.
static func _unkeyed_channels(net: Node) -> int:
	return net._recv_seen.keys().filter(func(k: String) -> bool: return not net._m2.peer_known(int(k.get_slice(":", 0)))).size()

func _host(h: Node) -> void:
	var net: Node = h._root._networking
	var gate: RefCounted = net._m2.gate
	var dropped_before: int = gate.dropped_total
	var repeats_before: int = gate.repeat_joins
	var joined: Array = []
	var on_joined := func(peer: int, _player: String, _re: bool) -> void: joined.append(peer)
	GameBus.player_joined.connect(on_joined)
	var seen := { "peers": 0, "channels": 0 }
	var watch := func() -> void:
		seen["peers"] = maxi(seen["peers"], h._root.multiplayer.get_peers().size())
		seen["channels"] = maxi(seen["channels"], _unkeyed_channels(net))
	var full: bool = await h._await_until(func():
		watch.call()
		return int(seen["peers"]) >= IDLE, h._step_timeout() * 4.0)
	# #1032 — counted as one address (loopback is exempt outside this check), all but the first few go at once.
	gate.limit_loopback = true
	var thinned: bool = full and await h._await_until(func() -> bool:
		watch.call()
		var here: int = h._root.multiplayer.get_peers().size()
		return here > 0 and here <= gate.per_address_limit + 1, DEADLINE * h._time_scale * 0.5)   # + 1: the last step's client may still be leaving
	gate.limit_loopback = false
	# Nobody proves a key, so every one of the rest goes at the deadline.
	var emptied: bool = full and await h._await_until(func():
		watch.call()
		return gate.dropped_total - dropped_before >= IDLE, h._step_timeout() * 4.0)
	var bounded: bool = int(seen["channels"]) <= 4
	var back: bool = emptied and await h._await_until(func(): return joined.size() >= 1, h._step_timeout() * 4.0)
	var ignored: bool = back and await h._await_until(func(): return gate.repeat_joins > repeats_before, h._step_timeout() * 3.0)
	GameBus.player_joined.disconnect(on_joined)
	var relay_off: bool = not (net.multiplayer as SceneMultiplayer).server_relay
	var ok := full and thinned and emptied and bounded and ignored and joined.size() == 1 and relay_off
	h._report(TAG, h.verdict(ok, true), DETAIL if ok else "peers%d-thinned%d-dropped%d-channels%d-joins%d-ignored%d-relayoff%d" % [seen["peers"], int(thinned),
		gate.dropped_total - dropped_before, seen["channels"], joined.size(), int(ignored), int(relay_off)])

func _client(h: Node) -> void:
	await h._await_settle(2.0 * h._time_scale)
	var a := NetAddress.parse(str(h._root._host_address))
	# One of the connections talks before its key handshake, a new made-up type each time.
	var made := _make_talker(h)
	var holder: Node = made[0]
	var talker: Node = made[1]
	talker.connect_to(str(a["host"]), int(a["port"]))
	var idle: Array = []
	for i in IDLE - 1:
		var peer := ENetMultiplayerPeer.new()
		if peer.create_client(str(a["host"]), int(a["port"])) == OK:
			peer.host.dtls_client_setup(str(a["host"]), TLSOptions.client_unsafe())
			idle.append(peer)
	var sent := [0]
	var up := {}
	var all_gone: bool = await h._await_until(func():
		for peer: ENetMultiplayerPeer in idle:
			if peer.get_connection_status() != MultiplayerPeer.CONNECTION_DISCONNECTED:
				peer.poll()
			if peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
				up[peer] = true
		if sent[0] < JUNK and talker._peer != null and talker._peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
			talker._deliver(1, { "type": "junk_%d" % sent[0] })
			sent[0] += 1
		return up.size() == idle.size() and idle.all(func(p: ENetMultiplayerPeer) -> bool:
			return p.get_connection_status() == MultiplayerPeer.CONNECTION_DISCONNECTED), h._step_timeout() * 8.0)
	for peer: ENetMultiplayerPeer in idle:
		peer.close()
	talker.disconnect_all()
	holder.queue_free()
	# The slots are free again: the real client joins, then asks to join a second time.
	h._root._snapshot_pending = true
	h._root._handshake_elapsed = 0.0
	h._root._handshake_retries = 0
	h._root._snapshot_elapsed = 0.0
	var back: bool = h._root._networking.join(str(a["host"]), int(a["port"])) == OK and await h._await_until(func():
		return not h._root._snapshot_pending, h._step_timeout() * 4.0)
	if back:
		h._root._networking.request_handshake()
		await h._await_settle(2.0 * h._time_scale)
	h._root._networking.disconnect_all()
	var ok: bool = all_gone and int(sent[0]) == JUNK and back
	h._report(TAG, h.verdict(ok, true), DETAIL if ok else "up%d-gone%d-junk%d-back%d" % [up.size(), int(all_gone), sent[0], int(back)])
