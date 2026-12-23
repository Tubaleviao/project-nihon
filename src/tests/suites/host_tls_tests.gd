extends "res://src/tests/test_support.gd"
## Phase 323 — the game's ENet traffic over DTLS: the host's certificate made once and reused, a client that speaks
## DTLS connects, a plaintext ENet client gets nothing, and the protocol version that tells an older client why.

const HostTls := preload("res://src/networking/host_tls.gd")
const ServerStatus := preload("res://src/networking/server_status.gd")
const BootWiring := preload("res://src/core/boot_wiring.gd")
const ServerConnector := preload("res://src/networking/server_connector.gd")
const HostKey := preload("res://src/networking/host_key.gd")
const Ed25519 := preload("res://src/networking/ed25519_signature.gd")

const DIR := "user://test_host_tls/"

func register() -> void:
	_run_test("host tls: the certificate is made on the first boot and the same one loads on the second", _test_made_once)
	_run_test("host tls: a missing or unreadable file makes a new pair and logs it", _test_replaced)
	_run_test("host tls: a dedicated server keeps it in its save folder, a listen host in user://", _test_dir)
	_run_test("host tls: a DTLS client connects to a DTLS host and a plaintext ENet client gets nothing", _test_loopback)
	_run_test("host tls: a client pinned to the host's certificate connects, one pinned to another does not", _test_pinned_loopback)
	_run_test("host tls: before the host is verified a client hears only its hello and a version refusal", _test_unverified_host_unheard)
	_run_test("host tls: the client pins only a certificate the host key signed, then reconnects pinned", _test_cert_hello)
	_run_test("host tls: PROTOCOL_VERSION is at least 2, so a client of protocol 1 is refused with a reason", _test_protocol)
	_run_test("host tls: a typed join reads the host's status first and does not dial a host of another protocol", _test_status_refusal)
	_run_test("host tls: a forwarded status answer still refuses, and a join with no answer names an older host on failure", _test_status_unknown)

func _clear() -> void:
	var d := DirAccess.open(DIR)
	if d == null:
		return
	for f in d.get_files():
		if f.begins_with(HostTls.PAIR_FILE):
			DirAccess.remove_absolute(DIR + f)

func _cert_text(pair: Dictionary) -> String:
	return (pair["cert"] as X509Certificate).save_to_string()

func _write(text: String) -> void:
	var f := FileAccess.open(DIR + HostTls.PAIR_FILE, FileAccess.WRITE)
	f.store_string(text)
	f.close()

func _test_made_once() -> void:
	_clear()
	var warns := Diag.warn_count()
	var first := HostTls.load_or_create(DIR)
	assert_true(bool(first["created"]), "the first boot makes a pair")
	assert_eq(Diag.warn_count(), warns, "a first boot is a plain line, not a warning")
	assert_true(first["key"] != null and first["cert"] != null, "with a key and a certificate")
	assert_true(FileAccess.file_exists(DIR + HostTls.PAIR_FILE), "and saves them")
	if OS.get_name() in ["Linux", "macOS"]:
		assert_eq(FileAccess.get_unix_permissions(DIR + HostTls.PAIR_FILE) & 0x3f, 0, "readable by its owner only")
	assert_eq(Array(DirAccess.get_files_at(DIR)).filter(func(f: String) -> bool: return f.ends_with(".tmp")), [], "no temporary file is left")
	var second := HostTls.load_or_create(DIR)
	assert_false(bool(second["created"]), "the second boot loads it")
	assert_eq(Diag.warn_count(), warns, "and logs nothing")
	assert_eq(_cert_text(second), _cert_text(first), "the same certificate")
	assert_eq((second["key"] as CryptoKey).save_to_string(), (first["key"] as CryptoKey).save_to_string(), "and the same key")
	assert_true(HostTls.server_options(DIR) != null, "server options build from it")
	_clear()

func _test_replaced() -> void:
	_clear()
	var was_quiet := Diag.quiet
	Diag.quiet = true
	var first := HostTls.load_or_create(DIR)
	var key_pem := (first["key"] as CryptoKey).save_to_string()
	var cert_pem := _cert_text(first)
	var cases := {
		"a file with no certificate": key_pem,
		"an unreadable key": "-----BEGIN PRIVATE KEY-----\nnot a key\n-----END PRIVATE KEY-----\n" + cert_pem,
		"an unreadable certificate": key_pem + "-----BEGIN CERTIFICATE-----\ngarbage\n-----END CERTIFICATE-----\n",
		"garbage": "garbage",
	}
	for what in cases:
		_write(str(cases[what]))
		var warns := Diag.warn_count()
		var made := HostTls.load_or_create(DIR)
		assert_true(bool(made["created"]), "%s makes a new pair" % what)
		assert_eq(Diag.warn_count(), warns + 1, "%s is logged" % what)
		assert_true(_cert_text(made) != cert_pem, "%s: a new certificate, not the old one" % what)
		assert_eq(str(HostTls.read_pair(DIR + HostTls.PAIR_FILE)["error"]), "", "%s: the new pair reads back" % what)
	Diag.quiet = was_quiet
	_clear()

func _test_dir() -> void:
	var b := BootWiring.new()
	b.parse_host_args(PackedStringArray(["--server", "--save-dir", "user://saves/tls/"]))
	assert_eq(b.tls_dir(true), "user://saves/tls/", "a dedicated server: its save folder")
	assert_eq(b.tls_dir(false), "user://", "a listen host: user://")
	assert_eq(str(b.host_options({}, true)["tls_dir"]), "user://saves/tls/", "the host's options carry it")
	assert_eq(BootWiring.new().tls_dir(true), "user://", "no save folder named: user://")

## Real sockets on loopback, polled by hand (the suite has no frames).
func _test_loopback() -> void:
	var was_quiet := Diag.quiet
	Diag.quiet = true
	var tls := HostTls.server_options(DIR)
	Diag.quiet = was_quiet
	assert_true(tls != null, "the host has server options")
	var srv := ENetMultiplayerPeer.new()
	var port := 0
	for p in range(27900, 27960):
		if srv.create_server(p, 4) == OK:
			port = p
			break
	assert_true(port > 0, "an ENet host listens")
	if port == 0:
		return
	assert_eq(srv.host.dtls_server_setup(tls), OK, "DTLS is set up on it")
	var client := ENetMultiplayerPeer.new()
	assert_eq(client.create_client("127.0.0.1", port), OK, "a client is made")
	assert_eq(client.host.dtls_client_setup("127.0.0.1", HostTls.client_options()), OK, "with DTLS")
	var plain := ENetConnection.new()
	plain.create_host(1)
	plain.connect_to_host("127.0.0.1", port)
	var plain_events: Array = []
	var got := PackedByteArray()
	var sent := false
	var deadline := Time.get_ticks_msec() + 4000
	while Time.get_ticks_msec() < deadline:
		srv.poll()
		client.poll()
		var ev: Array = plain.service(0)
		if int(ev[0]) != ENetConnection.EVENT_NONE:
			plain_events.append(int(ev[0]))
		if client.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED and not sent:
			client.set_target_peer(1)
			client.put_packet("over dtls".to_utf8_buffer())
			sent = true
		while srv.get_available_packet_count() > 0:
			got = srv.get_packet()
		if not got.is_empty() and Time.get_ticks_msec() > deadline - 2500:
			break
		OS.delay_msec(5)
	assert_eq(client.get_connection_status(), MultiplayerPeer.CONNECTION_CONNECTED, "the DTLS client connects")
	assert_eq(got.get_string_from_utf8(), "over dtls", "and its packet arrives")
	assert_eq(plain_events, [], "a plaintext ENet client never connects nor hears anything")
	assert_eq(Array(srv.host.get_peers()).filter(func(pp: ENetPacketPeer) -> bool:
		return pp.get_state() == ENetPacketPeer.STATE_CONNECTED).size(), 1, "the host has only the DTLS peer")
	plain.destroy()
	client.close()
	srv.close()
	_clear()

func _test_protocol() -> void:
	assert_true(ServerStatus.PROTOCOL_VERSION >= 2, "Phase 323 bumped the protocol (Phase 299 to 3)")
	assert_eq(ServerStatus.protocol_refusal(ServerStatus.PROTOCOL_VERSION, 1), "menu.join.fail_protocol_older",
		"a host of protocol 1 is refused as older")
	assert_eq(ServerStatus.protocol_refusal(1, ServerStatus.PROTOCOL_VERSION), "menu.join.fail_protocol_newer",
		"and a client of protocol 1 refuses this host as newer")

func _test_status_refusal() -> void:
	var own := ServerStatus.PROTOCOL_VERSION
	assert_eq(ServerConnector.status_refusal({}), {}, "no status answer: dial anyway")
	assert_eq(ServerConnector.status_refusal({ "protocol": own, "game_version": "x" }), {}, "the same protocol is dialled (a build mismatch is the hello's)")
	var old := ServerConnector.status_refusal({ "protocol": 1, "game_version": "0.1.0" })
	assert_eq(str(old.get("key", "")), "menu.join.fail_protocol_older", "a protocol 1 host is not dialled")
	assert_eq(old.get("args", []), ["0.1.0", ServerStatus.game_version()], "the reason names both builds")
	assert_eq(str(ServerConnector.status_refusal({ "protocol": own + 1 }).get("key", "")), "menu.join.fail_protocol_newer", "nor a newer one")
	assert_true(ServerConnector.REFUSED != OK, "a refused join is not OK")

func _test_status_unknown() -> void:
	var exact := { "protocol": 2, "game_port": 7000 }
	var forwarded := { "protocol": 1, "game_port": 7777 }
	assert_eq(ServerConnector.choose_status([], 7000), {}, "no answer is none")
	assert_eq(ServerConnector.choose_status([forwarded], 7000), forwarded,
		"an answer naming another game port (a forwarded port) is still the host's")
	assert_eq(ServerConnector.choose_status([forwarded, exact], 7000), exact, "an exact answer wins")
	assert_true(ServerConnector.has_exact([forwarded, exact], 7000) and not ServerConnector.has_exact([forwarded], 7000),
		"the wait ends early only on an exact answer")
	assert_eq(str(ServerConnector.status_refusal(ServerConnector.choose_status([forwarded], 7000)).get("key", "")),
		"menu.join.fail_protocol_older", "so a forwarded protocol-1 host is refused before the dial")
	var was: bool = ServerConnector.status_unknown
	ServerConnector.status_unknown = true
	assert_eq(ServerConnector.failure_key("menu.join.fail_unreachable"), "menu.join.fail_unreachable_unknown",
		"a join dialled with no status answer says the host may be older")
	assert_eq(ServerConnector.failure_key("menu.join.fail_timeout"), "menu.join.fail_timeout", "a reached host keeps its reason")
	ServerConnector.status_unknown = false
	assert_eq(ServerConnector.failure_key("menu.join.fail_unreachable"), "menu.join.fail_unreachable",
		"a checked host keeps the plain reason")
	ServerConnector.status_unknown = was
	var cats: Dictionary = I18nScript.parse_csv("res://locale/ui.csv")["catalog"]
	for loc in ["en", "pt_BR"]:
		assert_true(str((cats.get(loc, {}) as Dictionary).get("menu.join.fail_unreachable_unknown", "")).strip_edges() != "",
			"%s has the older-host reason" % loc)

## Phase 228 review — one DTLS host and a client with `options`, polled by hand: whether the client connected.
func _dtls_connects(tls: TLSOptions, options: TLSOptions) -> bool:
	var srv := ENetMultiplayerPeer.new()
	var port := 0
	for p in range(27960, 28020):
		if srv.create_server(p, 4) == OK:
			port = p
			break
	if port == 0 or srv.host.dtls_server_setup(tls) != OK:
		srv.close()
		return false
	var client := ENetMultiplayerPeer.new()
	client.create_client("127.0.0.1", port)
	client.host.dtls_client_setup("127.0.0.1", options)
	var deadline := Time.get_ticks_msec() + 3000
	while Time.get_ticks_msec() < deadline and client.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		srv.poll()
		client.poll()
		OS.delay_msec(5)
	var up := client.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED
	client.close()
	srv.close()
	return up

func _test_pinned_loopback() -> void:
	var was_quiet := Diag.quiet
	Diag.quiet = true
	var pair := HostTls.load_or_create(DIR)
	var other: Dictionary = HostTls._make_pair()
	Diag.quiet = was_quiet
	var tls := TLSOptions.server(pair["key"], pair["cert"])
	assert_true(_dtls_connects(tls, HostTls.pinned_client_options(pair["cert"])), "a client pinned to the host's certificate connects")
	assert_false(_dtls_connects(tls, HostTls.pinned_client_options(other["cert"])),
		"a client pinned to another certificate (a man-in-the-middle's) does not")
	assert_eq(HostTls.cert_hash(pair["cert"]), HostTls.cert_hash(HostTls.parse_cert(_cert_text(pair))),
		"the hash is the same for the PEM read back")
	assert_true(HostTls.cert_hash(pair["cert"]) != HostTls.cert_hash(other["cert"]), "and differs between certificates")
	assert_true(HostTls.parse_cert("not a certificate") == null and HostTls.parse_cert(null) == null
		and HostTls.parse_cert(HostTls.CERT_BEGIN + "x".repeat(HostTls.MAX_CERT_PEM)) == null, "junk and oversized PEM are refused")
	_clear()

## The client's half: a `server_hello` vouching for a certificate, routed into a client slice.
func _test_cert_hello() -> void:
	var was_quiet := Diag.quiet
	Diag.quiet = true
	var pair: Dictionary = HostTls._make_pair()
	var other: Dictionary = HostTls._make_pair()
	var host := HostKey.ephemeral()
	var stranger := HostKey.ephemeral()
	var pem: String = (pair["cert"] as X509Certificate).save_to_string()
	var hash := HostTls.cert_hash(pair["cert"])
	var sign_with := func(k: Dictionary, h: String) -> String:
		return Ed25519.sign(k["seed"], HostTls.cert_message(str(k["fingerprint"]), h)).hex_encode()
	var hello := func(k: Dictionary, sig: String, cert_pem: String = pem) -> Dictionary:
		return { "type": "server_hello", "protocol": ServerStatus.PROTOCOL_VERSION, "game_version": ServerStatus.game_version(),
			"host_key": (k["public_key"] as PackedByteArray).hex_encode(), "dtls_cert": cert_pem, "dtls_sig": sig }
	# The host's hello carries its certificate, signed by its key.
	var h := NetworkingSlice.new()
	add_child(h)
	h._m3.host_key = host
	h._m3.dtls_cert_hash = hash
	assert_true(Ed25519.verify(host["public_key"], HostTls.cert_message(str(host["fingerprint"]), hash),
		HostKey.hex_bytes(h._m3._dtls_cert_signature(), Ed25519.SIGNATURE_BYTES)), "the host key signs dtls | fingerprint | hash")
	h.free()
	var refused: Array = []
	var on_refused := func(key: String, _args: Array) -> void: refused.append(key)
	GameBus.join_refused.connect(on_refused)
	var n := NetworkingSlice.new()
	add_child(n)
	n.emulate_network = true
	var start := func() -> void:
		n._role = NetworkingSlice.Role.CLIENT
		n._m3._join_target = { "address": "127.0.0.1", "port": 7777 }
		n._m3.cert_verified = false
		n._m3.expected_host_key = ""
	# Unverified connection: a certificate the hello's key did not sign ends the join.
	start.call()
	n._route_h2c(hello.call(host, sign_with.call(stranger, hash)))
	assert_eq(refused, ["menu.join.fail_host_cert"], "a certificate signed by another key ends the join")
	start.call()
	n._route_h2c(hello.call(host, sign_with.call(host, HostTls.cert_hash(other["cert"]))))
	assert_eq(refused.size(), 2, "so does a signature over another certificate")
	start.call()
	n._m3.expected_host_key = (stranger["public_key"] as PackedByteArray).hex_encode()
	n._route_h2c(hello.call(host, sign_with.call(host, hash)))
	assert_eq(refused[-1], "menu.join.fail_host_key", "a listed join refuses a key that is not the listed one")
	# A good hello on the unverified connection: pin it and reconnect next frame, sending nothing on this one.
	start.call()
	n._m3.pinned_cert_hash = ""
	n._route_h2c(hello.call(host, sign_with.call(host, hash)))
	assert_eq(refused.size(), 3, "a vouched-for certificate is not refused")
	assert_eq(HostTls.cert_hash(n._m3._pin_next.get("cert", null)), hash, "it is pinned for the next connection")
	assert_eq(str(n._m3._pin_next.get("target", "")), "127.0.0.1:7777", "to the same address")
	assert_false(n._m3.cert_verified, "the unverified connection never counts as verified")
	assert_eq(n._pending.size(), 0, "and carries no key packet")
	assert_true(n.get_tree().process_frame.is_connected(n._m3._reconnect_pinned), "the reconnect waits for the next frame")
	n.get_tree().process_frame.disconnect(n._m3._reconnect_pinned)
	# The pinned connection: the same certificate verifies and the key handshake starts; another is refused.
	start.call()
	n._m3.pinned_cert_hash = hash
	n._route_h2c(hello.call(host, sign_with.call(host, hash)))
	assert_true(n._m3.cert_verified, "on the pinned connection the host's own certificate verifies")
	assert_eq(str(JSON.parse_string(n._pending[0]["payload"]).get("type", "")) if n._pending.size() == 1 else "", "key_hello",
		"and the key handshake starts")
	start.call()
	n._m3.pinned_cert_hash = HostTls.cert_hash(other["cert"])
	n._route_h2c(hello.call(host, sign_with.call(host, hash)))
	assert_eq(refused[-1], "menu.join.fail_host_cert", "a pinned connection whose host vouches for another certificate ends")
	GameBus.join_refused.disconnect(on_refused)
	n.free()
	Diag.quiet = was_quiet

## Phase 394 — `_rpc_h2c` (the one way in for host packets) drops everything but the hello until the certificate the
## host vouched for is the one this connection runs on.
func _test_unverified_host_unheard() -> void:
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.CLIENT
	n._m3.cert_verified = false
	var seen: Array = []
	var on_teleport := func(_a = null, _b = null, _c = null, _d = null) -> void: seen.append(1)
	GameBus.own_state_synced.connect(on_teleport)
	var seq := [0]
	var send := func(payload: Dictionary) -> void:
		seq[0] += 1
		payload["seq"] = seq[0]
		n._rpc_h2c(NetworkingSlice.PacketCodec.encode(payload))
	send.call({ "type": "own_state_synced", "data": {} })
	assert_eq(seen.size(), 0, "an unverified host's packet changes nothing")
	for t in ["player_moved", "block_changed", "snapshot_chunk", "teleport", "chat", "identity_assigned", "key_challenge", "key_accepted", ""]:
		assert_false(n._m3.heeds({ "type": t }), "'%s' is dropped" % t)
	for t in ["server_hello", "protocol_refused"]:
		assert_true(n._m3.heeds({ "type": t }), "'%s' is heard" % t)
	n._m3.cert_verified = true
	send.call({ "type": "own_state_synced", "data": {} })
	assert_eq(seen.size(), 1, "the verified host's packet is applied")
	GameBus.own_state_synced.disconnect(on_teleport)
	n.free()
