## Net harness steps for encrypted game traffic (Phase 323), split out of `net_harness.gd` for its line cap. Each
## takes the running harness `h` and uses its role, root, waits and report exactly as a step there does. Both run
## after `version_refused`, when the harness client is already off the host.
extends RefCounted

const NetAddress := preload("res://src/networking/net_address.gd")

const RELAY_TAG := "dtls_relay_join"
const RELAY_DETAIL := "joined-through-relay-sealed"
const PLAIN_TAG := "dtls_plaintext_refused"
const PLAIN_DETAIL := "plaintext-client-unanswered"
## A chat line no other step sends, so the host knows the relayed client said it.
const CHAT_PROBE := "sealed line 323"
## How long the plaintext client keeps knocking, and how long the host watches for it (scaled by the link profile).
const PLAIN_ATTEMPT_SECS := 4.0
const PLAIN_LEAD_SECS := 1.0
## The client knocks from about 2 s after the host's watch opens (its echo wait, the 1 s relay drain and the lead)
## until about 6 s; the watch runs past that.
const PLAIN_WATCH_SECS := 10.0

## A UDP relay that forwards client datagrams to the host and back, keeping a copy of every one it forwards. Like a
## NAT, each client source address gets its own upstream socket: the join's pinned reconnect (Phase 228 review) dials
## from a new local port, and must not reach the host from the address of the connection it just dropped.
class RecordingRelay:
	extends RefCounted
	var listen := PacketPeerUDP.new()
	var host_ip := ""
	var host_port := 0
	## "ip|port" -> { ip, port, upstream: PacketPeerUDP }
	var routes: Dictionary = {}
	var recorded: Array = []

	func open(ip: String, port: int) -> Error:
		host_ip = ip
		host_port = port
		return listen.bind(0, ip)

	func port() -> int:
		return listen.get_local_port()

	## Forward whatever is waiting, both ways. Called every frame the relayed client is connected.
	func pump() -> void:
		while listen.get_available_packet_count() > 0:
			var pkt := listen.get_packet()
			var ip := listen.get_packet_ip()
			var from_port := listen.get_packet_port()
			var key := "%s|%d" % [ip, from_port]
			if not routes.has(key):
				var up := PacketPeerUDP.new()
				if up.connect_to_host(host_ip, host_port) != OK:
					continue
				routes[key] = { "ip": ip, "port": from_port, "upstream": up }
			recorded.append(pkt)
			(routes[key]["upstream"] as PacketPeerUDP).put_packet(pkt)
		for key in routes:
			var r: Dictionary = routes[key]
			var up: PacketPeerUDP = r["upstream"]
			while up.get_available_packet_count() > 0:
				var pkt := up.get_packet()
				recorded.append(pkt)
				listen.set_dest_address(str(r["ip"]), int(r["port"]))
				listen.put_packet(pkt)

	## How many recorded datagrams contain `needle`'s UTF-8 bytes.
	func count_containing(needle: String) -> int:
		var probe := needle.to_utf8_buffer()
		var n := 0
		for pkt in recorded:
			if _contains(pkt, probe):
				n += 1
		return n

	static func _contains(hay: PackedByteArray, needle: PackedByteArray) -> bool:
		if needle.is_empty() or hay.size() < needle.size():
			return false
		var first := needle[0]
		var i := hay.find(first)
		while i >= 0 and i + needle.size() <= hay.size():
			if hay.slice(i, i + needle.size()) == needle:
				return true
			i = hay.find(first, i + 1)
		return false

	func close() -> void:
		listen.close()
		for key in routes:
			(routes[key]["upstream"] as PacketPeerUDP).close()
		routes.clear()

## Phase 323 — the client rejoins through a recording UDP relay: the join completes and a chat line reaches the host,
## and no recorded datagram holds the account id the join claims or the chat line's text.
func dtls_relay_join(h: Node) -> void:
	if h._role == "host":
		# The host reports once the line arrives and does not wait for the peer to leave: the next step's watch then
		# starts while the client is still dialling through the relay, so a late disconnect cannot let the plaintext
		# client's knock fall before that watch opens.
		var fresh: Array = []
		var on_connected := func(id: int) -> void: fresh.append(id)
		h._root.multiplayer.peer_connected.connect(on_connected)
		var bound: bool = await h._await_until(func():
			return fresh.any(func(p: int) -> bool: return str(h._root._networking.get_player_id(p)) != ""), h._step_timeout() * 3.0)
		var said: bool = bound and await h._await_until(func(): return not h._chat_line("chat", CHAT_PROBE, "").is_empty(), h._step_timeout())
		h._root.multiplayer.peer_connected.disconnect(on_connected)
		var ok := bound and said
		h._report(RELAY_TAG, h.verdict(ok, true), RELAY_DETAIL if ok else "connected%d-bound%d-said%d" % [fresh.size(), int(bound), int(said)])
		return
	await h._await_settle(1.0 * h._time_scale)
	var a := NetAddress.parse(str(h._root._host_address))
	var account := str(h._root._networking.claimed_player_id)
	var relay := RecordingRelay.new()
	if not bool(a["ok"]) or account == "" or relay.open(str(a["host"]), int(a["port"])) != OK:
		relay.close()
		h._report(RELAY_TAG, "fail", "no_relay-addr%d-account%d" % [int(bool(a["ok"])), int(account != "")])
		return
	# Mirror `game_root._boot_client()`, as `reconnect_alive` does: a fresh join waits for its snapshot.
	h._root._snapshot_pending = true
	h._root._handshake_elapsed = 0.0
	h._root._handshake_retries = 0
	h._root._snapshot_elapsed = 0.0   # the snapshot deadline counts from this join, not from the last one
	var err: Error = h._root._networking.join(str(a["host"]), relay.port())
	var joined: bool = err == OK and await h._await_until(func():
		relay.pump()
		return not h._root._snapshot_pending, h._step_timeout() * 3.0)
	if joined:
		h._root._chat.submit(CHAT_PROBE)
	var echoed: bool = joined and await h._await_until(func():
		relay.pump()
		return not h._chat_line("chat", CHAT_PROBE, "").is_empty(), h._step_timeout())
	h._root._networking.disconnect_all()
	await h._await_until(func():   # let the disconnect cross the relay so the host sees the peer leave
		relay.pump()
		return false, 1.0 * h._time_scale)
	relay.close()
	var leaked_id := relay.count_containing(account)
	var leaked_chat := relay.count_containing(CHAT_PROBE)
	var ok := joined and echoed and relay.recorded.size() > 0 and leaked_id == 0 and leaked_chat == 0
	h._report(RELAY_TAG, h.verdict(ok, true), RELAY_DETAIL if ok else "joined%d-echoed%d-datagrams%d-id%d-chat%d" % [
		int(joined), int(echoed), relay.recorded.size(), leaked_id, leaked_chat])

## Phase 323 — a plaintext ENet client (no DTLS) knocking on the host's port never connects, so it never receives a
## `server_hello`, and the host sees no new peer and binds no player while it knocks.
func dtls_plaintext_refused(h: Node) -> void:
	if h._role == "host":
		var fresh: Array = []
		var joined: Array = []
		var on_connected := func(id: int) -> void: fresh.append(id)
		var on_joined := func(id: int, _player: String, _re: bool) -> void: joined.append(id)
		h._root.multiplayer.peer_connected.connect(on_connected)
		GameBus.player_joined.connect(on_joined)
		await h._await_settle(PLAIN_WATCH_SECS * h._time_scale)
		h._root.multiplayer.peer_connected.disconnect(on_connected)
		GameBus.player_joined.disconnect(on_joined)
		var ok := fresh.is_empty() and joined.is_empty()
		h._report(PLAIN_TAG, h.verdict(ok, true), PLAIN_DETAIL if ok else "connected%d-bound%d" % [fresh.size(), joined.size()])
		return
	await h._await_settle(PLAIN_LEAD_SECS * h._time_scale)
	var a := NetAddress.parse(str(h._root._host_address))
	var plain := ENetConnection.new()
	var events: Array = []
	if bool(a["ok"]) and plain.create_host(1) == OK and plain.connect_to_host(str(a["host"]), int(a["port"])) != null:
		await h._await_until(func():
			var ev: Array = plain.service(0)
			# A connect attempt that times out ends in EVENT_DISCONNECT, which is the refusal itself: only a
			# connect or a received packet would mean the host answered in plaintext.
			if int(ev[0]) == ENetConnection.EVENT_CONNECT or int(ev[0]) == ENetConnection.EVENT_RECEIVE:
				events.append(int(ev[0]))
			return false, PLAIN_ATTEMPT_SECS * h._time_scale)
		plain.destroy()
	else:
		h._report(PLAIN_TAG, "fail", "no_plain_client")
		return
	var ok := events.is_empty()
	h._report(PLAIN_TAG, h.verdict(ok, true), PLAIN_DETAIL if ok else "events-%s" % ",".join(PackedStringArray(events.map(str))))
