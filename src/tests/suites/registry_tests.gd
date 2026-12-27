extends "res://src/tests/test_support.gd"
## Phase 298 — the server list: the registry's table (back-probe, missed heartbeats, per-address cap and rate limit,
## an address in the body ignored), the wire (frames, caps, list codec and truncation), the registry over real
## loopback sockets, the Join screen's Public servers tab (rows, sort, filter, hide full, other version, cache), the
## boot flags and the registry list, and the catalog.

const RegistryWire := preload("res://src/networking/registry_wire.gd")
const RegistryTable := preload("res://src/networking/registry_table.gd")
const RegistryServer := preload("res://src/networking/registry_server.gd")
const RegistryClient := preload("res://src/networking/registry_client.gd")
const RegistryHeartbeat := preload("res://src/networking/registry_heartbeat.gd")
const RegistryList := preload("res://src/networking/registry_list.gd")
const StatusServer := preload("res://src/networking/status_server.gd")
const ServerStatus := preload("res://src/networking/server_status.gd")
const PublicServers := preload("res://src/menu/public_servers.gd")
const MainMenu := preload("res://src/menu/main_menu.gd")
const BootWiring := preload("res://src/core/boot_wiring.gd")
const MenuWiring := preload("res://src/menu/menu_wiring.gd")
const I18n := preload("res://src/core/i18n.gd")
const NetAddress := preload("res://src/networking/net_address.gd")
const HostKey := preload("res://src/networking/host_key.gd")

const KEYS := ["menu.join.tab_direct", "menu.public.tab", "menu.public.filter", "menu.public.hide_full",
	"menu.public.sort_ping", "menu.public.sort_players", "menu.public.refresh", "menu.public.col_name",
	"menu.public.col_region", "menu.public.col_players", "menu.public.col_ping", "menu.public.col_version",
	"menu.public.players_value", "menu.public.ping_unknown", "menu.public.other_version", "menu.public.fetching",
	"menu.public.none", "menu.public.none_match", "menu.public.no_registries", "menu.public.error_fetch",
	"menu.public.error_socket", "menu.public.no_answer", "menu.public.registries", "menu.public.registries_save", "menu.world.public",
	"menu.region.none", "menu.public.col_key", "menu.public.fingerprint", "menu.join.key_changed"]

func register() -> void:
	_run_test("registry: an entry is listed only after its host answers the back-probe from the heartbeat's source", _test_back_probe)
	_run_test("registry: an address in the heartbeat body is ignored", _test_body_address_ignored)
	_run_test("registry: an entry that missed three heartbeats is dropped", _test_missed_heartbeats)
	_run_test("registry: servers per address are capped and heartbeats rate-limited", _test_caps)
	_run_test("registry: a new status port is probed again before the entry is listed again", _test_status_port_change)
	_run_test("registry: frames are size-capped and a malformed body is refused", _test_frames)
	_run_test("registry: the heartbeat decoder keeps only well-formed fields", _test_heartbeat_codec)
	_run_test("registry: the list codec round-trips; a list over the cap is truncated, not trusted", _test_list_codec)
	_run_test("registry: the registry answers heartbeats, list queries and junk", _test_handle)
	_run_test("registry: a host heartbeats to a registry on loopback, is back-probed and listed, and a client fetches it", _test_loopback)
	_run_test("registry: the public tab's rows: one per host, sort, filter, hide full, other version", _test_public_rows)
	_run_test("registry: the public list is cached on disk and read back as untrusted", _test_public_cache)
	_run_test("registry: the Join page's Public servers tab shows the rows and a row joins on click", _test_public_tab)
	_run_test("registry: --registry, --public, --region and --save-dir; Show in server list on a listen host", _test_boot_flags)
	_run_test("registry: the registry list: --registries, then the saved list, then the repository's seed", _test_registry_list)
	_run_test("registry: every new string is in both catalogs", _test_catalog)

## Phase 299 — table-rule tests use unsigned stand-in entries (a fake signature) with a table that accepts any
## signature (`_table`); registry_signing_tests.gd covers the real signatures.
const KEY_A := "abababababababababababababababababababababababababababababababab"
const KEY_B := "cdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcd"
const WORLD := "11111111111111111111111111111111"
const FAKE_SIG := "00000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
var _seq_counter: int = 1000

## A signed-entry wire form ({entry, sig}) with a fake signature and a fresh sequence number unless `seq` is given.
func _signed(game_port: int = 7000, status_port: int = 7001, fields: Dictionary = {}, key_hex: String = KEY_A, seq: int = -1) -> Dictionary:
	_seq_counter += 1
	var e := { "alg": "ed25519", "key": key_hex, "world_id": WORLD, "seq": seq if seq >= 0 else _seq_counter, "address": "203.0.113.5",
		"game_port": game_port, "status_port": status_port, "world_name": "Alpha", "region": "sa",
		"protocol": ServerStatus.PROTOCOL_VERSION, "max_players": 8 }
	e.merge(fields, true)
	return { "entry": e, "sig": FAKE_SIG }

## A heartbeat carrying `_signed(...)`; `body` is merged into the message itself (fields a registry must ignore).
func _hb(game_port: int = 7000, status_port: int = 7001, body: Dictionary = {}, fields: Dictionary = {}, key_hex: String = KEY_A) -> Dictionary:
	var m := RegistryWire.heartbeat(_signed(game_port, status_port, fields, key_hex))
	m.merge(body, true)
	return m

## A heartbeat to `t` from `source_ip`, its entry signed for that address (Phase 392).
func _beat(t: RegistryTable, source_ip: String, hb: Dictionary, now_ms: int) -> Dictionary:
	hb["entry"]["address"] = NetAddress.canonical_ip(source_ip)
	return t.heartbeat(source_ip, hb, now_ms)

## A table whose signature check accepts anything (the rules under test are not the signature's).
func _table() -> RegistryTable:
	var t := RegistryTable.new()
	t.verify_entry = func(_e: Dictionary) -> bool: return true
	return t

func _status(game_port: int = 7000, instance: int = 1, players: int = 2, protocol: int = ServerStatus.PROTOCOL_VERSION) -> Dictionary:
	return { "nonce": 1, "protocol": protocol, "game_port": game_port, "players": players, "max_players": 8,
		"instance": instance, "game_version": "0.2.0", "world_name": "Alpha" }

## The back-probes due now, each reported sent (what the registry's prober does when its socket takes them).
func _due(t: RegistryTable, now_ms: int) -> Array:
	var due := t.probe_due()
	for p in due:
		t.probe_sent(str(p["key"]), now_ms)
	return due

func _test_back_probe() -> void:
	var t := _table()
	var r := _beat(t, "203.0.113.5", _hb(), 0)
	assert_true(bool(r["ok"]) and not bool(r["listed"]), "a first heartbeat is accepted but not listed")
	assert_eq(t.listed(), [], "nothing is listed before the back-probe")
	var due := _due(t, 10)
	assert_eq(due.size(), 1, "one back-probe is due")
	assert_eq([due[0]["ip"], due[0]["status_port"]], ["203.0.113.5", 7001], "to the heartbeat's source IP and status port")
	assert_eq(_due(t, 20), [], "and it is sent once")
	var key := str(due[0]["key"])
	assert_false(t.probe_answered(key, "198.51.100.9", _status(), true), "an answer from another IP does not list it")
	assert_false(t.probe_answered(key, "203.0.113.5", _status(7100), true), "nor one naming another game port")
	assert_true(t.probe_answered(key, "203.0.113.5", _status(), true), "the host's own answer lists it")
	assert_eq(t.listed().size(), 1, "and it is in the list")
	assert_true(bool(_beat(t, "203.0.113.5", _hb(), 1000)["listed"]), "the next heartbeat's reply says listed")
	# An unanswered back-probe drops the unverified entry at once; the next heartbeat starts over.
	_beat(t, "203.0.113.6", _hb(), 2000)
	_due(t, 2000)
	assert_eq(t.pending_count(), 1, "an unverified entry is pending")
	assert_eq(t.sweep(2000 + RegistryTable.PROBE_TIMEOUT_MS + 1).size(), 1, "an unanswered back-probe drops it")
	assert_eq(t.pending_count(), 0, "and frees its pending slot")
	_beat(t, "203.0.113.6", _hb(), 2000 + RegistryTable.PROBE_TIMEOUT_MS + 2)
	assert_eq(_due(t, 2000 + RegistryTable.PROBE_TIMEOUT_MS + 3).size(), 1, "the next heartbeat is probed again")
	# A probe the socket could not send stays due.
	var u := _table()
	_beat(u, "203.0.113.8", _hb(), 0)
	assert_eq(u.probe_due().size(), 1, "due")
	assert_eq(u.probe_due().size(), 1, "and still due while nobody reported it sent")
	# The list's counts are the status answer's, never the heartbeat body's.
	var w := _table()
	_beat(w, "203.0.113.9", _hb(7000, 7001, { "players": 65535, "max_players": 65535 }), 0)
	w.probe_answered(str(_due(w, 0)[0]["key"]), "203.0.113.9", _status(7000, 1, 3), true)
	assert_eq([int(w.listed()[0]["players"]), int(w.listed()[0]["max_players"])], [3, 8], "the listed counts are the back-probe's")
	_beat(w, "203.0.113.9", _hb(7000, 7001, { "players": 65535 }), 1000)
	assert_eq(w.listed().size(), 1, "a listed entry stays listed while its counts are re-asked")
	var re := _due(w, 1000)
	assert_eq(re.size(), 1, "each heartbeat of a listed entry asks its status port again")
	w.probe_answered(str(re[0]["key"]), "203.0.113.9", _status(7000, 1, 5), true)
	assert_eq(int(w.listed()[0]["players"]), 5, "and takes the fresh counts")
	_due(w, 2000)
	_beat(w, "203.0.113.9", _hb(), 2000)
	_due(w, 2000)
	w.sweep(2000 + RegistryTable.PROBE_TIMEOUT_MS + 1)
	assert_eq(w.listed().size(), 1, "a listed entry whose refresh probe times out keeps its place until its heartbeats stop")

func _test_body_address_ignored() -> void:
	var t := _table()
	t.heartbeat("203.0.113.5", _hb(7000, 7001, { "ip": "8.8.8.8", "address": "8.8.8.8", "host": "8.8.8.8" }), 0)
	var due := _due(t, 0)
	assert_eq(str(due[0]["ip"]), "203.0.113.5", "the back-probe goes to the connection's source, not the body's IP")
	t.probe_answered(str(due[0]["key"]), "203.0.113.5", _status(), true)
	assert_eq(str(t.listed()[0]["ip"]), "203.0.113.5", "the listed IP is the source")
	assert_eq(t.count_for("8.8.8.8"), 0, "the body's IP gets no entry")
	assert_false(RegistryWire.decode_heartbeat(_hb(7000, 7001, { "ip": "8.8.8.8" })).has("ip"), "the decoder drops it")

func _test_missed_heartbeats() -> void:
	var t := _table()
	_beat(t, "203.0.113.5", _hb(), 0)
	t.probe_answered(str(_due(t, 0)[0]["key"]), "203.0.113.5", _status(), true)
	var interval := RegistryWire.HEARTBEAT_S * 1000
	_beat(t, "203.0.113.5", _hb(), interval)
	assert_eq(t.sweep(interval + 2 * interval).size(), 0, "two missed heartbeats keep the entry")
	assert_eq(t.listed().size(), 1, "still listed")
	var gone := t.sweep(interval + t.drop_after_ms() + 1)
	assert_eq(gone.size(), 1, "the third missed heartbeat drops it")
	assert_eq(t.listed(), [], "and it leaves the list")
	assert_true(t.drop_after_ms() <= 3 * interval + 5000, "within the three intervals plus a short grace")

func _test_caps() -> void:
	var t := _table()
	for i in RegistryTable.MAX_PER_ADDRESS:
		assert_true(bool(_beat(t, "203.0.113.5", _hb(7000 + 2 * i, 7001 + 2 * i), 0)["ok"]), "server %d from one address" % i)
	var r := _beat(t, "203.0.113.5", _hb(7100, 7101), 0)
	assert_eq(str(r.get("code", "")), "address_full", "one more from the same address is refused")
	assert_true(bool(_beat(t, "203.0.113.6", _hb(), 0)["ok"]), "another address is not affected")
	var u := _table()
	var refused := 0
	for i in RegistryTable.HEARTBEATS_PER_WINDOW + 5:
		if str(_beat(u, "203.0.113.7", _hb(), 0).get("code", "")) == "rate_limited":
			refused += 1
	assert_eq(refused, 5, "heartbeats past the per-address rate are refused")
	assert_true(bool(_beat(u, "203.0.113.7", _hb(), RegistryWire.HEARTBEAT_S * 1000)["ok"]), "the next window admits again")
	assert_eq(str(u.heartbeat("not-an-ip", _hb(), 0).get("code", "")), "malformed", "a source that is no IP is refused")
	# IPv6: one /64 is one address, so rotating the low bits buys nothing.
	assert_eq(RegistryTable.bucket("2001:db8:1:2::5"), RegistryTable.bucket("2001:0db8:0001:0002:ffff:1:2:3"), "one /64 is one bucket")
	assert_true(RegistryTable.bucket("2001:db8:1:2::5") != RegistryTable.bucket("2001:db8:1:3::5"), "another /64 is another")
	assert_eq(RegistryTable.bucket("0:0:0:0:0:0:0:1"), RegistryTable.bucket("::1"), "expanded and compressed forms agree")
	assert_eq(RegistryTable.bucket("::ffff:203.0.113.5"), "203.0.113.5", "an IPv4-mapped address counts as its IPv4 address")
	var v := _table()
	var ok := 0
	for i in 40:
		if bool(_beat(v, "2001:db8:1:2::%x" % (i + 1), _hb(7000 + 2 * (i % 4), 7001), 0)["ok"]):
			ok += 1
	assert_eq(ok, RegistryTable.MAX_PER_ADDRESS, "a /64 gets the per-address cap however many addresses it uses")
	# Unverified entries have their own cap, below the table's.
	var x := _table()
	var full := ""
	for i in RegistryTable.MAX_PENDING + 1:
		var r2 := _beat(x, "10.%d.%d.1" % [i / 250, i % 250], _hb(), 0)
		if not bool(r2["ok"]):
			full = str(r2["code"])
	assert_eq(x.pending_count(), RegistryTable.MAX_PENDING, "at most MAX_PENDING entries wait for their back-probe")
	assert_eq(full, "registry_full", "one more is refused")

func _test_status_port_change() -> void:
	var t := _table()
	_beat(t, "203.0.113.5", _hb(), 0)
	t.probe_answered(str(_due(t, 0)[0]["key"]), "203.0.113.5", _status(), true)
	_beat(t, "203.0.113.5", _hb(7000, 7555), 100)
	assert_eq(t.listed(), [], "a heartbeat with a new status port unlists the entry")
	var due := _due(t, 100)
	assert_eq(int(due[0]["status_port"]), 7555, "and probes the new port")
	assert_true(t.probe_answered(str(due[0]["key"]), "203.0.113.5", _status(), true), "an answer there lists it again")

func _test_frames() -> void:
	var f := RegistryWire.frame({ "type": "list" })
	assert_eq([f[0], f[1], f[2]], [0, 0, 0], "the length is big-endian")
	var rd := RegistryWire.Reader.new(RegistryWire.MAX_REQUEST_BYTES)
	rd.push(f.slice(0, 3))
	assert_eq(rd.take(), {}, "half a frame is not a message")
	rd.push(f.slice(3))
	assert_eq(rd.take(), { "type": "list" }, "a whole frame is")
	var big := RegistryWire.Reader.new(16)
	big.push(PackedByteArray([0, 0, 1, 0]))
	assert_eq(big.wanted(), 0, "a frame over the cap asks for no more bytes")
	assert_eq(big.take(), {}, "and is not read")
	assert_eq(big.error, "oversize", "it is refused as oversize")
	assert_true(RegistryWire.frame({ "x": "a".repeat(RegistryWire.MAX_REQUEST_BYTES) }).is_empty(), "a request over the cap is never sent")
	var junk := RegistryWire.Reader.new(64)
	junk.push(PackedByteArray([0, 0, 0, 3]) + "[1]".to_utf8_buffer())
	junk.take()
	assert_eq(junk.error, "malformed", "a body that is not a JSON object is refused")

func _test_heartbeat_codec() -> void:
	var d := RegistryWire.decode_heartbeat(_hb())
	assert_eq([d["game_port"], d["status_port"], d["world_name"], d["region"], d["max_players"], d["key"], d["world_id"]],
		[7000, 7001, "Alpha", "sa", 8, KEY_A, WORLD], "a heartbeat's signed entry round-trips")
	assert_eq(str(d["fingerprint"]), HostKey.fingerprint(KEY_A.hex_decode()), "with its key's fingerprint")
	var bads := [{ "type": "list" }, _hb(0, 7001), _hb(7000, 70000), _hb(7000, 7001, {}, { "game_port": "7000" }),
		_hb(7000, 7001, {}, { "status_port": 7001.5 }), _hb(7000, 7001, {}, { "alg": "rsa3072" }),
		_hb(7000, 7001, {}, { "key": "abcd" }), _hb(7000, 7001, {}, { "key": KEY_A.to_upper() }),
		_hb(7000, 7001, {}, { "world_id": "x" }), _hb(7000, 7001, {}, { "seq": -1 }), _hb(7000, 7001, {}, { "seq": 1.5 }),
		_hb(7000, 7001, {}, { "region": "moon" }), _hb(7000, 7001, {}, { "world_name": "a\nb" }),
		_hb(7000, 7001, {}, { "world_name": "x".repeat(300) }), _hb(7000, 7001, {}, { "max_players": "8" }),
		_hb(7000, 7001, {}, { "address": "" }), _hb(7000, 7001, {}, { "address": "example.org" }), _hb(7000, 7001, {}, { "address": 5 }),
		_hb(7000, 7001, {}, { "address": "2001:DB8::1" }), _hb(7000, 7001, {}, { "address": "fe80::1%eth0" }),
		_hb(7000, 7001, { "sig": "00" })]
	for bad in bads:
		assert_eq(RegistryWire.decode_heartbeat(bad), {}, "a malformed heartbeat is refused: %s" % str(bad).left(90))
	var no_entry := _hb()
	no_entry.erase("entry")
	assert_eq(RegistryWire.decode_heartbeat(no_entry), {}, "a heartbeat with no signed entry is refused (a pre-299 host)")

func _test_list_codec() -> void:
	var servers: Array = []
	for i in RegistryWire.MAX_LIST + 20:
		var d := RegistryWire.decode_entry(_signed(7000, 7001, { "world_name": "W%d" % i, "region": "eu", "address": "10.0.%d.%d" % [i / 250, i % 250] }, "%064x" % i)["entry"], FAKE_SIG)
		d["ip"] = d["address"]
		d["players"] = i % 9
		servers.append(d)
	var reply := RegistryWire.list_reply(servers)
	assert_eq((reply["servers"] as Array).size(), RegistryWire.MAX_LIST, "a registry never sends more than the cap")
	var back := RegistryWire.decode_list(JSON.parse_string(JSON.stringify(reply)))
	assert_eq(back.size(), RegistryWire.MAX_LIST, "the list round-trips through JSON")
	assert_eq([back[3]["ip"], back[3]["game_port"], back[3]["world_name"], back[3]["region"], back[3]["players"]],
		["10.0.0.3", 7000, "W3", "eu", 3], "with its fields")
	assert_eq(RegistryWire.entry_bytes(back[3]), RegistryWire.entry_bytes(servers[3]), "and the signed bytes survive JSON's numbers")
	var hostile := { "type": "list", "servers": reply["servers"].duplicate() }
	hostile["servers"].append_array(reply["servers"])
	assert_eq(RegistryWire.decode_list(hostile).size(), RegistryWire.MAX_LIST, "a list over the cap is truncated")
	var ok := _signed(7000, 7001, { "address": "10.0.0.2" })
	var junk := { "type": "list", "servers": [
		{ "ip": "example.org", "entry": ok["entry"], "sig": FAKE_SIG },
		{ "ip": "fe80::1%eth0", "entry": ok["entry"], "sig": FAKE_SIG },
		{ "ip": "10.0.0.2", "entry": _signed(0, 7001, { "address": "10.0.0.2" })["entry"], "sig": FAKE_SIG },
		{ "ip": "10.0.0.66", "entry": ok["entry"], "sig": FAKE_SIG },
		"x", 5,
		{ "ip": "10.0.0.2", "game_port": 7000, "status_port": 7001 },
		{ "ip": "10.0.0.2", "entry": ok["entry"], "sig": FAKE_SIG },
		{ "ip": "10.0.0.2", "entry": ok["entry"], "sig": FAKE_SIG },
	] }
	var kept := RegistryWire.decode_list(junk)
	assert_eq(kept.size(), 1, "names, zones, port 0, an address the entry does not sign, non-objects, unsigned entries and duplicates are dropped")
	assert_eq(RegistryWire.decode_list({ "type": "list", "servers": "x" }), [], "a list that is not an array is empty")
	var fat: Array = []
	for i in RegistryWire.MAX_LIST:
		var d := RegistryWire.decode_entry(_signed(7000, 7001, { "world_name": "ç".repeat(48), "address": NetAddress.canonical_ip("2001:db8::%x" % i) }, "%064x" % i)["entry"], FAKE_SIG)
		d["ip"] = d["address"]
		fat.append(d)
	var fit := RegistryServer._fit_list(fat)
	assert_true(JSON.stringify(fit).to_utf8_buffer().size() <= RegistryWire.MAX_LIST_BYTES, "a list reply always fits its byte cap")
	assert_true((fit["servers"] as Array).size() > 0, "and keeps what fits")

func _test_handle() -> void:
	var reg := RegistryServer.new()
	reg.table.verify_entry = func(_e: Dictionary) -> bool: return true
	var r := reg.handle("203.0.113.5", _hb(), 0)
	assert_eq([r["type"], r["listed"]], ["heartbeat_ok", false], "a heartbeat is acknowledged, not yet listed")
	assert_eq(reg.handle("203.0.113.5", { "type": "list" }, 0), RegistryWire.list_reply([]), "the list holds only verified servers")
	assert_eq(reg.handle("203.0.113.5", { "type": "nope" }, 0), { "type": "error", "code": "malformed" }, "junk gets an error")
	assert_eq(str(reg.handle("203.0.113.5", { "type": "heartbeat" }, 0)["code"]), "malformed", "a heartbeat with no ports too")
	var refused := 0
	for i in RegistryServer.LIST_PER_WINDOW + 3:
		if str(reg.handle("2001:db8::%x" % (i + 1), { "type": "list" }, 100).get("code", "")) == "rate_limited":
			refused += 1
	assert_eq(refused, 3, "list queries are rate-limited per address bucket (a /64 is one)")
	assert_eq(str(reg.handle("2001:db8::1", { "type": "list" }, 100 + RegistryServer.LIST_WINDOW_MS)["type"]), "list", "the next window admits again")
	var f1 := reg.reply_frame("198.51.100.1", { "type": "list" }, 0)
	var f2 := reg.reply_frame("198.51.100.2", { "type": "list" }, 0)
	assert_true(f1 == f2 and reg._list_version == reg.table.version, "the list reply is encoded once per table version")
	reg.free()

## A registry, a status port and a heartbeat on loopback, ticked by hand: the heartbeat is back-probed and listed,
## then a list query returns it. On 127.0.0.1, and on ::1 where the machine has it.
func _test_loopback() -> void:
	var families := ["127.0.0.1"]
	var v6 := PacketPeerUDP.new()
	if v6.bind(0, "::1") == OK:
		families.append("::1")
	v6.close()
	for addr in families:
		var reg := RegistryServer.new()
		var rport := 0
		for p in range(27900, 27960):
			if reg.start(p) == OK:
				rport = p
				break
		assert_true(rport > 0, "the registry listens")
		var status := StatusServer.new()
		var sport := 0
		for p in range(28000, 28060):
			if status.start(p) == OK:
				sport = p
				break
		status.info = func() -> Dictionary:
			return { "protocol": ServerStatus.PROTOCOL_VERSION, "game_port": 7000, "players": 1, "max_players": 4,
				"game_version": "0.2.0", "world_name": "Loop" }
		var key := HostKey.ephemeral()   # Phase 299: the heartbeat and the status answer are signed with it
		status.key = key
		var hb := RegistryHeartbeat.new()
		hb.key = key
		hb.registries = [_addr(addr, rport)]
		hb.interval_ms = 300
		hb.info = func() -> Dictionary:
			var i: Dictionary = status.info.call()
			i["status_port"] = sport
			i["region"] = "sa"
			return i
		var deadline := Time.get_ticks_msec() + 15000
		while Time.get_ticks_msec() < deadline and reg.table.listed().is_empty():
			hb.poll()
			reg.poll()
			status.poll()
			OS.delay_msec(5)
		assert_eq(reg.table.listed().size(), 1, "on %s the host is listed after the back-probe" % addr)
		if not reg.table.listed().is_empty():
			var ip := str(reg.table.listed()[0]["ip"])
			assert_true(ip == addr or (addr == "::1" and ip == "0:0:0:0:0:0:0:1"), "under the heartbeat's source address (%s)" % ip)
		var client := RegistryClient.new()
		client.fetch_lists([_addr(addr, rport)])
		var got: Array = []
		deadline = Time.get_ticks_msec() + 4000
		while Time.get_ticks_msec() < deadline and got.is_empty():
			reg.poll()
			got = client.poll()
			OS.delay_msec(5)
		assert_eq(got.size(), 1, "the list query on %s finishes" % addr)
		if got.size() == 1:
			var list := RegistryWire.decode_list(got[0]["message"])
			assert_eq(list.size(), 1, "and returns the host")
			if list.size() == 1:
				assert_eq([list[0]["world_name"], list[0]["game_port"], list[0]["status_port"], list[0]["region"]],
					["Loop", 7000, sport, "sa"], "with its name, ports and region")
				assert_true(RegistryWire.verify_entry(list[0]), "and its entry verifies under the host's key")
				assert_eq(str(list[0]["key"]), (key["public_key"] as PackedByteArray).hex_encode(), "which it carries")
		# A connection that sends a frame over the cap is closed without a reply.
		var raw := StreamPeerTCP.new()
		raw.connect_to_host(addr, rport)
		deadline = Time.get_ticks_msec() + 2000
		while Time.get_ticks_msec() < deadline and raw.get_status() == StreamPeerTCP.STATUS_CONNECTING:
			raw.poll()
			reg.poll()
			OS.delay_msec(5)
		raw.put_data(PackedByteArray([0, 2, 0, 0]) + "x".repeat(2048).to_utf8_buffer())
		deadline = Time.get_ticks_msec() + 2000
		while Time.get_ticks_msec() < deadline and raw.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			reg.poll()
			raw.poll()
			OS.delay_msec(5)
		assert_true(raw.get_status() != StreamPeerTCP.STATUS_CONNECTED or raw.get_available_bytes() <= 0, "an oversized request gets no reply")
		assert_true(reg._open.is_empty(), "and its connection is dropped")
		raw.disconnect_from_host()
		hb.free()
		client.cancel()
		reg.stop()
		reg.free()
		status.stop()
		status.free()

static func _addr(host: String, port: int) -> String:
	return ("[%s]:%d" if host.contains(":") else "%s:%d") % [host, port]

## A decoded registry entry (fake signature) as a list gives it: the host key `key_hex`, at `ip`.
func _entry(ip: String, name: String, players: int = 1, max_players: int = 8, region: String = "sa",
		protocol: int = ServerStatus.PROTOCOL_VERSION, key_hex: String = "", seq: int = 5) -> Dictionary:
	var k := key_hex if key_hex != "" else name.sha256_text()
	var d := RegistryWire.decode_entry(_signed(7000, 7001, { "world_name": name, "region": region, "protocol": protocol,
		"max_players": max_players, "address": NetAddress.canonical_ip(ip) }, k, seq)["entry"], FAKE_SIG)
	d["ip"] = d["address"]
	d["players"] = players
	return d

## Mark every entry of `ps` as signature-checked (the signing tests check real ones).
func _trust(ps: PublicServers) -> void:
	for e in ps.entries:
		for s in e["signed"]:
			ps.entry_checked[PublicServers.check_key(s)] = true

func _addresses(e: Dictionary) -> Array:
	return (e["signed"] as Array).map(func(s: Dictionary) -> String: return str(s["address"]))

func _ans(ip: String, rtt: int, instance: int, name: String, players: int = 1, protocol: int = ServerStatus.PROTOCOL_VERSION,
		verified: bool = true) -> Dictionary:
	var st := _status(7000, instance, players, protocol)
	st["world_name"] = name
	return { "key": "", "ip": ip, "rtt_ms": rtt, "status": st, "verified": verified }

func _test_public_rows() -> void:
	var ps := PublicServers.new()
	var alpha := "Alpha".sha256_text()
	ps.apply_list(RegistryWire.merge_lists([[_entry("10.0.0.1", "Alpha", 3), _entry("10.0.0.2", "Beta", 8, 8, "eu"),
		_entry("10.0.0.3", "Gamma", 0, 8, "na", ServerStatus.PROTOCOL_VERSION + 1), _entry("10.0.0.4", "Silent")],
		[_entry("2001:db8::1", "Alpha")]]))
	_trust(ps)
	assert_eq(ps.entries.size(), 4, "a host listed on both families is one entry: its key")
	assert_false(ps.apply_answer(alpha, _ans("2001:db8::1", 5, 11, "Alpha", 3)), "the IPv6 answer does not count while IPv4 is asked")
	assert_true(ps.apply_answer(alpha, _ans("10.0.0.1", 9, 11, "Alpha", 3)), "the IPv4 answer counts")
	assert_true(ps.apply_answer("Beta".sha256_text(), _ans("10.0.0.2", 40, 22, "Beta", 8)), "Beta answers")
	assert_true(ps.apply_answer("Gamma".sha256_text(), _ans("10.0.0.3", 20, 33, "Gamma", 0, ServerStatus.PROTOCOL_VERSION + 1)), "Gamma answers")
	assert_false(ps.apply_answer("Silent".sha256_text(), _ans("10.9.9.9", 1, 44, "Fake")), "an answer from another IP than the entry's is ignored")
	assert_false(ps.apply_answer("Silent".sha256_text(), _ans("10.0.0.4", 1, 44, "Silent", 1, ServerStatus.PROTOCOL_VERSION, false)),
		"an answer that does not verify under the entry's key is ignored")
	var rows := ps.rows()
	assert_eq(rows.map(func(r: Dictionary) -> String: return str(r["name"])), ["Alpha", "Gamma", "Beta", "Silent"],
		"one row per host key, by ping, the silent one last")
	assert_eq(str(rows[0]["address"]), "10.0.0.1:7000", "a host heard on both families joins on IPv4")
	assert_eq(str(rows[0]["fingerprint"]), HostKey.short_fingerprint(HostKey.fingerprint(alpha.hex_decode())), "a row shows its key's short fingerprint")
	assert_false(bool(rows[1]["joinable"]), "another protocol cannot be joined")
	assert_eq(str(PublicServers.row_texts(rows[1])["version"]), I18n.t("menu.public.other_version"), "and is marked")
	assert_eq(str(PublicServers.row_texts(rows[3])["ping"]), I18n.t("menu.public.ping_unknown"), "no answer yet: the ping is unknown")
	assert_eq(str(PublicServers.row_texts(rows[0])["players"]), I18n.t("menu.public.players_value", ["3", "8"]), "players and the cap")
	assert_false(bool(rows[3]["joinable"]), "a server that never answered this client cannot be joined")
	assert_eq(str(rows[3]["refusal"]), "menu.public.no_answer", "and says why")
	# An entry whose signature did not check is never shown.
	ps.entry_checked[PublicServers.check_key(ps.entries[3]["signed"][0])] = false
	assert_eq(ps.rows().size(), 3, "an entry whose signature fails is not a row")
	var by_players := ps.rows("", false, PublicServers.SORT_PLAYERS)
	assert_eq(str(by_players[0]["name"]), "Beta", "sorted by players, the busiest first")
	assert_eq(ps.rows("", true).map(func(r: Dictionary) -> String: return str(r["name"])).has("Beta"), false, "hide full drops a full server")
	assert_eq(ps.rows("gam").size(), 1, "the filter matches the name, any case")
	assert_eq(ps.rows(I18n.t("menu.region.eu").to_lower()).map(func(r: Dictionary) -> String: return str(r["name"])), ["Beta"], "or the region's label")
	ps.apply_list(RegistryWire.merge_lists([[_entry("10.0.0.2", "Beta", 8, 8, "eu")]]))
	assert_eq(ps.answers.keys(), ["Beta".sha256_text()], "a server no longer listed loses its answer")
	ps.apply_list([])
	assert_eq(ps.notice, "menu.public.none", "an empty list says so")
	# The next address of a key is asked when the first does not answer for it.
	var nx := PublicServers.new()
	nx.apply_list(RegistryWire.merge_lists([[_entry("10.0.0.7", "Two")], [_entry("10.0.0.8", "Two")]]))
	_trust(nx)
	assert_eq(str(nx.candidate(nx.entries[0])["address"]), "10.0.0.7", "the first address is asked first")
	nx._next_address("Two".sha256_text())
	assert_eq(str(nx.candidate(nx.entries[0])["address"]), "10.0.0.8", "then the next")
	assert_true(nx.apply_answer("Two".sha256_text(), _ans("10.0.0.8", 3, 1, "Two")), "whose signed answer counts")

func _test_public_cache() -> void:
	var path := "user://test_registry_cache.json"
	PublicServers.save_cache(path, RegistryWire.merge_lists([[_entry("10.0.0.1", "Alpha"), _entry("2001:db8::1", "Alpha")]]))
	var back := RegistryWire.merge_lists([PublicServers.load_cache(path)])
	assert_eq(back.size(), 1, "the cached list reads back")
	assert_eq([str(back[0]["world_name"]), _addresses(back[0])], ["Alpha", ["10.0.0.1", "2001:db8:0:0:0:0:0:1"]], "with its entries and every address")
	var good: Dictionary = RegistryWire.list_reply([_entry("10.0.0.5", "Ok")])["servers"][0]
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify({ "servers": [{ "ip": "evil.example", "game_port": 1, "status_port": 2 }, good] }))
	f.close()
	assert_eq(PublicServers.load_cache(path).size(), 1, "a tampered cache keeps only well-formed entries")
	f = FileAccess.open(path, FileAccess.WRITE)
	f.store_string("{nope")
	f.close()
	assert_eq(PublicServers.load_cache(path), [], "a corrupt cache is empty")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

func _test_public_tab() -> void:
	var settings := "user://test_registry_settings.json"
	var old_settings := RegistryList.settings_path
	RegistryList.settings_path = settings
	var menu := MainMenu.new()
	menu.recent_path = "user://test_registry_recent.json"
	menu.worlds_base = "user://test_registry_worlds/"
	menu.public_servers.cache_path = "user://test_registry_tab_cache.json"
	PublicServers.save_cache(menu.public_servers.cache_path, [_entry("10.0.0.1", "Alpha", 2), _entry("10.0.0.2", "Beta", 5)])
	add_child(menu)
	menu.show_page(MainMenu.PAGE_JOIN)
	menu.show_public_tab()
	assert_true(menu.public_servers.is_open(), "the tab opens the public list")
	assert_eq(menu.public_rows().size(), 0, "the cached list waits for its signatures to check")
	_trust(menu.public_servers)
	assert_eq(menu.public_rows().size(), 2, "then shows")
	assert_eq(menu.public_servers.notice, "menu.public.no_registries", "with no registry set, the tab says so")
	menu.public_servers.apply_answer("Beta".sha256_text(), _ans("10.0.0.2", 7, 2, "Beta", 5))
	menu.refresh_public_rows()
	assert_eq(menu._public_list.get_child_count(), 2, "one line per row")
	var first: HBoxContainer = menu._public_list.get_child(0)
	assert_eq((first.get_child(0) as Button).text, "Beta", "the answered server first (by ping)")
	assert_eq((first.get_child(3) as Label).text, I18n.t("menu.join.ping", ["7"]), "with its ping")
	assert_true((menu._public_list.get_child(1).get_child(0) as Button).disabled, "a server that has not answered cannot be clicked")
	assert_eq(menu.join_public(menu.public_rows()[1]), "menu.public.no_answer", "nor joined")
	menu.set_public_sort(PublicServers.SORT_PLAYERS)
	menu._public_filter.text = "bet"
	menu.refresh_public_rows()
	assert_eq(menu._public_list.get_child_count(), 1, "the filter narrows the table")
	var asked: Array = []
	menu.start_requested.connect(func(c: Dictionary) -> void: asked.append(c))
	(menu._public_list.get_child(0).get_child(0) as Button).emit_signal("pressed")
	assert_eq(asked.size(), 1, "a row joins on click")
	if asked.size() == 1:
		assert_eq(str(asked[0]["address"]), "10.0.0.2:7000", "on its address and game port")
		assert_eq(menu._address_edit.text, "10.0.0.2:7000", "which fills the address field")
	menu.save_registries("127.0.0.1:7700, bad address, 127.0.0.1:7700")
	assert_eq(RegistryList.saved(), ["127.0.0.1:7700"], "the tab saves the cleaned registry list")
	menu.show_page(MainMenu.PAGE_HOME)
	assert_false(menu.public_servers.is_open(), "leaving the page closes the public list")
	var recent := menu.recent_path
	remove_child(menu)
	menu.free()
	RegistryList.settings_path = old_settings
	for p in [settings, recent, "user://test_registry_tab_cache.json"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(p))

func _test_boot_flags() -> void:
	assert_eq(BootWiring.registry_port(["--registry"]), RegistryWire.DEFAULT_PORT, "--registry alone takes the default port")
	assert_eq(BootWiring.registry_port(["--registry", "7801"]), 7801, "or the one named")
	assert_eq(BootWiring.registry_port(["--registry", "--x"]), RegistryWire.DEFAULT_PORT, "a following flag is not a port")
	assert_eq(BootWiring.registry_port(["--registry", "0"]), -1, "a bad port is refused")
	assert_eq(BootWiring.registry_port(["--server"]), 0, "no flag, no registry")
	assert_false(MenuWiring.should_show_main_menu(["--registry"]), "a registry boot skips the menu")
	assert_true(MenuWiring.should_show_main_menu(["--menu-public-join", "--registries", "127.0.0.1"]), "the harness's menu client opens it")
	var bw := BootWiring.new()
	bw.parse_host_args(PackedStringArray(["--public", "--region", "EU", "--save-dir", "user://saves/b/", "--port", "7010"]))
	assert_true(bw.public, "--public")
	assert_eq(bw.region, "eu", "--region is a known tag, any case")
	assert_eq(bw.save_dir, "user://saves/b/", "--save-dir under user://")
	var pa := BootWiring.new()
	pa.parse_host_args(PackedStringArray(["--public-address", "203.0.113.5,2001:DB8::1,198.51.100.1,x"]))
	assert_eq(pa.public_addresses, ["203.0.113.5", "2001:db8:0:0:0:0:0:1"], "--public-address takes one address of each family")
	var opts := bw.host_options({}, true)
	assert_true(bool(opts["public"]), "a --public dedicated server announces itself")
	assert_eq(str(opts["region"]), "eu", "with its region")
	var listen := bw.host_options({ "name": "Mine", "public": false }, false)
	assert_false(bool(listen["public"]), "a listen host follows its own tick box, not --public")
	assert_true(bool(bw.host_options({ "name": "Mine", "public": true }, false)["public"]), "ticked, it announces itself")
	var bad := BootWiring.new()
	bad.parse_host_args(PackedStringArray(["--region", "moon", "--save-dir", "user://../etc/"]))
	assert_eq([bad.region, bad.save_dir, bad.public], ["", "", false], "an unknown region and an escaping save folder are refused")
	for d in ["/tmp/x/", "user://", "user://a", "res://a/"]:
		assert_false(BootWiring.valid_save_dir(d), "'%s' is no save folder" % d)
	# The Play page's tick box rides the host choice into the world the boot reads.
	var menu := MainMenu.new()
	menu.worlds_base = "user://test_registry_worlds2/"
	add_child(menu)
	var made := menu.create_world("Pub")
	var asked: Array = []
	menu.start_requested.connect(func(c: Dictionary) -> void: asked.append(c))
	menu._public_check.button_pressed = true
	menu._region_pick.select(RegistryWire.REGIONS.find("eu"))
	menu.play_world(str(made.get("id", "")))
	assert_true(asked.size() == 1 and bool(asked[0].get("public", false)), "Show in server list rides the host choice")
	assert_true(asked.size() == 1 and str(asked[0].get("region", "")) == "eu", "with the region picked beside it")
	assert_eq(str(bw.host_options({ "name": "Mine", "public": true, "region": "eu" }, false)["region"]), "eu", "which the listen host announces")
	assert_eq(str(bw.host_options({ "name": "Mine", "region": "moon" }, false)["region"]), "", "an unknown one is none")
	remove_child(menu)
	menu.free()
	_remove_tree("user://test_registry_worlds2/")

func _remove_tree(dir: String) -> void:
	var abs := ProjectSettings.globalize_path(dir)
	var d := DirAccess.open(abs)
	if d == null:
		return
	for sub in d.get_directories():
		_remove_tree(dir + sub + "/")
	for f in d.get_files():
		d.remove(f)
	DirAccess.remove_absolute(abs)

func _test_registry_list() -> void:
	var settings := "user://test_registry_list.json"
	var old_settings := RegistryList.settings_path
	RegistryList.settings_path = settings
	DirAccess.remove_absolute(ProjectSettings.globalize_path(settings))
	assert_eq(RegistryList.seed_list(), RegistryList.clean(JSON.parse_string(FileAccess.get_file_as_string(RegistryList.SEED_PATH))["registries"]),
		"the repository's seed reads and cleans")
	assert_eq(RegistryList.current([]), RegistryList.seed_list(), "with nothing saved, the seed is the list")
	var f := FileAccess.open(settings, FileAccess.WRITE)
	f.store_string(JSON.stringify({ "locale": "pt_BR" }))
	f.close()
	RegistryList.save(["reg.example.org", "[::1]:7701", "http://x", "reg.example.org"])
	assert_eq(RegistryList.current([]), ["reg.example.org", "[::1]:7701"], "a saved list wins over the seed, cleaned")
	assert_eq(str(JSON.parse_string(FileAccess.get_file_as_string(settings))["locale"]), "pt_BR", "other settings are untouched")
	assert_eq(RegistryList.current(["--registries", "127.0.0.1:7800,10.0.0.1"]), ["127.0.0.1:7800", "10.0.0.1"], "--registries wins over both")
	RegistryList.save([])
	assert_eq(RegistryList.current([]), [], "a saved empty list means no public list")
	assert_eq(int(RegistryWire.parse_registry("reg.example.org")["port"]), RegistryWire.DEFAULT_PORT, "no port is the registry's default")
	assert_eq(int(RegistryWire.parse_registry("[::1]:7701")["port"]), 7701, "a named port is kept")
	assert_eq(int(RegistryWire.parse_registry("::1")["port"]), RegistryWire.DEFAULT_PORT, "a bare IPv6 literal carries no port")
	assert_eq(RegistryClient.families(["10.0.0.1", "2001:db8::1", "10.0.0.2", "2001:db8::2"]), ["2001:db8::1", "10.0.0.1"],
		"a heartbeat goes to one address of each family, IPv6 first")
	RegistryList.settings_path = old_settings
	DirAccess.remove_absolute(ProjectSettings.globalize_path(settings))

func _test_catalog() -> void:
	var cats: Dictionary = I18n.parse_csv("res://locale/ui.csv")["catalog"]
	var keys: Array = KEYS.duplicate()
	for r in RegistryWire.REGIONS:
		if str(r) != "":
			keys.append("menu.region." + str(r))
	for loc in ["en", "pt_BR"]:
		for k: String in keys:
			assert_true(str((cats.get(loc, {}) as Dictionary).get(k, "")).strip_edges() != "", "%s has %s" % [loc, k])
