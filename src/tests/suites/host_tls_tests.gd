extends "res://src/tests/test_support.gd"
## Phase 323 — the game's ENet traffic over DTLS: the host's certificate made once and reused, a client that speaks
## DTLS connects, a plaintext ENet client gets nothing, and the protocol version that tells an older client why.

const HostTls := preload("res://src/networking/host_tls.gd")
const ServerStatus := preload("res://src/networking/server_status.gd")
const BootWiring := preload("res://src/core/boot_wiring.gd")

const DIR := "user://test_host_tls/"

func register() -> void:
	_run_test("host tls: the certificate is made on the first boot and the same one loads on the second", _test_made_once)
	_run_test("host tls: a missing or unreadable file makes a new pair and logs it", _test_replaced)
	_run_test("host tls: a dedicated server keeps it in its save folder, a listen host in user://", _test_dir)
	_run_test("host tls: a DTLS client connects to a DTLS host and a plaintext ENet client gets nothing", _test_loopback)
	_run_test("host tls: PROTOCOL_VERSION is 2, so a client of protocol 1 is refused with a reason", _test_protocol)

func _clear() -> void:
	for f in [HostTls.KEY_FILE, HostTls.CERT_FILE]:
		if FileAccess.file_exists(DIR + f):
			DirAccess.remove_absolute(DIR + f)

func _cert_text(pair: Dictionary) -> String:
	return (pair["cert"] as X509Certificate).save_to_string()

func _test_made_once() -> void:
	_clear()
	var was_quiet := Diag.quiet
	Diag.quiet = true
	var first := HostTls.load_or_create(DIR)
	Diag.quiet = was_quiet
	assert_true(bool(first["created"]), "the first boot makes a pair")
	assert_true(first["key"] != null and first["cert"] != null, "with a key and a certificate")
	assert_true(FileAccess.file_exists(DIR + HostTls.KEY_FILE) and FileAccess.file_exists(DIR + HostTls.CERT_FILE), "and saves both")
	var warns := Diag.warn_count()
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
	DirAccess.remove_absolute(DIR + HostTls.CERT_FILE)
	var warns := Diag.warn_count()
	var missing := HostTls.load_or_create(DIR)
	assert_true(bool(missing["created"]), "a missing certificate makes a new pair")
	assert_eq(Diag.warn_count(), warns + 1, "and logs it")
	assert_true(_cert_text(missing) != _cert_text(first), "a new certificate, not the old one")
	var f := FileAccess.open(DIR + HostTls.KEY_FILE, FileAccess.WRITE)
	f.store_string("-----BEGIN PRIVATE KEY-----\nnot a key\n-----END PRIVATE KEY-----\n")
	f.close()
	warns = Diag.warn_count()
	var unreadable := HostTls.load_or_create(DIR)
	assert_true(bool(unreadable["created"]), "an unreadable key makes a new pair")
	assert_eq(Diag.warn_count(), warns + 1, "and logs it")
	assert_eq(HostTls._load_failure(DIR + HostTls.KEY_FILE, DIR + HostTls.CERT_FILE), "", "the new pair reads back")
	f = FileAccess.open(DIR + HostTls.CERT_FILE, FileAccess.WRITE)
	f.store_string("garbage")
	f.close()
	warns = Diag.warn_count()
	assert_true(bool(HostTls.load_or_create(DIR)["created"]), "an unreadable certificate makes a new pair")
	assert_eq(Diag.warn_count(), warns + 1, "and logs it")
	assert_false(bool(HostTls.load_or_create(DIR)["created"]), "which the next boot loads")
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
	assert_eq(ServerStatus.PROTOCOL_VERSION, 2, "Phase 323 bumped the protocol")
	assert_eq(ServerStatus.protocol_refusal(ServerStatus.PROTOCOL_VERSION, 1), "menu.join.fail_protocol_older",
		"a host of protocol 1 is refused as older")
	assert_eq(ServerStatus.protocol_refusal(1, ServerStatus.PROTOCOL_VERSION), "menu.join.fail_protocol_newer",
		"and a client of protocol 1 refuses this host as newer")
