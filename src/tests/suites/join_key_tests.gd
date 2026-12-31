extends "res://src/tests/test_support.gd"
## Phase 228 — keypair identity at runtime: the challenge-response join (`JoinAuth`), the player key file
## (`PlayerKey`), the roster's key binding and the pre-Phase-228 migration (`RegistryAccounts.bind_key`).

const JoinAuth := preload("res://src/networking/join_auth.gd")
const PlayerKey := preload("res://src/networking/player_key.gd")
const HostKey := preload("res://src/networking/host_key.gd")
const Ed25519 := preload("res://src/networking/ed25519_signature.gd")
const CharacterRoster := preload("res://src/character/character_roster.gd")
const I18n := preload("res://src/core/i18n.gd")

const DIR := "user://test_join_key_228/"

func register() -> void:
	_run_test("join key: a generated key signs the host's nonce and joins", _test_signed_join)
	_run_test("join key: replayed, expired, foreign, other-host, in-use and oversized proofs are refused", _test_refusals)
	_run_test("join key: failed attempts are rate-limited per address", _test_rate_limit)
	_run_test("join key: no intent of a peer is read before its key handshake", _test_unkeyed_dropped)
	_run_test("join key (389): junk types open no receive channel, before or after the handshake", _test_channels_bounded)
	_run_test("join key (389): an idle connection is dropped at its deadline, a joined one never", _test_deadlines)
	_run_test("join key (389): a second join on one connection is ignored", _test_one_join)
	_run_test("join key (389): keyed connections that never join cannot fill the server", _test_unjoined_cap)
	_run_test("join key (#1032): a crowd over the cap pays even when a younger one is larger", _test_crowd_next_address)
	_run_test("join key (#1032): one address may hold only so many connections that have not joined", _test_per_address_limit)
	_run_test("join key (389): the other clients are told that a player left", _test_peer_left)
	_run_test("join key (389): the gate's packet types are the router's", _test_gate_types)
	_run_test("join key: every refusal reason has a catalog key in en and pt_BR", _test_reason_keys)
	_run_test("join key: a pre-Phase-228 id binds once to the first key, then is refused", _test_legacy_migration)
	_run_test("join key: the roster keeps an account's key across a save", _test_roster_keys)
	_run_test("join key: the player key is made once, owner-only, and reused", _test_player_key_file)
	_run_test("join key: the client signs only a challenge from the host its hello named", _test_client_answer)
	_run_test("join key: the proof is bound to the host's DTLS certificate", _test_cert_bound_proof)

func _host() -> Node:
	var n := NetworkingSlice.new()
	n._role = NetworkingSlice.Role.HOST
	n._m3.host_key = HostKey.ephemeral()
	return n

func _reg() -> PlayerRegistry:
	var reg := PlayerRegistry.new()
	reg.is_authoritative = true
	return reg

func _store_reg(store: Dictionary) -> PlayerRegistry:
	var reg := _reg()
	reg.set_record_loader(func(pid: String) -> Dictionary: return (store.get(pid, {}) as Dictionary).duplicate(true))
	return reg

func _leave(reg: PlayerRegistry, store: Dictionary, peer: int) -> String:
	var pid := reg.get_player_id(peer)
	store[pid] = reg.get_player_data(pid)
	reg.unbind_peer(peer)
	var inv: Node = reg._inventories.get(pid, null)
	reg._players.erase(pid)
	reg._inventories.erase(pid)
	if inv != null:
		reg.remove_child(inv)
		inv.free()
	return pid

func _hello(auth: RefCounted, peer: int, key: Dictionary, addr: String = "") -> Dictionary:
	return auth.hello(peer, addr if addr != "" else "peer:%d" % peer, "ed25519", (key["public_key"] as PackedByteArray).hex_encode())

func _prove(auth: RefCounted, peer: int, host_fp: String, nonce: String, key: Dictionary, signed_fp: String = "", addr: String = "") -> Dictionary:
	var sig := JoinAuth.sign(key, signed_fp if signed_fp != "" else host_fp, nonce)
	return auth.proof(peer, addr if addr != "" else "peer:%d" % peer, host_fp, nonce, sig)

# ── tests ────────────────────────────────────────────────────────────────

func _test_signed_join() -> void:
	var n := _host()
	var reg := _reg()
	n.player_registry = reg
	var key := PlayerKey.ephemeral()
	var c: Dictionary = _hello(n._m2.join_auth, 5, key)["challenge"]
	assert_eq(str(c["host_key"]), (n._m3.host_key["public_key"] as PackedByteArray).hex_encode(), "the challenge names the host's key")
	assert_eq(str(c["nonce"]).length(), JoinAuth.nonce_bytes() * 2, "and a nonce of the fabric's size")
	assert_eq(JoinAuth.nonce_bytes(), 32, "PlayerKeyIdentity.nonceBytes")
	var again: Dictionary = _hello(n._m2.join_auth, 5, key)["challenge"]
	assert_eq(str(again["nonce"]), str(c["nonce"]), "a retried hello gets the same nonce")
	var fp := str(n._m3.host_key["fingerprint"])
	n._m2._on_key_packet(5, "key_proof", { "host_fp": fp, "nonce": c["nonce"], "signature": JoinAuth.sign(key, fp, str(c["nonce"])) })
	assert_true(n._m2.join_auth.is_keyed(5), "a proof over this host's key and nonce keys the peer")
	assert_eq(reg.accounts.key_of_peer(5), str(key["fingerprint"]), "the registry knows the connection's key")
	assert_eq(str(_hello(n._m2.join_auth, 5, key).get("accepted", false)), "true", "a keyed peer's hello is answered as accepted")
	var pid := reg.resolve_identity(5, "")
	var account := reg.accounts.get_account(5)
	assert_true(pid != "" and account == pid, "the join mints an account whose first character takes its id")
	assert_eq(reg.roster.key_of(account), str(key["fingerprint"]), "the account is bound to the key")
	assert_eq(reg.roster.account_of_key(str(key["fingerprint"])), account, "and the roster finds it by fingerprint")
	# A reconnect with the same key: the same account and character.
	var store := {}
	var reg2 := _store_reg(store)
	n.player_registry = reg2
	n._m2.join_auth.forget(5)   # peer 5 left: its key may join again
	_key_peer(n, 9, key)
	assert_true(n._m2.join_auth.is_keyed(9), "the key joins again once its peer left")
	var first := reg2.resolve_identity(9, "")
	_leave(reg2, store, 9)
	n._m2.join_auth.forget(9)
	_key_peer(n, 10, key)
	assert_eq(reg2.resolve_identity(10, ""), first, "the same key reconnects to the same record")
	n.player_registry = null
	n.free()
	reg.free()
	reg2.free()

func _test_refusals() -> void:
	var t := [1000]
	var host := HostKey.ephemeral()
	var auth := JoinAuth.new(func() -> Dictionary: return host)
	auth.now_msec = func() -> int: return t[0]
	var fp := str(host["fingerprint"])
	var a := PlayerKey.ephemeral()
	var b := PlayerKey.ephemeral()
	# A good join, then its proof replayed on another connection.
	var ca: Dictionary = _hello(auth, 1, a)["challenge"]
	assert_true(_prove(auth, 1, fp, str(ca["nonce"]), a).has("fingerprint"), "a good proof keys the peer")
	var replay := auth.proof(2, "peer:2", fp, str(ca["nonce"]), JoinAuth.sign(a, fp, str(ca["nonce"])))
	assert_eq(str(replay.get("reason", "")), "nonceUsed", "a replayed nonce is refused")
	assert_false(auth.is_keyed(2), "and keys nothing")
	# A key a live peer holds: a hello is challenged, a valid proof evicts the old peer and keys nothing yet.
	var fails_before := int((auth._fails.get("peer:3", [0, 0]) as Array)[0])
	for i in JoinAuth.MAX_FAILS + 1:
		var c3: Dictionary = _hello(auth, 3, a).get("challenge", {})
		assert_false(c3.is_empty(), "a key held by a live peer still gets a challenge")
		var held := _prove(auth, 3, fp, str(c3.get("nonce", "")), a)
		assert_eq(str(held.get("reason", "")), "keyInUse", "a proof for a held key is answered keyInUse")
		assert_eq(int(held.get("evict", 0)), 1, "and names the old peer to drop")
		assert_false(auth.is_keyed(3), "the new peer is keyed only once the old one left")
		var held_again := _prove(auth, 3, fp, str(c3.get("nonce", "")), a)
		assert_eq(str(held_again.get("reason", "")), "keyInUse", "the same proof sent twice is answered keyInUse again, not nonceUsed")
	assert_eq(int((auth._fails.get("peer:3", [0, 0]) as Array)[0]), fails_before, "without counting toward the address's lockout")
	# A copied public key without its private key evicts nobody.
	var c_copy: Dictionary = _hello(auth, 16, a)["challenge"]
	var copied := auth.proof(16, "peer:16", fp, str(c_copy["nonce"]), JoinAuth.sign(b, fp, str(c_copy["nonce"])))
	assert_eq(str(copied.get("reason", "")), "badSignature", "a held key's copy without its private key is refused")
	assert_false(copied.has("evict"), "and evicts nobody")
	auth.forget(1)
	var c_back: Dictionary = _hello(auth, 3, a)["challenge"]
	assert_true(_prove(auth, 3, fp, str(c_back["nonce"]), a).has("fingerprint"), "once the old peer left, the retry keys the new one")
	auth.forget(3)
	# An expired nonce.
	var cb: Dictionary = _hello(auth, 4, b)["challenge"]
	t[0] += JoinAuth.ttl_msec() + 1
	assert_eq(str(_prove(auth, 4, fp, str(cb["nonce"]), b).get("reason", "")), "nonceExpired", "an expired nonce is refused")
	assert_eq(str(_prove(auth, 4, fp, str(cb["nonce"]), b).get("reason", "")), "nonceUsed", "and is consumed: it cannot be tried again")
	# A signature from another key.
	var c5: Dictionary = _hello(auth, 5, b)["challenge"]
	var forged := auth.proof(5, "peer:5", fp, str(c5["nonce"]), JoinAuth.sign(PlayerKey.ephemeral(), fp, str(c5["nonce"])))
	assert_eq(str(forged.get("reason", "")), "badSignature", "a signature from another key is refused")
	# A signature over another host's fingerprint, named as such or passed off as this host's.
	var other := str(HostKey.ephemeral()["fingerprint"])
	var c6: Dictionary = _hello(auth, 6, b)["challenge"]
	assert_eq(str(_prove(auth, 6, other, str(c6["nonce"]), b).get("reason", "")), "wrongHost", "a proof naming another host's key is refused")
	var c7: Dictionary = _hello(auth, 7, b)["challenge"]
	assert_eq(str(_prove(auth, 7, fp, str(c7["nonce"]), b, other).get("reason", "")), "badSignature",
		"a signature over another host's key does not verify for this one")
	# A nonce this peer was never given.
	var c8: Dictionary = _hello(auth, 8, b)["challenge"]
	assert_eq(str(_prove(auth, 9, fp, str(c8["nonce"]), b).get("reason", "")), "nonceUnknown", "another peer's live nonce is unknown here")
	# Keys of the wrong size or algorithm.
	var big := (a["public_key"] as PackedByteArray).hex_encode() + "00"
	assert_eq(str(auth.hello(10, "x:10", "ed25519", big).get("reason", "")), "keySize", "a key over the size limit is refused")
	assert_eq(str(auth.hello(11, "x:11", "ed25519", "ab".repeat(5000)).get("reason", "")), "keySize", "however large")
	assert_eq(str(auth.hello(12, "x:12", "ed25519", "zz".repeat(32)).get("reason", "")), "keyInvalid", "a key that is not hex is refused")
	assert_eq(str(auth.hello(13, "x:13", "rsa3072", (b["public_key"] as PackedByteArray).hex_encode()).get("reason", "")),
		"algorithm", "an algorithm outside the accepted list is refused")
	assert_eq(str(auth.hello(14, "x:14", 7, (b["public_key"] as PackedByteArray).hex_encode()).get("reason", "")),
		"algorithm", "a tag that is not text is refused")
	# The keyed peer leaves: its key is free for its next connection.
	auth.forget(1)
	assert_true(_hello(auth, 15, a, "x:15").has("challenge"), "a key whose peer left can join again")
	# A host that is not hosting (no key) binds nothing.
	var idle := JoinAuth.new(func() -> Dictionary: return {})
	assert_eq(str(_hello(idle, 1, a).get("reason", "")), "wrongHost", "no host key, no challenge")

func _test_rate_limit() -> void:
	var t := [0]
	var host := HostKey.ephemeral()
	var auth := JoinAuth.new(func() -> Dictionary: return host)
	auth.now_msec = func() -> int: return t[0]
	var fp := str(host["fingerprint"])
	for i in JoinAuth.MAX_FAILS:
		auth.hello(100 + i, "10.0.0.9", "ed25519", "00")
	var k := PlayerKey.ephemeral()
	assert_eq(str(_hello(auth, 200, k, "10.0.0.9").get("reason", "")), "rateLimited", "past the failure cap the address is refused")
	assert_true(_hello(auth, 201, k, "10.0.0.10").has("challenge"), "another address is not")
	var c: Dictionary = _hello(auth, 201, k, "10.0.0.10")["challenge"]
	t[0] += JoinAuth.FAIL_WINDOW_MSEC
	var c2: Dictionary = _hello(auth, 202, PlayerKey.ephemeral(), "10.0.0.9").get("challenge", {})
	assert_false(c2.is_empty(), "the window passes and the address may try again")
	assert_true(_prove(auth, 201, fp, str(c["nonce"]), k, "", "10.0.0.10").has("reason"), "a nonce older than its expiry is still refused")

func _test_unkeyed_dropped() -> void:
	var was_quiet := Diag.quiet
	Diag.quiet = true
	var n := _host()
	var joins: Array = []
	var on_join := func(peer: int, _c: String) -> void: joins.append(peer)
	GameBus.player_join_intent.connect(on_join)
	var proto: int = n._m3.ServerStatus.PROTOCOL_VERSION
	var ver: String = n._m3.ServerStatus.game_version()
	var before: int = n._m2.unkeyed_dropped
	n._route_c2h(5, { "type": "join_intent", "protocol": proto, "game_version": ver })
	n._route_c2h(5, { "type": "chat_intent", "text": "hi" })
	n._route_c2h(5, { "type": "player_moved", "pk": "0" })
	assert_eq(joins, [], "a join before the key handshake is dropped")
	assert_eq(n._m2.unkeyed_dropped - before, 3, "every gameplay intent before it is dropped and counted")
	_key_peer(n, 5)
	n._route_c2h(5, { "type": "join_intent", "protocol": proto, "game_version": ver, "claimed_id": "player_1_1_" + "a".repeat(32) })
	assert_eq(joins, [5], "after the handshake the join goes on")
	n._m1._on_peer_disconnected(5)
	assert_false(n._m2.join_auth.is_keyed(5), "a disconnect forgets the key (ENet may reuse the id)")
	n._route_c2h(5, { "type": "join_intent", "protocol": proto, "game_version": ver })
	assert_eq(joins, [5], "so a new connection on that id starts un-keyed")
	GameBus.player_join_intent.disconnect(on_join)
	n.free()
	Diag.quiet = was_quiet

const ConnGate := preload("res://src/networking/conn_gate.gd")

func _test_channels_bounded() -> void:
	var was_quiet := Diag.quiet
	Diag.quiet = true
	var n := _host()
	for i in 50:
		n._accept_c2h(5, JSON.stringify({ "type": "junk_%d" % i, "seq": 0 }))
		n._accept_c2h(5, JSON.stringify({ "type": "chat_intent", "seq": i }))
	assert_eq(n._recv_seen.size(), 0, "before the handshake neither junk nor an intent opens a channel")
	_key_peer(n, 5)
	for i in 50:
		n._accept_c2h(5, JSON.stringify({ "type": "junk_%d" % i, "seq": 0 }))
	assert_eq(n._recv_seen.size(), 0, "after it junk still opens none")
	assert_true(ConnGate.tracks("chat_intent", true) and not ConnGate.tracks("chat_intent", false), "a known type is tracked once the peer is known")
	assert_true(ConnGate.tracks("key_hello", false), "the handshake's own types always are")
	# Review: the window never pruned below its frontier, so a countdown from -1 kept every number it was sent.
	for i in 50:
		n._accept_c2h(5, JSON.stringify({ "type": "look_request", "seq": -1 - i }))
	for bad: Variant in [[1], {}, "7", null, 1e300]:
		n._accept_c2h(5, JSON.stringify({ "type": "look_request", "seq": bad }))
	assert_eq(n._recv_seen.size(), 0, "a negative, huge or non-numeric sequence number opens no channel")
	assert_true(ConnGate.seq_ok({}) and ConnGate.seq_ok({ "seq": 0 }) and ConnGate.seq_ok({ "seq": 65535.0 }), "a client's own numbers pass")
	n._role = n.Role.CLIENT
	n._rpc_c2h(JSON.stringify({ "type": "look_request", "seq": 0 }).to_utf8_buffer())
	assert_eq(n._recv_seen.size(), 0, "and only a host reads client packets")
	n.free()
	Diag.quiet = was_quiet

func _test_deadlines() -> void:
	var gate := ConnGate.new()
	for peer in [2, 3, 4]:
		gate.opened(peer, 1000)
	var keyed := func(peer: int) -> bool: return peer != 2
	var joined := func(peer: int) -> bool: return peer == 4
	var hs := int(ConnGate.HANDSHAKE_SECONDS * 1000.0)
	assert_eq(gate.overdue(1000 + hs - 1, keyed, joined), [], "nobody is dropped before the deadline")
	assert_eq(gate.overdue(1000 + hs, keyed, joined), [2], "the peer that proved no key is")
	gate.closed(2)
	assert_eq(gate.overdue(1000 + int(ConnGate.JOIN_SECONDS * 1000.0), keyed, joined), [3], "a keyed peer that never joins goes at the join deadline")
	gate.closed(3)
	assert_eq(gate.overdue(1 << 40, keyed, joined), [], "a joined peer is never dropped")
	gate.opened(6, 1000)
	gate.clear()
	assert_eq(gate.overdue(1 << 40, keyed, joined), [], "a stopped host's connections are not chased by its next session")

func _test_unjoined_cap() -> void:
	var gate := ConnGate.new()
	gate.set_slots(20)
	assert_eq(gate.unjoined_limit, 10, "half the slots")
	gate.set_slots(12)
	assert_eq(gate.unjoined_limit, ConnGate.MIN_UNJOINED, "never fewer than the floor")
	gate.set_slots(8)
	assert_eq(gate.unjoined_limit, 7, "but a small server keeps a slot free")
	gate.set_slots(1)
	assert_eq(gate.unjoined_limit, 1, "and never none")
	gate.set_slots(12)
	var keyed := func(_peer: int) -> bool: return true
	var joined := func(_peer: int) -> bool: return false
	for i in ConnGate.MIN_UNJOINED + 2:
		gate.opened(2 + i, 1000 + i)
	var wait := int(ConnGate.CROWDED_SECONDS * 1000.0)
	assert_eq(gate.overdue(1000 + wait - 1, keyed, joined), [], "a fresh crowd is left alone")
	assert_eq(gate.overdue(1001 + wait, keyed, joined), [2, 3], "then the oldest over the cap go")
	gate.closed(2)
	gate.closed(3)
	assert_eq(gate.overdue(1 << 18, keyed, joined), [], "and nobody at or under it")
	# Peer 20 is the oldest and alone at its address; the crowd after it shares one.
	var crowd := ConnGate.new()
	crowd.set_slots(12)
	crowd.opened(20, 0)
	for i in ConnGate.MIN_UNJOINED:
		crowd.opened(21 + i, 1000 + i)
	var from := func(peer: int) -> String: return "player" if peer == 20 else "crowd"
	assert_eq(crowd.overdue(wait, keyed, joined, from), [], "a young crowd does not cost the older player their slot")
	assert_eq(crowd.overdue(1000 + wait, keyed, joined, from), [21], "the crowded address pays")

## #1032 — the most crowded address is young, but another crowded one has waited: that one pays, not nobody.
func _test_crowd_next_address() -> void:
	var gate := ConnGate.new()
	gate.set_slots(12, 0)
	var keyed := func(_peer: int) -> bool: return true
	var joined := func(_peer: int) -> bool: return false
	var wait := int(ConnGate.CROWDED_SECONDS * 1000.0)
	gate.opened(2, 0)   # alone
	for peer in [3, 4, 5]:
		gate.opened(peer, 10)   # three from "old"
	for peer in range(10, 16):
		gate.opened(peer, 5000)   # six from "young"
	var from := func(peer: int) -> String: return "alone" if peer == 2 else ("old" if peer < 10 else "young")
	assert_eq(gate.overdue(wait + 100, keyed, joined, from), [3, 4], "the older crowd's oldest go, down to the cap")
	for peer in [3, 4]:
		gate.closed(peer)
	gate.opened(20, 6000)
	assert_eq(gate.overdue(wait + 100, keyed, joined, from), [], "a player alone at an address is spared")

## #1032 — one address may not hold every slot by reconnecting at each handshake deadline.
func _test_per_address_limit() -> void:
	var gate := ConnGate.new()
	for c in [[64, 16], [20, 8], [8, 7], [1, 1]]:
		gate.set_slots(c[0])
		assert_eq(gate.per_address_limit, c[1], "%d slots let one address hold %d" % c)
	gate.set_slots(64, 3)
	assert_eq(gate.per_address_limit, 3, "the host's own number is taken")
	var no_key := func(_peer: int) -> bool: return false
	var in_world := { 100: true, 101: true, 102: true, 103: true }
	var joined := func(peer: int) -> bool: return in_world.has(peer)
	var at := {}
	var from := func(peer: int) -> String: return str(at[peer])
	for peer: int in in_world:
		at[peer] = "203.0.113.5"
		gate.opened(peer, 0)
	for peer in [1, 2, 3, 4, 5]:
		at[peer] = "203.0.113.5"
		gate.opened(peer, 0)
	at[6] = "203.0.113.6"
	gate.opened(6, 0)
	assert_eq(gate.overdue(1, no_key, joined, from), [4, 5], "the newest over the limit go; players in the world and other addresses do not count")
	for peer in [4, 5]:
		gate.closed(peer)
	assert_eq(gate.overdue(1, no_key, joined, from), [], "at the limit nobody does")
	var v6 := ConnGate.new()
	v6.set_slots(64, 2)
	for peer in [1, 2, 3, 4]:
		at[peer] = "2001:db8:0:%d::%d" % [1 if peer < 4 else 2, peer]
		v6.opened(peer, 0)
	assert_eq(v6.overdue(1, no_key, joined, from), [3], "an IPv6 /64 is one address")
	var local := ConnGate.new()
	local.set_slots(64, 2)
	for peer in [1, 2, 3, 4, 5, 6]:
		at[peer] = ["127.0.0.1", "::1", "::ffff:127.0.0.1", "0:0:0:0:0:0:0:1", "127.0.0.1", "::1"][peer - 1]
		local.opened(peer, 0)
	assert_eq(local.overdue(1, no_key, joined, from), [], "loopback, where a tunnel on the host's machine comes from, is not limited")
	local.set_slots(64, 0)
	local.limit_loopback = true
	assert_eq(local.overdue(1, no_key, joined, from), [], "and 0 limits nobody")

func _test_peer_left() -> void:
	var host := _host()
	var sent := MemoryTransport.new([5, 6, 7])
	host.set_transport(sent)
	for peer in [5, 6]:
		host.set_player_id(peer, "player_%d" % peer)
	sent.outbox.clear()   # binding announces each identity
	host._on_peer_disconnected(7)
	assert_eq(sent.outbox, [], "a connection that never joined had no body to remove")
	sent.connected = [6, 7]
	host._on_peer_disconnected(5)
	var left := { "type": "peer_left", "peer": 5 }
	assert_eq(sent.outbox, [{ "peer_id": 6, "payload": left }, { "peer_id": 7, "payload": left }],
		"the others are told, one still on the character screens included")
	host.free()
	var client := NetworkingSlice.new()
	client._role = NetworkingSlice.Role.CLIENT
	var gone: Array = []
	var on_gone := func(peer: int) -> void: gone.append(peer)
	GameBus.peer_disconnected.connect(on_gone)
	for bad: Variant in [1, 0, -3, "5", null]:
		client._route_h2c({ "type": "peer_left", "peer": bad })
	client._route_h2c({ "type": "peer_left", "peer": 5.0 })
	assert_eq(gone, [5], "the client runs its departed-peer cleanup, never for the host's id")
	GameBus.peer_disconnected.disconnect(on_gone)
	client.free()

func _test_one_join() -> void:
	var n := _host()
	var joins: Array = []
	var on_join := func(peer: int, _c: String) -> void: joins.append(peer)
	GameBus.player_join_intent.connect(on_join)
	_key_peer(n, 5)
	var join := { "type": "join_intent", "protocol": n._m3.ServerStatus.PROTOCOL_VERSION, "game_version": n._m3.ServerStatus.game_version() }
	n._route_c2h(5, join)
	n._route_c2h(5, join)
	assert_eq(joins, [5, 5], "a join that bound nobody may be asked again")
	n.set_player_id(5, "player_x")
	n._route_c2h(5, join)
	assert_eq(joins, [5, 5], "a joined peer's join is ignored")
	assert_eq(n._m2.gate.repeat_joins, 1, "and counted")
	GameBus.player_join_intent.disconnect(on_join)
	n.free()

func _test_gate_types() -> void:
	var src := FileAccess.get_file_as_string("res://src/networking/net_packets.gd")
	var body := src.substr(src.find("func _route_c2h("))
	body = body.substr(body.find("match ptype:"))
	body = body.substr(0, body.find("\nfunc "))
	var arm := RegEx.create_from_string("(?m)^\\t\\t((?:\"[a-z_]+\"(?:, )?)+):")
	var name := RegEx.create_from_string("\"([a-z_]+)\"")
	var routed: Array = []
	for m in arm.search_all(body):
		for t in name.search_all(m.get_string(1)):
			routed.append(t.get_string(1))
	assert_true(routed.size() > 40, "the router's arms are read (%d)" % routed.size())
	for t: String in routed:
		assert_true(t in ConnGate.TYPES or t in ConnGate.PRE_KEY_TYPES, "%s is a known type" % t)
	for t: String in ConnGate.TYPES:
		assert_true(t in routed, "%s is routed" % t)

func _test_reason_keys() -> void:
	var parsed := I18n.parse_csv(I18n.CATALOG_PATH)
	for reason: String in JoinAuth.REASONS:
		var key := JoinAuth.reason_key(reason)
		for loc in ["en", "pt_BR"]:
			assert_true(str((parsed["catalog"][loc] as Dictionary).get(key, "")) != "", "%s exists in %s" % [key, loc])
	assert_eq(JoinAuth.reason_key("nonsense"), "menu.join.key_bad_signature", "an unknown reason reads as a bad signature")

func _test_legacy_migration() -> void:
	var was_quiet := Diag.quiet
	Diag.quiet = true
	var store := {}
	var reg := _store_reg(store)
	# A pre-Phase-228 player: an account with no key, made by the old cached-id join and saved.
	var old := reg.resolve_identity(2, "")
	reg.record_position(old, Vector3(12, 3, 45))
	_leave(reg, store, 2)
	assert_eq(reg.roster.key_of(old), "", "a pre-Phase-228 account has no key")
	var roster_data: Dictionary = reg.roster.to_data()
	reg.roster.from_data(roster_data, PlayerRegistry.looks_like_player_id)
	var n := _host()
	n.player_registry = reg
	# The old client: its new key and the id it cached.
	var k1 := _key_peer(n, 5, {}, old)
	assert_true(n._m2.join_auth.is_keyed(5), "the first key that presents the old id is accepted")
	assert_eq(reg.roster.key_of(old), str(k1["fingerprint"]), "and the old account is bound to it")
	assert_eq(reg.resolve_identity(5, ""), old, "the join finds the same record")
	assert_eq(reg.get_record(old).get("position", null) != null, true, "with its saved state")
	_leave(reg, store, 5)
	n._m1._on_peer_disconnected(5)
	# The same old id with a second key: refused.
	var k2 := _key_peer(n, 6, {}, old)
	assert_false(n._m2.join_auth.is_keyed(6), "the same old id with a second key is refused")
	assert_eq(reg.accounts.key_of_peer(6), "", "and nothing is bound to that connection")
	assert_eq(reg.roster.key_of(old), str(k1["fingerprint"]), "the account stays bound to the first key")
	assert_true(str(k2["fingerprint"]) != str(k1["fingerprint"]), "(two different keys)")
	# A claim of the old id without any key (an in-process caller) no longer reaches it either.
	var fresh := reg.resolve_identity(7, old)
	assert_true(fresh != old, "the old id is no longer a bearer secret")
	_leave(reg, store, 7)
	# The first key again, without the old id: the same record.
	n._m2.join_auth.forget(6)
	_key_peer(n, 8, k1)
	assert_eq(reg.resolve_identity(8, ""), old, "the bound key reconnects to the record")
	# A legacy id that names nothing is ignored: the key joins as a new player.
	_key_peer(n, 9, {}, "player_1_1_" + "f".repeat(32))
	assert_true(n._m2.join_auth.is_keyed(9), "an unknown old id does not block a new key")
	assert_true(reg.resolve_identity(9, "") != old, "and joins as someone new")
	# A pre-Phase-226 record: on disk, in no roster at all. Its id is adopted as an account and bound to the key.
	var ancient := "player_1_9_" + "e".repeat(32)
	store[ancient] = { "position": [1.0, 2.0, 3.0] }
	var k3 := _key_peer(n, 11, {}, ancient)
	assert_eq(reg.roster.key_of(ancient), str(k3["fingerprint"]), "a record with no roster entry is adopted and bound")
	assert_eq(reg.resolve_identity(11, ""), ancient, "and the key enters it")
	n.player_registry = null
	n.free()
	reg.free()
	Diag.quiet = was_quiet

func _test_roster_keys() -> void:
	var r := CharacterRoster.new()
	var acc := "player_1_1_" + "a".repeat(32)
	var acc2 := "player_1_2_" + "b".repeat(32)
	r.adopt_legacy(acc)
	r.adopt_legacy(acc2)
	var fp := HostKey.fingerprint(PlayerKey.ephemeral()["public_key"])
	assert_true(r.set_key(acc, fp), "an account without a key is bound")
	assert_false(r.set_key(acc, HostKey.fingerprint(PlayerKey.ephemeral()["public_key"])), "once")
	assert_false(r.set_key(acc2, fp), "and a key binds one account only")
	assert_false(r.set_key(acc2, "ed25519:XYZ"), "a malformed fingerprint is refused")
	var back := CharacterRoster.new()
	back.from_data(r.to_data(), PlayerRegistry.looks_like_player_id)
	assert_eq(back.account_of_key(fp), acc, "the binding survives a save")
	assert_eq(back.key_of(acc2), "", "an unbound account stays unbound")
	var data := r.to_data()
	data[acc2]["key"] = fp   # a hand-edited record naming the same key twice
	back.from_data(data, PlayerRegistry.looks_like_player_id)
	assert_eq(back.account_of_key(fp), acc, "a duplicate key keeps the first account (in sorted order)")
	assert_eq(back.key_of(acc2), "", "and the copy is dropped")

func _test_player_key_file() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)
	for f in DirAccess.get_files_at(DIR):
		DirAccess.remove_absolute(DIR.path_join(f))
	var k := PlayerKey.load_or_create(DIR)
	assert_true(bool(k["created"]), "the first boot makes a key")
	assert_eq((k["public_key"] as PackedByteArray).size(), Ed25519.PUBLIC_KEY_BYTES, "an ed25519 public key")
	var path := DIR.path_join(PlayerKey.KEY_FILE)
	assert_true(FileAccess.file_exists(path), "saved in the identity folder")
	if OS.get_name() in ["Linux", "macOS"]:
		assert_eq(FileAccess.get_unix_permissions(path) & 0x3f, 0, "readable only by the user")
	var again := PlayerKey.load_or_create(DIR)
	assert_false(bool(again["created"]), "later boots reuse it")
	assert_eq(str(again["fingerprint"]), str(k["fingerprint"]), "the same key")
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("{broken")
	f.close()
	var made := PlayerKey.load_or_create(DIR)
	assert_true(bool(made["created"]) and str(made["fingerprint"]) != str(k["fingerprint"]), "an unreadable file is replaced")
	var aside := false
	for name in DirAccess.get_files_at(DIR):
		aside = aside or name.begins_with(PlayerKey.KEY_FILE + ".bad-")
	assert_true(aside, "after it is moved aside")
	for name in DirAccess.get_files_at(DIR):
		DirAccess.remove_absolute(DIR.path_join(name))
	DirAccess.remove_absolute(DIR)

func _test_client_answer() -> void:
	var was_quiet := Diag.quiet
	Diag.quiet = true
	var n := NetworkingSlice.new()
	add_child(n)
	n.emulate_network = true
	n._role = NetworkingSlice.Role.CLIENT
	n.request_handshake()
	assert_eq(n._pending.size(), 0, "nothing goes out before the host vouched for the pinned DTLS certificate")
	var cert_hash := "cd".repeat(32)
	n._m3.pinned_cert_hash = cert_hash
	n._m3.cert_verified = true
	n.request_handshake()
	assert_eq(n._pending.size(), 1, "an un-keyed client sends one packet")
	var hello: Dictionary = JSON.parse_string(n._pending[0]["payload"])
	assert_eq(str(hello.get("type", "")), "key_hello", "the key hello, not a join")
	assert_eq(str(hello.get("public_key", "")), (n._m3.player_key["public_key"] as PackedByteArray).hex_encode(), "with its public key")
	assert_false(hello.has("claimed_id"), "and no cached id")
	var host := HostKey.ephemeral()
	var other := HostKey.ephemeral()
	var nonce := "ab".repeat(32)
	n._m3.hello_host_key = (host["public_key"] as PackedByteArray).hex_encode()
	n._route_h2c({ "type": "key_challenge", "host_key": (other["public_key"] as PackedByteArray).hex_encode(), "nonce": nonce })
	assert_eq(n._pending.size(), 1, "a challenge naming another host key than the hello is not signed")
	n._route_h2c({ "type": "key_challenge", "host_key": (host["public_key"] as PackedByteArray).hex_encode(), "nonce": "xyz" })
	assert_eq(n._pending.size(), 1, "nor a malformed nonce")
	n._m3.legacy_id = "player_1_1_" + "c".repeat(32)
	n._m3.legacy_host_fp = str(host["fingerprint"])   # Phase 337: the id goes to the host that minted it
	n._route_h2c({ "type": "key_challenge", "host_key": (host["public_key"] as PackedByteArray).hex_encode(), "nonce": nonce })
	assert_eq(n._pending.size(), 2, "the host's own challenge is answered")
	var proof: Dictionary = JSON.parse_string(n._pending[1]["payload"])
	assert_eq(str(proof.get("host_fp", "")), str(host["fingerprint"]), "naming the host's fingerprint")
	var sig := HostKey.hex_bytes(proof.get("signature", ""), Ed25519.SIGNATURE_BYTES)
	assert_true(Ed25519.verify(n._m3.player_key["public_key"], JoinAuth.message(str(host["fingerprint"]), nonce, cert_hash), sig),
		"signed over join | host fingerprint | nonce | pinned certificate hash")
	assert_eq(str(proof.get("legacy_id", "")), n._m3.legacy_id, "carrying the old cached id once")
	n._m3.legacy_host_fp = str(other["fingerprint"])   # Phase 337 (#863): minted by another host, so not sent to this one
	n._route_h2c({ "type": "key_challenge", "host_key": (host["public_key"] as PackedByteArray).hex_encode(), "nonce": nonce })
	assert_eq(str(JSON.parse_string(n._pending[2]["payload"]).get("legacy_id", "x")), "", "a proof to another host carries no legacy id")
	n._m3.legacy_host_fp = ""   # an old cache with no fingerprint is sent nowhere
	assert_eq(n._m3.legacy_id_for(str(host["fingerprint"])), "", "an unbound cached id goes to no host")
	n._m3.legacy_host_fp = str(host["fingerprint"])
	n._m3.cert_verified = false
	n._route_h2c({ "type": "key_accepted" })
	assert_false(n._m3.key_accepted, "an acceptance on a link no server_hello vouched for is ignored")
	n._m3.cert_verified = true
	n._route_h2c({ "type": "key_accepted" })
	assert_true(n._m3.key_accepted, "the host's acceptance is kept")
	assert_eq(n._pending.size(), 4, "and the join goes on at once")
	var join: Dictionary = JSON.parse_string(n._pending[3]["payload"])
	assert_eq(str(join.get("type", "")), "join_intent", "as a join intent")
	assert_false(join.has("claimed_id"), "that claims no id")
	var refused: Array = []
	var on_refused := func(key: String, _args: Array) -> void: refused.append(key)
	GameBus.join_refused.connect(on_refused)
	n._route_h2c({ "type": "key_refused", "reason": "keyInUse" })
	assert_eq(refused, [], "a key still held by our last connection is not a failed join: the retry asks again")
	n._route_h2c({ "type": "key_refused", "reason": "legacyBound" })
	assert_eq(refused, ["menu.join.key_legacy_bound"], "a refusal reaches the client as its catalog key")
	assert_eq(n._m3.legacy_id, "player_1_1_" + "c".repeat(32), "the cached id is kept: a host's word never deletes it")
	# The next join to that host goes on without the legacy id; another host still gets it.
	n._m3.key_accepted = false
	n._role = NetworkingSlice.Role.CLIENT   # the refusal left; a new join starts
	var before := n._pending.size()
	n._route_h2c({ "type": "key_challenge", "host_key": (host["public_key"] as PackedByteArray).hex_encode(), "nonce": nonce })
	var again: Dictionary = JSON.parse_string(n._pending[before]["payload"])
	assert_eq(str(again.get("legacy_id", "?")), "", "the host that refused the legacy id is not sent it again")
	n._m3.hello_host_key = ""
	n._route_h2c({ "type": "key_challenge", "host_key": (other["public_key"] as PackedByteArray).hex_encode(), "nonce": nonce })
	var to_other: Dictionary = JSON.parse_string(n._pending[before + 1]["payload"])
	assert_eq(str(to_other.get("legacy_id", "x")), "", "another host never is (Phase 337, #863)")
	# A public-list join expects the listed key: a challenge naming another is never signed.
	n._m3.expected_host_key = (host["public_key"] as PackedByteArray).hex_encode()
	n._role = NetworkingSlice.Role.CLIENT
	n._m3._challenge_host_fp = ""   # set only when a challenge is signed (the refusal's disconnect empties the queue)
	n._route_h2c({ "type": "key_challenge", "host_key": (other["public_key"] as PackedByteArray).hex_encode(), "nonce": nonce })
	GameBus.join_refused.disconnect(on_refused)
	assert_eq(n._m3._challenge_host_fp, "", "a listed host relaying another host's challenge gets no signature")
	assert_eq(refused[-1], "menu.join.fail_host_key", "and the join ends with the host-key reason")
	n.free()
	Diag.quiet = was_quiet

## Phase 228 review — a man-in-the-middle that terminates DTLS with a certificate of its own and relays the key
## handshake hands the host a proof signed over the certificate the client pinned, not the host's: refused.
func _test_cert_bound_proof() -> void:
	var host := HostKey.ephemeral()
	var own_hash := "aa".repeat(32)
	var auth := JoinAuth.new(func() -> Dictionary: return host, func() -> String: return own_hash)
	var fp := str(host["fingerprint"])
	var key := PlayerKey.ephemeral()
	var c: Dictionary = _hello(auth, 2, key)["challenge"]
	var relayed := auth.proof(2, "peer:2", fp, str(c["nonce"]), JoinAuth.sign(key, fp, str(c["nonce"]), "bb".repeat(32)))
	assert_eq(str(relayed.get("reason", "")), "badSignature", "a proof over another DTLS certificate is refused")
	assert_false(auth.is_keyed(2), "and keys nothing")
	var unbound := auth.proof(2, "peer:2", fp, str(_hello(auth, 2, key)["challenge"]["nonce"]), "")
	assert_true(unbound.has("reason"), "nor does an empty signature")
	var c3: Dictionary = _hello(auth, 3, key)["challenge"]
	var ok := auth.proof(3, "peer:3", fp, str(c3["nonce"]), JoinAuth.sign(key, fp, str(c3["nonce"]), own_hash))
	assert_eq(str(ok.get("fingerprint", "")), str(key["fingerprint"]), "a proof over the host's own certificate keys the peer")
