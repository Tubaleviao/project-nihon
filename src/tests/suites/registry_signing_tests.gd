extends "res://src/tests/test_support.gd"
## Phase 299 — many registries: Ed25519 and SHA-512 against their published vectors, the host key, signed entries
## (a changed field, another key's signature, a lower sequence number), signed status answers (unsigned, another
## nonce, another key: the back-probe and the client's query both refuse them), the merge by host key, the
## recent-server key warning, gossip between two registries on loopback, and the boot flags.
##
## Real signatures cost ~0.2 s each on the GDScript reference (CI's plain suite has no native library), so this file
## signs with one key made once and keeps the count of signatures small.

const Ed25519 := preload("res://src/networking/ed25519_signature.gd")
const HostKey := preload("res://src/networking/host_key.gd")
const ServerStatus := preload("res://src/networking/server_status.gd")
const StatusServer := preload("res://src/networking/status_server.gd")
const ServerProbe := preload("res://src/networking/server_probe.gd")
const RegistryWire := preload("res://src/networking/registry_wire.gd")
const RegistryTable := preload("res://src/networking/registry_table.gd")
const RegistryServer := preload("res://src/networking/registry_server.gd")
const RegistryHeartbeat := preload("res://src/networking/registry_heartbeat.gd")
const NetAddress := preload("res://src/networking/net_address.gd")
const PublicServers := preload("res://src/menu/public_servers.gd")
const RecentServers := preload("res://src/menu/recent_servers.gd")
const MainMenu := preload("res://src/menu/main_menu.gd")
const BootWiring := preload("res://src/core/boot_wiring.gd")
const MenuWiring := preload("res://src/menu/menu_wiring.gd")
const I18n := preload("res://src/core/i18n.gd")

const SEED_A := "9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60"
const SEED_B := "4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb"
const WORLD := "22222222222222222222222222222222"
const INFO := { "address": "203.0.113.5", "game_port": 7000, "status_port": 7001, "world_name": "Signed World", "region": "eu",
	"protocol": ServerStatus.PROTOCOL_VERSION, "max_players": 16 }

var _a: Dictionary = {}
var _b: Dictionary = {}

func register() -> void:
	_run_test("signing: Ed25519 and SHA-512 match the RFC 8032 and FIPS 180 vectors", _test_vectors)
	_run_test("signing: small-order and non-canonical points are refused by both verifiers", _test_weak_points)
	_run_test("signing: a key file is created where only its owner can reach it", _test_key_file_closed)
	_run_test("signing: a host key is made once, owner-only, read back, and a broken one is replaced", _test_host_key)
	_run_test("signing: a signed entry verifies; a changed field, another key's signature or a lower sequence is refused", _test_signed_entry)
	_run_test("signing: the back-probe and the client's status query refuse an unsigned answer, another nonce and another key", _test_status_answers)
	_run_test("signing: merging two registry answers keeps one entry per host key, the highest sequence", _test_merge)
	_run_test("signing (392): a listing whose key or signature does not match its address is dropped, by the registry and the client", _test_relay_not_listed)
	_run_test("signing (392): junk entries for a server's key, or for another key at its address, never replace it", _test_junk_entries)
	_run_test("signing (392): a host signs only its own address or the one most registries see", _test_own_address)
	_run_test("signing: a recent server whose key changed is flagged; the warning is in both catalogs", _test_recent_key)
	_run_test("signing: gossip lists a server on a second registry, which keeps it when the first stops", _test_gossip)
	_run_test("signing: --peer-list, --gossip-s and a registry's gossip peers", _test_boot_flags)

## Two fixed host keys (RFC 8032's test seeds), made once.
func _keys() -> void:
	if _a.is_empty():
		_a = _key(SEED_A)
		_b = _key(SEED_B)

static func _key(seed_hex: String) -> Dictionary:
	var seed := seed_hex.hex_decode()
	var pk := Ed25519.public_key(seed)
	return { "seed": seed, "public_key": pk, "fingerprint": HostKey.fingerprint(pk), "world_id": WORLD }

func _test_vectors() -> void:
	assert_eq(Ed25519.sha512("abc".to_utf8_buffer()).hex_encode(),
		"ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f",
		"SHA-512 of 'abc'")
	assert_eq(Ed25519.sha512_gd(PackedByteArray()).hex_encode(),
		"cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e",
		"SHA-512 of nothing")
	var long := "a".repeat(200).to_utf8_buffer()   # past one 128-byte block
	assert_eq(Ed25519.sha512_gd(long), Ed25519.sha512(long), "a two-block message")
	_keys()
	assert_eq((_a["public_key"] as PackedByteArray).hex_encode(), "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a",
		"RFC 8032 test 1 public key")
	var sig1 := Ed25519.sign(_a["seed"], PackedByteArray())
	assert_eq(sig1.hex_encode(), "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b",
		"RFC 8032 test 1 signature")
	assert_true(Ed25519.verify(_a["public_key"], PackedByteArray(), sig1), "which verifies")
	var sig2 := Ed25519.sign(_b["seed"], PackedByteArray([0x72]))
	assert_eq(sig2.hex_encode(), "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00",
		"RFC 8032 test 2 signature")
	var flipped := sig2.duplicate()
	flipped[10] ^= 1
	assert_false(Ed25519.verify(_b["public_key"], PackedByteArray([0x72]), flipped), "a flipped bit does not verify")
	assert_false(Ed25519.verify(_a["public_key"], PackedByteArray([0x72]), sig2), "nor another key's signature")
	assert_false(Ed25519.verify(_b["public_key"], PackedByteArray([0x73]), sig2), "nor another message")
	# S + L is the same point but another encoding: refused (one signature, one encoding).
	var malleable := sig2.duplicate()
	var carry := 0
	for i in 32:
		var v: int = malleable[32 + i] + Ed25519._L[i] + carry
		malleable[32 + i] = v & 0xFF
		carry = v >> 8
	assert_false(Ed25519.verify(_b["public_key"], PackedByteArray([0x72]), malleable), "a scalar of S + L is refused")
	assert_false(Ed25519.verify(PackedByteArray([1, 2]), PackedByteArray(), sig2), "a key of the wrong size is false, not an error")
	assert_true(Ed25519.sign(PackedByteArray([1]), PackedByteArray()).is_empty(), "a seed of the wrong size signs nothing")

## Phase 394 — [key, message, signature] for every small-order point and for second spellings of a point. With the
## identity as the key, S = 1 and R = the base point satisfy the equation for every message, and the zero signature
## satisfies it for a small R: a verifier without the check accepts them.
static func weak_point_cases() -> Array:
	var base := ("58" + "66".repeat(31)).hex_decode()
	var one := ("01" + "00".repeat(31)).hex_decode()
	var zero := "00".repeat(32).hex_decode()
	var forged := base.duplicate()
	forged.append_array(one)
	var nothing := one.duplicate()
	nothing.append_array(zero)
	var keys: Array = []
	for hex in Ed25519.SMALL_ORDER_Y:
		var k: PackedByteArray = (hex as String).hex_decode()
		keys.append(k)
		var negative := k.duplicate()
		negative[31] |= 0x80
		keys.append(negative)
	for low in range(0xed, 0x100):   # y = p .. p + 18, each a second spelling of 0 .. 18
		keys.append(("%02x" % low + "ff".repeat(30) + "7f").hex_decode())
	var out: Array = []
	for k in keys:
		for m in 4:   # an order-2, 4 or 8 key fits a forged signature for some messages only
			out.append([k, PackedByteArray([m]), forged])
		out.append([k, PackedByteArray(), nothing])
	return out

func _test_weak_points() -> void:
	for c in weak_point_cases():
		assert_false(Ed25519.point_acceptable(c[0]), "%s is no key" % (c[0] as PackedByteArray).hex_encode())
		assert_false(Ed25519.verify_gd(c[0], c[1], c[2]), "the reference refuses it")
		assert_false(Ed25519.verify(c[0], c[1], c[2]), "and so does the verifier in use")
	# The case is real: without the check this forgery satisfies the equation.
	var forged: Array = weak_point_cases()[10]
	assert_eq((forged[0] as PackedByteArray)[0], 1, "the identity as a key")
	assert_eq(Ed25519._pack(Ed25519._scalarbase((forged[2] as PackedByteArray).slice(32, 64))), (forged[2] as PackedByteArray).slice(0, 32),
		"S times the base point is R, and any multiple of the identity adds nothing")
	_keys()
	var honest := Ed25519.sign(_a["seed"], PackedByteArray([1]))
	assert_true(Ed25519.point_acceptable(_a["public_key"]) and Ed25519.point_acceptable(honest.slice(0, 32)), "honest points pass")
	assert_true(Ed25519.verify_gd(_a["public_key"], PackedByteArray([1]), honest), "and an honest signature verifies")
	assert_true(Ed25519.point_acceptable(("ec" + "ff".repeat(29) + "fe7f").hex_decode()), "a y just under the prime is canonical")

func _test_key_file_closed() -> void:
	var dir := "user://test_key_file_394/"
	_remove_dir(dir)
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir.path_join("key.json")
	var closed := HostKey._make_closed_dir(path)
	assert_true(DirAccess.dir_exists_absolute(closed), "the key is first written inside a directory of its own")
	assert_eq(DirAccess.get_files_at(closed).size(), 0, "empty when its mode is set")
	var unix := OS.get_name() in ["Linux", "macOS", "FreeBSD"]
	if unix:
		assert_eq(FileAccess.get_unix_permissions(closed) & 0x1ff, 0x1c0, "mode 0700: nobody else can reach a file in it")
	DirAccess.remove_absolute(closed)
	assert_eq(HostKey.save_owner_only(dir, path, "one"), OK, "saved")
	assert_eq(HostKey.save_owner_only(dir, path, "two"), OK, "and saved over")
	assert_eq(FileAccess.get_file_as_string(path), "two", "with the new text")
	if unix:
		assert_eq(FileAccess.get_unix_permissions(path) & 0x1ff, 0x180, "mode 0600 in place")
	assert_eq([Array(DirAccess.get_files_at(dir)), DirAccess.get_directories_at(dir).size()], [["key.json"], 0], "nothing is left beside it")
	# Every private file goes through that one writer: no other code sets an owner-only mode on a file it created open.
	for file in ["host_key.gd", "host_tls.gd", "player_key.gd", "key_backup.gd"]:
		var source := FileAccess.get_file_as_string("res://src/networking/" + file)
		assert_eq(source.count("FileAccess.WRITE"), 1 if file == "host_key.gd" else 0, "%s writes keys through save_owner_only" % file)
	_remove_dir(dir)

func _test_host_key() -> void:
	var dir := "user://test_host_key/"
	_remove_dir(dir)
	var k1 := HostKey.load_or_create(dir)
	assert_true(bool(k1["created"]), "the first boot makes a key")
	assert_eq((k1["public_key"] as PackedByteArray).size(), 32, "a 32-byte public key")
	assert_true(str(k1["fingerprint"]).begins_with("ed25519:") and str(k1["fingerprint"]).length() == 8 + 64,
		"its fingerprint is the algorithm tag and hex SHA-256")
	assert_eq(str(k1["world_id"]).length(), 32, "with a 16-byte world id")
	var path := ProjectSettings.globalize_path(dir.path_join(HostKey.KEY_FILE))
	if OS.get_name() in ["Linux", "macOS", "FreeBSD"]:
		assert_eq(FileAccess.get_unix_permissions(path) & 63, 0, "the key file is readable by its owner only")
	var k2 := HostKey.load_or_create(dir)
	assert_false(bool(k2["created"]), "a later boot reads it back")
	assert_eq([k2["public_key"], k2["world_id"]], [k1["public_key"], k1["world_id"]], "the same key and world id")
	var f := FileAccess.open(dir.path_join(HostKey.KEY_FILE), FileAccess.WRITE)
	f.store_string("{\"algorithm\":\"ed25519\",\"seed\":\"zz\"}")
	f.close()
	var k3 := HostKey.load_or_create(dir)
	assert_true(bool(k3["created"]) and k3["public_key"] != k1["public_key"], "an unreadable key is replaced by a new one")
	var kept_aside := Array(DirAccess.get_files_at(dir)).filter(func(f: String) -> bool: return f.begins_with(HostKey.KEY_FILE + ".bad-"))
	assert_eq(kept_aside.size(), 1, "after the unreadable file is moved aside, not overwritten")
	assert_eq(HostKey.short_fingerprint("ed25519:0123456789abcdef0123"), "0123 4567 89ab cdef", "the short fingerprint: 16 hex digits")
	# The code follows PlayerKeyIdentity (Phase 227).
	var d: Resource = GameData.DECISIONS["PlayerKeyIdentity"]
	assert_eq(str(d.get("algorithm")), HostKey.ALGORITHM, "the host key uses the decided algorithm")
	assert_eq(Array(d.get("accepted")), HostKey.ACCEPTED, "and accepts the decided tags")
	assert_eq(int(d.get("fingerprint")["shortHexDigits"]), HostKey.SHORT_HEX_DIGITS, "the short fingerprint's length")
	assert_eq(str(d.get("places")["statusAnswer"]), "ed25519", "status answers are signed with ed25519")
	assert_eq(str(d.get("places")["registryEntry"]), "ed25519", "and so are registry entries")
	var s: Dictionary = d.get("statusAnswer")
	assert_eq(int(s["size"]), ServerStatus.ANSWER_SIZE, "the signed answer's size")
	assert_eq(ServerStatus.NAME_AT, int(s["headerBytes"]) + int(s["versionBytes"]), "the name follows the version slot")
	assert_eq(int(s["nameBytes"]), 1 + ServerStatus.STATUS_NAME_BYTES, "the name slot")
	assert_eq(ServerStatus.TAG_AT, ServerStatus.NAME_AT + int(s["nameBytes"]), "the tag follows the name")
	assert_eq(int(s["nonceBytes"]), ServerStatus.NONCE_BYTES, "a 16-byte signed nonce")
	assert_eq(ServerStatus.SIG_AT, ServerStatus.TAG_AT + int(s["tagBytes"]) + ServerStatus.NONCE_EXT_BYTES, "the signature follows the nonce")
	assert_true(ServerStatus.SIG_AT + ServerStatus.SIG_BYTES <= ServerStatus.ANSWER_SIZE, "and fits the answer")
	_remove_dir(dir)

func _remove_dir(dir: String) -> void:
	var abs := ProjectSettings.globalize_path(dir)
	var d := DirAccess.open(abs)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)
	DirAccess.remove_absolute(abs)

func _test_signed_entry() -> void:
	_keys()
	var signed := RegistryWire.signed_entry(INFO, _a, 100)
	var e := RegistryWire.decode_entry(signed["entry"], signed["sig"])
	assert_true(RegistryWire.verify_entry(e), "a host's signed entry verifies under its key")
	assert_eq([e["world_name"], e["region"], e["max_players"], e["seq"]], ["Signed World", "eu", 16, 100], "with its fields")
	var back := RegistryWire.decode_entry(JSON.parse_string(JSON.stringify(signed["entry"])), signed["sig"])
	assert_true(RegistryWire.verify_entry(back), "and still after a trip through JSON (numbers come back as floats)")
	for change in [{ "world_name": "Other World" }, { "game_port": 7002 }, { "status_port": 7003 }, { "seq": 101 },
			{ "max_players": 99 }, { "address": "198.51.100.66" }, { "region": "sa" }, { "world_id": "33333333333333333333333333333333" }]:
		var forged: Dictionary = (signed["entry"] as Dictionary).duplicate()
		forged.merge(change, true)
		var fe := RegistryWire.decode_entry(forged, signed["sig"])
		assert_false(RegistryWire.verify_entry(fe), "a changed field does not verify: %s" % str(change))
	# Another key's signature over an entry naming key A.
	var by_b := RegistryWire.signed_entry(INFO, _b, 100)
	var swapped := RegistryWire.decode_entry(signed["entry"], by_b["sig"])
	assert_false(RegistryWire.verify_entry(swapped), "another key's signature does not verify")
	# The registry: the real signature check, the sequence rule.
	var t := RegistryTable.new()
	var hb := func(s: Dictionary) -> Dictionary: return RegistryWire.heartbeat(s)
	assert_true(bool(t.heartbeat("203.0.113.5", hb.call(signed), 0)["ok"]), "the registry takes a signed heartbeat")
	var forged_hb: Dictionary = hb.call(signed).duplicate(true)
	forged_hb["entry"]["world_name"] = "Hijack"
	forged_hb["entry"]["seq"] = 500
	assert_eq(str(t.heartbeat("203.0.113.5", forged_hb, 10)["code"]), "bad_signature", "a changed field is refused")
	var swapped_hb := { "type": "heartbeat", "entry": signed["entry"].duplicate(), "sig": by_b["sig"] }
	swapped_hb["entry"]["seq"] = 600
	assert_eq(str(t.heartbeat("203.0.113.5", swapped_hb, 20)["code"]), "bad_signature", "another key's signature is refused")
	assert_eq(str(t.heartbeat("203.0.113.5", hb.call(RegistryWire.signed_entry(INFO, _a, 99)), 30)["code"]), "stale",
		"a lower sequence number is refused")
	assert_eq(str(t.heartbeat("203.0.113.5", hb.call(signed), 40)["code"]), "stale", "and the same one (a replay)")
	assert_true(bool(t.heartbeat("203.0.113.5", hb.call(RegistryWire.signed_entry(INFO, _a, 101)), 50)["ok"]), "a higher one is taken")
	assert_eq(int(t.entries.values()[0]["entry"]["seq"]), 101, "and kept")
	# The host's sequence only grows, even when the clock steps back.
	assert_eq(RegistryHeartbeat.next_seq(0, 5000), 5000, "the Unix time in ms")
	assert_eq(RegistryHeartbeat.next_seq(5000, 4000), 5001, "never below the last + 1")

func _test_status_answers() -> void:
	_keys()
	var status := StatusServer.new()
	status.info = func() -> Dictionary:
		return { "protocol": ServerStatus.PROTOCOL_VERSION, "game_port": 7000, "players": 1, "max_players": 4,
			"game_version": "0.2.0", "world_name": "A world with a name longer than thirty-two bytes" }
	status.key = _a
	status.signed_per_window = 100
	var ext := PackedByteArray([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12])
	var q := ServerStatus.encode_query(0xCAFE, ext, true)
	var nonce := ServerStatus.query_nonce(q)
	assert_false(bool(ServerStatus.decode_answer(status.handle(ServerStatus.encode_query(0xCAFE, ext), "198.51.100.9", 0))["signed"]),
		"a query that does not ask for a signature (LAN discovery, the join) costs the host none")
	var ans := status.handle(q, "198.51.100.1", 0)
	assert_eq(ans.size(), ServerStatus.ANSWER_SIZE, "a signed answer keeps the fixed size")
	var st := ServerStatus.decode_answer(ans)
	assert_true(bool(st["signed"]), "and says it is signed")
	assert_true(str(st["world_name"]).to_utf8_buffer().size() <= ServerStatus.STATUS_NAME_BYTES, "its name is cut to 32 bytes")
	assert_true(ServerStatus.verify_answer(ans, nonce, _a["public_key"]), "it verifies under the host's key and this query's nonce")
	var other_nonce := nonce.duplicate()
	other_nonce[15] ^= 1
	assert_false(ServerStatus.verify_answer(ans, other_nonce, _a["public_key"]), "an answer signed over another nonce is refused")
	assert_false(ServerStatus.verify_answer(ans, nonce, _b["public_key"]), "an answer by another key than the entry's is refused")
	var tampered := ans.duplicate()
	tampered[13] = 99   # the player count
	assert_false(ServerStatus.verify_answer(tampered, nonce, _a["public_key"]), "a changed field is refused")
	var plain := StatusServer.new()
	plain.info = status.info
	var unsigned := plain.handle(q, "198.51.100.1", 0)
	assert_false(bool(ServerStatus.decode_answer(unsigned)["signed"]), "a host with no key answers unsigned")
	assert_false(ServerStatus.verify_answer(unsigned, nonce, _a["public_key"]), "and an unsigned answer is refused")
	# The signing budget: past it, answers go out unsigned (a verifier asks again later).
	status.signed_per_window = 1
	status._window_start = -100000
	var first := status.handle(ServerStatus.encode_query(1, ext, true), "198.51.100.2", 5000)
	var second := status.handle(ServerStatus.encode_query(2, ext, true), "198.51.100.3", 5001)
	assert_true(bool(ServerStatus.decode_answer(first)["signed"]) and not bool(ServerStatus.decode_answer(second)["signed"]),
		"at most the budget's signatures per window")
	status.free()
	plain.free()
	# The registry's back-probe: an answer that does not verify never lists the entry, and the entry goes at the timeout.
	var t := RegistryTable.new()
	t.heartbeat("203.0.113.5", RegistryWire.heartbeat(RegistryWire.signed_entry(INFO, _a, 1)), 0)
	var due := t.probe_due()
	assert_eq(due[0]["public_key"], _a["public_key"], "the back-probe names the key the answer must be signed by")
	t.probe_sent(str(due[0]["key"]), 0)
	var good_status := { "game_port": 7000, "players": 1, "max_players": 4 }
	assert_false(t.probe_answered(str(due[0]["key"]), "203.0.113.5", good_status, false, 10), "an answer that does not verify is not counted")
	assert_eq(t.listed(), [], "so the entry is not listed")
	assert_eq(t.sweep(RegistryTable.PROBE_TIMEOUT_MS + 1).size(), 1, "and goes when the probe times out")
	# Over real sockets: a copied entry replayed from another host (it signs with key B) does not verify; the real host does.
	var real := _status_server(_a)
	var copier := _status_server(_b)
	var probe := ServerProbe.new()
	assert_eq(probe.open(), OK, "the probe opens")
	probe.query_ip("127.0.0.1", real.local_port(), "real", Time.get_ticks_msec(), _a["public_key"])
	probe.query_ip("127.0.0.1", copier.local_port(), "copy", Time.get_ticks_msec(), _a["public_key"])
	probe.query_ip("127.0.0.1", real.local_port(), "nokey", Time.get_ticks_msec())
	var got := {}
	var deadline := Time.get_ticks_msec() + 8000
	while Time.get_ticks_msec() < deadline and got.size() < 3:
		real.poll()
		copier.poll()
		for a in probe.poll():
			got[str(a["key"])] = bool(a["verified"])
		OS.delay_msec(5)
	assert_eq(got, { "real": true, "copy": false, "nokey": false }, "verified only when signed by the expected key over this query")
	probe.close()
	# The client: an entry is asked only at the address it signs; the next signed entry is asked when that one is silent.
	var ps := PublicServers.new()
	var old := _signed_at("10.0.0.66", _a, 2)
	var now := _signed_at("10.0.0.1", _a, 3)
	ps.apply_list(RegistryWire.merge_lists([[old], [old], [now]]))
	var top: Dictionary = ps.entries[0]
	for s in top["signed"]:
		ps.entry_checked[PublicServers.check_key(s)] = RegistryWire.verify_entry(s)
	assert_eq(str(ps.candidate(top)["address"]), "10.0.0.1", "the newest entry is asked first, however many answers gave an older one")
	var key := str(now["key"])
	assert_false(ps.apply_answer(key, { "ip": "10.0.0.1", "rtt_ms": 1, "status": good_status, "verified": false }),
		"an answer that does not verify does not count")
	assert_false(ps.apply_answer(key, { "ip": "10.0.0.66", "rtt_ms": 1, "status": good_status, "verified": true }),
		"nor one from an address the entry does not sign")
	assert_true(ps.apply_answer(key, { "ip": "10.0.0.1", "rtt_ms": 9, "status": good_status, "verified": true }),
		"the host's signed answer at the signed address does")
	assert_eq(str(ps.rows()[0]["address"]), "10.0.0.1:7000", "and the row joins it there")
	assert_eq(str(ps.rows()[0]["host_key"]), key, "expecting its key in the hello")
	# The join from a public row checks the hello names the listed key.
	var mm := MainMenu.new()
	mm.recent_path = "user://test_signing_recent.json"
	mm.worlds_base = "user://test_signing_worlds/"
	add_child(mm)
	var asked: Array = []
	mm.start_requested.connect(func(c: Dictionary) -> void: asked.append(c))
	mm.join_public({ "joinable": true, "address": "10.0.0.1:7000", "host_key": key })
	assert_true(asked.size() == 1 and str(asked[0].get("host_key", "")) == key, "a public row's join carries its key")
	assert_eq(MenuWiring.host_key_refusal(key, "ff".repeat(32)), "menu.join.fail_host_key", "a hello naming another key ends the join")
	assert_eq(MenuWiring.host_key_refusal(key, key), "", "the listed key enters")
	assert_eq(MenuWiring.host_key_refusal("", "ff".repeat(32)), "", "a join that expected no key (an address typed in) enters")
	remove_child(mm)
	mm.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://test_signing_recent.json"))
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://test_signing_worlds/"))
	real.free()
	copier.free()

func _status_server(key: Dictionary) -> Node:
	var s := StatusServer.new()
	for p in range(28300, 28400):
		if s.start(p, "127.0.0.1") == OK:
			break
	s.key = key
	s.info = func() -> Dictionary:
		return { "protocol": ServerStatus.PROTOCOL_VERSION, "game_port": 7000, "players": 0, "max_players": 4,
			"game_version": "0.2.0", "world_name": "Probe" }
	return s

func _fake(ip: String, key_hex: String, seq: int, name: String = "W") -> Dictionary:
	var e := RegistryWire.decode_entry({ "alg": "ed25519", "key": key_hex, "world_id": WORLD, "seq": seq,
		"address": NetAddress.canonical_ip(ip), "game_port": 7000,
		"status_port": 7001, "world_name": name, "region": "", "protocol": ServerStatus.PROTOCOL_VERSION, "max_players": 8 },
		"00".repeat(64))
	e["ip"] = e["address"]
	e["players"] = 0
	return e

func _test_merge() -> void:
	var ka := "a1".repeat(32)
	var kb := "b2".repeat(32)
	var first := [_fake("10.0.0.1", ka, 5, "Old"), _fake("10.0.0.2", kb, 1)]
	var second := [_fake("10.0.0.1", ka, 9, "New"), _fake("2001:db8::1", ka, 9, "New"), _fake("10.0.0.3", "c3".repeat(32), 2)]
	var merged := RegistryWire.merge_lists([first, second])
	assert_eq(merged.size(), 3, "one entry per host key")
	var a: Dictionary = merged.filter(func(m: Dictionary) -> bool: return str(m["key"]) == ka)[0]
	assert_eq([int(a["seq"]), str(a["world_name"])], [9, "New"], "the highest sequence number wins")
	var at := func(m: Dictionary) -> Array: return (m["signed"] as Array).map(func(c: Dictionary) -> Array: return [str(c["address"]), int(c["seq"])])
	assert_eq(at.call(a), [["10.0.0.1", 9], ["2001:db8:0:0:0:0:0:1", 9], ["10.0.0.1", 5]], "the newest entry of each family first, the older one kept behind them")
	assert_eq(RegistryWire.merge_lists([second, first]).filter(func(m: Dictionary) -> bool: return str(m["key"]) == ka)[0]["seq"], 9,
		"whatever order the answers came in")
	var many: Array = []
	for i in 10:
		many.append(_fake("10.1.0.%d" % i, ka, 100 + i))
	assert_eq(at.call(RegistryWire.merge_lists([many])[0]), [["10.1.0.9", 109]], "one answer keeps one entry per key and family, its newest")
	var with_real := RegistryWire.merge_lists([many, [_fake("10.9.9.9", ka, 1)]])
	assert_true(at.call(with_real[0]).has(["10.9.9.9", 1]), "so one registry's junk entries cannot crowd out another's real one")
	var flood: Array = []
	for i in RegistryWire.MAX_LIST:
		flood.append(_fake("10.2.%d.%d" % [i / 250, i % 250], "%064x" % (i + 1), 1))
	var mixed := RegistryWire.merge_lists([flood, [_fake("10.0.0.2", kb, 1)]])
	assert_eq(mixed.size(), RegistryWire.MAX_LIST, "the merged list is capped")
	assert_true(mixed.any(func(m: Dictionary) -> bool: return str(m["key"]) == kb),
		"and one answer full of throwaway keys does not push another answer's servers out of it")

## A relay at 198.51.100.66 wants to be listed for key A's server at 203.0.113.5: it can replay A's entry and pass the
## status query on, so only the signed address tells them apart.
func _test_relay_not_listed() -> void:
	_keys()
	var real := RegistryWire.signed_entry(INFO, _a, 10)
	var t := RegistryTable.new()
	assert_eq(str(t.heartbeat("198.51.100.66", RegistryWire.heartbeat(real), 0).get("code", "")), "address", "a replayed entry is refused from another address")
	var moved: Dictionary = RegistryWire.heartbeat(real).duplicate(true)
	moved["entry"]["address"] = "198.51.100.66"
	assert_eq(str(t.heartbeat("198.51.100.66", moved, 1).get("code", "")), "bad_signature", "and with the relay's address written in, its signature fails")
	assert_true(t.entries.is_empty(), "neither is even pending")
	assert_true(bool(t.heartbeat("203.0.113.5", RegistryWire.heartbeat(real), 2)["ok"]), "the server's own heartbeat is taken")
	assert_eq(t.queue_gossip(RegistryWire.decode_list({ "type": "gossip", "servers": [{ "ip": "198.51.100.66", "entry": real["entry"], "sig": real["sig"] }] }, "gossip")), 0,
		"gossip naming another address than the signed one is dropped")
	t.queue_gossip(RegistryWire.decode_list({ "type": "gossip", "servers": [{ "ip": "198.51.100.66", "entry": moved["entry"], "sig": moved["sig"] }] }, "gossip"))
	assert_eq(t.take_gossip(3, 8), 0, "and with the address changed it does not verify")
	# The client, from a registry that lists the relay anyway.
	assert_eq(RegistryWire.decode_list({ "type": "list", "servers": [{ "ip": "198.51.100.66", "entry": real["entry"], "sig": real["sig"] }] }), [],
		"the client drops an entry given at an address it does not sign")
	var ps := PublicServers.new()
	assert_eq(ps._probe, null, "closed")
	ps._probe = ServerProbe.new()
	assert_eq(ps._probe.open(), OK, "the client's probe opens")
	ps.registries = []
	ps._next_fetch_ms = 1 << 40
	var good := _with_ip(real, "203.0.113.5")
	var forged := RegistryWire.decode_entry(moved["entry"], moved["sig"])
	assert_true(PublicServers.check_key(forged) != PublicServers.check_key(good), "the same sequence and signature over another address is another check")
	ps.apply_list(RegistryWire.merge_lists([[forged]]))
	for i in 4:
		ps.poll(100 + i)
	assert_true(ps.rows().is_empty() and ps._inflight.is_empty(), "a forged address is never asked and never shown")
	ps.close()

func _test_junk_entries() -> void:
	_keys()
	var real := _signed_at("127.0.0.1", _a, 3)
	var key := str(real["key"])
	# A whole answer of junk for A's key, each with a higher sequence number, beside the honest registry's answer.
	var junk: Array = []
	for i in RegistryWire.MAX_LIST:
		var j := _fake("198.51.%d.%d" % [i / 250, i % 250 + 1], key, 9007199254740000 + i)
		junk.append(j)
	var ps := PublicServers.new()
	ps.cache_path = "user://test_junk_cache.json"
	ps._probe = ServerProbe.new()
	assert_eq(ps._probe.open(), OK, "the client's probe opens")
	ps._next_fetch_ms = 1 << 40
	ps.apply_list(RegistryWire.merge_lists([junk, junk, [real]]))
	assert_eq(ps.entries.size(), 1, "one row for the key")
	for i in 6:
		ps.poll(100 + i)
	assert_eq(str(ps.candidate(ps.entries[0]).get("address", "")), "127.0.0.1", "the junk fails its check and the real entry is the one asked")
	assert_eq(ps.rows().size(), 1, "which its row shows")
	PublicServers.save_cache(ps.cache_path, ps.entries, ps.entry_checked)
	assert_eq(PublicServers.load_cache(ps.cache_path).map(func(e: Dictionary) -> int: return int(e["seq"])), [3], "and the cache keeps only what did not fail")
	# Saved before any check, as after a fetch: junk at the server's own address does not push the real entry out.
	var rival := _fake("127.0.0.1", key, 9007199254740000)
	PublicServers.save_cache(ps.cache_path, RegistryWire.merge_lists([[rival], [real]]))
	var cached := RegistryWire.merge_lists([PublicServers.load_cache(ps.cache_path)], RegistryWire.MAX_SIGNED)
	assert_eq((cached[0]["signed"] as Array).map(func(e: Dictionary) -> int: return int(e["seq"])), [9007199254740000, 3],
		"an unchecked cache keeps both entries for one address")
	_check_refused_answer_moves_on()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(ps.cache_path))
	ps.close()
	# The registry: another key at the server's address and port (a machine behind the same NAT).
	var t := RegistryTable.new()
	t.heartbeat("203.0.113.5", RegistryWire.heartbeat(RegistryWire.signed_entry(INFO, _a, 1)), 0)
	var a_key := str(t.probe_due()[0]["key"])
	t.probe_sent(a_key, 0)
	assert_true(t.probe_answered(a_key, "203.0.113.5", { "game_port": 7000 }, true, 0), "A is listed")
	assert_true(bool(t.heartbeat("203.0.113.5", RegistryWire.heartbeat(RegistryWire.signed_entry(INFO, _b, 9007199254740992)), 10)["ok"]), "B claims the same address and port")
	assert_eq(t.listed().map(func(e: Dictionary) -> String: return str(e["entry"]["key"])), [key], "A stays listed, alone")
	var due := t.probe_due()
	assert_eq(due.map(func(p: Dictionary) -> PackedByteArray: return p["public_key"]), [_b["public_key"]], "only B has to prove itself")
	t.probe_sent(str(due[0]["key"]), 10)
	assert_eq(t.sweep(10 + RegistryTable.PROBE_TIMEOUT_MS + 1).size(), 1, "and goes when it cannot")
	assert_true(bool(t.heartbeat("203.0.113.5", RegistryWire.heartbeat(RegistryWire.signed_entry(INFO, _a, 2)), 6000)["ok"]), "B's huge sequence number does not make A's next one stale")

## A server that moved to another game port, with its old entry tried first: the server answers for its key but not for
## that port, and the query's timeout moves on to the entry that holds.
func _check_refused_answer_moves_on() -> void:
	var host := _status_server(_a)   # answers that it plays on 7000
	var at := { "address": "127.0.0.1", "status_port": host.local_port() }
	var old := _with_ip(RegistryWire.signed_entry(INFO.merged(at, true).merged({ "game_port": 7002 }, true), _a, 9), "127.0.0.1")
	var now := _with_ip(RegistryWire.signed_entry(INFO.merged(at, true), _a, 3), "127.0.0.1")
	var ps := PublicServers.new()
	ps._probe = ServerProbe.new()
	assert_eq(ps._probe.open(), OK, "the client's probe opens")
	ps._next_fetch_ms = 1 << 40
	ps.apply_list(RegistryWire.merge_lists([[old], [now]]))
	var clock := 0
	while clock < 20 * PublicServers.QUERY_TIMEOUT_MS and ps.answers.is_empty():
		ps.poll(clock)
		host.poll()
		OS.delay_msec(2)
		clock += 20
	assert_eq(int((ps.answers.get(str(now["key"]), {}) as Dictionary).get("entry", {}).get("game_port", 0)), 7000,
		"an answer refused for its game port gives way to the key's next entry")
	ps.close()
	host.stop()
	host.free()

func _test_own_address() -> void:
	var views := func(list: Array) -> Array:
		return list.map(func(v: Array) -> Dictionary: return { "registry": v[0], "ip": "192.0.2.1", "address": v[1] })
	var signed_for := func(seen: Array, own: Array = [], fixed: Array = []) -> Array:
		return RegistryHeartbeat.accepted_views(views.call(seen), ["r1", "r2", "r3"], own, fixed).map(func(s: Dictionary) -> Array: return [s["registry"], s["address"]])
	assert_eq(signed_for.call([["r1", "203.0.113.5"]]), [["r1", "203.0.113.5"]], "one registry: the address it sees")
	assert_eq(signed_for.call([["r3", "198.51.100.66"], ["r2", "203.0.113.5"], ["r1", "203.0.113.5"]]), [["r1", "203.0.113.5"], ["r2", "203.0.113.5"]],
		"a registry naming a relay's address is outvoted, and gets no signature for it")
	assert_eq(signed_for.call([["r2", "198.51.100.66"], ["r1", "203.0.113.5"]]), [["r1", "203.0.113.5"]], "a tie goes to the registry listed first")
	assert_eq(signed_for.call([["r1", "203.0.113.5"], ["r2", "192.168.1.9"]], ["192.168.1.9"]), [["r1", "203.0.113.5"], ["r2", "192.168.1.9"]],
		"a registry on the same network sees one of this machine's own addresses")
	assert_eq(signed_for.call([["r1", "203.0.113.5"], ["r1", "2001:db8:0:0:0:0:0:1"]]), [["r1", "2001:db8:0:0:0:0:0:1"], ["r1", "203.0.113.5"]], "each family on its own")
	assert_eq(signed_for.call([["r1", "198.51.100.66"], ["r2", "203.0.113.5"]], [], ["203.0.113.5"]), [["r2", "203.0.113.5"]], "--public-address settles it")
	for c in [["1.2.3.4", "1.2.3.4"], ["::1", "0:0:0:0:0:0:0:1"], ["2001:DB8::00a1", "2001:db8:0:0:0:0:0:a1"], ["::ffff:1.2.3.4", "1.2.3.4"],
			["fe80::1%eth0", ""], ["example.org", ""], ["", ""]]:
		assert_eq(NetAddress.canonical_ip(c[0]), c[1], "'%s' has one spelling" % c[0])
	for own in IP.get_local_addresses():
		if not own.contains("%"):
			assert_eq(NetAddress.canonical_ip(own), own, "which is Godot's own (%s)" % own)

func _test_recent_key() -> void:
	var path := "user://test_recent_key.json"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var key := "ab".repeat(32)
	RecentServers.remember("play.example.org:7000", "", path, 1)
	assert_eq(str(RecentServers.load_list(path)[0]["key"]), "", "a server joined before any hello has no key")
	RecentServers.remember_key("play.example.org:7000", key, path)
	var e: Dictionary = RecentServers.load_list(path)[0]
	assert_eq(str(e["key"]), key, "the hello's key is remembered")
	RecentServers.remember("play.example.org:7000", "", path, 2)
	assert_eq(str(RecentServers.load_list(path)[0]["key"]), key, "and kept when the address is joined again")
	RecentServers.remember_key("play.example.org:7000", "not hex", path)
	assert_eq(str(RecentServers.load_list(path)[0]["key"]), key, "a malformed key is ignored")
	var signed_other := { "rtt_ms": 5, "verified": false, "status": { "signed": true } }
	assert_true(RecentServers.key_changed(e, signed_other), "an answer signed by another key is flagged")
	assert_false(RecentServers.key_changed(e, { "rtt_ms": 5, "verified": true, "status": { "signed": true } }), "a verified one is not")
	assert_false(RecentServers.key_changed(e, { "rtt_ms": 5, "verified": false, "status": { "signed": false } }),
		"nor an unsigned one (a host past its signing budget proves nothing)")
	assert_false(RecentServers.key_changed({ "key": "" }, signed_other), "nor a server with no key yet")
	assert_eq(MainMenu.recent_answer_text(e, signed_other), I18n.t("menu.join.key_changed"), "the row shows the warning")
	assert_eq(MainMenu.recent_answer_text(e, { "rtt_ms": 5, "verified": true }), I18n.t("menu.join.ping", ["5"]), "or its ping")
	var cats: Dictionary = I18n.parse_csv("res://locale/ui.csv")["catalog"]
	for loc in ["en", "pt_BR"]:
		for k in ["menu.join.key_changed", "menu.join.fail_host_key", "menu.public.col_key", "menu.public.fingerprint"]:
			assert_true(str((cats.get(loc, {}) as Dictionary).get(k, "")).strip_edges() != "", "%s has %s" % [loc, k])
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

func _test_gossip() -> void:
	_keys()
	# The table's rules, with real signatures.
	var t := RegistryTable.new()
	var gossip_msg := RegistryWire.gossip([_with_ip(RegistryWire.signed_entry(INFO, _a, 10), "203.0.113.5")])
	var servers := RegistryWire.decode_list(JSON.parse_string(JSON.stringify(gossip_msg)), "gossip")
	assert_eq(servers.size(), 1, "a gossip push decodes")
	assert_eq(t.offer_gossip("198.51.100.1", servers, 0), 1, "and is queued")
	assert_eq(t.take_gossip(0, 8), 1, "a verified entry is taken")
	assert_eq(t.listed(), [], "but not listed before this registry's own back-probe")
	var due := t.probe_due()
	t.probe_sent(str(due[0]["key"]), 0)
	assert_true(t.probe_answered(str(due[0]["key"]), "203.0.113.5", { "game_port": 7000 }, true, 0), "a signed answer lists it")
	t.offer_gossip("198.51.100.1", servers, 1)
	assert_eq(t.take_gossip(1, 8), 0, "the same sequence again changes nothing")
	var forged := RegistryWire.decode_list(JSON.parse_string(JSON.stringify(RegistryWire.gossip([_with_ip(RegistryWire.signed_entry(INFO, _b, 99), "203.0.113.5")]))), "gossip")
	t.offer_gossip("198.51.100.1", forged, 2)
	t.take_gossip(2, 8)
	assert_eq(t.listed().map(func(e: Dictionary) -> String: return str(e["entry"]["key"])), [(_a["public_key"] as PackedByteArray).hex_encode()],
		"gossip never replaces another key's entry")
	t.probe_sent(str(t.probe_due()[0]["key"]), 2)
	assert_eq(t.sweep(2 + RegistryTable.PROBE_TIMEOUT_MS + 1).size(), 1, "and the other key's goes when it does not answer there")
	var bad: Dictionary = gossip_msg.duplicate(true)
	bad["servers"][0]["entry"]["world_name"] = "Forged"
	bad["servers"][0]["entry"]["seq"] = 11
	t.offer_gossip("198.51.100.1", RegistryWire.decode_list(bad, "gossip"), 3)
	t.take_gossip(3, 8)
	assert_eq(int(t.entries.values()[0]["entry"]["seq"]), 10, "a gossiped entry that does not verify is dropped")
	for i in RegistryTable.GOSSIP_PER_WINDOW:
		t.offer_gossip("198.51.100.9", [], 4)
	assert_eq(t.offer_gossip("198.51.100.9", servers, 5), -1, "gossip pushes are rate-limited per source")
	for i in RegistryTable.GOSSIP_PER_WINDOW:
		assert_true(t.admit_gossip("198.51.100.10", 4, true), "a configured peer may push more often (every round)")
	var iv := t.interval_s * 1000
	t.sweep(iv + 10)
	assert_eq(t.probe_due().size(), 1, "a gossiped entry is probed again every interval")
	t.probe_sent(str(t.probe_due()[0]["key"]), iv + 10)
	assert_eq(t.sweep(iv + 10 + RegistryTable.PROBE_TIMEOUT_MS + 1).size(), 1, "and goes at its first unanswered probe")
	var u := RegistryTable.new()
	u.offer_gossip("198.51.100.1", servers, 0)
	u.take_gossip(0, 8)
	assert_eq(u.sweep(RegistryTable.GOSSIP_TTL_MS + 1).size(), 1, "a gossiped entry with no newer sequence expires")
	# Two registries on loopback: a host announced to the first appears on the second; the first stops, the second keeps it.
	var host := _status_server(_a)
	var r1 := _registry([])
	var r2 := _registry([])
	r1.peers = ["127.0.0.1:%d" % r2.local_port()]
	r1._peer_buckets["127.0.0.1"] = true
	r2.peers = ["127.0.0.1:%d" % r1.local_port()]
	r2._peer_buckets["127.0.0.1"] = true
	r1.gossip_ms = 200
	r2.gossip_ms = 200
	var info := INFO.duplicate()
	info["status_port"] = host.local_port()
	var hb: Dictionary = r1.handle("127.0.0.1", RegistryWire.heartbeat(RegistryWire.signed_entry(info.merged({ "address": "127.0.0.1" }, true), _a, 20)), Time.get_ticks_msec())
	assert_eq(str(hb["type"]), "heartbeat_ok", "the host announces to the first registry only")
	var deadline := Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < deadline and (r1.table.listed().is_empty() or r2.table.listed().is_empty()):
		r1.poll()
		r2.poll()
		host.poll()
		OS.delay_msec(5)
	assert_eq(r1.table.listed().size(), 1, "the first registry lists it after its back-probe")
	assert_eq(r2.table.listed().size(), 1, "the second lists it by gossip, after its own back-probe")
	assert_true(r1.gossip_rounds <= 3, "within a couple of gossip rounds (%d)" % r1.gossip_rounds)
	# A `--peer-list` server: it gossips with the first registry, which does not name it; it learns by the pull.
	var r3 := _registry([])
	r3.peers = ["127.0.0.1:%d" % r1.local_port()]
	r3.gossip_ms = 200
	deadline = Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < deadline and r3.table.listed().is_empty():
		r1.poll()
		r3.poll()
		host.poll()
		OS.delay_msec(5)
	assert_eq(r3.table.listed().size(), 1, "a peer list no registry names fills from its registries' replies")
	r1.stop()
	for i in 20:
		r2.poll()
		host.poll()
	assert_eq(r2.table.listed().size(), 1, "the first registry stops: the second still lists the host")
	assert_eq(r2.handle("198.51.100.7", { "type": "list" }, Time.get_ticks_msec())["servers"].size(), 1, "and answers a client with it")
	# A push from an address that is not a peer adds nothing (it only gets the pull).
	var stranger: Dictionary = r2.handle("198.51.100.8", RegistryWire.gossip([_signed_at("203.0.113.77", _b, 1)]), Time.get_ticks_msec())
	assert_eq([str(stranger["type"]), int(stranger["queued"]), (stranger["servers"] as Array).size()], ["gossip_ok", 0, 1],
		"a stranger's push is not queued, and it gets the listed entries back")
	for n in [host, r1, r2, r3]:
		n.stop()
		n.free()

func _with_ip(signed: Dictionary, ip: String) -> Dictionary:
	var e := RegistryWire.decode_entry(signed["entry"], signed["sig"])
	e["ip"] = ip
	return e

## Key `key`'s real signed entry for the address `ip`, decoded as a list gives it.
func _signed_at(ip: String, key: Dictionary, seq: int) -> Dictionary:
	return _with_ip(RegistryWire.signed_entry(INFO.merged({ "address": ip }, true), key, seq), NetAddress.canonical_ip(ip))

func _registry(peers: Array) -> Node:
	var reg := RegistryServer.new()
	reg.peers = peers
	for p in range(28400, 28500):
		if reg.start(p, "127.0.0.1") == OK:
			break
	return reg

func _test_boot_flags() -> void:
	var bw := BootWiring.new()
	bw.parse_host_args(PackedStringArray(["--server", "--public", "--peer-list", "--gossip-s", "7"]))
	assert_true(bw.peer_list, "--peer-list")
	assert_eq(bw.gossip_s, 7, "--gossip-s")
	assert_true(bool(bw.host_options({}, true)["peer_list"]), "a dedicated server serves the list it has seen")
	assert_false(bool(bw.host_options({ "name": "Mine" }, false)["peer_list"]), "a menu world does not")
	assert_eq(str(bw.host_options({}, true)["key_dir"]), str(bw.host_options({}, true)["tls_dir"]), "the host key lives beside the certificate")
	var bad := BootWiring.new()
	bad.parse_host_args(PackedStringArray(["--gossip-s", "0"]))
	assert_eq(bad.gossip_s, RegistryWire.GOSSIP_S, "a bad --gossip-s keeps the default")
	assert_false(BootWiring.new().peer_list, "no flag, no peer list")
