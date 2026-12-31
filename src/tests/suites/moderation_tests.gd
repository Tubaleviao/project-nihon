extends "res://src/tests/test_support.gd"
## Phase 344 — moderation: the duration grammar, the ban and mute lists on disk, who may be acted on, a banned key at the
## join, and a muted player's chat.

const Rules := preload("res://src/admin/moderation_rules.gd")
const Store := preload("res://src/admin/moderation_store.gd")
const I18n := preload("res://src/core/i18n.gd")
const JoinAuth := preload("res://src/networking/join_auth.gd")
const PlayerKey := preload("res://src/networking/player_key.gd")
const BackupStore := preload("res://src/persistence/backup_store.gd")
const SaveTxn := preload("res://src/persistence/save_txn.gd")

const DIR := "user://test_moderation_344/"
const T0 := 1800000000

func register() -> void:
	_run_test("moderation: every duration form parses, an unknown unit and one past the maximum do not", _test_durations)
	_run_test("moderation: an entry holds until the second it ends, a permanent one always", _test_boundary)
	_run_test("moderation: the commands are the fabric's, for admins only in /help, in both catalogs", _test_table)
	_run_test("moderation: a non-admin is refused and nothing changes", _test_non_admin)
	_run_test("moderation: an admin, another admin's other character and oneself cannot be acted on", _test_protected)
	_run_test("moderation: a ban survives a save and load, an ended one is dropped, a broken file is kept aside", _test_save_load)
	_run_test("moderation: the lists and the audit log never pass their bounds", _test_bounds)
	_run_test("moderation: a failed write is told to the admin and the ban still holds", _test_failed_write)
	_run_test("moderation: a banned key is refused at the challenge and nothing it sends is read", _test_banned_join)
	_run_test("moderation: a ban on an account with no key holds when a key presents its old id", _test_legacy_ban)
	_run_test("moderation: a kick tells the player why, stops reading them and does not keep them out", _test_kick)
	_run_test("moderation: a muted player's chat and /msg reach nobody, told once, until /unmute or the end", _test_mute)
	_run_test("moderation: a player who left is found by handle, with no created name or no character left", _test_away_by_handle)
	_run_test("moderation: a name that is the start of another's never hits the wrong player", _test_name_overlap)
	_run_test("moderation: a mute is listed, and lifted by any character of the player", _test_lift_by_character)
	_run_test("moderation: a banned key gets one signature check a connection and a minute", _test_banned_proof_once)
	_run_test("moderation (#1058): a removed connection leaves the join deadline", _test_removed_leaves_gate)
	_run_test("moderation (#1058): /players shows every code whole, in pages", _test_players_pages)
	_run_test("moderation (#1058): a ban list read late removes who got in", _test_late_read)
	_run_test("moderation: restoring a backup keeps the live bans", _test_restore_keeps_bans)
	_run_test("moderation: a bad list file is never lost", _test_bad_files_never_lost)
	_run_test("moderation: entries dropped from the file are logged and kept in a copy", _test_dropped_entries_kept)
	_run_test("moderation: the client words the time left in its own locale", _test_time_left)

# ── fixtures ─────────────────────────────────────────────────────────────

## A host with the admin `player_host_1`, a networking slice on a memory wire and two keyed players, peers 5 and 6.
func _rig(dir: String = "") -> Dictionary:
	var rig := _chat_rig()
	var chat: ChatSlice = rig["chat"]
	var reg: PlayerRegistry = rig["reg"]
	reg.is_authoritative = true
	var store := {}
	reg.set_record_loader(func(pid: String) -> Dictionary: return (store.get(pid, {}) as Dictionary).duplicate(true))
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.HOST
	n.player_registry = reg
	var wire := MemoryTransport.new([5, 6, 7, 8, 9])
	n.set_transport(wire)
	chat.networking = n
	n._m2.ban_check = chat.moderation.ban_of
	var clock := [T0]
	chat.moderation.store.now_unix = func() -> int: return clock[0]
	chat.moderation.store.dir_source = func() -> String: return dir
	var ticks := [0.0]
	chat.now_sec = func() -> float:
		ticks[0] += 10.0   # no line is held back by the chat rate limit
		return ticks[0]
	rig.merge({ "net": n, "wire": wire, "clock": clock, "store": store })
	for peer in [5, 6]:
		rig["key%d" % peer] = _key_peer(n, peer)
		rig["p%d" % peer] = reg.resolve_identity(peer, "")
	return rig

func _free_rig(rig: Dictionary) -> void:
	rig["net"].player_registry = null
	rig["net"].free()
	rig["chat"].free()
	rig["reg"].free()

func _handle(rig: Dictionary, pid: String) -> String:
	return (rig["reg"] as PlayerRegistry).public_handle(pid)

## Run `text` as `speaker` ("" the admin); the keys of the lines said back.
func _say(rig: Dictionary, text: String, speaker: String = "") -> Array:
	var heard: Array = []
	var cb := func(key: String, _args: Array, _target: String) -> void: heard.append(key)
	GameBus.system_message.connect(cb)
	rig["chat"].handle_intent(text, speaker)
	GameBus.system_message.disconnect(cb)
	return heard

func _sent(rig: Dictionary, peer: int, type: String) -> Array:
	return (rig["wire"] as MemoryTransport).outbox.filter(func(m: Dictionary) -> bool:
		return int(m["peer_id"]) == peer and str(m["payload"].get("type", "")) == type).map(func(m: Dictionary) -> Dictionary: return m["payload"])

## Peer `peer`'s player leaves; its record goes to the rig's store, as a save would.
func _leave(rig: Dictionary, peer: int) -> void:
	var reg: PlayerRegistry = rig["reg"]
	var pid := reg.get_player_id(peer)
	if pid != "":
		rig["store"][pid] = reg.get_player_data(pid)
		reg.unbind_peer(peer)
		var inv: Node = reg._inventories.get(pid, null)
		reg._players.erase(pid)
		reg._inventories.erase(pid)
		if inv != null:
			reg.remove_child(inv)
			inv.free()
	rig["net"]._m1._on_peer_disconnected(peer)

func _clear_dir() -> void:
	for f in DirAccess.get_files_at(DIR):
		DirAccess.remove_absolute(DIR + f)
	DirAccess.remove_absolute(DIR)

# ── rules ────────────────────────────────────────────────────────────────

func _test_durations() -> void:
	for c in [["30m", 1800], ["12h", 43200], ["7d", 604800], ["1m", 60], ["7D", 604800], ["365d", 365 * 86400], ["perm", Rules.NO_END]]:
		var d := Rules.parse_duration(c[0])
		assert_true(bool(d["ok"]) and int(d["seconds"]) == int(c[1]), "%s is %d seconds" % c)
	for bad in ["", "30", "m", "7w", "30s", "0m", "-5m", "1.5h", "5 m", "+5m", "forever", "٣m", "9999999999999999999m"]:
		assert_eq(str(Rules.parse_duration(bad)["error"]), "badDuration", "'%s' is no duration" % bad)
	assert_eq(str(Rules.parse_duration("366d")["error"]), "longDuration", "a day past the maximum is refused as too long")
	assert_eq(str(Rules.parse_duration("999999999d")["error"]), "longDuration", "and so is a huge one")

func _test_boundary() -> void:
	var e := { "until": Rules.until_of(60, T0) }
	assert_true(Rules.active(e, T0) and Rules.active(e, T0 + 59), "active from the start to the last second")
	assert_false(Rules.active(e, T0 + 60), "over at its end")
	assert_false(Rules.active(e, T0 + 61), "and after it")
	assert_eq(Rules.left(e, T0 + 59), 1, "one second left")
	assert_eq(Rules.left(e, T0 + 99), 0, "none after")
	var forever := { "until": Rules.until_of(Rules.NO_END, T0) }
	assert_true(Rules.active(forever, T0 + 1000000000), "a permanent entry holds")
	assert_eq(Rules.left(forever, T0), Rules.NO_END, "with no end")
	assert_false(Rules.active({}, T0), "no entry, no ban")
	assert_eq(Rules.identity("ed25519:ab", "acc"), "ed25519:ab", "a keyed account is bound by its key")
	assert_eq(Rules.identity("", "acc"), "id:acc", "one with no key by its id")

func _test_table() -> void:
	var parsed := I18n.parse_csv(I18n.CATALOG_PATH)
	assert_eq(Rules.commands().size(), 7, "the spec's six commands and /mutes")
	for cmd: String in Rules.commands():
		assert_true(ChatCommands.is_admin_command(cmd), "/%s is an admin command" % cmd)
		var usage: String = ChatCommands.USAGE[cmd]
		assert_eq(usage, str(GameData.WORLD_SYSTEMS["Moderation"].commands[cmd]["usage"]), "with the fabric's usage line")
		assert_true(ChatCommands.help_lines(true).has(usage) and not ChatCommands.help_lines(false).has(usage), "listed for admins only")
	var keys: Array = (GameData.WORLD_SYSTEMS["Moderation"].messages as Dictionary).values()
	keys.append_array(Rules.commands().map(func(c: Variant) -> String: return "chat.usage." + str(c)))
	keys.append_array(["moderation.time.permanent", "moderation.time.days", "moderation.time.hours", "moderation.time.minutes"])
	for key: String in keys:
		for loc in ["en", "pt_BR"]:
			assert_true(str((parsed["catalog"][loc] as Dictionary).get(key, "")) != "", "%s exists in %s" % [key, loc])

# ── who may do what ──────────────────────────────────────────────────────

func _test_non_admin() -> void:
	var rig := _rig()
	var target := _handle(rig, rig["p6"])
	for line in ["/kick %s", "/ban %s 1h", "/mute %s 1h", "/unban %s", "/unmute %s", "/bans %s", "/mutes %s"]:
		assert_eq(_say(rig, line % target, rig["p5"]), ["chat.admin_only"], "%s is for admins" % line)
	var store: Store = rig["chat"].moderation.store
	assert_true(store.bans().is_empty() and store.mutes().is_empty() and store.log_lines().is_empty(), "nothing is banned, muted or logged")
	assert_eq(_sent(rig, 6, "removed"), [], "and nobody is removed")
	assert_true(rig["net"]._m2.join_auth.is_keyed(6), "the target is still on")
	_free_rig(rig)

func _test_protected() -> void:
	var rig := _rig()
	var chat: ChatSlice = rig["chat"]
	var reg: PlayerRegistry = rig["reg"]
	chat._admins[rig["p6"]] = true
	for cmd in ["ban %s 1h", "mute %s 1h", "kick %s"]:
		assert_eq(_say(rig, "/" + cmd % _handle(rig, rig["p6"])), [Rules.key("admin")], "/%s: another admin is refused" % cmd)
		assert_eq(_say(rig, "/" + cmd % _handle(rig, rig["p6"]), rig["p6"]), [Rules.key("self")], "/%s: oneself is refused" % cmd)
		assert_eq(_say(rig, "/" + cmd % _handle(rig, reg.local_player_id)), [Rules.key("self")], "/%s: so is the host's own player" % cmd)
	# An admin id that is another character of the target's account protects the account.
	chat._admins.clear()
	var made: Dictionary = reg.accounts.create_character(reg.accounts.account_of(rig["p6"]))
	assert_true(str(made.get("id", "")) != "", "a second character")
	chat._admins[str(made["id"])] = true
	assert_eq(_say(rig, "/ban %s perm" % _handle(rig, rig["p6"])), [Rules.key("admin")], "an admin's other character is refused")
	var store: Store = chat.moderation.store
	assert_true(store.bans().is_empty() and store.mutes().is_empty() and store.log_lines().is_empty(), "nothing changed")
	assert_eq(_say(rig, "/ban"), ["chat.usage.ban"], "no name: the usage")
	assert_eq(_say(rig, "/ban nobody 1h"), ["chat.no_player"], "an unknown name")
	assert_eq(_say(rig, "/ban %s" % _handle(rig, rig["p5"])), [Rules.key("badDuration")], "no duration")
	assert_eq(_say(rig, "/ban %s 9999d" % _handle(rig, rig["p5"])), [Rules.key("longDuration")], "too long a one")
	assert_true(store.bans().is_empty(), "and still nothing")
	_free_rig(rig)

# ── the save ─────────────────────────────────────────────────────────────

func _test_save_load() -> void:
	_clear_dir()
	var rig := _rig(DIR)
	var fp5 := str(rig["key5"]["fingerprint"])
	var fp6 := str(rig["key6"]["fingerprint"])
	assert_true(_say(rig, "/ban %s 1h spam and more" % _handle(rig, rig["p5"])).has(Rules.key("didBan")), "banned for an hour")
	assert_true(_say(rig, "/ban %s perm" % _handle(rig, rig["p6"])).has(Rules.key("didBan")), "banned for good")
	var fresh := Store.new()
	var clock := [T0 + 10]
	fresh.dir_source = func() -> String: return DIR
	fresh.now_unix = func() -> int: return clock[0]
	assert_eq(fresh.bans().size(), 2, "both bans load")
	assert_eq(int(fresh.bans()[fp5]["until"]), T0 + 3600, "with their end")
	assert_eq(str(fresh.bans()[fp5]["reason"]), "spam and more", "and reason")
	var late := Store.new()
	late.dir_source = func() -> String: return DIR
	late.now_unix = func() -> int: return T0 + 3600
	assert_eq(late.bans().keys(), [fp6], "the ended ban is dropped on load, the permanent one stays")
	var lines := fresh.log_lines()
	assert_eq(lines.size(), 2, "two actions in the audit log")
	var rec: Dictionary = JSON.parse_string(lines[0])
	assert_eq([rec["action"], rec["target"], int(rec["duration"]), rec["reason"]], ["ban", fp5, 3600, "spam and more"], "who, how long and why")
	assert_true(str(rec["time"]).ends_with("Z") and str(rec["actor"]) == "id:player_host_1", "when and by whom")
	assert_eq(int(JSON.parse_string(lines[1])["duration"]), Rules.NO_END, "a permanent ban is logged as one")
	# A file that cannot be read is moved aside, not overwritten.
	SaveTxn.write_bytes(DIR + Store.FILE, "{ broken".to_utf8_buffer())
	var was_quiet := Diag.quiet
	Diag.quiet = true
	var broken := Store.new()
	broken.dir_source = func() -> String: return DIR
	assert_true(broken.bans().is_empty(), "no ban is read from a broken file")
	Diag.quiet = was_quiet
	assert_true(FileAccess.file_exists(DIR + Store.FILE + Store.BROKEN_EXT) and not FileAccess.file_exists(DIR + Store.FILE), "and it is kept aside")
	# Hand-edited junk is dropped entry by entry.
	var junk := { fp5: { "until": "soon" }, "not a key": { "until": 0 }, fp6: { "until": 0, "name": 7 }, "id:": { "until": 0 }, "x": 3 }
	assert_eq(Rules.clean_entries(junk, T0, 10).keys(), [fp6], "only the sound entry is kept")
	assert_eq(Rules.clean_entries([1], T0, 10), {}, "a list of another shape is empty")
	_free_rig(rig)
	_clear_dir()

func _test_bounds() -> void:
	var rig := _rig()
	var store: Store = rig["chat"].moderation.store
	var res: Resource = GameData.WORLD_SYSTEMS["Moderation"]
	var saved: Dictionary = (res.get("bounds") as Dictionary).duplicate()
	var small := saved.duplicate()
	small.merge({ "maxBans": 2, "maxMutes": 1, "maxLogLines": 3, "maxListed": 1 }, true)
	res.set("bounds", small)
	for i in 2:
		store.put(store.bans(), "id:old_%d" % i, { "name": "Old%d" % i, "handle": "p_old%d" % i, "until": T0 + 100 + i, "reason": "" }, 2)
	var who := _handle(rig, rig["p5"])
	assert_eq(_say(rig, "/ban %s 1h" % who), [Rules.key("full")], "a full list refuses another ban")
	assert_eq(store.bans().size(), 2, "and drops none to make room")
	assert_eq(_sent(rig, 5, "removed"), [], "nor removes the player")
	assert_eq(_say(rig, "/bans"), [Rules.key("listLine"), Rules.key("listMore")], "/bans answers with its bound and names the next page")
	assert_eq(_say(rig, "/bans 2"), [Rules.key("listLine")], "the last page names no next one")
	assert_eq([_say(rig, "/bans 99").size(), _say(rig, "/bans x").size()], [1, 2], "a page past the end is the last, a word the first")
	assert_true(int(saved["maxListed"]) + 1 <= ChatSlice.VISIBLE_LINES, "a page and its last line fit the chat box")
	rig["clock"][0] = T0 + 100   # the first old ban ends
	assert_true(_say(rig, "/mute %s 1h" % who).has(Rules.key("didMute")), "one mute fits")
	assert_eq(_say(rig, "/mute %s 1h" % _handle(rig, rig["p6"])), [Rules.key("full")], "a second does not")
	assert_true(_say(rig, "/ban %s 1h" % who).has(Rules.key("didBan")), "an ended ban makes room")
	assert_eq(store.bans().size(), 2, "still two")
	for i in 5:
		_say(rig, "/mute %s %dm" % [who, i + 1])
	assert_eq(store.mutes().size(), 1, "muting again replaces the mute")
	var log := store.log_lines()
	assert_eq(log.size(), 3, "the log keeps its bound")
	assert_eq(int(JSON.parse_string(log[2])["duration"]), 300, "the newest line is the last action")
	res.set("bounds", saved)
	_free_rig(rig)

func _test_failed_write() -> void:
	_clear_dir()
	var rig := _rig(DIR)
	var store: Store = rig["chat"].moderation.store
	store.fault = func(step: String) -> bool: return step == "store"
	var was_quiet := Diag.quiet
	Diag.quiet = true
	var heard := _say(rig, "/ban %s 1h" % _handle(rig, rig["p5"]))
	Diag.quiet = was_quiet
	assert_true(heard.has(Rules.key("notSaved")), "the admin hears it was not saved")
	assert_true(rig["chat"].moderation.ban_of(str(rig["key5"]["fingerprint"])) > 0, "the ban holds all the same")
	_free_rig(rig)
	_clear_dir()

# ── the join ─────────────────────────────────────────────────────────────

func _test_banned_join() -> void:
	var rig := _rig()
	var n: Node = rig["net"]
	var reg: PlayerRegistry = rig["reg"]
	var key: Dictionary = rig["key5"]
	var handle := _handle(rig, rig["p5"])
	assert_true(_say(rig, "/ban %s 1h rude" % handle).has(Rules.key("didBan")), "banned")
	var told := _sent(rig, 5, "removed")
	assert_eq(told.size(), 1, "the player is told")
	assert_eq(str(told[0]["key"]), Rules.key("banned"), "that they are banned")
	assert_eq(_sent(rig, 6, "removed"), [], "nobody else is")
	var chats: Array = []
	var cb := func(_c: String, _s: String, text: String, _t: String) -> void: chats.append(text)
	GameBus.chat_posted.connect(cb)
	var intents: Array = []
	var on_intent := func(text: String, _p: String) -> void: intents.append(text)
	GameBus.chat_intent.connect(on_intent)
	n._m2._route_c2h(5, { "type": "chat_intent", "text": "last word" })
	assert_eq(intents, [], "nothing more is read from the connection being dropped")
	_leave(rig, 5)
	# The same key on a new connection: refused at the proof, and every intent after it is dropped.
	_key_peer(n, 7, key)
	assert_false(n._m2.join_auth.is_keyed(7), "the banned key is not accepted")
	assert_eq(reg.accounts.key_of_peer(7), "", "and reaches no account")
	var refused := _sent(rig, 7, "key_refused")
	assert_eq(refused.size(), 1, "it is answered")
	assert_eq([refused[0]["reason"], int(refused[0]["left_s"])], ["banned", 3600], "with the ban and the time left")
	assert_eq(JoinAuth.reason_key("banned"), "moderation.refused.banned", "which the client words")
	var joins: Array = []
	var on_join := func(peer: int, _claim: String) -> void: joins.append(peer)
	GameBus.player_join_intent.connect(on_join)
	n._m2._route_c2h(7, { "type": "join_intent", "protocol": n._m3.ServerStatus.PROTOCOL_VERSION, "game_version": n._m3.ServerStatus.game_version() })
	n._m2._route_c2h(7, { "type": "chat_intent", "text": "hello" })
	assert_true(joins.is_empty() and intents.is_empty(), "no join and no chat of it is accepted")
	# Another name and another character of the same key do not help.
	reg._names[rig["p5"]] = "Somebody Else"
	_leave(rig, 7)
	_key_peer(n, 8, key)
	assert_false(n._m2.join_auth.is_keyed(8), "a renamed character of the key is refused too")
	# Many refusals do not lock out the address; another key from it joins.
	for i in JoinAuth.MAX_FAILS + 1:
		_leave(rig, 8)
		_key_peer(n, 8, key)
	_leave(rig, 8)
	_key_peer(n, 8)
	assert_true(n._m2.join_auth.is_keyed(8), "another key on the same machine is not refused")
	# The ban ends on time, and `/unban` ends one early.
	rig["clock"][0] = T0 + 3599
	_key_peer(n, 9, key)
	assert_false(n._m2.join_auth.is_keyed(9), "refused in the last second")
	_leave(rig, 9)
	assert_eq(_say(rig, "/unban nobody"), [Rules.key("notBanned")], "no such ban")
	assert_eq(_say(rig, "/unban %s" % handle), [Rules.key("didUnban")], "lifted by handle, though the player is away")
	_key_peer(n, 9, key)
	assert_true(n._m2.join_auth.is_keyed(9), "the key joins again")
	assert_eq(reg.resolve_identity(9, ""), str(rig["p5"]), "as the same player")
	GameBus.player_join_intent.disconnect(on_join)
	GameBus.chat_intent.disconnect(on_intent)
	GameBus.chat_posted.disconnect(cb)
	_free_rig(rig)

func _test_legacy_ban() -> void:
	var rig := _rig()
	var n: Node = rig["net"]
	var reg: PlayerRegistry = rig["reg"]
	var old := reg.resolve_identity(7, "")   # no key: an account from before Phase 228
	assert_eq(reg.roster.key_of(old), "", "an account with no key")
	assert_true(_say(rig, "/ban %s perm" % _handle(rig, old)).has(Rules.key("didBan")), "banned by its id")
	assert_eq(rig["chat"].moderation.store.bans().keys(), ["id:" + old], "which is what the entry binds")
	_leave(rig, 7)
	_key_peer(n, 8, {}, old)
	assert_false(n._m2.join_auth.is_keyed(8), "a key presenting the old id is refused")
	assert_eq(reg.roster.key_of(old), "", "and is not bound to it")
	assert_eq(int(_sent(rig, 8, "key_refused")[0]["left_s"]), Rules.NO_END, "for good")
	_key_peer(n, 9)
	assert_true(n._m2.join_auth.is_keyed(9), "a key without that id joins")
	_free_rig(rig)

func _test_kick() -> void:
	var rig := _rig()
	var n: Node = rig["net"]
	assert_eq(_say(rig, "/kick %s mind the rules" % _handle(rig, rig["p5"])), [Rules.key("didKick")], "kicked")
	var told: Dictionary = _sent(rig, 5, "removed")[0]
	assert_eq([told["key"], told["args"]], [Rules.key("kickedReason"), ["mind the rules"]], "the client is told why")
	assert_false(n._m2.join_auth.is_keyed(5), "its key is free")
	_leave(rig, 5)
	assert_true(n._m2._removed.is_empty(), "nothing is remembered of a closed connection")
	_key_peer(n, 7, rig["key5"])
	assert_true(n._m2.join_auth.is_keyed(7), "a kick keeps nobody out")
	var log: PackedStringArray = rig["chat"].moderation.store.log_lines()
	assert_eq(str(JSON.parse_string(log[0])["action"]), "kick", "and is in the audit log")
	# The client's side of it.
	var client := NetworkingSlice.new()
	add_child(client)   # leaving detaches it from the tree's multiplayer
	client._role = NetworkingSlice.Role.CLIENT
	var reasons: Array = []
	var cb := func(key: String, args: Array) -> void: reasons.append([key, args])
	GameBus.join_refused.connect(cb)
	var was_quiet := Diag.quiet
	Diag.quiet = true
	client._m3._route_h2c({ "type": "removed", "key": Rules.key("banned"), "args": [Rules.time_arg(5400)] })
	client._role = NetworkingSlice.Role.CLIENT
	client._m3._route_h2c({ "type": "key_refused", "reason": "banned", "left_s": 7200.0 })
	client._role = NetworkingSlice.Role.CLIENT
	client._m3._route_h2c({ "type": "key_refused", "reason": "banned", "left_s": "x" })
	client._role = NetworkingSlice.Role.CLIENT
	client._m3._route_h2c({ "type": "removed", "key": "no.such.key", "args": [{}] })
	Diag.quiet = was_quiet
	GameBus.join_refused.disconnect(cb)
	assert_eq(reasons.slice(0, 3), [[Rules.key("banned"), ["1 h 30 min"]], [Rules.key("banned"), ["2 h 0 min"]], [Rules.key("banned"), ["no end"]]],
		"the time left is worded, and a malformed one reads as no end")
	assert_eq(str(reasons[3][0]), I18n.UNKNOWN_KEY, "an unknown key becomes the generic line")
	client.free()
	_free_rig(rig)

# ── mute ─────────────────────────────────────────────────────────────────

func _test_mute() -> void:
	var rig := _rig()
	var posted: Array = []
	var cb := func(_c: String, _s: String, text: String, _t: String) -> void: posted.append(text)
	GameBus.chat_posted.connect(cb)
	var p5: String = rig["p5"]
	var whisper := "/msg %s psst" % _handle(rig, rig["p6"])
	var heard := _say(rig, "/mute %s 1h shouting" % _handle(rig, p5))
	assert_eq(heard, [Rules.key("didMute"), Rules.key("muted")], "the admin and the muted player are told")
	assert_eq(_say(rig, "hello", p5), [], "a plain line is dropped, and not told again")
	assert_eq(_say(rig, whisper, p5), [], "so is a private one")
	assert_eq(_say(rig, whisper.replace("/msg", "/MSG"), p5), [], "however it is typed")
	assert_eq(posted, [], "nobody hears either")
	assert_eq(_say(rig, "/players", p5), ["chat.players"], "other commands still answer")
	_say(rig, "good day", rig["p6"])
	assert_eq(posted, ["good day"], "another player is heard")
	posted.clear()
	rig["chat"]._on_player_joined(5, p5, true)
	assert_eq(_say(rig, "back", p5), [Rules.key("muted")], "told once more after coming back")
	assert_eq(posted, [], "and still not heard")
	assert_eq(_say(rig, "/unmute nobody"), [Rules.key("notMuted")], "no such mute")
	assert_eq(_say(rig, "/unmute %s" % _handle(rig, p5)), [Rules.key("didUnmute"), Rules.key("unmuted")], "/unmute tells both")
	_say(rig, "sorry", p5)
	_say(rig, whisper, p5)
	assert_eq(posted, ["sorry", "psst", "psst"], "both kinds of line pass again")
	posted.clear()
	_say(rig, "/mute %s 30m" % _handle(rig, p5))
	rig["clock"][0] = T0 + 1799
	_say(rig, "too early", p5)
	rig["clock"][0] = T0 + 1800
	_say(rig, "on time", p5)
	assert_eq(posted, ["on time"], "a mute ends on time")
	GameBus.chat_posted.disconnect(cb)
	_free_rig(rig)

# ── review of PR #1056 ───────────────────────────────────────────────────

func _test_away_by_handle() -> void:
	var rig := _rig()
	var reg: PlayerRegistry = rig["reg"]
	var bans: Dictionary = rig["chat"].moderation.store.bans()
	var h5 := _handle(rig, rig["p5"])
	assert_false(reg._names.has(rig["p5"]), "the player never made a character")
	_leave(rig, 5)
	assert_true(_say(rig, "/ban %s perm" % h5).has(Rules.key("didBan")), "banned by handle after leaving")
	assert_true(bans.has(str(rig["key5"]["fingerprint"])), "by the key")
	var h6 := _handle(rig, rig["p6"])
	_leave(rig, 6)
	reg.roster.remove_character(rig["p6"])
	assert_true(_say(rig, "/ban %s perm" % h6).has(Rules.key("didBan")), "so is one who deleted the character")
	assert_true(bans.has(str(rig["key6"]["fingerprint"])), "by the key too")
	_free_rig(rig)

func _test_name_overlap() -> void:
	var rig := _rig()
	var reg: PlayerRegistry = rig["reg"]
	var bans: Dictionary = rig["chat"].moderation.store.bans()
	reg._names[rig["p5"]] = "Max"
	reg._names[rig["p6"]] = "Max Perm"
	assert_eq(_say(rig, "/kick Max perm is rude"), [Rules.key("ambiguousPlayer")], "a kick that fits two players is refused")
	assert_true(_sent(rig, 5, "removed").is_empty() and _sent(rig, 6, "removed").is_empty(), "and removes neither")
	assert_eq(_say(rig, "/ban Max perm 1h"), [Rules.key("ambiguousPlayer")], "so is such a ban")
	assert_eq(_say(rig, "/ban Max Perm"), [Rules.key("didBan")], "'perm' after the shorter name is the duration")
	assert_eq(bans.keys(), [str(rig["key5"]["fingerprint"])], "of Max")
	assert_eq(int(bans.values()[0]["until"]), Rules.FOREVER, "for good")
	bans.clear()
	assert_eq(_say(rig, "/ban Max Perm 9999d"), [Rules.key("ambiguousPlayer")], "a too long duration is still one")
	reg._names[rig["p5"]] = "Bob"
	assert_eq(_say(rig, "/ban max perm 1h"), [Rules.key("didBan")], "two words name the one player they fit")
	assert_eq(bans.keys(), [str(rig["key6"]["fingerprint"])], "Max Perm")
	_free_rig(rig)

func _test_lift_by_character() -> void:
	var rig := _rig()
	var reg: PlayerRegistry = rig["reg"]
	var store: Store = rig["chat"].moderation.store
	assert_eq(_say(rig, "/mutes"), [Rules.key("mutesEmpty")], "nobody is muted")
	reg._names[rig["p5"]] = "Bob"
	reg._names[rig["p6"]] = "Eve"
	var account: String = reg.accounts.account_of(rig["p5"])
	var second := str(reg.accounts.create_character(account)["id"])
	reg._names[second] = "Rex"
	_say(rig, "/mute Bob 1h")
	_say(rig, "/mute Eve 1h")
	assert_eq(_say(rig, "/mutes"), [Rules.key("listLine"), Rules.key("listLine")], "/mutes lists them")
	# One more entry of Bob's account, from before its key was bound.
	store.mutes()["id:" + account] = (store.mutes()[str(rig["key5"]["fingerprint"])] as Dictionary).duplicate()
	assert_true(_say(rig, "/unmute Rex").has(Rules.key("didUnmute")), "lifted by the player's other character")
	assert_eq(store.mutes().keys(), [str(rig["key6"]["fingerprint"])], "with every entry of the account, and no other's")
	store.mutes().values()[0]["name"] = "Bob"
	_say(rig, "/mute Bob 1h")
	assert_eq(_say(rig, "/unmute Bob"), [Rules.key("ambiguous")], "a name two entries carry is refused")
	assert_eq(store.mutes().size(), 2, "and lifts neither")
	_free_rig(rig)

func _test_banned_proof_once() -> void:
	var rig := _rig()
	var n: Node = rig["net"]
	var key: Dictionary = rig["key5"]
	_say(rig, "/ban %s 1h" % _handle(rig, rig["p5"]))
	_leave(rig, 5)
	_key_peer(n, 7, key)
	var refusals: int = n._m2.join_auth.refusals_total
	var hello := { "type": "key_hello", "algorithm": "ed25519", "public_key": (key["public_key"] as PackedByteArray).hex_encode(),
		"protocol": n._m3.ServerStatus.PROTOCOL_VERSION, "game_version": n._m3.ServerStatus.game_version() }
	n._m2._route_c2h(7, hello)
	assert_eq(_sent(rig, 7, "key_challenge"), [], "the refused connection gets no second challenge")
	assert_eq(n._m2.join_auth.refusals_total, refusals, "and nothing more is checked for it")
	_leave(rig, 7)
	n._m2._route_c2h(7, hello)
	assert_eq(_sent(rig, 7, "key_refused").size(), 2, "a new connection with that peer id is read and answered")
	assert_eq(_sent(rig, 7, "key_challenge"), [], "with no challenge: its ban was just checked")
	assert_true(int(_sent(rig, 7, "key_refused")[1]["left_s"]) > 3500, "and told the time left")
	_leave(rig, 7)
	var ms := [Time.get_ticks_msec() + JoinAuth.FAIL_WINDOW_MSEC]
	n._m2.join_auth.now_msec = func() -> int: return ms[0]
	n._m2._route_c2h(7, hello)
	assert_eq(_sent(rig, 7, "key_challenge").size(), 1, "a minute later it may prove itself again")
	_leave(rig, 7)
	_key_peer(n, 8, key)
	_leave(rig, 8)
	_say(rig, "/unban %s" % _handle(rig, rig["p5"]))
	_key_peer(n, 8, key)
	assert_true(n._m2.join_auth.is_keyed(8), "and a lifted ban is forgotten at once")
	_free_rig(rig)

## #1058 — the join deadline must not cut a removed player's reason off.
func _test_removed_leaves_gate() -> void:
	var rig := _rig()
	var n: Node = rig["net"]
	for peer in [5, 7]:
		n._m2.gate.opened(peer)
	_say(rig, "/ban %s 1h" % _handle(rig, rig["p5"]))
	assert_false(n._m2.gate._waiting.has(5), "a removed player's connection is no longer held to the join deadline")
	_key_peer(n, 7, rig["key5"])
	assert_false(n._m2.gate._waiting.has(7), "nor is a banned one's")
	_free_rig(rig)

## #1058 — `/players` must show every code whole: the ambiguous-name refusals send the admin there.
func _test_players_pages() -> void:
	var rig := _rig()
	var reg: PlayerRegistry = rig["reg"]
	var ids: Array = [rig["p5"], rig["p6"]]
	for peer in range(20, 32):
		ids.append(reg.resolve_identity(peer, ""))
		reg._names[ids[-1]] = "Same Long Name %d" % peer
	var said: Array = []
	var cb := func(key: String, args: Array, _t: String) -> void: said.append([key, args])
	GameBus.system_message.connect(cb)
	rig["chat"].handle_intent("/players", "")
	var first := said.duplicate()
	rig["chat"].handle_intent("/players 2", "")
	GameBus.system_message.disconnect(cb)
	assert_true(first.size() <= ChatSlice.VISIBLE_LINES, "a page fits the chat box")
	assert_eq(first[-1], ["chat.players_more", [1, 2, "/players 2"]], "and names the next one")
	assert_eq(int(first[0][1][0]), 15, "the count is everyone's")
	assert_false(said.any(func(l: Array) -> bool: return l[1].any(func(a: Variant) -> bool: return str(a).length() > I18n.MAX_ARG_LEN)), "no argument is cut")
	var text := str(said)
	for id: String in ids:
		assert_true(text.contains(_handle(rig, id)), "%s's code is shown whole" % id.left(12))
	_free_rig(rig)

## #1058 — a list that could not be read when a banned player joined: they are removed once it is.
func _test_late_read() -> void:
	_clear_dir()
	var rig := _rig(DIR)
	var store: Store = rig["chat"].moderation.store
	assert_true(store.load_now(), "no file is a list that was read")
	_say(rig, "/ban %s 1h" % _handle(rig, rig["p5"]))
	_leave(rig, 5)
	# The host starts again with the file locked.
	var fresh := Store.new()
	fresh.now_unix = store.now_unix
	fresh.dir_source = store.dir_source
	fresh.fail_open = true
	fresh.on_late_read = rig["chat"].moderation._drop_banned
	rig["chat"].moderation.store = fresh
	var was_quiet := Diag.quiet
	Diag.quiet = true
	assert_false(fresh.load_now(), "the host knows at boot that it has no list")
	var n: Node = rig["net"]
	n._m2.join_auth.forget_bans()
	_key_peer(n, 7, rig["key5"])
	Diag.quiet = was_quiet
	assert_true(n._m2.join_auth.is_keyed(7), "meanwhile the banned key gets in")
	fresh.fail_open = false
	assert_true(fresh.load_now(), "the file opens")
	assert_eq(_sent(rig, 7, "removed").size(), 1, "and the banned player is removed")
	assert_false(n._m2.join_auth.is_keyed(7), "its connection is read no more")
	assert_eq(_sent(rig, 6, "removed"), [], "nobody else is")
	_free_rig(rig)
	_clear_dir()

func _test_restore_keeps_bans() -> void:
	var root := "user://test_moderation_restore_%d" % Time.get_ticks_usec()
	var save := root.path_join("save")
	var back := root.path_join("backups")
	DirAccess.make_dir_recursive_absolute(save)
	SaveTxn.write_bytes(save.path_join("world.json"), "{\"seed\":1}".to_utf8_buffer())
	SaveTxn.write_bytes(save.path_join(Store.FILE), "{\"bans\":{}}".to_utf8_buffer())
	assert_eq(BackupStore.snapshot(save, back, "20261220-100000"), OK, "a snapshot from before the ban")
	SaveTxn.write_bytes(save.path_join("world.json"), "{\"seed\":2}".to_utf8_buffer())
	SaveTxn.write_bytes(save.path_join(Store.FILE), "{\"bans\":{\"new\":1}}".to_utf8_buffer())
	assert_eq(BackupStore.restore(back, "20261220-100000", save, 100), OK, "restored")
	assert_eq(FileAccess.get_file_as_string(save.path_join("world.json")), "{\"seed\":1}", "the world goes back")
	assert_eq(FileAccess.get_file_as_string(save.path_join(Store.FILE)), "{\"bans\":{\"new\":1}}", "the bans do not")
	DirAccess.remove_absolute(save.path_join(Store.FILE))
	assert_eq(BackupStore.restore(back, "20261220-100000", save, 101), OK, "restored into a save with no lists")
	assert_eq(FileAccess.get_file_as_string(save.path_join(Store.FILE)), "{\"bans\":{}}", "which gets the snapshot's")
	SaveTxn.write_bytes(save.path_join(Store.FILE), "{\"bans\":{\"ne".to_utf8_buffer())
	assert_eq(BackupStore.restore(back, "20261220-100000", save, 102), OK, "restored over a list cut short by a crash")
	assert_eq(FileAccess.get_file_as_string(save.path_join(Store.FILE)), "{\"bans\":{}}", "the snapshot's sound list is used")
	assert_eq(FileAccess.get_file_as_string(BackupStore.ASIDE_FORMAT % [save, 102] + "/" + Store.FILE), "{\"bans\":{\"ne", "and the cut one is moved aside")
	assert_true(BackupStore.KEPT_ON_RESTORE.has(Store.FILE), "the kept file is the store's")
	BackupStore._remove_tree(root)

func _test_dropped_entries_kept() -> void:
	_clear_dir()
	DirAccess.make_dir_recursive_absolute(DIR)
	var ok := "ed25519:" + "a".repeat(64)
	var bad := "ed25519:" + "b".repeat(64)
	var ended := "ed25519:" + "c".repeat(64)
	var text := JSON.stringify({ "bans": { ok: { "until": 0 }, bad: { "until": "perm" }, ended: { "until": T0 - 1 } }, "mutes": {} })
	SaveTxn.write_bytes(DIR + Store.FILE, text.to_utf8_buffer())
	var store := Store.new()
	store.dir_source = func() -> String: return DIR
	store.now_unix = func() -> int: return T0
	var was_quiet := Diag.quiet
	Diag.quiet = true
	assert_eq(store.bans().keys(), [ok], "the sound entry is in force")
	Diag.quiet = was_quiet
	assert_true(store.save(), "the lists are written again")
	assert_eq(FileAccess.get_file_as_string(DIR + Store.FILE + Store.BROKEN_EXT), text, "the file with the mistyped entry is kept beside it")
	assert_eq(Rules.lost_entries({ ok: { "until": 0 }, ended: { "until": T0 - 1 } }, T0, 10), 0, "an ended entry is not a lost one")
	assert_eq(Rules.lost_entries({ ok: { "until": 0 }, bad: { "until": 0 } }, T0, 1), 1, "one past the bound is")
	assert_eq([Rules.lost_entries(null, T0, 10), Rules.lost_entries([1], T0, 10)], [0, 1], "a missing list is none, another shape is one")
	_clear_dir()

## An earlier kept copy is never written over, and a file that cannot be opened is neither replaced nor forgotten.
func _test_bad_files_never_lost() -> void:
	_clear_dir()
	DirAccess.make_dir_recursive_absolute(DIR)
	var path := DIR + Store.FILE
	var was_quiet := Diag.quiet
	Diag.quiet = true
	for text in ["{ first", "{ second", "{ second"]:
		SaveTxn.write_bytes(path, text.to_utf8_buffer())
		var s := Store.new()
		s.dir_source = func() -> String: return DIR
		assert_true(s.bans().is_empty(), "nothing is read from a broken file")
	assert_eq(FileAccess.get_file_as_string(path + Store.BROKEN_EXT), "{ first", "the first broken file is still there")
	assert_eq(FileAccess.get_file_as_string(path + Store.BROKEN_EXT + "-2"), "{ second", "the next one is beside it")
	assert_false(FileAccess.file_exists(path + Store.BROKEN_EXT + "-3"), "the same text is kept once")
	# A held file: its lists are read once it opens, with what was banned meanwhile.
	var filed := "ed25519:" + "a".repeat(64)
	var meanwhile := "ed25519:" + "b".repeat(64)
	var store := Store.new()
	store.now_unix = func() -> int: return T0
	store.dir_source = func() -> String: return DIR
	assert_true(store.bans().is_empty(), "no file yet")
	store._held = true
	store.put(store._bans, meanwhile, { "until": 0 }, 10)
	SaveTxn.write_bytes(path, JSON.stringify({ "bans": { filed: { "until": 0 } } }).to_utf8_buffer())
	assert_true(store.save(), "written once the file opens")
	var fresh := Store.new()
	fresh.dir_source = func() -> String: return DIR
	var ids := fresh.bans().keys()
	ids.sort()
	assert_eq(ids, [filed, meanwhile], "both the filed ban and the new one are kept")
	Diag.quiet = was_quiet
	_clear_dir()

func _test_time_left() -> void:
	assert_eq([I18n.time_left(1), I18n.time_left(61), I18n.time_left(3600), I18n.time_left(90000), I18n.time_left(-1)],
		["1 min", "2 min", "1 h 0 min", "1 d 1 h", "no end"], "minutes, hours and days, rounded up to the minute")
	assert_eq(I18n.render(I18n.msg(Rules.key("banned"), [Rules.time_arg(3600)])), "You are banned from this server. Time left: 1 h 0 min.", "in a message")
	var was := TranslationServer.get_locale()
	TranslationServer.set_locale("pt_BR")
	assert_eq(I18n.time_left(-1), "sem fim", "and in Portuguese")
	TranslationServer.set_locale(was)
