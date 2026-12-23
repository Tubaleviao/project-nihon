extends "res://src/tests/test_support.gd"
## Phase 344 — moderation: the duration grammar, who may be acted on, the ban and mute lists and their bounds, the ban at
## the key handshake, and a muted player's chat.

const Rules := preload("res://src/admin/moderation_rules.gd")
const Store := preload("res://src/admin/moderation_store.gd")
const JoinAuth := preload("res://src/networking/join_auth.gd")
const PlayerKey := preload("res://src/networking/player_key.gd")
const HostKey := preload("res://src/networking/host_key.gd")
const I18n := preload("res://src/core/i18n.gd")
const DIR := "user://test_moderation/"

func register() -> void:
	_run_test("moderation: every form of a duration parses, and a bad unit or one past the maximum is refused", _test_durations)
	_run_test("moderation: an entry holds until its end, and names a key or an account with none", _test_active_and_names)
	_run_test("moderation: the commands and messages of the fabric are in the game and the catalog", _test_catalog)
	_run_test("moderation: only an admin acts, never on another admin or themselves", _test_who_may)
	_run_test("moderation: a kick tells the peer why, stops hearing it, and is logged", _test_kick)
	_run_test("moderation: a ban survives a save and load, an expired one does not, and an unreadable list is kept aside", _test_store)
	_run_test("moderation: the lists and the audit log stay within their bounds", _test_bounds)
	_run_test("moderation: a banned key is refused at the handshake under any name, another key is not", _test_banned_join)
	_run_test("moderation: a player who has just left can still be banned by name, and /unban lifts it", _test_left_and_unban)
	_run_test("moderation: a muted player's chat and /msg reach nobody until /unmute or the end", _test_mute)
	_run_test("moderation: the client shows a ban or a kick as a catalog line and leaves", _test_client)

func _clear() -> void:
	for f: String in DirAccess.get_files_at(DIR) if DirAccess.dir_exists_absolute(DIR) else PackedStringArray():
		DirAccess.remove_absolute(DIR + f)

func _entry(key: String, until: float, name: String = "Mara") -> Dictionary:
	return { "key": key, "account": "", "name": name, "handle": "h_" + key, "until": until, "reason": "", "by": "h_admin", "at": 0.0 }

## A host whose local player is the admin, with players "Mara" on peer 5 and "Otto" on peer 6, each with a proven key.
func _rig() -> Dictionary:
	var rig := _chat_rig()
	var chat: ChatSlice = rig["chat"]
	var reg: PlayerRegistry = rig["reg"]
	reg.is_authoritative = true
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.HOST
	n._m3.host_key = HostKey.ephemeral()
	n.player_registry = reg
	var wire := MemoryTransport.new([5, 6])
	n.set_transport(wire)
	var t := [1000000.0]
	chat.moderation.store.clock = func() -> float: return t[0]
	chat.moderation.kick_peer = n._m2.moderation.kick
	n._m2.moderation.store = chat.moderation.store
	rig.merge({ "n": n, "wire": wire, "t": t, "keys": {}, "ids": {} })
	for peer: int in [5, 6]:
		var key := PlayerKey.ephemeral()
		assert_eq(_prove(n, peer, key), "", "peer %d's key is accepted" % peer)
		rig["keys"][peer] = key
		rig["ids"][peer] = reg.resolve_identity(peer, "")
	return rig

func _free(rig: Dictionary) -> void:
	(rig["n"] as NetworkingSlice).player_registry = null
	for k: String in ["n", "chat", "reg"]:
		(rig[k] as Node).free()

## Drive the shipped key handshake for `peer`; the refusal reason, "" when it was accepted.
func _prove(n: NetworkingSlice, peer: int, key: Dictionary) -> String:
	var fp := str(n._m3.host_key["fingerprint"])
	var hello: Dictionary = n._m2.join_auth.hello(peer, "same-machine", "ed25519", (key["public_key"] as PackedByteArray).hex_encode())
	var nonce := str(hello["challenge"]["nonce"])
	var before := _sent(n).size()
	n._m2._on_key_packet(peer, "key_proof", { "host_fp": fp, "nonce": nonce, "signature": JoinAuth.sign(key, fp, nonce) })
	var last: Dictionary = _sent(n).slice(before)[-1]
	return "" if str(last["type"]) == "key_accepted" else str(last["reason"])

func _sent(n: NetworkingSlice) -> Array:
	return (n._transport as MemoryTransport).outbox.map(func(m: Dictionary) -> Dictionary: return m["payload"])

func _say(rig: Dictionary, line: String, speaker: String = "") -> Array:
	var keys: Array = []
	var cb := func(key: String, _args: Array, _target: String) -> void: keys.append(key)
	GameBus.system_message.connect(cb)
	(rig["chat"] as ChatSlice).handle_intent(line, speaker)
	GameBus.system_message.disconnect(cb)
	return keys

func _handle(rig: Dictionary, peer: int) -> String:
	return (rig["reg"] as PlayerRegistry).public_handle(rig["ids"][peer])

func _test_durations() -> void:
	for row: Array in [["30m", 1800.0], ["12h", 43200.0], ["7d", 604800.0], ["7D", 604800.0], ["365d", 31536000.0], ["perm", 0.0]]:
		var d := Rules.parse_duration(row[0])
		assert_eq([d["ok"], d["seconds"]], [true, row[1]], "%s parses" % row[0])
	for bad: String in ["", "7", "d", "7w", "0m", "-5m", "1.5h", "7dd", "7 d", "99999999999999999999d", "perma"]:
		var d := Rules.parse_duration(bad)
		assert_eq([d["ok"], d["error"]], [false, "moderation.err.duration"], "'%s' is refused" % bad)
	assert_eq(Rules.parse_duration("366d")["error"], "moderation.err.too_long", "a day past the maximum")
	assert_eq(Rules.parse_duration("8761h")["error"], "moderation.err.too_long", "in any unit")

func _test_active_and_names() -> void:
	var e := _entry("k", Rules.until(100.0, 50.0))
	assert_true(Rules.is_active(e, 149.9), "active just before its end")
	assert_false(Rules.is_active(e, 150.0), "over at its end")
	assert_true(Rules.is_active(_entry("k", Rules.until(100.0, 0.0)), 1e12), "a permanent one never ends")
	assert_false(Rules.is_active({}, 0.0), "an entry with no end is no entry")
	assert_eq(Rules.binding("fp", "acc"), { "key": "fp", "account": "" }, "a keyed account is bound by its key")
	var legacy := Rules.binding("", "acc")
	assert_true(Rules.names(legacy, "new", ["acc"]), "one without a key by its id, whatever key it brings")
	assert_false(Rules.names(legacy, "", ["other", ""]), "and nobody else")
	assert_false(Rules.names(Rules.binding("", ""), "", [""]), "an empty entry names nobody")
	for row: Array in [[0.0, ".perm", []], [59.0, ".minutes", [1]], [7200.0, ".minutes", [120]], [7201.0, ".hours", [3]], [604800.0, ".days", [7]]]:
		assert_eq(Rules.timed("x", row[0]), { "key": "x" + str(row[1]), "args": row[2] }, "%s s" % row[0])

func _test_catalog() -> void:
	var t := Rules.table()
	for cmd: String in t["commands"]:
		assert_true(ChatCommands.is_admin_command(cmd), "/%s is an admin command" % cmd)
		assert_eq(ChatCommands.USAGE[cmd], t["commands"][cmd], "/%s has the fabric's usage key" % cmd)
		assert_true(ChatCommands.help_lines(true).has(t["commands"][cmd]), "an admin's /help lists it")
		assert_false(ChatCommands.help_lines(false).has(t["commands"][cmd]), "a player's does not")
	for key: String in t["messages"]["plain"]:
		assert_true(I18n.has_key(key), "%s has a line" % key)
	for base: String in t["messages"]["timed"]:
		for unit: String in ["perm", "days", "hours", "minutes"]:
			assert_true(I18n.has_key(base + "." + unit), "%s.%s has a line" % [base, unit])

func _test_who_may() -> void:
	var rig := _rig()
	var chat: ChatSlice = rig["chat"]
	var store: RefCounted = chat.moderation.store
	var mara := _handle(rig, 5)
	for cmd: String in ["/kick %s" % mara, "/ban %s perm" % mara, "/mute %s 1h" % mara, "/unban x", "/unmute x", "/bans"]:
		assert_eq(_say(rig, cmd, rig["ids"][6]), ["chat.admin_only"], "%s from a player" % cmd)
		chat._buckets.clear()
	chat._admins[rig["ids"][5]] = true
	assert_eq(_say(rig, "/ban %s perm" % mara), ["moderation.err.admin"], "an admin cannot ban an admin")
	assert_eq(_say(rig, "/mute %s 1h" % mara), ["moderation.err.admin"], "nor mute one")
	assert_eq(_say(rig, "/ban me perm"), ["moderation.err.self"], "nor themselves")
	assert_eq(_say(rig, "/ban %s perm" % (rig["reg"] as PlayerRegistry).public_handle("player_host_1"), rig["ids"][5]), ["moderation.err.admin"], "nor the host's own player")
	chat._admins.clear()
	assert_eq(_say(rig, "/ban %s" % mara), ["chat.usage.ban"], "a ban names its time")
	assert_eq(_say(rig, "/ban %s 7dd" % mara), ["moderation.err.duration"], "a mistyped time is not a permanent ban")
	assert_eq(_say(rig, "/ban nobody perm"), ["chat.no_player"], "nor is an unknown name")
	assert_eq([store.entries("bans"), store.entries("mutes"), store.audit_lines(), rig["n"]._m2.moderation.kicked], [[], [], [], {}], "nothing changed")
	_free(rig)

func _test_kick() -> void:
	var rig := _rig()
	var n: NetworkingSlice = rig["n"]
	assert_eq(_say(rig, "/kick %s too loud" % _handle(rig, 5)), ["moderation.done.kick"], "the admin is told")
	var sent: Dictionary = _sent(n)[-1]
	assert_eq(sent, { "type": "kicked", "key": "moderation.kicked_reason", "args": ["too loud"] }, "and so is the player")
	var heard: Array = []
	var cb := func(text: String, _pid: String) -> void: heard.append(text)
	GameBus.chat_intent.connect(cb)
	n._route_c2h(5, { "type": "chat_intent", "text": "still here" })
	n._route_c2h(6, { "type": "chat_intent", "text": "hello" })
	GameBus.chat_intent.disconnect(cb)
	assert_eq(heard, ["hello"], "nothing more is read from a kicked peer, and others are heard")
	n._m1._on_peer_disconnected(5)
	assert_false(n._m2.moderation.kicked.has(5), "a reused peer id starts clean")
	var line: Dictionary = JSON.parse_string((rig["chat"] as ChatSlice).moderation.store.audit_lines()[-1])
	assert_eq([line["action"], line["target"], line["reason"]], ["kick", rig["keys"][5]["fingerprint"], "too loud"], "the log names the key")
	_free(rig)

func _test_store() -> void:
	_clear()
	var t := [1000.0]
	var open := func() -> RefCounted:
		var s := Store.new()
		s.dir_of = func() -> String: return DIR
		s.clock = func() -> float: return t[0]
		return s
	var a: RefCounted = open.call()
	assert_eq(a.add("bans", _entry("k1", 0.0)), "", "a permanent ban")
	assert_eq(a.add("bans", _entry("k2", 1500.0)), "", "and a dated one")
	assert_eq(a.add("bans", _entry("k2", 1600.0)), "", "banned again: the new end replaces the old")
	a.audit("h_admin", "ban", "k1", "perm", "")
	var b: RefCounted = open.call()
	assert_eq(b.entries("bans").map(func(e: Dictionary) -> Array: return [e["key"], e["until"]]), [["k1", 0.0], ["k2", 1600.0]], "both survive a restart")
	assert_eq(b.audit_lines().size(), 1, "and so does the log")
	t[0] = 1600.0
	var c: RefCounted = open.call()
	assert_eq(c.entries("bans").size(), 1, "an expired ban is dropped on load")
	assert_true(b.find("bans", "k2", []).is_empty(), "and no longer holds on a running host")
	var f := FileAccess.open(DIR + Store.FILE, FileAccess.WRITE)
	f.store_string("{ broken")
	f.close()
	var d: RefCounted = open.call()
	assert_eq(d.entries("bans"), [], "an unreadable list bans nobody")
	assert_true(Array(DirAccess.get_files_at(DIR)).any(func(n: String) -> bool: return n.contains("unreadable")), "but is kept aside")
	_clear()
	DirAccess.remove_absolute(DIR)

func _test_bounds() -> void:
	var s := Store.new()
	s.clock = func() -> float: return 0.0
	for i in Rules.bound("maxBans"):
		(s._lists["bans"] as Array).append(_entry("k%d" % i, 0.0))
	assert_eq(s.add("bans", _entry("more", 0.0)), "moderation.err.full", "a full list refuses, it never forgets a ban")
	assert_eq(s.entries("bans").size(), Rules.bound("maxBans"), "and keeps its size")
	assert_eq(s.add("bans", _entry("k3", 9.0)), "", "a player already on it can be banned anew")
	for i in Rules.bound("maxAuditLines") + 5:
		s.audit("a", "kick", str(i), "", "")
	assert_eq(s.audit_lines().size(), Rules.bound("maxAuditLines"), "the log keeps its bound")
	assert_true(str(s.audit_lines()[-1]).contains("\"%d\"" % (Rules.bound("maxAuditLines") + 4)), "and the newest lines")

func _test_banned_join() -> void:
	var rig := _rig()
	var n: NetworkingSlice = rig["n"]
	var reg: PlayerRegistry = rig["reg"]
	assert_eq(_say(rig, "/ban %s 2d griefing" % _handle(rig, 5)), ["moderation.done.ban.hours"], "banned")
	assert_eq(_sent(n)[-1]["key"], "moderation.refused.banned.hours", "the player is told, with the time")
	n._m1._on_peer_disconnected(5)
	assert_eq(_prove(n, 7, rig["keys"][5]), "banned", "the key is refused on a new connection")
	assert_eq(_sent(n)[-1]["left_s"], 172800.0, "with the time left")
	assert_eq([n._m2.join_auth.is_keyed(7), reg.accounts.key_of_peer(7)], [false, ""], "and is bound to nothing")
	var joins: Array = []
	var cb := func(peer: int, _claim: String) -> void: joins.append(peer)
	GameBus.player_join_intent.connect(cb)
	var intent := { "type": "join_intent", "protocol": n._m3.ServerStatus.PROTOCOL_VERSION, "game_version": n._m3.ServerStatus.game_version() }
	n._route_c2h(7, intent)
	n._route_c2h(6, intent)
	GameBus.player_join_intent.disconnect(cb)
	assert_eq(joins, [6], "no intent of the refused peer is read")
	reg.roster.add_character(reg.accounts.account_of(rig["ids"][5]), "player_2_2_" + "d".repeat(32))
	assert_eq(_prove(n, 8, rig["keys"][5]), "banned", "another character of the same key is refused too")
	assert_eq(_prove(n, 9, PlayerKey.ephemeral()), "", "another key from the same address is not")
	rig["t"][0] += 172800.0
	assert_eq(_prove(n, 10, rig["keys"][5]), "", "and the ban ends on time")
	# An account from before keys is bound by its id, and by the first key it brings.
	var old := "player_1_1_" + "c".repeat(32)
	(rig["chat"] as ChatSlice).moderation.store.add("bans", Rules.binding("", old).merged({ "name": "Old", "handle": "h", "until": 0.0, "reason": "", "by": "", "at": 0.0 }))
	assert_eq(n._m2.moderation.ban_refusal("ed25519:new", old), "banned", "the id is refused with a fresh key")
	assert_eq(n._m2.moderation.ban_refusal("ed25519:new", ""), "banned", "and then that key without the id")
	_free(rig)

func _test_left_and_unban() -> void:
	var rig := _rig()
	var chat: ChatSlice = rig["chat"]
	var reg: PlayerRegistry = rig["reg"]
	var handle := _handle(rig, 5)
	chat._on_player_left(rig["ids"][5])
	reg.unbind_peer(5)
	rig["n"]._m1._on_peer_disconnected(5)
	assert_eq(_say(rig, "/kick %s" % handle), ["chat.no_player"], "nobody to kick")
	assert_eq(_say(rig, "/ban %s perm" % handle), ["moderation.done.ban.perm"], "but the ban lands")
	assert_eq(_prove(rig["n"], 7, rig["keys"][5]), "banned", "and holds")
	assert_eq(_say(rig, "/bans"), ["moderation.bans", "moderation.ban_line.perm"], "it is listed")
	assert_eq(_say(rig, "/unban someone"), ["moderation.err.not_listed"], "a name not on the list")
	assert_eq(_say(rig, "/unban %s" % handle), ["moderation.done.unban"], "lifted")
	assert_eq(_prove(rig["n"], 8, rig["keys"][5]), "", "and the key joins again")
	assert_eq(_say(rig, "/bans"), ["moderation.no_bans"], "the list is empty")
	for i in chat.moderation.MAX_LEFT + 10:
		chat.moderation.note_left("p%d" % i)
	assert_eq(chat.moderation._left.size(), chat.moderation.MAX_LEFT, "the memory of leavers is bounded")
	_free(rig)

func _test_mute() -> void:
	var rig := _rig()
	var chat: ChatSlice = rig["chat"]
	var mara: String = rig["ids"][5]
	var posted: Array = []
	var cb := func(_c: String, _s: String, text: String, _t: String) -> void: posted.append(text)
	GameBus.chat_posted.connect(cb)
	assert_eq(_say(rig, "/mute %s 1h spam" % _handle(rig, 5)), ["moderation.done.mute.minutes"], "muted")
	assert_eq(_say(rig, "hello", mara), ["moderation.muted.minutes"], "told once, with the time left")
	assert_eq(_say(rig, "/msg %s psst" % _handle(rig, 6), mara), [], "not again")
	assert_eq(posted, [], "neither the line nor the private message reached anyone")
	assert_eq(_say(rig, "/players", mara), ["chat.players"], "other commands still work")
	_say(rig, "hi", rig["ids"][6])
	assert_eq(posted, ["hi"], "and other players are heard")
	assert_eq(_say(rig, "/unmute %s" % _handle(rig, 5)), ["moderation.done.unmute"], "unmuted")
	_say(rig, "back", mara)
	assert_eq(posted, ["hi", "back"], "and heard again")
	_say(rig, "/mute %s 30m" % _handle(rig, 5))
	rig["t"][0] += 1799.0
	chat._buckets.clear()
	_say(rig, "early", mara)
	rig["t"][0] += 1.0
	_say(rig, "on time", mara)
	GameBus.chat_posted.disconnect(cb)
	assert_eq(posted, ["hi", "back", "on time"], "a mute ends on time")
	_free(rig)

func _test_client() -> void:
	var refused: Array = []
	var cb := func(key: String, args: Array) -> void: refused.append([key, args])
	GameBus.join_refused.connect(cb)
	for packet: Dictionary in [{ "type": "key_refused", "reason": "banned", "left_s": 5400.0 }, { "type": "key_refused", "reason": "banned" },
			{ "type": "key_refused", "reason": "banned", "left_s": "soon" }, { "type": "kicked", "key": "moderation.kicked", "args": [] },
			{ "type": "kicked", "key": "no.such.key", "args": [{}] }]:
		var n := NetworkingSlice.new()
		add_child(n)
		n._role = NetworkingSlice.Role.CLIENT
		n._route_h2c(packet)
		assert_true(n._role != NetworkingSlice.Role.CLIENT, "%s ends the connection" % str(packet))
		n.free()
	GameBus.join_refused.disconnect(cb)
	assert_eq(refused.slice(0, 4), [["moderation.refused.banned.minutes", [90]], ["moderation.refused.banned.perm", []],
		["moderation.refused.banned.perm", []], ["moderation.kicked", []]], "each with its catalog line")
	assert_true(I18n.has_key(refused[4][0]) and refused[4][0] != "no.such.key", "an unknown one becomes the generic line")
