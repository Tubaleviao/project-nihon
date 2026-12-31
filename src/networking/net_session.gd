extends RefCounted
## The host session: hosting, the registry heartbeat, the status server, hello and snapshots, teleports, redaction (with the identity walk it uses), the host-to-client router `_route_h2c` and the character roster. Methods moved verbatim out of `networking_slice.gd` (Phase 154, renamed Phase 257). `sl` is the owning slice; each moved method keeps a forwarder there. Does not hold: the client-to-host router and packet senders (`net_packets.gd`) or state relay and looks (`net_relay.gd`).

const Gathered := preload("res://src/chat/gathered.gd")
const HeldItem := preload("res://src/character/held_item.gd")
const ComboChain := preload("res://src/battle/combo_chain.gd")
const WorkRefusal := preload("res://src/core/work_refusal.gd")
var sl: Node
## Phase 196 — the most HP one `player_healed` packet may restore (one regen interval at any sane rate).
const MAX_REST_HEAL := 1000.0

const ServerStatus := preload("res://src/networking/server_status.gd")
const StatusServer := preload("res://src/networking/status_server.gd")
const RegistryHeartbeat := preload("res://src/networking/registry_heartbeat.gd")
const HostTls := preload("res://src/networking/host_tls.gd")   # Phase 323
const PortabilityHost := preload("res://src/networking/portability_host.gd")
const DeltaStore := preload("res://src/networking/delta_store.gd")
const HostKey := preload("res://src/networking/host_key.gd")   # Phase 299
const RegistryServer := preload("res://src/networking/registry_server.gd")
## Phase 299 — this host's signing key (`HostKey`), loaded when it starts hosting; {} before.
var host_key: Dictionary = {}
## Phase 230 — issues and imports progress deltas (host only).
var portability: RefCounted
## Phase 299 — client: the host key the host's hello named (hex), "" before a hello.
var hello_host_key: String = ""
## Phase 228 — client: this player's key (`PlayerKey`; game_root loads it, an empty one is made in memory on first
## use), the id a pre-Phase-228 build cached (sent once in the proof so the host can bind that account to the
## key), and whether the host accepted our key on this connection.
const PlayerKey := preload("res://src/networking/player_key.gd")
const JoinAuth := preload("res://src/networking/join_auth.gd")
var player_key: Dictionary = {}
## Phase 364 — client: the menu's character profile ({ id, name, gender, hair, hairColor, skinColor, eyeColor, eyes }; {} for none). The join
## intent carries it (the host maps it to one of this account's characters there) and presents its deltas.
var profile: Dictionary = {}
var legacy_id: String = ""
## Phase 337 (#863): the fingerprint of the host that minted `legacy_id`; "" (an old cache) means no host gets it.
var legacy_host_fp: String = ""
var key_accepted: bool = false
## Phase 228 — client: the host key (hex) this join expects, from the public list's signed row; "" for a typed
## address (trust on first use). A challenge naming another key is not signed. Host fingerprints that refused our
## legacy id (`legacyBound`): it is not sent to them again this run (a host's word never deletes the cached file).
var expected_host_key: String = ""
var _legacy_refused_by: Dictionary = {}
## Phase 228 review — host: this host's DTLS certificate (PEM) and its hash (`HostTls.cert_hash`), set by `host`.
## The `server_hello` carries both, signed by the host key, and a join proof signs the hash.
var dtls_cert_pem: String = ""
var dtls_cert_hash: String = ""
## Phase 228 review — client: the join's target, the certificate the next `join` to it pins (taken by that join, so a
## later join starts unpinned again), the hash this connection pinned ("" unverified) and whether the host's
## `server_hello` vouched for it. No key packet goes out before `cert_verified` (`HostTls` header).
var _join_target: Dictionary = {}
var _pin_next: Dictionary = {}
var pinned_cert_hash: String = ""
var cert_verified: bool = false
var _challenge_host_fp: String = ""
## Phase 299 — `--peer-list`: the list this public host serves on its TCP game port, or null.
var peer_list: Node = null
## Phase 298 — the heartbeat to the registries while a public host plays (a child of the slice), null otherwise.
var heartbeat: Node = null
var status_region: String = ""
var public_addresses: Array = []   # Phase 392: `--public-address`
var _status_port: int = 0
## Phase 297 — the host's status port (a child of the slice while hosting), null otherwise.
var status_server: Node = null
## Phase 297 — what the status answer reports beside the live counts: the world's name, the players this process
## hosts itself (1 on a listen host) and the connection cap.
var status_world_name: String = ""
var status_local_players: int = 0
var _max_clients: int = 0
var _game_port: int = 0

## Phase 302 — the host's copy of the planet bake (serving and fetching).
var bake: RefCounted
## Phase 320 — host: when the newest teleport to each peer leaves the (emulated) link, in ticks ms: peer -> ms. The net harness starts the landing deadline there.
var teleport_due_ms: Dictionary = {}
## When the packet `_deliver` last accepted goes out (ticks ms): now, or the emulator's scheduled delivery.
var _last_due_ms: int = 0

func _init(slice: Node) -> void:
	sl = slice
	bake = preload("res://src/networking/bake_net.gd").new(slice)
	GameBus.peer_connected.connect(_send_server_hello)
	GameBus.dig_credit_synced.connect(_on_dig_credit_synced)   # Phase 370

## Start an authoritative ENet server. Sets the slice to HOST role.
## Prints one boot line on success (the same line a dedicated server and a
## listen host both emit) so CI can assert the server actually came up rather
## than merely failing to crash.
##
## Phase 297 — `opts`: `bind` (default "*": one dual-stack socket, IPv4 alone where the OS has no IPv6),
## `status_port` (default the game port + 1; 0 turns it off), `world_name` and `local_players` for the status answer.
func host(port: int = sl.DEFAULT_PORT, max_clients: int = sl.DEFAULT_MAX_CLIENTS, opts: Dictionary = {}) -> Error:
	sl._peer = ENetMultiplayerPeer.new()
	var bind_address := str(opts.get("bind", "*"))
	sl._peer.set_bind_ip(bind_address)
	var err = sl._peer.create_server(port, max_clients)
	if err != OK:
		sl.Diag.error("NetworkingSlice: failed to create server on %s port %d — %s" % [bind_address, port, error_string(err)])
		return err
	# Phase 323 — DTLS before any peer connects, and mandatory: a host that cannot set it up does not host.
	var pair := HostTls.load_or_create(str(opts.get("tls_dir", "user://")))
	var tls: TLSOptions = TLSOptions.server(pair["key"], pair["cert"]) if pair["key"] != null and pair["cert"] != null else null
	err = sl._peer.host.dtls_server_setup(tls) if tls != null else ERR_CANT_CREATE
	if err != OK:
		sl._peer.close()
		sl._peer = null
		sl.Diag.error("NetworkingSlice: DTLS setup failed on port %d — %s; not hosting" % [port, error_string(err)])
		return err
	sl._role = sl.Role.HOST
	if sl.multiplayer is SceneMultiplayer:
		(sl.multiplayer as SceneMultiplayer).server_relay = false   # Phase 389: clients never reach each other through the host
	sl._m2.gate.set_slots(max_clients)
	dtls_cert_pem = (pair["cert"] as X509Certificate).save_to_string()
	dtls_cert_hash = HostTls.cert_hash(pair["cert"])
	sl._attach_peer()
	host_key = HostKey.load_or_create(str(opts.get("key_dir", opts.get("tls_dir", "user://"))))   # Phase 299
	# Phase 364 — a menu world's listen host signs its deltas with this world's own id and keeps its portability state
	# in the world's folder: the key is shared by every local world, and each world's ledger is its own.
	var own_world := str(opts.get("world_id", ""))
	var signing := host_key.duplicate()
	signing["key_world_id"] = str(host_key.get("world_id", ""))   # review: the shared key's id is never another world's
	if HostKey.hex_bytes(own_world, HostKey.WORLD_ID_BYTES).size() == HostKey.WORLD_ID_BYTES:
		signing["world_id"] = own_world
	portability = PortabilityHost.new(signing, str(opts.get("import_policy", "local")), opts.get("trusted_hosts", []),
			str(opts.get("portability_dir", opts.get("key_dir", opts.get("tls_dir", "user://")))),   # Phase 230
			own_world != "" and signing["world_id"] == own_world, str(opts.get("key_dir", "")) if opts.has("portability_dir") else "")
	_max_clients = max_clients
	_game_port = port
	status_world_name = str(opts.get("world_name", status_world_name))
	status_local_players = int(opts.get("local_players", status_local_players))
	print("[Server] listening on port %d, max_clients %d" % [port, max_clients])
	status_region = str(opts.get("region", ""))
	public_addresses = opts.get("public_addresses", [])
	start_status(int(opts.get("status_port", ServerStatus.default_status_port(port))), bind_address)
	if bool(opts.get("public", false)):
		start_heartbeat(opts.get("registries", []) as Array)
	if bool(opts.get("peer_list", false)):
		start_peer_list(port, bind_address, opts.get("registries", []) as Array)
	return OK

## Phase 299 — `--peer-list`: this host also answers list queries, on TCP at its game port (the game itself is UDP),
## for the servers it has seen: a registry of its own that gossips with `registries`, so a client that knows any such
## server can bootstrap the list from it when every registry is down.
func start_peer_list(port: int, bind_address: String, registries: Array) -> void:
	stop_peer_list()
	var reg: Node = RegistryServer.new()
	reg.name = "PeerList"
	reg.peers = registries
	var err: Error = reg.start(port, bind_address)
	if err != OK:
		sl.Diag.warn("NetworkingSlice: --peer-list could not listen on TCP %d — %s" % [port, error_string(err)])
		reg.free()
		return
	peer_list = reg
	sl.add_child(reg)
	print("[Server] peer list on TCP port %d" % port)

func stop_peer_list() -> void:
	if peer_list != null and is_instance_valid(peer_list):
		peer_list.stop()
		if peer_list.get_parent() != null:
			peer_list.get_parent().remove_child(peer_list)
		peer_list.free()
	peer_list = null

## Connect to a remote host over DTLS (Phase 323: no plaintext fallback). Sets the slice to CLIENT role.
## Phase 228 review: the first connection is unverified and only reads the host's signed certificate; `_check_host_cert`
## then connects again pinned to it (`HostTls` header).
func join(address: String, port: int) -> Error:
	var target := "%s:%d" % [address, port]
	var pin: X509Certificate = _pin_next.get("cert", null) if str(_pin_next.get("target", "")) == target else null
	_pin_next = {}
	_join_target = { "address": address, "port": port }
	pinned_cert_hash = HostTls.cert_hash(pin)
	cert_verified = false
	hello_host_key = ""
	sl.own_character_id = ""   # #866: deltas are kept only for the character THIS host assigns
	sl._peer = ENetMultiplayerPeer.new()
	var err: Error = sl._peer.create_client(address, port)
	if err == OK:   # before the first service call, so the connect itself goes out over DTLS
		err = sl._peer.host.dtls_client_setup(address,
				HostTls.pinned_client_options(pin) if pin != null else HostTls.client_options())
	if err != OK:
		sl._peer.close()
		sl._peer = null
		sl.Diag.error("NetworkingSlice: failed to connect to %s:%d — %s" % [address, port, error_string(err)])
		return err
	sl._role = sl.Role.CLIENT
	sl._attach_peer()
	return OK

## Phase 298 — announce this host to `registries`. A registry lists a host only once it answers on its status port,
## so a host whose status port is off (or did not open) is not announced.
func start_heartbeat(registries: Array) -> void:
	stop_heartbeat()
	if status_server == null:
		sl.Diag.warn("NetworkingSlice: --public needs the status port; this host is not announced")
		return
	if registries.is_empty():
		sl.Diag.warn("NetworkingSlice: --public with no registry configured; this host is not announced")
		return
	heartbeat = RegistryHeartbeat.new()
	heartbeat.name = "RegistryHeartbeat"
	heartbeat.registries = registries
	heartbeat.info = heartbeat_info
	heartbeat.key = host_key
	heartbeat.public_addresses = public_addresses
	sl.add_child(heartbeat)
	print("[Server] public: announcing to %s" % ", ".join(PackedStringArray(registries)))

func stop_heartbeat() -> void:
	if heartbeat != null and is_instance_valid(heartbeat):
		if heartbeat.get_parent() != null:
			heartbeat.get_parent().remove_child(heartbeat)
		heartbeat.free()
	heartbeat = null

## The heartbeat's fields: the status answer's, plus the status port and region.
func heartbeat_info() -> Dictionary:
	var info := status_info()
	info["status_port"] = _status_port
	info["region"] = status_region
	return info

## Phase 297 — open the status port beside the game port (0 = off). A port that will not bind is logged and the
## host plays on without it: discovery is a convenience, the game port is the game.
func start_status(status_port: int, bind_address: String = "*") -> void:
	stop_status()
	if status_port <= 0:
		print("[Server] status port off")
		return
	status_server = StatusServer.new()
	status_server.name = "StatusServer"
	status_server.info = status_info
	status_server.key = host_key
	var err: Error = status_server.start(status_port, bind_address)
	if err != OK:
		sl.Diag.warn("NetworkingSlice: status port %d did not open — %s; LAN discovery will not list this host" % [status_port, error_string(err)])
		status_server.free()
		status_server = null
		return
	sl.add_child(status_server)
	_status_port = status_server.local_port()
	print("[Server] status port %d" % status_port)

func stop_status() -> void:
	stop_heartbeat()
	if status_server != null and is_instance_valid(status_server):
		status_server.stop()
		if status_server.get_parent() != null:
			status_server.get_parent().remove_child(status_server)
		status_server.free()
	status_server = null

## The status answer's live fields.
func status_info() -> Dictionary:
	return {
		"protocol": ServerStatus.PROTOCOL_VERSION,
		"game_port": _game_port,
		"players": sl._player_ids.size() + status_local_players,
		"max_players": _max_clients + status_local_players,
		"game_version": str(ProjectSettings.get_setting("application/config/version", "")),
		"world_name": status_world_name,
	}

## Phase 297 — host → a peer that just connected: the protocol this host speaks, before anything else, so a client
## of another version stops at once with a reason instead of misbehaving.
func _send_server_hello(peer_id: int) -> void:
	if sl._role != sl.Role.HOST or peer_id <= 1:
		return
	sl._deliver(peer_id, { "type": "server_hello", "protocol": ServerStatus.PROTOCOL_VERSION,
		"game_version": ServerStatus.game_version(),   # #706
		"host_key": (host_key.get("public_key", PackedByteArray()) as PackedByteArray).hex_encode(),   # Phase 299
		"dtls_cert": dtls_cert_pem, "dtls_sig": _dtls_cert_signature() })   # Phase 228 review

var _cert_sig_message: PackedByteArray = PackedByteArray()
var _cert_sig_hex: String = ""

## Phase 228 review — host: the host key's signature over its DTLS certificate (`HostTls.cert_message`), hex.
func _dtls_cert_signature() -> String:
	var seed: PackedByteArray = host_key.get("seed", PackedByteArray())
	if seed.is_empty() or dtls_cert_hash == "":
		return ""
	# The message is the same for every peer (host fingerprint + certificate hash), and an Ed25519 signature is
	# deterministic: sign once. In the GDScript fallback a signature costs ~0.2 s of the host's tick, and it was paid
	# twice per join (the unverified and the pinned connection), which starved a crowd's handshakes.
	var message := HostTls.cert_message(str(host_key.get("fingerprint", "")), dtls_cert_hash)
	if _cert_sig_message != message or _cert_sig_hex == "":
		_cert_sig_message = message
		_cert_sig_hex = JoinAuth.Ed25519.sign(seed, message).hex_encode()
	return _cert_sig_hex

## Phase 228 review — client: the host's `server_hello` names its key and vouches for its DTLS certificate. On an
## unverified connection the client pins that certificate and connects again; on a pinned one it checks the host sent
## the certificate DTLS accepted, and only then starts the key handshake. A certificate the host key did not sign, or
## a key that is not the listed one, ends the join.
func _check_host_cert(payload: Dictionary) -> void:
	if sl._role != sl.Role.CLIENT or cert_verified:
		return
	var host_pk := HostKey.hex_bytes(payload.get("host_key", null), 32)
	var cert := HostTls.parse_cert(payload.get("dtls_cert", null))
	var sig := HostKey.hex_bytes(payload.get("dtls_sig", null), JoinAuth.Ed25519.SIGNATURE_BYTES)
	var hash := HostTls.cert_hash(cert)
	if host_pk.is_empty() or cert == null or sig.is_empty() \
			or not _cert_sig_valid(host_pk, hash, sig):
		_leave("[Networking] the host's DTLS certificate is not signed by its key — leaving", "menu.join.fail_host_cert")
		return
	if expected_host_key != "" and host_pk.hex_encode() != expected_host_key:
		_leave("[Networking] the host's key is not the listed one — leaving before signing", "menu.join.fail_host_key")
		return
	if pinned_cert_hash == "":
		_pin_next = { "target": "%s:%d" % [_join_target.get("address", ""), int(_join_target.get("port", 0))], "cert": cert }
		# Next frame, not from inside the packet loop that delivered this hello. A signal connection, unlike a deferred
		# call, goes away with this object if the slice is freed first.
		if sl.is_inside_tree():
			if not sl.get_tree().process_frame.is_connected(_reconnect_pinned):
				sl.get_tree().process_frame.connect(_reconnect_pinned, CONNECT_ONE_SHOT)
		else:
			_reconnect_pinned()
		return
	if hash != pinned_cert_hash:
		_leave("[Networking] the host vouched for another DTLS certificate than this connection's — leaving", "menu.join.fail_host_cert")
		return
	cert_verified = true
	sl.request_handshake()

## The last (key, certificate hash, signature) that verified. The same hello is checked on the unverified connection
## and again on the pinned one; a verify is ~0.2 s in the GDScript fallback, so the second check is a comparison.
## Static: a process that holds many client slices (the stress bots) pays for one host's signature once, too.
static var _verified_cert_sig: String = ""

func _cert_sig_valid(host_pk: PackedByteArray, hash: String, sig: PackedByteArray) -> bool:
	var tag := host_pk.hex_encode() + "|" + hash + "|" + sig.hex_encode()
	if tag == _verified_cert_sig:
		return true
	if not JoinAuth.Ed25519.verify(host_pk, HostTls.cert_message(HostKey.fingerprint(host_pk), hash), sig):
		return false
	_verified_cert_sig = tag
	return true

func _leave(log_line: String, reason_key: String) -> void:
	sl.Diag.error(log_line)
	GameBus.join_refused.emit(reason_key, [])
	sl.disconnect_all()

## Drop the unverified connection without a disconnect signal (the join goes on) and connect again pinned.
func _reconnect_pinned() -> void:
	if sl._role != sl.Role.CLIENT or _pin_next.is_empty() or _join_target.is_empty():
		return
	if sl._peer != null:
		sl._detach_peer()
		sl._peer.close()
		sl.multiplayer.multiplayer_peer = null
		sl._peer = null
	sl._snapshot_buffer.clear()
	if join(str(_join_target["address"]), int(_join_target["port"])) != OK:
		GameBus.join_refused.emit("menu.join.fail_unreachable", [])

## Phase 297 — client: the host's protocol (from its hello, or a refusal it sent). A version this client does not
## speak ends the join with a reason key; the caller's `join_failed` shows it.
## #706 — the host's build too: the same protocol on another build ends the join with `menu.join.fail_version`, and
## every reason carries the host's build and this one's as its args, so the message names both.
func _check_host_protocol(payload: Dictionary) -> void:
	var host_protocol: Variant = payload.get("protocol", null)
	var own_version := ServerStatus.game_version()
	var refusal := ServerStatus.build_refusal(ServerStatus.PROTOCOL_VERSION, own_version,
		int(host_protocol) if host_protocol is int or host_protocol is float else -1, payload.get("game_version", null))
	if refusal.is_empty() and str(payload.get("type", "")) == "protocol_refused":
		# The host refused ours, whatever it says its own is.
		refusal = { "key": "menu.join.fail_protocol_older", "args": ["?", own_version] }
	if refusal.is_empty():
		return
	sl.Diag.error("[Networking] host speaks protocol %s, this client %d — leaving (%s)" % [str(host_protocol).left(16),
		ServerStatus.PROTOCOL_VERSION, refusal["key"]])
	GameBus.join_refused.emit(str(refusal["key"]), refusal["args"])
	sl.disconnect_all()

## Phase 171 — the exact position a `creature_state_changed` packet carries (compact `pk`, else the wire
## `position`; a legacy float array is split). A packet whose `pk` does not decode is empty (the caller drops it).
func _creature_wire_pos(sl_: Node, payload: Dictionary) -> Dictionary:
	var exact: Dictionary = sl_.WorldPos.pos_from_packet(payload)
	if not exact.is_empty():
		return exact
	if payload.has("pk"):
		return {}
	var w: Vector3 = sl_.WorldPos.packet_world(payload, sl_._vec3(payload.get("position", [])))
	return sl_.WorldPos.from_world(w.x, w.y, w.z)

## Host → one client: send the initial world snapshot, split into fixed-size
## chunks so a large world (the chunk-edit manifest + creatures + the peer's own
## record) never exceeds a single reliable packet. Since Phase 41 the terrain
## itself is NOT in the payload — the snapshot carries the world `seed` and the
## client regenerates the ground from it. The client reassembles chunks by
## snapshot_id.
## False when it was not sent whole (not a host, or the emulator dropped a chunk): the client then never
## reassembles it, so a caller tracking what the client holds must not count it (#444). Phase 195 — the
## first dropped chunk ends the send: the rest could never be reassembled either (#493).
func send_snapshot(peer_id: int, data: Dictionary) -> bool:
	if not sl._role == sl.Role.HOST:
		sl.Diag.warn("NetworkingSlice: send_snapshot called on non-host — dropped")
		return false
	var json := JSON.stringify(data)
	var chunk_count = maxi(1, ceili(float(json.length()) / float(sl.SNAPSHOT_CHUNK_SIZE)))
	var snapshot_id: int = sl._next_snapshot_id
	sl._next_snapshot_id += 1
	for i in range(chunk_count):
		var packet := {
			"type":        "snapshot_chunk",
			"snapshot_id": snapshot_id,
			"index":       i,
			"count":       chunk_count,
			"data":        json.substr(i * sl.SNAPSHOT_CHUNK_SIZE, sl.SNAPSHOT_CHUNK_SIZE),
		}
		if not sl._deliver(peer_id, packet):
			return false
	return true

## Central outbound path (Phase 19). Attach a per-type monotonic seq, then
## either send immediately (emulation disabled — zero overhead) or queue for
## emulated delivery (loss / jitter / reorder).
## True when the packet was sent or queued; false when the emulator dropped it.
func _deliver(peer_id: int, payload: Dictionary) -> bool:
	var transport = sl._ensure_transport()
	if not transport.stamps_seq:
		transport.send(peer_id, payload)
		_last_due_ms = Time.get_ticks_msec()
		return true
	var ptype: String = str(payload.get("type", "_"))
	if not sl._send_seq.has(ptype):
		sl._send_seq[ptype] = 0
	payload["seq"] = sl._send_seq[ptype]
	sl._send_seq[ptype] += 1
	# A layout type wraps at SEQ_MOD whichever encoding the packet takes (a JSON fallback included), so a
	# channel's seq is one lap-counted series and the receiver's wrap heuristic stays sound.
	if sl.PacketCodec.has_layout(ptype):
		payload["seq"] = int(payload["seq"]) % sl.PacketCodec.SEQ_MOD
	if not sl.emulate_network:
		transport.send(peer_id, payload)
		_last_due_ms = Time.get_ticks_msec()
		return true
	var retransmit_delay_ms := 0.0
	if sl._should_drop():
		if not sl.emulator_retransmit:
			return false
		# One retransmission timeout: a round trip plus the jitter allowance, then it is sent again.
		retransmit_delay_ms = 2.0 * (maxf(0.0, sl.emulator_latency_ms) + sl.emulator_jitter_ms) + 50.0
		sl.emulator_retransmits += 1
	# A serialised copy: the caller may reuse or mutate `payload` before the delayed delivery.
	var json := JSON.stringify(payload)
	var at_ms: float = sl._schedule_at_ms(float(Time.get_ticks_msec()), json.to_utf8_buffer().size(), peer_id) \
			+ retransmit_delay_ms
	if sl.emulator_retransmit:
		at_ms = maxf(at_ms, float(sl._ordered_at_ms.get(peer_id, 0.0)))
		sl._ordered_at_ms[peer_id] = at_ms
	_last_due_ms = int(at_ms)
	sl._pending.append({ "at_ms": at_ms, "peer_id": peer_id, "payload": json })
	if sl.emulator_reorder:
		sl._maybe_reorder()
	return true

## Phase 85 — host → one client: move that player's body to `position` (an admin teleport).
func send_teleport(peer_id: int, position: Dictionary) -> bool:
	if sl._role != sl.Role.HOST:
		sl.Diag.warn("NetworkingSlice: send_teleport called on non-host — dropped")
		return false
	if sl._peer == null and sl._transport == null:
		return false
	if not sl._connected_peers().has(peer_id):
		return false
	if not sl._deliver(peer_id, { "type": "teleport", "position": sl.WorldPos.pos_to_wire(position) }):
		return false
	teleport_due_ms[peer_id] = _last_due_ms   # Phase 320: the landing deadline starts when it leaves the link
	if position.get("chunk") is Vector2i and position.get("local") is Vector3:
		sl._teleport_pending[peer_id] = { "pos": sl.WorldPos.normalized(position), "msec": Time.get_ticks_msec() }
		sl._m2.motion.note_teleport(peer_id, sl.WorldPos.normalized(position))   # Phase 235: the speed ledger's arrival grace
	return true

func _on_inventory_synced(owner_id: String, contents: Dictionary, durabilities: Dictionary = {}) -> void:
	if sl._role != sl.Role.HOST:
		return
	# Phase 37 — an inventory is PRIVATE to its owner and the sync now names that
	# owner, so it goes to that owner's peer alone. Broadcasting it handed every client
	# one player's pack (and, before the owner was carried at all, had every
	# InventorySlice in the process apply it).
	var peer = sl._peer_for_inventory_owner(owner_id)
	if peer == 0:
		return
	var packet := {
		"type":     "inventory_synced",
		"contents": contents,
		"durabilities": durabilities,
	}
	sl._deliver(peer, packet)

## Phase 370 — host → the owner's peer alone, like the pack it belongs to.
func _on_dig_credit_synced(owner_id: String, slabs: Dictionary) -> void:
	if sl._role != sl.Role.HOST:
		return
	var peer = sl._peer_for_inventory_owner(owner_id)
	if peer == 0:
		return
	sl._deliver(peer, { "type": "dig_credit_synced", "slabs": slabs })

## Phase 118 — host → the crafter's peer ALONE: a void burst resolved against them. The
## packet carries no player id (the receiving machine knows who it is), and a burst that
## struck the host's own player has no peer to send to. An unresolvable owner fails
## closed, like `_on_inventory_synced`.
func _on_void_burst_resolved(result: Dictionary) -> void:
	if sl._role != sl.Role.HOST:
		return
	var peer = sl._peer_for_inventory_owner(str(result.get("player_id", "")))
	if peer == 0:
		return
	sl._deliver(peer, {
		"type":      "void_burst_resolved",
		"recipe_id": str(result.get("recipe_id", "")),
		"damage":    float(result.get("damage", 0.0)),
		"survived":  bool(result.get("survived", false)),
		"flag":      str(result.get("flag", "")),
	})

## Phase 282 — `TreeSlice.NO_FALL`, restated here (a class reference makes a script cycle): "no fall".
const NO_TREE_FALL := 100.0

## A felled tree's fall yaw off the wire: a finite number, else NO_TREE_FALL.
func _tree_fall_yaw(raw: Variant) -> float:
	if (raw is float or raw is int) and is_finite(float(raw)):
		return float(raw)
	return NO_TREE_FALL

## Phase 38 — host side: the world snapshot's social/economy blobs, redacted and keyed
## by the ONE list that says which parts of the world name players
## (`IDENTIFIED_STATE_KEYS`).
##
## The snapshot used to hardcode exactly those three keys, which left two lists to
## keep in step: this side's literals and the constant `_adopt_snapshot_identities`
## walks on the receiving side. A fourth identity-bearing blob added to the constant
## would then have been ADOPTED by every client while never being redacted on the way
## out — a player id on the wire, which is the leak the constant exists to prevent.
## Blobs the constant does not name are dropped rather than passed through: an
## identity-bearing key that nobody has added to the list is a key whose redaction
## story has not been decided yet.
func redact_social_state(state: Dictionary) -> Dictionary:
	var out := {}
	for key in sl.IDENTIFIED_STATE_KEYS:
		if state.has(key):
			out[key] = redact_blob(key, state[key])
	return out

## Phase 292 — a replicated blob as a client is sent it: the players it shows are first named with their
## character names (`seller_name`, a proposal's `author_name`, a trade's `names` keyed by party), read from the
## registry NOW, so a rename shows at the next sync and an offline seller keeps the name the world record's
## index holds; then every player id in it is redacted to its handle (`redact_for_client`). The names ride only
## on the copy that is sent: the authoritative state and the save never hold one.
##
## The listen host's own player is stored as the literal "player" on the host; the copy writes it as the host's
## HANDLE (never its id, whatever the id's shape), so it crosses as the host and not as the literal every client
## reads as ITSELF.
## `key` is an `IDENTIFIED_STATE_KEYS` name, or "trade_session" for one trade (`trade_completed`).
func redact_blob(key: String, blob: Variant) -> Variant:
	if sl.player_registry == null or not (blob is Dictionary):
		return sl.redact_for_client(blob)
	var out: Dictionary = (blob as Dictionary).duplicate(true)
	match key:
		"market":
			for id in out:
				if out[id] is Dictionary:
					var l: Dictionary = out[id]
					l["seller_name"] = party_name(str(l.get("seller", "")))
					l["seller"] = _own_id(str(l.get("seller", "")))
		"governance":
			for id in (out.get("proposals") if out.get("proposals") is Dictionary else {}):
				var p = out["proposals"][id]
				if p is Dictionary:
					p["author_name"] = party_name(str(p.get("author", "")))
					p["author"] = _own_id(str(p.get("author", "")))
					if p.get("votes") is Dictionary:
						p["votes"] = _own_keys(p["votes"])
			if out.get("decisions_log") is Array:
				for e in out["decisions_log"]:
					if e is Dictionary and e.has("author"):
						e["author"] = _own_id(str(e["author"]))
		"trade":
			for id in (out.get("trades") if out.get("trades") is Dictionary else {}):
				if out["trades"][id] is Dictionary:
					_name_trade(out["trades"][id])
		"trade_session":
			_name_trade(out)
	return sl.redact_for_client(out)

## Phase 390 — the part of the trade table `player_id` is a party to.
static func trades_of(data: Dictionary, player_id: String) -> Dictionary:
	var own := {}
	var trades: Variant = data.get("trades", {})
	for id in (trades if trades is Dictionary else {}):
		if trades[id] is Dictionary and player_id != "" and player_id in (trades[id] as Dictionary).get("parties", []):
			own[id] = trades[id]
	return { "trades": own }

## peer -> the hash of the trades it was last sent (erased when it disconnects).
var _trade_views: Dictionary = {}

## Phase 390 — host: send each player its own trades, and only when they changed for it.
func send_trades(data: Dictionary) -> void:
	for peer in sl._connected_peers():
		var player: String = sl.get_player_id(int(peer))
		if player == "":
			continue
		var view := trades_of(data, player)
		var stamp: int = (view["trades"] as Dictionary).hash()
		if _trade_views.get(int(peer), null) == stamp:
			continue
		if sl._deliver(int(peer), { "type": "trade_synced", "data": redact_blob("trade", view) }):
			_trade_views[int(peer)] = stamp

func send_trade_completed(trade: Dictionary) -> void:
	for peer in sl._connected_peers():
		if sl.get_player_id(int(peer)) in trade.get("parties", []):
			sl._deliver(int(peer), { "type": "trade_completed", "trade": redact_blob("trade_session", trade) })

## Phase 292 — the character name the host shows another player for `party`: "" for none (a deleted or never
## created character, the NPC merchant), never a handle or an id.
func party_name(party: String) -> String:
	if not sl.player_registry.has_method("character_name"):
		return ""
	return str(sl.player_registry.character_name(_local_id() if party == "player" else party))

func _local_id() -> String:
	var local: Variant = sl.player_registry.get("local_player_id")
	return str(local) if local != null else ""

## The host's own player's public handle for the local literal "player" (a handle, not the id: an id of an older
## shape would pass `redact_for_client` untouched); every other party as it is.
func _own_id(party: String) -> String:
	var local := _local_id()
	return sl._public_handle(local) if party == "player" and local != "" else party

func _own_keys(by_party: Dictionary) -> Dictionary:
	var out := {}
	for k in by_party:
		out[_own_id(str(k))] = by_party[k]
	return out

## One trade's parties with the host's own literal as its handle (see `_own_id`), with `names` { party: character name } beside them.
func _name_trade(t: Dictionary) -> void:
	var names := {}
	for p in (t.get("parties") if t.get("parties") is Array else []):
		names[_own_id(str(p))] = party_name(str(p))
	if t.get("parties") is Array:
		t["parties"] = (t["parties"] as Array).map(func(p: Variant) -> String: return _own_id(str(p)))
	for k in ["offers", "accepted", "revs"]:
		if t.get(k) is Dictionary:
			t[k] = _own_keys(t[k])
	t["names"] = names

## Phase 394 — what a client listens to before the host's certificate is verified: only the hello that carries the
## certificate and the refusal of another version. Everything else on that connection is dropped (`_rpc_h2c`, the one
## way in), so whoever answers the first, unpinned connection cannot place the player, chat or change the world.
const PRE_VERIFY_TYPES := ["server_hello", "protocol_refused"]

func heeds(payload: Dictionary) -> bool:
	return cert_verified or str(payload.get("type", "")) in PRE_VERIFY_TYPES

## Route a host → client packet. Only host-originated types are handled.
func _route_h2c(payload: Dictionary) -> void:
	match str(payload.get("type", "")):
		"join_dropped":
			# Phase 389 — the host's join deadline or crowd cap: say why instead of a bare disconnect.
			if sl._role == sl.Role.CLIENT:
				_leave("[Networking] the host dropped this connection before it joined", "menu.join.fail_idle")
		"peer_left":
			# Phase 389 — another player's connection ended (the host is id 1: losing it is `server_disconnected`).
			var gone: Variant = payload.get("peer", null)
			if sl._role == sl.Role.CLIENT and (gone is int or gone is float) and gone > 1:
				sl._on_peer_disconnected(int(gone))
		"player_moved":
			# The host's own movement arrives as player_moved (peer_id == host id).
			var pos = sl.WorldPos.packet_world(payload, sl._vec3(payload.get("position", [])))
			GameBus.remote_player_state.emit(int(payload.get("peer_id", 1)), pos)
		"block_changed":
			# Phase 263 — this client's own predicted edit, confirmed: said first, so the voxel slice keeps the
			# prediction instead of applying the edit a second time.
			var seq: int = sl._m2.edit_seq_of(payload)
			if seq > 0 and int(payload.get("by", 0)) == sl.multiplayer.get_unique_id():
				GameBus.block_edit_acked.emit(seq, true, sl._m2.edit_span_of(payload))
			GameBus.block_changed.emit(
				str(payload.get("action", "")),
				sl._vec3(payload.get("position", [])),
				sl._vec3(payload.get("normal", [0, 1, 0])),
				str(payload.get("material", ""))
			)
		"block_edit_refused":
			var refused: int = sl._m2.edit_seq_of(payload)
			if refused > 0:
				GameBus.block_edit_acked.emit(refused, false, { "reason": str(payload.get("reason", "refused")) })
		"block_damaged":
			var fraction: Variant = payload.get("fraction", 0.0)
			if (fraction is float or fraction is int) and is_finite(float(fraction)):
				GameBus.block_damaged.emit(sl._vec3(payload.get("position", [])), clampf(float(fraction), 0.0, 1.0))
		"work_started":
			var dur: Variant = payload.get("duration", 0.0)
			if (dur is float or dur is int) and is_finite(float(dur)) and float(dur) > 0.0:
				GameBus.work_started.emit(str(payload.get("key", "")), float(dur), str(payload.get("action", "")), str(payload.get("material", "")))
		"work_refused":
			# Phase 325 — the host refused the start; only a reason this client has a line for is shown.
			var why := str(payload.get("reason", ""))
			GameBus.work_refused.emit(why if WorkRefusal.REASONS.has(why) else "", WorkRefusal.at_of(payload))
		"tree_chopped":
			GameBus.tree_chopped.emit(
				str(payload.get("tree_id", "")),
				str(payload.get("wood", "")),
				str(payload.get("state", "")),
				float(payload.get("respawn_at", 0.0)),
				_tree_fall_yaw(payload.get("fall_yaw", NO_TREE_FALL))
			)
		"crops":
			GameBus.crops_synced.emit(payload)   # Phase 338 — FarmingSlice.apply_view checks every row
		"loose_picked":
			var regrow: Variant = payload.get("regrow_at", 0.0)
			if (regrow is float or regrow is int) and is_finite(float(regrow)):
				GameBus.loose_picked.emit(str(payload.get("id", "")), float(regrow))
		"loose_regrown":
			var lg: Variant = payload.get("gen")
			if (lg is int or lg is float) and is_finite(float(lg)):
				GameBus.loose_gen_synced.emit(str(payload.get("id", "")), int(lg))
			GameBus.loose_regrown.emit(str(payload.get("id", "")))
		"loose_gen":
			var eg: Variant = payload.get("gen")
			if (eg is int or eg is float) and is_finite(float(eg)):
				GameBus.loose_gen_synced.emit(str(payload.get("id", "")), int(eg))
		"tree_respawned":
			GameBus.tree_respawned.emit(str(payload.get("tree_id", "")))
		"station_added":
			var entry: Variant = payload.get("station", {})
			if entry is Dictionary:
				GameBus.station_synced.emit("add", entry)
		"station_gone":
			GameBus.station_synced.emit("remove", { "id": str(payload.get("id", "")).left(32) })
		"vehicle_added", "vehicle_moved":
			# Phase 234 — the host's vehicle entry (position, seats); VehicleSlice.apply_entry validates it.
			var vehicle: Variant = payload.get("vehicle", {})
			if vehicle is Dictionary:
				GameBus.vehicle_synced.emit("add" if payload.get("type", "") == "vehicle_added" else "move", vehicle)
		"vehicle_gone":
			GameBus.vehicle_synced.emit("remove", { "id": str(payload.get("id", "")).left(32) })
		"tree_cleared":
			GameBus.tree_cleared.emit(str(payload.get("tree_id", "")))
		"chat_message":
			# Phase 85 — host text for this player's chat box; the target is us by delivery.
			GameBus.chat_posted.emit(
				str(payload.get("channel", "chat")),
				str(payload.get("sender", "")),
				str(payload.get("text", "")),
				""
			)
		"mount_changed":
			# Phase 216 — who rides what, as the host decided it (a handle, never a player id).
			GameBus.mount_changed.emit(str(payload.get("player", "")).left(64), str(payload.get("instance_id", "")).left(64))
		"friend_request":
			# Phase 330 — the host tells this player someone asked to be friends; the UI shows Accept / Decline.
			GameBus.friend_request_received.emit(str(payload.get("id", "")).left(32), str(payload.get("from_name", "")).left(64))
		"friends_list":
			# Phase 336 — this player's own friends list (the host sends it to the owner's peer alone); rows are
			# re-validated and bounded by FriendSlice.sanitize_rows.
			GameBus.friends_list_synced.emit(sl.FriendSlice.sanitize_rows(payload.get("list", [])))
		"blocked_list":
			# Phase 345 — this player's own block list; letters that waited for it.
			GameBus.blocked_list_synced.emit(sl.FriendSlice.SocialSlice.sanitize_rows(payload.get("list", [])))
		"letters":
			GameBus.letters_delivered.emit(sl.FriendSlice.SocialSlice.sanitize_letter_rows(payload.get("list", [])))
		"friend_presence":
			GameBus.friend_presence_changed.emit(str(payload.get("name", "")).left(64), bool(payload.get("online", false)))
		"system_message":
			# Phase 131 — a keyed host line; an unknown key, too many args or an oversize arg becomes the
			# generic fallback line, never the raw input.
			var clean = sl.I18n.sanitize_msg(payload.get("key", null), payload.get("args", null))
			GameBus.system_message.emit(str(clean["key"]), clean["args"], "")
		"teleport":
			# Phase 85 — an admin moved us; game_root places the body (rebasing the scene if far).
			var spot: Dictionary = sl.WorldPos.pos_from_wire(payload.get("position", null))
			if spot.is_empty():
				sl.Diag.warn("NetworkingSlice: malformed teleport position dropped")
			else:
				GameBus.player_teleport.emit(spot)
		"creature_state_changed":
			var cpos: Dictionary = _creature_wire_pos(sl, payload)
			if cpos.is_empty():
				sl.Diag.warn("NetworkingSlice: creature_state_changed with undecodable position dropped")
			else:
				GameBus.creature_state_changed.emit(
					str(payload.get("instance_id", "")),
					str(payload.get("creature_id", "")),
					str(payload.get("state", "")),
					cpos
				)
		"combat_hit":
			# Phase 156 — animation only. An oversize key or an unknown outcome is dropped.
			var a := str(payload.get("a", ""))
			var d := str(payload.get("d", ""))
			var o := str(payload.get("o", ""))
			if sl._role == sl.Role.CLIENT and a.length() <= sl.COMBAT_KEY_MAX and d.length() <= sl.COMBAT_KEY_MAX \
					and o in sl.COMBAT_OUTCOMES:
				# #726: a swing's combo clip, kept only when it names a clip of the rig contract.
				var c: Variant = payload.get("c", null)
				if o == "swing" and c is String and ComboChain.is_contract_clip(c):
					GameBus.combat_swing_clip_synced.emit(a, c)
				# Phase 312: the host's damage and HP share ride along; a malformed or absent one is -1 (unknown).
				var dmg: Variant = payload.get("m", -1.0)
				var share: Variant = payload.get("h", -1.0)
				GameBus.combat_hit_detail_synced.emit(a, d, o, \
					clampf(float(dmg), 0.0, 100000.0) if (dmg is float or dmg is int) and is_finite(float(dmg)) and float(dmg) >= 0.0 else -1.0, \
					clampf(float(share), 0.0, 1.0) if (share is float or share is int) and is_finite(float(share)) and float(share) >= 0.0 else -1.0)
				GameBus.combat_hit_synced.emit(a, d, o)
		"work_anim":
			# Phase 281 — animation only. Peer ids and kinds are bounded; an unknown kind is dropped by the wiring.
			var wp := int(payload.get("p", 0))
			var wk := str(payload.get("k", ""))
			if sl._role == sl.Role.CLIENT and wp > 0 and wk.length() <= sl.COMBAT_KEY_MAX:
				GameBus.work_anim_changed.emit(wp, wk)
		"work_mark":
			# #629 — presentation only; the key and duration are checked by WorkMarks before anything is drawn.
			var mk: Variant = payload.get("k", null)
			var md: Variant = payload.get("d", null)
			if sl._role == sl.Role.CLIENT and mk is String and (mk as String).length() <= sl.COMBAT_KEY_MAX \
					and (md is float or md is int):
				var mf: Variant = payload.get("f", 0.0)   # Phase 357 — the kept fraction; a bad one is 0
				GameBus.work_mark_synced.emit(mk, float(md), clampf(float(mf), 0.0, 1.0) if (mf is float or mf is int) and is_finite(float(mf)) else 0.0)
		"remote_player_state":
			sl._route_remote_player_state(payload)
		"player_states":
			# Phase 163 — the host's batch of position relays; a malformed batch is refused whole.
			var entries: Array = sl.RelayBatch.decode(payload)
			if entries.is_empty():
				sl.Diag.warn("NetworkingSlice: malformed player_states batch dropped")
			for e in entries:
				sl._route_remote_player_state({ "peer_id": e[0], "pk": e[1] })
		"weather_overrides":
			# Phase 128 — only a client adopts the host's table; the list is validated by the slice.
			if sl._role == sl.Role.CLIENT and payload.get("overrides", null) is Array:
				GameBus.weather_overrides_synced.emit(payload["overrides"])
		"world_clock":
			# Phase 54 — the host's clock sample; game_root's WorldClock slews to it.
			GameBus.world_clock_received.emit(float(payload.get("days", 0.0)))
		"gesture":
			# Phase 159 — animation only: a peer id and a short gesture id ("" = stood up).
			var g: Variant = payload.get("g", "")
			if sl._role == sl.Role.CLIENT and g is String and (g as String).length() <= sl.GESTURE_ID_MAX:
				# Phase 196 — the host-resolved seat lift; anything but a finite number in the seat range is "none".
				var l: Variant = payload.get("l", -1.0)
				var lift := -1.0
				if (l is float or l is int) and is_finite(float(l)):
					lift = clampf(float(l), 0.0, sl.GestureRules.SEAT_MAX_RISE) if float(l) >= 0.0 else -1.0
				GameBus.peer_gesture_synced.emit(int(payload.get("peer_id", 0)), g, lift)
		"held":
			# Phase 280 — animation only: a peer id and a short item id ("" = empty hands).
			var held_item: Variant = payload.get("i", "")
			if sl._role == sl.Role.CLIENT and held_item is String and (held_item as String).length() <= HeldItem.MAX_ID_CHARS:
				GameBus.peer_held_item_synced.emit(int(payload.get("peer_id", 0)), held_item)
		"combat_dmg":
			# Phase 321 — the damage of a creature's hit on this machine's own player (sent to it alone); a malformed
			# figure is unknown (-1) and draws nothing.
			var ca := str(payload.get("a", ""))
			var cd := str(payload.get("d", ""))
			var co := str(payload.get("o", ""))
			var cm: Variant = payload.get("m", -1.0)
			if sl._role == sl.Role.CLIENT and ca.length() <= sl.COMBAT_KEY_MAX and cd.length() <= sl.COMBAT_KEY_MAX \
					and co in sl.COMBAT_OUTCOMES and (cm is float or cm is int) and is_finite(float(cm)) and float(cm) >= 0.0:
				GameBus.combat_hit_detail_synced.emit(ca, cd, co, clampf(float(cm), 0.0, 100000.0), -1.0)
		"aim_share":
			# Phase 321 — the HP share of the creature this machine aims at, answered to it alone.
			var ad := str(payload.get("d", ""))
			var ah: Variant = payload.get("h", -1.0)
			if sl._role == sl.Role.CLIENT and ad.begins_with("c:") and ad.length() <= sl.COMBAT_KEY_MAX \
					and (ah is float or ah is int) and is_finite(float(ah)) and float(ah) >= 0.0:
				GameBus.aim_share_synced.emit(ad, clampf(float(ah), 0.0, 1.0))
		"held_own":
			# Phase 314 — the host's record of this machine's own hand ("" = empty); the client's work checks read it.
			var own_item: Variant = payload.get("i", "")
			if sl._role == sl.Role.CLIENT and own_item is String and (own_item as String).length() <= HeldItem.MAX_ID_CHARS:
				GameBus.own_held_item_synced.emit(own_item)
		"carcass":
			# Phase 161 — a body in our AOI; the slice keeps a view of it.
			var cpos: Variant = payload.get("pos", [])
			var cid: Variant = payload.get("id", "")
			if sl._role == sl.Role.CLIENT and cid is String and cpos is Array and (cpos as Array).size() == 3:
				GameBus.peer_carcass_synced.emit({ "id": cid, "creature": str(payload.get("creature", "")),
					"position": Vector3(float(cpos[0]), float(cpos[1]), float(cpos[2])),
					"entries": payload.get("entries", []) if payload.get("entries", []) is Array else [],
					"carrier": str(payload.get("carrier", "")), "mode": str(payload.get("mode", "")),
					"mass": float(payload.get("mass", 0.0)), "remaining": float(payload.get("remaining", 0.0)) })
		"pickup":
			# A ground pickup in our AOI; LootSlice keeps a view of it.
			var lpos: Variant = payload.get("pos", [])
			var lid: Variant = payload.get("id", "")
			if sl._role == sl.Role.CLIENT and lid is String and lpos is Array and (lpos as Array).size() == 3:
				GameBus.peer_pickup_synced.emit({ "id": lid, "item_id": str(payload.get("item", "")),
					"quantity": int(payload.get("qty", 0)), "position": Vector3(float(lpos[0]), float(lpos[1]), float(lpos[2])) })
		"pickup_result":
			# Our pickup intent's answer: taken (the pickup sound and toast) or refused for a full bag.
			if sl._role == sl.Role.CLIENT:
				var r_item := str(payload.get("item", ""))
				var r_qty: Variant = payload.get("qty", 0)
				if bool(payload.get("ok", false)):
					if (GameData.ITEMS.has(r_item) or GameData.MATERIALS.has(r_item)) and (r_qty is int or r_qty is float) \
							and int(r_qty) > 0:
						GameBus.item_picked_up.emit(r_item, mini(int(r_qty), 1000000))
				elif str(payload.get("reason", "")) == "inventory_full":
					GameBus.inventory_full.emit()
		"gathered":
			# Phase 372 — what our own gathering gave us; checked, then shown by the chat.
			if sl._role == sl.Role.CLIENT and Gathered.WORKS.has(payload.get("work", "")):
				Gathered.tell("", str(payload["work"]), Gathered.clean(payload.get("items", null)), Gathered.clean(payload.get("dropped", null)))
		"pickup_removed":
			if sl._role == sl.Role.CLIENT and payload.get("id", "") is String:
				GameBus.peer_pickup_removed.emit(payload["id"])
		"carcass_removed":
			if sl._role == sl.Role.CLIENT and payload.get("id", "") is String:
				GameBus.peer_carcass_removed.emit(payload["id"])
		"carry_state":
			if sl._role == sl.Role.CLIENT:
				GameBus.carry_state_synced.emit(bool(payload.get("carrying", false)), clampf(float(payload.get("factor", 1.0)), 0.0, 1.0))
		"admin_moves":
			# Phase 182 — the host set our `/speed` / `/fly`; the factor is clamped again where it is applied.
			var speed: Variant = payload.get("speed", 1.0)
			if sl._role == sl.Role.CLIENT and (speed is float or speed is int):
				GameBus.admin_moves_synced.emit(float(speed), bool(payload.get("fly", false)))
		"admin_heal":
			if sl._role == sl.Role.CLIENT:
				GameBus.admin_healed.emit()
		"admin_status":
			# Phase 182 — the host's admins file changed: read strictly, like the identity's flag.
			var now_admin: Variant = payload.get("admin", false)
			if sl._role == sl.Role.CLIENT:
				GameBus.admin_status_synced.emit(now_admin is bool and now_admin)
		"world_regen":
			if sl._role == sl.Role.CLIENT:
				GameBus.world_regen_received.emit()
		"peer_equipment_evict":
			# Phase 48 — the peer left our AOI; drop what we stored for it.
			GameBus.peer_equipment_evicted.emit(int(payload.get("peer_id", 0)))
		"peer_look":
			# Phase 181 — another peer's name and creation look; the choices are checked again here.
			if sl._role == sl.Role.CLIENT and payload.get("look", null) is Dictionary:
				GameBus.peer_look_synced.emit(int(payload.get("peer_id", 0)), sl.CreationRules.sanitize_look(payload["look"]))
		"peer_equipment":
			# Phase 47 — another peer's worn set, scoped to our AOI by the host.
			var worn: Variant = payload.get("worn", {})
			if worn is Dictionary:
				GameBus.peer_equipment_synced.emit(int(payload.get("peer_id", 0)), worn)
		"inventory_synced":
			# Phase 37 — the packet is addressed to THIS client alone (the host sends it
			# to the owner's peer, see _on_inventory_synced) and carries no identity: the
			# only inventory it can be is this machine's own, which is the local bucket
			# (`""` / `"player"`). Re-broadcasting a player id here would put a bearer
			# token on the wire for nothing.
			GameBus.inventory_synced.emit(
				"",
				payload.get("contents", {}),
				payload.get("durabilities", {})
			)
		"creature_killed":
			# Our swing killed a creature on the host; only the tutorial reads it. An unknown species is dropped to "".
			var species := str(payload.get("creature", ""))
			if sl._role == sl.Role.CLIENT:
				GameBus.tutorial_event.emit("creature_killed",
					{ "creature": species if GameData.CREATURES.has(species) else "", "tags": ["creature"] })
		"player_healed":
			# Phase 196 — the host's restRegen for our own resting body; bounded, finite, positive.
			var amount: Variant = payload.get("amount", 0.0)
			if sl._role == sl.Role.CLIENT and (amount is float or amount is int) and is_finite(float(amount)) \
					and float(amount) > 0.0:
				GameBus.player_rest_healed.emit(minf(float(amount), MAX_REST_HEAL))
		"item_used":
			# Phase 341 — the host let us eat or drink: the sound and the HUD line; the heal comes as `player_healed`.
			var used: Dictionary = preload("res://src/inventory/consumable_wiring.gd").read_used(payload)
			if sl._role == sl.Role.CLIENT and not used.is_empty():
				GameBus.consumable_used.emit(used["use"], used["kind"], used["seconds"])
		"player_damaged":
			# Phase 37 — a creature struck US on the host's authoritative simulation. The
			# local body is the one that takes the hit, so the target is the local bucket
			# id the bus has always used for it.
			var after := float(payload.get("hp", -1.0))
			if after >= 0.0:
				GameBus.player_hp_synced.emit(after + float(payload.get("damage", 0.0)))   # what the host held before the hit
			GameBus.player_damaged.emit(
				float(payload.get("damage", 0.0)),
				str(payload.get("attacker_id", "")),
				"player"
			)
		"status_effects":
			# Phase 129 — addressed to us alone; the slice validates each entry.
			if sl._role == sl.Role.CLIENT and payload.get("effects", null) is Array:
				GameBus.status_effects_synced.emit("player", payload["effects"])
		"dig_credit_synced":
			var slabs: Variant = payload.get("slabs", {})
			if sl._role == sl.Role.CLIENT and slabs is Dictionary:
				GameBus.dig_credit_synced.emit("", slabs)
		"void_burst_resolved":
			# Phase 118 — addressed to us alone; the player id is the local bucket.
			GameBus.void_burst_resolved.emit({
				"recipe_id": str(payload.get("recipe_id", "")),
				"player_id": "",
				"damage":    float(payload.get("damage", 0.0)),
				"survived":  bool(payload.get("survived", false)),
				"flag":      str(payload.get("flag", "")),
			})
		"title_unlocked":
			var won: Variant = payload.get("title", "")
			if won is String and (won as String).length() <= 40:
				GameBus.title_unlocked.emit("", won)
		"profession_unlocked":
			GameBus.profession_unlocked.emit("", str(payload.get("profession", "")))
		"market_synced":
			# Phase 36 — the payload names players by public handle; our OWN handle is
			# shown back to the slices as "player" so the local view is unchanged.
			GameBus.market_synced.emit(sl.adopt_own_handle(payload.get("data", {})))
		"governance_synced":
			GameBus.governance_synced.emit(sl.adopt_own_handle(payload.get("data", {})))
		"trade_synced":
			GameBus.trade_synced.emit(sl.adopt_own_handle(payload.get("data", {})))
		"trade_completed":
			GameBus.trade_completed.emit(sl.adopt_own_handle(payload.get("trade", {})))
		"world_snapshot":
			GameBus.world_snapshot_received.emit(payload.get("data", {}))
		"own_state_synced":
			# Phase 34 — the host's copy of OUR record changed (it resolved a repair
			# or research for us). Apply it; game_root owns what that means.
			# NOTE: no listener on this side of the signal — `send_own_state` is a
			# direct call, and re-emitting from a listener on the same signal would
			# make the client loop forever on its own packet.
			GameBus.own_state_synced.emit(payload.get("data", {}))
		"server_hello", "protocol_refused":
			_check_host_protocol(payload)   # Phase 297
			if str(payload.get("type", "")) == "server_hello":   # Phase 299: what a recent server remembers
				hello_host_key = HostKey.hex_bytes(payload.get("host_key", null), 32).hex_encode()
				_check_host_cert(payload)   # Phase 228 review
		"key_challenge":
			_answer_key_challenge(payload)   # Phase 228
		"progress_delta":
			# Phase 230 — a delta the host signed for us: kept only when it verifies and names our own key.
			# #866: only on a vouched-for connection that accepted our key, and only for the character it assigned us.
			if not player_key.is_empty() and cert_verified and key_accepted and sl.own_character_id != "":
				DeltaStore.store(payload.get("delta", null), str(player_key.get("fingerprint", "")), "", sl.own_character_id,
						str(profile.get("id", "")))   # Phase 364: kept under the active profile
		"key_accepted":
			if not key_accepted and cert_verified:   # a link no server_hello vouched for cannot key the join
				key_accepted = true
				sl.request_handshake()
		"key_refused":
			var reason := str(payload.get("reason", ""))
			reason = reason if reason in JoinAuth.REASONS else "badSignature"
			if reason == "keyInUse":
				# Our last connection is still live on the host (it has not timed out yet): the handshake retry asks
				# again until it has, so a quick reconnect is not a failed join.
				sl.Diag.warn("[Networking] the host still holds this player's last connection — retrying")
				return
			sl.Diag.error("[Networking] the host refused this player's key (%s) — leaving" % reason)
			if reason == "legacyBound" and _challenge_host_fp != "":
				_legacy_refused_by[_challenge_host_fp] = true   # the next join to this host goes on as a new player
			var refusal_args: Array = []
			if reason == "banned":
				# Phase 344 — the time left, a number off the wire, worded here in this player's locale.
				var left: Variant = payload.get("left_s", null)
				refusal_args = [sl.I18n.time_left(int(clampf(float(left), -1.0, 1.0e9)) if (left is int or left is float) and is_finite(float(left)) else -1)]
			GameBus.join_refused.emit(JoinAuth.reason_key(reason), refusal_args)
			sl.disconnect_all()
		"removed":
			# Phase 344 — an admin kicked or banned this player: say why instead of a bare disconnect.
			if sl._role != sl.Role.CLIENT:
				return
			var why = sl.I18n.sanitize_msg(payload.get("key", null), payload.get("args", null))
			sl.Diag.warn("[Networking] an admin removed this player — leaving")
			GameBus.join_refused.emit(str(why["key"]), (why["args"] as Array).map(func(a: Variant) -> Variant: return sl.I18n.resolve_arg(a)))
			sl.disconnect_all()
		"identity_assigned":
			# Phase 33 — the host's answer to our join intent. Cache it so a
			# reconnect claims the same record. Phase 36 — it now also carries our
			# public HANDLE, which is what this client is called by in everything
			# that is broadcast (a handle is not a claim: it is one-way and no record
			# is keyed by it, so caching it is safe where caching an id would not be).
			# Phase 226 — what is cached is the ACCOUNT (the player id is the character it entered as).
			var account := str(payload.get("account", ""))
			sl.claimed_player_id = account if account != "" else str(payload.get("player_id", ""))
			if sl.own_character_id == "":   # #866 review: once per connection, so one host cannot fill the store with ids
				sl.own_character_id = str(payload.get("player_id", ""))
				if not player_key.is_empty() and cert_verified and key_accepted:   # Phase 364 review: pre-profile deltas
					DeltaStore.adopt_origin(str(profile.get("id", "")), sl.own_character_id)
			sl.claimed_handle = str(payload.get("handle", ""))
			GameBus.player_identity_assigned.emit(sl.claimed_player_id)
			var admin: Variant = payload.get("admin", false)
			GameBus.admin_status_synced.emit(admin is bool and admin)
		"spawn_notice":
			# Phase 131 — a catalog key (+ args), rendered here in this client's locale.
			var note = sl.I18n.sanitize_msg(payload.get("key", null), payload.get("args", null))
			GameBus.spawn_notice.emit(sl.I18n.render(note))
		"bake_offer":
			bake.on_offer(payload)   # Phase 302
		"bake_chunk":
			bake.on_chunk(payload)
		"snapshot_chunk":
			sl._accumulate_snapshot_chunk(payload)
		"roster":
			# Phase 226 — the host's character list for this account (`RosterRules.sanitize_view` caps it).
			GameBus.character_roster_synced.emit(0, sl.RosterView.sanitize(payload.get("data", {})))
		_:
			# Legacy low-level packets fall through to packet_received.
			GameBus.packet_received.emit(1, payload)

## Host: relay a creature's state change to the peers whose AOI holds it.
func relay_creature_state(instance_id: String, creature_id: String, state: String, position: Dictionary) -> void:
	if sl._role != sl.Role.HOST:
		return
	var packet := {
		"type":        "creature_state_changed",
		"instance_id": instance_id,
		"creature_id": creature_id,
		"state":       state,
		"pk":          sl.WorldPos.pos_to_packet_text(position),
	}
	sl._broadcast_aoi(packet, sl.WorldPos.to_scene(position, Vector2i.ZERO))

## Phase 228 — client: present our public key; the host answers with a challenge (`_answer_key_challenge`).
func send_key_hello() -> void:
	if sl._role != sl.Role.CLIENT or not cert_verified:   # Phase 228 review: only on a pinned, vouched-for connection
		return
	if player_key.is_empty():
		player_key = PlayerKey.ephemeral()
	_deliver(1, { "type": "key_hello", "algorithm": PlayerKey.ALGORITHM,
		"public_key": (player_key["public_key"] as PackedByteArray).hex_encode(),
		"protocol": ServerStatus.PROTOCOL_VERSION, "game_version": ServerStatus.game_version() })

## Phase 228 — client: sign `join | host key fingerprint | nonce`. The host key must be the one its hello named, so a
## challenge cannot swap in another host's key; a malformed challenge is ignored (the handshake retry asks again).
func _answer_key_challenge(payload: Dictionary) -> void:
	if sl._role != sl.Role.CLIENT or key_accepted or player_key.is_empty() or not cert_verified:
		return
	var host_pk := HostKey.hex_bytes(payload.get("host_key", null), 32)
	var nonce: Variant = payload.get("nonce", null)
	if host_pk.is_empty() or not (nonce is String) or (nonce as String).length() < 32 or (nonce as String).length() > 128 \
			or HostKey.hex_bytes(nonce, (nonce as String).length() / 2).is_empty():
		sl.Diag.warn("[Networking] malformed key challenge — ignored")
		return
	if hello_host_key != "" and host_pk.hex_encode() != hello_host_key:
		sl.Diag.warn("[Networking] the key challenge names another host key than the hello — ignored")
		return
	if expected_host_key != "" and host_pk.hex_encode() != expected_host_key:
		# A listed host that names another host's key is relaying a join meant for that host: never sign it.
		sl.Diag.error("[Networking] the host's key is not the listed one — leaving before signing")
		GameBus.join_refused.emit("menu.join.fail_host_key", [])
		sl.disconnect_all()
		return
	var host_fp := HostKey.fingerprint(host_pk)
	_challenge_host_fp = host_fp
	_deliver(1, { "type": "key_proof", "host_fp": host_fp, "nonce": nonce,
		"signature": JoinAuth.sign(player_key, host_fp, nonce, pinned_cert_hash),   # Phase 228 review: bound to the pinned certificate
		"legacy_id": legacy_id_for(host_fp) })

## Phase 337 — the cached pre-228 id, only for the host that minted it and not after that host refused it.
func legacy_id_for(host_fp: String) -> String:
	if legacy_host_fp == "" or host_fp != legacy_host_fp or _legacy_refused_by.has(host_fp):
		return ""
	return legacy_id

## Phase 226 — client: one action on this account's character list (`list`, `create`, or `delete` with the
## character's id and the name as typed). The host answers with a `roster` message.
func send_roster_intent(op: String, id: String = "", confirm: String = "") -> void:
	if sl._role != sl.Role.CLIENT:
		return
	_deliver(1, { "type": "roster_intent", "op": op, "id": id, "confirm": confirm,
		"protocol": ServerStatus.PROTOCOL_VERSION, "game_version": ServerStatus.game_version() })

## Phase 364 — client: the deltas a join presents: the active profile's (whatever host character ids they were
## issued to), else `character`'s (else the last played one's).
func join_deltas(character: String) -> Array:
	var pid := str(profile.get("id", ""))
	return DeltaStore.to_present(str(player_key.get("fingerprint", "")), "", pid if pid != "" else character)

## Phase 364 — client: the profile the join intent carries, {} for none.
func join_profile() -> Dictionary:
	if profile.is_empty():
		return {}
	var out := { "id": str(profile.get("id", "")), "name": str(profile.get("name", "")), "gender": str(profile.get("gender", "")),
		"hair": str(profile.get("hair", "")), "hairColor": int(profile.get("hairColor", -1)) }
	for field: String in sl.CreationRules.LATER_FIELDS:
		if profile.has(field):
			out[field] = str(profile[field]) if field == "eyes" else int(profile[field])
	return out

## Phase 226 — client: the list chose a character; the join goes on with it.
func choose_character(character_id: String) -> void:
	sl.chosen_character = character_id
	sl.awaiting_character = false
	sl.request_handshake()

## Phase 226 — host: a character list for a remote peer goes out on the wire (peer 0 is this machine's own).
func on_character_roster_synced(peer_id: int, roster: Dictionary) -> void:
	if sl._role != sl.Role.HOST or peer_id <= 0 or sl._is_local_peer(peer_id):
		return
	_deliver(peer_id, { "type": "roster", "data": roster })

## Walk `value`, mapping every STRING through `mapper` — values and dictionary keys
## alike. Arrays and dictionaries are rebuilt; every other type is passed through. The
## shapes walked here are the replicated social/economy state (dictionaries of
## dictionaries of scalars), never a whole world snapshot.
func _map_identities(value: Variant, mapper: Callable) -> Variant:
	if value is String:
		return mapper.call(value)
	if value is Array:
		var out_items: Array = []
		for item in value:
			out_items.append(sl._map_identities(item, mapper))
		return out_items
	if value is Dictionary:
		var out: Dictionary = {}
		for key in value:
			out[sl._map_identities(key, mapper)] = sl._map_identities(value[key], mapper)
		return out
	return value

## Host side: replace every player id inside a host → client payload with its public
## handle, recursively — dictionary KEYS as well as values, because a trade's `offers`
## and `accepted` maps are keyed by party.
##
## The player id is a BEARER TOKEN (`resolve_identity` hands the record to whoever
## presents it on join), so broadcasting it handed every client the means to take over
## any player's record once that player disconnected — inventories, positions,
## appearance, technology. Market listings, trade sessions, and proposals all named
## players by id; this is where they stop. The handle is derived, opaque and stable
## (see PlayerRegistry.public_handle), and it is not a claim: claiming it mints a new
## identity.
##
## Non-id strings ("merchant", a proposal title, an item key) are untouched: the
## shape test recognises a minted id and nothing else.
func redact_for_client(value: Variant) -> Variant:
	if sl.player_registry == null:
		return value
	return sl._map_identities(value, func(s: String) -> String:
		if sl.PlayerRegistry.looks_like_player_id(s):
			return sl._public_handle(s)
		return s
	)
