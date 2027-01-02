extends "res://src/tests/test_support.gd"
## Phase 345 — blocking players and letters to offline friends.

const FriendSlice := preload("res://src/social/friend_slice.gd")
const SocialSlice := preload("res://src/social/social_slice.gd")
const BlockRules := preload("res://src/social/block_rules.gd")
const TextSanitize := preload("res://src/core/text_sanitize.gd")
const TradeSliceScript := preload("res://src/trade/trade_slice.gd")
const ChatSliceScript := preload("res://src/chat/chat_slice.gd")
const RecordSanitize := preload("res://src/persistence/record_sanitize.gd")
const PlayerRegistryScript := preload("res://src/persistence/player_registry.gd")
const PersistenceSliceScript := preload("res://src/persistence/persistence_slice.gd")
const FriendsWindow := preload("res://src/ui/friends_window.gd")
const I18n := preload("res://src/core/i18n.gd")

const NEW_KEYS := ["playermenu.block", "playermenu.unblock", "friends.tab_friends", "friends.tab_blocked",
	"friends.blocked_empty", "friends.block", "friends.unblock", "friends.write_letter", "social.blocked",
	"social.unblocked", "social.refused.unavailable", "social.refused.self", "social.refused.block_full",
	"social.refused.mailbox_full", "social.refused.sender_full", "social.refused.save", "social.letter.sent",
	"chat.letter_from"]

func register() -> void:
	_run_test("social: a block refuses requests, trades, whispers and chat, ends the friendship; unblock restores", _test_block)
	_run_test("social: the block list survives a save and load, is bounded and reaches only its owner", _test_block_persist)
	_run_test("social: a letter to an offline friend is stored, delivered once, and only friends may write", _test_letters)
	_run_test("social: mailbox bounds, time to live, blocks and mutes hold for letters", _test_letter_bounds)
	_run_test("social: an old record loads with no blocks and an empty mailbox; text is cleaned", _test_old_save)
	_run_test("social: the friends window has a Blocked tab and Write letter for an offline friend", _test_window)
	_run_test("social: every new key exists in en and pt_BR", _test_keys)


## A host: a registry over a fresh save dir with three online players (peers 2, 3, 4), the trade slice with its
## friends child bound to the records, and the chat slice.
func _social_rig(dir_name: String) -> Dictionary:
	var dir := _fresh_region_dir(dir_name)
	var reg: Node = PlayerRegistryScript.new()
	add_child(reg)
	reg.set_local_player("player_host_1")
	var per: Node = PersistenceSliceScript.new()
	add_child(per)
	per.server_save_dir = dir
	var ids: Array = []
	for i in 3:
		var pid := str(reg.resolve_identity(2 + i))
		ids.append(pid)
		per.save_player(pid, reg.get_player_data(pid))
	var trade: Node = TradeSliceScript.new()
	add_child(trade)
	var f: Node = trade.friends
	f.bind_records(reg, per)
	f.handle_of = func(p: String) -> String: return str(reg.public_handle(p))
	f.name_of = func(p: String) -> String: return str(reg.public_handle(p))
	f.online_fn = func() -> Array: return reg.get_online_player_ids()
	f.party_of_peer = func(peer: int) -> String: return str(reg.get_player_id(peer))
	var clock := [0.0]
	f.now_fn = func() -> float:
		clock[0] += 5.0
		return clock[0]
	var unix := [1_000_000]
	f.social.unix_fn = func() -> int: return unix[0]
	var chat: Node = ChatSliceScript.new()
	chat.render_visuals = false
	chat.admins_path = "user://does_not_exist_admins.json"
	chat.player_registry = reg
	chat.social = f.social
	var tick := [0.0]
	chat.now_sec = func() -> float:
		tick[0] += 10.0
		return tick[0]
	add_child(chat)
	var posted: Array = []
	var said: Array = []
	var post_cb := func(channel: String, sender: String, text: String, target: String) -> void: posted.append([channel, sender, text, target])
	var said_cb := func(key: String, _args: Array, target: String) -> void: said.append([key, target])
	GameBus.chat_posted.connect(post_cb)
	GameBus.system_message.connect(said_cb)
	return { "dir": dir, "reg": reg, "per": per, "ids": ids, "trade": trade, "f": f, "chat": chat, "posted": posted,
			"said": said, "post_cb": post_cb, "said_cb": said_cb, "unix": unix }

func _free_social(rig: Dictionary) -> void:
	GameBus.chat_posted.disconnect(rig["post_cb"])
	GameBus.system_message.disconnect(rig["said_cb"])
	for k in ["chat", "trade", "per", "reg"]:
		(rig[k] as Node).free()
	_wipe_dir(str(rig["dir"]))

func _befriend(f: Node, a: String, b: String) -> void:
	f.answer(str(f.request(a, b)["id"]), b, true)

func _chat_targets(rig: Dictionary, channel: String) -> Array:
	return (rig["posted"] as Array).filter(func(p: Array) -> bool: return p[0] == channel).map(func(p: Array) -> String: return str(p[3]))

func _test_block() -> void:
	var rig := _social_rig("social345_block")
	var f: Node = rig["f"]
	var reg: Node = rig["reg"]
	var a := str(rig["ids"][0])
	var b := str(rig["ids"][1])
	var c := str(rig["ids"][2])
	_befriend(f, a, b)
	assert_true(f.are_friends(a, b), "friends before the block")
	assert_true(bool(f.social.set_block(a, "@peer:3", true)["success"]), "A blocks B")
	assert_false(f.are_friends(a, b), "the block ends the friendship")
	assert_eq(f.store.friends_of(b), [], "on both sides")
	assert_false((rig["said"] as Array).any(func(s: Array) -> bool: return s[1] == b), "B is told nothing")
	assert_eq(str(f.request(b, a)["reason"]), BlockRules.UNAVAILABLE, "B's friend request is refused with the neutral key")
	assert_eq(str(f.request(a, b)["reason"]), BlockRules.UNAVAILABLE, "and A's own, while the block stands")
	var t: Dictionary = rig["trade"].request_trade(b, a)
	assert_eq(str(t["reason"]), BlockRules.UNAVAILABLE, "B's trade request is refused with the neutral key")
	rig["posted"].clear()
	rig["said"].clear()
	rig["chat"].handle_intent("/msg %s hello" % reg.public_handle(a), b)
	assert_eq(rig["posted"], [], "B's whisper reaches nobody, not even as an echo")
	assert_eq(rig["said"], [[BlockRules.UNAVAILABLE, b]], "with the neutral key")
	rig["chat"].handle_intent("hello all", b)
	var heard := _chat_targets(rig, "chat")
	assert_false(heard.has(a) or heard.has(""), "B's plain chat is not sent to A's peer, nor broadcast")
	assert_true(heard.has(c) and heard.has(b), "everyone else still hears it")
	rig["posted"].clear()
	rig["chat"].handle_intent("hi", c)
	assert_eq(_chat_targets(rig, "chat"), [""], "a speaker nobody blocks is broadcast as before")
	# Unblocking restores all of it.
	assert_true(bool(f.social.set_block(a, reg.public_handle(b), false)["success"]), "A unblocks by handle")
	rig["posted"].clear()
	rig["chat"].handle_intent("again", b)
	assert_eq(_chat_targets(rig, "chat"), [""], "plain chat is broadcast again")
	rig["posted"].clear()
	rig["chat"].handle_intent("/msg %s hi" % reg.public_handle(a), b)
	assert_eq(_chat_targets(rig, "whisper"), [a], "the whisper arrives")
	assert_true(bool(rig["trade"].request_trade(b, a)["success"]), "trade may be asked")
	rig["trade"].reject_open_for(b)
	assert_true(bool(f.request(b, a)["success"]), "and a friend request")
	# A block ends the trade between the two, and nobody else's.
	assert_true(bool(rig["trade"].request_trade(b, c)["success"]), "B asks C")
	assert_true(bool(rig["trade"].request_trade(c, a)["success"]), "while C asks A")
	f.social.set_block(a, "@peer:4", true)
	assert_true(rig["trade"].request_for(a).is_empty(), "the blocked player's request to A goes")
	assert_eq(rig["trade"].request_for(c).get("parties", []), [b, c], "B's request to C stays")
	rig["trade"].reject_open_for(c)
	f.social.set_block(a, reg.public_handle(c), false)
	# A pending request and trade go when the block lands.
	rig["trade"].request_trade(c, a)
	f.request(c, a)
	f.social.set_block(a, "@peer:4", true)
	assert_eq(f.request_for(a).get("from", ""), b, "only the unblocked player's request still waits")
	assert_eq(rig["trade"]._trades.values().filter(func(x: Dictionary) -> bool: return c in x["parties"] and x["state"] != "rejected").size(), 0, "C's trade request is gone")
	assert_eq(str(f.social.set_block(a, "@peer:2", true)["reason"]), "social.refused.self", "nobody blocks themself")
	_free_social(rig)

func _test_block_persist() -> void:
	var rig := _social_rig("social345_persist")
	var f: Node = rig["f"]
	var a := str(rig["ids"][0])
	var b := str(rig["ids"][1])
	var sent: Array = []
	var cb := func(to: String, rows: Array) -> void: sent.append([to, rows])
	GameBus.blocked_list_notify.connect(cb)
	f.social.set_block(a, "@peer:3", true)
	GameBus.blocked_list_notify.disconnect(cb)
	assert_eq(sent.size(), 1, "one list goes out")
	assert_eq(str(sent[0][0]), a, "to its owner alone")
	assert_eq(str(sent[0][1][0]["handle"]), str(rig["reg"].public_handle(b)), "naming the blocked player by handle")
	var disk: Dictionary = RecordSanitize.migrate_record(rig["per"].load_player(a))
	assert_eq(disk["blocked"], [b], "the list is on disk")
	var reg2: Node = PlayerRegistryScript.new()
	add_child(reg2)
	reg2.apply_player_data(a, rig["per"].load_player(a))
	assert_eq(reg2.get_player_data(a)["blocked"], [b], "and survives a load and the next save")
	reg2.free()
	var many: Array = []
	for i in RecordSanitize.MAX_BLOCKED + 5:
		many.append("p_%d" % i)
	f.store.write_fields({ a: { "blocked": many } })
	assert_eq(f.store.blocked_of(a).size(), RecordSanitize.MAX_BLOCKED, "the list is bounded on write")
	assert_eq(str(f.social.set_block(a, "@peer:4", true)["reason"]), "social.refused.block_full", "a full list refuses")
	_free_social(rig)

func _test_letters() -> void:
	var rig := _social_rig("social345_letters")
	var f: Node = rig["f"]
	var reg: Node = rig["reg"]
	var a := str(rig["ids"][0])
	var b := str(rig["ids"][1])
	var c := str(rig["ids"][2])
	_befriend(f, a, b)
	var handle_a := str(reg.public_handle(a))
	reg.unbind_peer(2)
	reg.unbind_peer(4)
	f.note_presence(a, false)
	rig["said"].clear()
	rig["chat"].handle_intent("/msg %s see you at the ford" % handle_a, b)
	assert_eq(rig["said"], [["social.letter.sent", b]], "the sender is told it was left")
	assert_eq(RecordSanitize.migrate_record(rig["per"].load_player(a))["letters"].size(), 1, "stored on disk")
	assert_eq(_chat_targets(rig, "whisper"), [], "nothing is sent now")
	rig["said"].clear()
	rig["chat"].handle_intent("/msg %s psst" % reg.public_handle(c), b)
	assert_eq(rig["said"], [["chat.no_player", b]], "an offline non-friend is nobody: no letter")
	assert_eq(f.social.send_letter(c, a, "psst"), BlockRules.UNAVAILABLE, "and the host refuses a non-friend's letter")
	var got: Array = []
	var cb := func(to: String, rows: Array) -> void: got.append([to, rows])
	GameBus.letters_notify.connect(cb)
	reg._peer_ids[2] = a
	f.note_presence(a, true)
	f.note_presence(a, true)
	GameBus.letters_notify.disconnect(cb)
	assert_eq(got.size(), 1, "delivered once")
	assert_eq(str(got[0][0]), a, "to the recipient alone")
	assert_eq(str(got[0][1][0]["text"]), "see you at the ford", "with the text")
	assert_eq(str(got[0][1][0]["name"]), str(reg.public_handle(b)), "and the sender's name")
	assert_eq(int(got[0][1][0]["at"]), 1_000_000, "and the send time")
	assert_eq(f.store.letters_of(a), [], "the mailbox is empty")
	var line := ChatSliceScript._format_line({ "channel": "letter", "sender": "Ana", "text": "[b]hi", "msg": { "at": 1_000_000 } })
	assert_true(line.contains("Ana") and line.contains(I18n.date_time(1_000_000)) and line.contains("[lb]b]hi"), "shown with sender and local time, markup inert")
	_free_social(rig)

func _test_letter_bounds() -> void:
	var rig := _social_rig("social345_bounds")
	var f: Node = rig["f"]
	var a := str(rig["ids"][0])
	var b := str(rig["ids"][1])
	_befriend(f, a, b)
	var r := BlockRules.rules()
	for i in int(r["maxPerSender"]):
		assert_eq(f.social.send_letter(b, a, "n%d" % i), "", "letter %d fits" % i)
	assert_eq(f.social.send_letter(b, a, "one more"), "social.refused.sender_full", "one sender's share is bounded")
	var box: Array = []
	for i in int(r["maxPerRecipient"]):
		box.append({ "from": "p_%d" % i, "name": "x", "text": "y", "at": rig["unix"][0] })
	f.store.write_fields({ a: { "letters": box } })
	assert_eq(f.social.send_letter(b, a, "late"), "social.refused.mailbox_full", "a full mailbox refuses")
	rig["unix"][0] += int(r["ttlSeconds"])
	assert_eq(f.social.send_letter(b, a, "fresh"), "", "expired letters make room")
	assert_eq(f.store.letters_of(a).size(), 1, "and are dropped")
	assert_eq(f.social.send_letter(b, a, "x".repeat(400)), "", "a long letter is accepted")
	assert_eq(str(f.store.letters_of(a)[1]["text"]).length(), int(r["maxLength"]), "cut to the bound")
	# A sender the recipient has since blocked: the waiting letters are dropped.
	f.social.set_block(a, "@peer:3", true)
	var got: Array = []
	var cb := func(_to: String, rows: Array) -> void: got.append(rows)
	GameBus.letters_notify.connect(cb)
	f.social.deliver(a)
	GameBus.letters_notify.disconnect(cb)
	assert_eq(got, [], "nothing is delivered")
	assert_eq(f.store.letters_of(a), [], "and the box is emptied")
	assert_eq(f.social.send_letter(b, a, "again"), BlockRules.UNAVAILABLE, "a blocked sender cannot write")
	# A muted player cannot write one either.
	var c := str(rig["ids"][2])
	_befriend(f, a, c)
	var handle_a := str(rig["reg"].public_handle(a))
	rig["reg"].unbind_peer(2)
	var mutes: Dictionary = rig["chat"].moderation.store.mutes()
	rig["chat"].moderation.store.put(mutes, rig["chat"].moderation._identity_of(c), { "until": rig["chat"].moderation.store.now() + 600, "name": "c", "reason": "", "by": "test" }, 10)
	rig["chat"].handle_intent("/msg %s get round it" % handle_a, c)
	assert_eq(f.store.letters_of(a), [], "a muted player's letter is not stored")
	_free_social(rig)

func _test_old_save() -> void:
	var m := RecordSanitize.migrate_record({ "record_version": 2, "player_id": "p_old", "friends": ["a"] })
	assert_eq([m["blocked"], m["letters"]], [[], []], "a version-2 record loads with no blocks and no letters")
	assert_eq(RecordSanitize.sanitize_letters([{ "from": "bad id!", "text": "x", "at": 1 }, { "from": "a", "text": "", "at": 1 },
			{ "from": "a", "text": "ok", "at": INF }, 7]), [], "junk letters are dropped")
	var dirty := "a" + String.chr(0x202E) + "b" + String.chr(7) + String.chr(0x2066) + "c"
	assert_eq(TextSanitize.clean(dirty), "abc", "control and bidi-override characters are removed")

func _test_window() -> void:
	var w := FriendsWindow.new()
	add_child(w)
	w.setup(null)
	w._on_synced([{ "handle": "h1", "name": "Ana", "online": false, "last_seen": 0.0 }])
	var buttons := func() -> Array:
		return w.find_children("*", "Button", true, false).filter(func(b: Node) -> bool: return (b as Button).visible).map(func(b: Node) -> String: return (b as Button).text)
	assert_true(buttons.call().has(I18n.t("friends.write_letter")), "an offline friend has Write letter")
	assert_true(buttons.call().has(I18n.t("friends.block")), "and Block")
	w._on_blocked([{ "handle": "h2", "name": "Bia", "peer": 0 }])
	w.show_tab("blocked")
	assert_eq(w.blocked_rows().size(), 1, "the Blocked tab lists the blocked")
	assert_true(buttons.call().has(I18n.t("friends.unblock")), "with Unblock")
	w.free()

func _test_keys() -> void:
	var cats: Dictionary = I18n.parse_csv("res://locale/ui.csv")["catalog"]
	for k in NEW_KEYS:
		for loc in ["en", "pt_BR"]:
			assert_true(str((cats[loc] as Dictionary).get(k, "")) != "", "%s has a %s string" % [k, loc])
