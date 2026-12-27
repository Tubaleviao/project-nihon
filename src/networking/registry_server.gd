extends Node
## Phase 298 — the registry: a headless boot role (`--registry [port]`) that keeps the table of public servers and
## answers list queries. Same Godot build as the game, no second stack.
##
## TCP on `port` (dual-stack): each connection carries one request — a host's heartbeat or a client's list query —
## and one reply (`RegistryWire`). Untrusted input on an open port, so: at most MAX_CONNECTIONS open at once and
## MAX_PER_IP from one address bucket (an IPv4 address or an IPv6 /64; more are closed unread), every frame
## size-capped, every exchange on a deadline, list queries rate-limited per bucket and their reply encoded once per
## table change. The
## back-probe (`RegistryTable`) goes out from one UDP socket (`ServerProbe`), so an entry is listed only once the
## host at the heartbeat's source IP answered on its status port.
##
## Phase 299 — the back-probe must come back signed by the entry's key over the probe's nonce. Every GOSSIP_S seconds
## (`gossip_ms`) the registry pushes its listed entries, GOSSIP_BATCH at a time, to every registry in `peers`
## (`--registries` on a registry boot), and takes the pushes of others through the table's rate-limited queue,
## verifying at most VERIFY_PER_POLL signatures a frame (VERIFY_PER_POLL_GD on the GDScript reference). A server
## announced to one registry so appears on the others, and a registry that goes away takes nothing with it.

const ClientInput := preload("res://src/networking/client_input.gd")   # Phase 397
const RegistryWire := preload("res://src/networking/registry_wire.gd")
const NetAddress := preload("res://src/networking/net_address.gd")
const RegistryTable := preload("res://src/networking/registry_table.gd")
const RegistryExchange := preload("res://src/networking/registry_exchange.gd")
const ServerProbe := preload("res://src/networking/server_probe.gd")
const RegistryClient := preload("res://src/networking/registry_client.gd")
const Ed25519 := preload("res://src/networking/ed25519_signature.gd")
const NativeLoader := preload("res://src/core/native_loader.gd")

const MAX_CONNECTIONS := 64
const MAX_PER_IP := 4
## Connections taken per frame at most, so a connect flood cannot stall the frame.
const MAX_ACCEPTS_PER_POLL := 32
const VERIFY_PER_POLL := 32
const VERIFY_PER_POLL_GD := 1

## Registries this one gossips with (addresses, `RegistryWire.parse_registry` rules).
var peers: Array = []
var gossip_ms: int = RegistryWire.GOSSIP_S * 1000
var gossip_rounds: int = 0
var _gossip := RegistryClient.new()
var _next_gossip_ms: int = 0
## Address buckets of `peers` (literals at start, resolved addresses once dialled).
var _peer_buckets: Dictionary = {}

var table := RegistryTable.new()
var _server: TCPServer = null
var _probe: ServerProbe = null
## Open exchanges: [RegistryExchange]
var _open: Array = []
var _last_sweep_ms: int = 0
const LIST_WINDOW_MS := 10000
const LIST_PER_WINDOW := 20
var _list_window_start: int = -LIST_WINDOW_MS
var _list_rate: Dictionary = {}
var _list_frame := PackedByteArray()
var _list_version: int = -1

## Listen on `port` (`bind_address` "*" is dual-stack). OK, or the error that stopped it.
func start(port: int, bind_address: String = "*") -> Error:
	stop()
	_server = TCPServer.new()
	var err := _server.listen(port, bind_address)
	if err != OK:
		_server = null
		return err
	_probe = ServerProbe.new()
	err = _probe.open()
	if err != OK:
		stop()
		return err
	print("[Registry] listening on port %d" % port)
	for p in peers:
		var a := RegistryWire.parse_registry(str(p))
		if bool(a["ok"]) and str(a["host"]).is_valid_ip_address():
			_peer_buckets[RegistryTable.bucket(str(a["host"]))] = true
	if not peers.is_empty():
		print("[Registry] gossiping with %s every %d s" % [", ".join(PackedStringArray(peers)), gossip_ms / 1000])
	return OK

func stop() -> void:
	_gossip.cancel()
	for x in _open:
		x.close()
	_open.clear()
	if _server != null:
		_server.stop()
		_server = null
	if _probe != null:
		_probe.close()
		_probe = null

func is_listening() -> bool:
	return _server != null and _server.is_listening()

func local_port() -> int:
	return _server.get_local_port() if _server != null else 0

func _process(_delta: float) -> void:
	poll()

func _exit_tree() -> void:
	stop()

func poll(now_ms: int = Time.get_ticks_msec()) -> void:
	if _server == null:
		return
	_accept(now_ms)
	for x in _open.duplicate():
		var was_pending: bool = x.state == RegistryExchange.PENDING
		x.poll(now_ms)
		if was_pending and x.state == RegistryExchange.DONE:
			x.reply_frame(reply_frame(x.peer_ip, x.message, now_ms))
			x.poll(now_ms)
		if x.finished():
			x.close()
			_open.erase(x)
	var budget := VERIFY_PER_POLL if NativeLoader.use_native(Ed25519.NATIVE, "verify") else VERIFY_PER_POLL_GD
	table.take_gossip(now_ms, budget)
	for p in table.probe_due():
		if _probe.query_ip(str(p["ip"]), int(p["status_port"]), str(p["key"]), now_ms, p["public_key"]):
			table.probe_sent(str(p["key"]), now_ms)
		else:
			break   # the probe's pending table is full: the rest stay due for a later frame
	for ans in _probe.poll(now_ms):
		var was_listed := bool(table.entries.get(str(ans["key"]), {}).get("listed", true))
		if table.probe_answered(str(ans["key"]), str(ans["ip"]), ans["status"], bool(ans["verified"]), now_ms) and not was_listed:
			print("[Registry] listed %s (%s)" % [RegistryTable.label(table.entries[str(ans["key"])]), ClientInput.clip(ans["status"]["world_name"])])
	_poll_gossip(now_ms)
	if now_ms - _last_sweep_ms >= 1000:
		_last_sweep_ms = now_ms
		for key in table.sweep(now_ms):
			print("[Registry] dropped %s" % str(key))

## Push the listed entries to every peer each gossip round (at least one push, empty or not, so the pull happens),
## and queue what each peer's reply carries back (push-pull): a registry or a `--peer-list` server that no peer names
## still learns the peers' lists.
func _poll_gossip(now_ms: int) -> void:
	if peers.is_empty():
		return
	if now_ms >= _next_gossip_ms and not _gossip.busy():
		_next_gossip_ms = now_ms + gossip_ms
		var listed := table.listed()
		var i := 0
		while true:
			_gossip.send_gossip(peers, listed.slice(i, i + RegistryWire.GOSSIP_BATCH), now_ms)
			i += RegistryWire.GOSSIP_BATCH
			if i >= listed.size():
				break
		gossip_rounds += 1
	for r in _gossip.poll(now_ms):
		var msg: Dictionary = r["message"]
		if str(r["ip"]) != "":
			_peer_buckets[RegistryTable.bucket(str(r["ip"]))] = true   # a peer's resolved address may gossip to us
		if not bool(r["ok"]) or str(msg.get("type", "")) != "gossip_ok":
			print("[Registry] gossip to %s failed: %s" % [r["registry"], str(msg.get("code", r["error"]))])
			continue
		table.queue_gossip(RegistryWire.decode_list({ "type": "gossip", "servers": msg.get("servers", []) }, "gossip"))

## True when `ip` is one of `peers` (a literal in the list, or an address one of them resolved to when this registry
## dialled it). Only peers' gossip is taken: anyone else's push gets the pull reply but adds nothing to the table, so a
## stranger cannot fill the pending table, crowd an address or make this registry probe addresses of its choosing.
func is_peer(ip: String) -> bool:
	return _peer_buckets.has(RegistryTable.bucket(ip))

## A random batch of the listed entries for a gossip reply.
func _pull_batch() -> Array:
	var listed := table.listed()
	if listed.size() <= RegistryWire.GOSSIP_BATCH:
		return listed
	var at := randi() % listed.size()
	return (listed.slice(at) + listed.slice(0, at)).slice(0, RegistryWire.GOSSIP_BATCH)

## The reply to one request from `ip`. Pure apart from the table and the list-query rate limit, so the suite drives
## it without sockets.
func handle(ip: String, msg: Dictionary, now_ms: int) -> Dictionary:
	match str(msg.get("type", "")):
		"heartbeat":
			var r := table.heartbeat(ip, msg, now_ms)
			if not bool(r["ok"]):
				return { "type": "error", "code": str(r["code"]) }
			return { "type": "heartbeat_ok", "listed": bool(r["listed"]), "interval_s": table.interval_s }
		"address":   # Phase 392: what the host signs into its entry
			if not _admit_list(ip, now_ms):
				return { "type": "error", "code": "rate_limited" }
			return { "type": "address", "ip": NetAddress.canonical_ip(ip) }
		"gossip":
			if not table.admit_gossip(ip, now_ms, is_peer(ip)):
				return { "type": "error", "code": "rate_limited" }
			var n := 0
			if is_peer(ip):
				n = table.queue_gossip(RegistryWire.decode_list(msg, "gossip"))
			var reply := RegistryWire.gossip(_pull_batch())
			reply["type"] = "gossip_ok"
			reply["queued"] = n
			return reply
		"list":
			if not _admit_list(ip, now_ms):
				return { "type": "error", "code": "rate_limited" }
			return _fit_list(table.listed())
	return { "type": "error", "code": "malformed" }

## The encoded reply. A list reply is encoded once per table version and reused, so list queries cost a copy, not a
## sort and an encode each.
func reply_frame(ip: String, msg: Dictionary, now_ms: int) -> PackedByteArray:
	var reply := handle(ip, msg, now_ms)
	if str(reply.get("type", "")) == "gossip_ok":
		return RegistryWire.frame(reply, RegistryWire.MAX_GOSSIP_BYTES)
	if str(reply.get("type", "")) != "list":
		return RegistryWire.frame(reply)
	if _list_frame.is_empty() or _list_version != table.version:
		_list_frame = RegistryWire.frame(reply, RegistryWire.MAX_LIST_BYTES)
		_list_version = table.version
	return _list_frame

## At most LIST_PER_WINDOW list and address queries per address bucket per LIST_WINDOW_MS: a client asks every 15 s, so this is
## generous for players behind one NAT and bounds what one source can pull.
func _admit_list(ip: String, now_ms: int) -> bool:
	if now_ms - _list_window_start >= LIST_WINDOW_MS:
		_list_window_start = now_ms
		_list_rate.clear()
	var b := RegistryTable.bucket(ip)
	var n := int(_list_rate.get(b, 0))
	if n >= LIST_PER_WINDOW or (n == 0 and _list_rate.size() >= RegistryTable.MAX_RATE_SOURCES):
		return false
	_list_rate[b] = n + 1
	return true

## The list reply, trimmed until its frame fits MAX_LIST_BYTES (long names on many entries).
static func _fit_list(servers: Array) -> Dictionary:
	var n := mini(servers.size(), RegistryWire.MAX_LIST)
	while true:
		var reply := RegistryWire.list_reply(servers.slice(0, n))
		if n == 0 or JSON.stringify(reply).to_utf8_buffer().size() <= RegistryWire.MAX_LIST_BYTES:
			return reply
		n = n * 3 / 4
	return {}

func _accept(now_ms: int) -> void:
	var taken := 0
	while _server.is_connection_available() and taken < MAX_ACCEPTS_PER_POLL:
		taken += 1
		var tcp := _server.take_connection()
		if tcp == null:
			break
		var ip := tcp.get_connected_host()
		if _open.size() >= MAX_CONNECTIONS or _open_from(RegistryTable.bucket(ip)) >= MAX_PER_IP:
			tcp.disconnect_from_host()
			continue
		_open.append(RegistryExchange.accept(tcp, RegistryWire.MAX_GOSSIP_BYTES, now_ms))

## Open connections from the address bucket `b` (an IPv4 address or an IPv6 /64).
func _open_from(b: String) -> int:
	var n := 0
	for x in _open:
		if RegistryTable.bucket(x.peer_ip) == b:
			n += 1
	return n
