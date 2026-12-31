extends "res://src/tests/test_support.gd"
## Phase 336 — the friends list: kept across restarts, online at a glance, a whisper away.

const FriendSlice := preload("res://src/social/friend_slice.gd")
const FriendsWindow := preload("res://src/ui/friends_window.gd")
const RecordSanitize := preload("res://src/persistence/record_sanitize.gd")
const PlayerRegistryScript := preload("res://src/persistence/player_registry.gd")
const PersistenceSliceScript := preload("res://src/persistence/persistence_slice.gd")
const WindowShortcutsScript := preload("res://src/ui/window_shortcuts.gd")
const WindowDockScript := preload("res://src/ui/window_dock.gd")
const SaveTxnScript := preload("res://src/persistence/save_txn.gd")
const I18n := preload("res://src/core/i18n.gd")

const NEW_KEYS := ["friend.refused.not_friend", "friend.refused.rate", "friend.refused.save", "friend.removed_by",
	"friend.refused.full", "friends.empty", "friends.online", "friends.offline", "friends.last_seen", "friends.whisper", "friends.remove",
	"friends.remove_confirm", "friends.remove_yes", "friends.remove_no", "friends.came_online", "friends.went_offline",
	"win.friends", "dock.friends", "options.friend_toasts"]

func register() -> void:
	_run_test("friends list: an accepted friendship survives a save and load on both characters", _test_round_trip)
	_run_test("friends list: a record from before Phase 336 loads with no friends (schema migration)", _test_migration)
	_run_test("friends list: a failed second write leaves no one-sided friend (fault injected)", _test_two_sided_fault)
	_run_test("friends list: a one-sided record (a crash, a deleted character) is no friendship", _test_one_sided_ignored)
	_run_test("friends list: list_for marks online and offline friends, with a last-seen time", _test_list_for)
	_run_test("friends list: the sync reaches only the owner's peer (packet capture)", _test_sync_owner_only)
	_run_test("friends list: a friend's connect and disconnect resync the lists and notify", _test_presence)
	_run_test("friends list: unfriend removes both sides and tells the other", _test_unfriend)
	_run_test("friends list: unfriend of a non-friend or over the rate is refused with a key", _test_unfriend_refusals)
	_run_test("friends list: synced rows are sanitized and sorted online first", _test_sanitize_rows)
	_run_test("friends list (review): a full list is refused with its own key; a deleted friend is pruned", _test_full_and_pruned)
	_run_test("friends list (review): a rate-limited intent gets no reply; a stale players journal is settled", _test_review_guards)
	_run_test("friends window: online first, Whisper fills /msg, Remove asks first", _test_window)
	_run_test("friends window: it obeys open_window (one window) and opens with Alt+F and its dock box", _test_window_rules)
	_run_test("friends list: every new key exists in en and pt_BR", _test_keys)


# --- helpers ------------------------------------------------------------------------------------------------------

## A registry and a persistence slice over a fresh save dir; `ids` are minted online players (peers 2, 3, ...).
func _friend_records(dir_name: String, count: int) -> Dictionary:
	var dir := _fresh_region_dir(dir_name)
	var reg: Node = PlayerRegistryScript.new()
	add_child(reg)
	var per: Node = PersistenceSliceScript.new()
	add_child(per)
	per.server_save_dir = dir
	var ids: Array = []
	for i in count:
		var pid := str(reg.resolve_identity(2 + i))
		ids.append(pid)
		per.save_player(pid, reg.get_player_data(pid))
	var f: Node = FriendSlice.new()
	add_child(f)
	f.bind_records(reg, per)
	return { "dir": dir, "reg": reg, "per": per, "ids": ids, "f": f }

func _free_rig(rig: Dictionary) -> void:
	for k in ["f", "per", "reg"]:
		var n: Variant = rig.get(k, null)
		if n is Node and is_instance_valid(n):
			(n as Node).free()
	_wipe_dir(str(rig.get("dir", "")))

func _befriend(f: Node, a: String, b: String) -> Dictionary:
	var id := str(f.request(a, b)["id"])
	return f.answer(id, b, true)

func _disk_friends(per: Node, pid: String) -> Array:
	return RecordSanitize.migrate_record(per.load_player(pid))["friends"]


# --- persistence --------------------------------------------------------------------------------------------------

func _test_round_trip() -> void:
	var rig := _friend_records("friends336_rt", 2)
	var a := str(rig["ids"][0])
	var b := str(rig["ids"][1])
	assert_true(bool(_befriend(rig["f"], a, b)["success"]), "the request is accepted")
	assert_eq(_disk_friends(rig["per"], a), [b], "a's record lists b on disk")
	assert_eq(_disk_friends(rig["per"], b), [a], "b's record lists a on disk")
	# A restart: a new registry and slice read the records back.
	var reg2: Node = PlayerRegistryScript.new()
	add_child(reg2)
	for pid in [a, b]:
		reg2.apply_player_data(pid, rig["per"].load_player(pid))
	assert_eq(reg2.get_record(a).get("friends", []), [b], "a's friends restored")
	assert_eq(reg2.get_record(b).get("friends", []), [a], "b's friends restored")
	var f2: Node = FriendSlice.new()
	add_child(f2)
	f2.bind_records(reg2, rig["per"])
	assert_true(f2.are_friends(a, b) and f2.are_friends(b, a), "still friends after the restart")
	# The normal disconnect save keeps the list (it rides get_player_data).
	assert_eq(reg2.get_player_data(a)["friends"], [b], "the record save carries the list")
	assert_eq(int(reg2.get_player_data(a)["record_version"]), RecordSanitize.RECORD_VERSION, "and the schema version")
	f2.free()
	reg2.free()
	_free_rig(rig)

func _test_migration() -> void:
	var reg: Node = PlayerRegistryScript.new()
	add_child(reg)
	var old := { "player_id": "p_old", "hp": 50.0, "skills": {}, "friends": ["p_ghost"] }   # no record_version: schema 1
	reg.apply_player_data("p_old", old)
	assert_eq(reg.get_record("p_old").get("friends", null), [], "a version-1 record has no friends")
	assert_eq(float(reg.get_record("p_old").get("last_seen", -1.0)), 0.0, "and was never seen leaving")
	assert_eq(int(reg.get_player_data("p_old")["record_version"]), RecordSanitize.RECORD_VERSION, "it is written back at the current version")
	var m := RecordSanitize.migrate_record({ "record_version": 2, "player_id": "x",
			"friends": ["b", "b", "x", "bad id!", 7, "a"], "last_seen": -5 })
	assert_eq(m["friends"], ["a", "b"], "a version-2 list is kept, deduplicated, without self or junk")
	assert_eq(float(m["last_seen"]), 0.0, "a negative last-seen clamps to 0")
	var many: Array = []
	for i in RecordSanitize.MAX_FRIENDS + 20:
		many.append("p_%d" % i)
	assert_eq(RecordSanitize.sanitize_friends(many).size(), RecordSanitize.MAX_FRIENDS, "the list is bounded")
	reg.free()

func _test_two_sided_fault() -> void:
	var rig := _friend_records("friends336_fault", 2)
	var a := str(rig["ids"][0])
	var b := str(rig["ids"][1])
	var renames := [0]
	rig["per"].fault = func(step: String) -> bool:
		if step == "player_rename":
			renames[0] += 1
			return renames[0] == 2   # the first record lands, the second write fails
		return false
	var r: Dictionary = _befriend(rig["f"], a, b)
	assert_false(bool(r["success"]), "the accept is refused when the write fails")
	assert_eq(str(r["reason"]), "friend.refused.save", "with a reason key")
	assert_eq(renames[0], 2, "the fault hit the second record's write")
	assert_eq(_disk_friends(rig["per"], a), [], "the first record was rolled back")
	assert_eq(_disk_friends(rig["per"], b), [], "the second was never written")
	assert_false(rig["f"].are_friends(a, b), "no friendship in memory either")
	assert_false(FileAccess.file_exists(rig["per"].players_journal_path()), "no journal is left behind")
	for pid in [a, b]:
		assert_false(FileAccess.file_exists(rig["per"].player_path(pid) + SaveTxnScript.TMP_EXT), "no staged file is left")
	# With the fault gone the same request goes through.
	rig["per"].fault = Callable()
	assert_true(bool(_befriend(rig["f"], a, b)["success"]), "a retry succeeds")
	assert_true(rig["f"].are_friends(a, b), "and both sides list each other")
	_free_rig(rig)

func _test_one_sided_ignored() -> void:
	var rig := _friend_records("friends336_one", 3)
	var a := str(rig["ids"][0])
	var b := str(rig["ids"][1])
	var c := str(rig["ids"][2])
	# A record that lists a friend who does not list it back (a crash mid-write on an old build, or a hand edit).
	rig["reg"].get_record(a)["friends"] = [b, c]
	rig["reg"].get_record(c)["friends"] = [a]
	var f: Node = rig["f"]
	assert_false(f.are_friends(a, b), "a one-sided entry is not a friendship")
	assert_eq(f.friends_of(a), [c], "only the mutual friend counts")
	assert_eq(f.list_for(b), [], "b sees nobody")
	_free_rig(rig)


# --- projection and sync ------------------------------------------------------------------------------------------

func _memory_slice() -> Node:
	var f: Node = FriendSlice.new()
	add_child(f)
	var clock := [100.0]
	f.now_fn = func() -> float: return clock[0]
	f.set_meta("clock", clock)
	f.is_local = func(p: String) -> bool: return p == "player"
	f.name_of = func(p: String) -> String: return p.to_upper()
	f.handle_of = func(p: String) -> String: return "h_" + p
	return f

func _test_list_for() -> void:
	var f := _memory_slice()
	f.store.write_pair("a", ["b", "c"], "b", ["a"])
	f.store.write_pair("c", ["a"], "a", ["b", "c"])
	f.store.note_online("a", true)
	f.store.note_online("b", true)
	f.store.note_online("c", false, 1234.0)
	var rows: Array = f.list_for("a")
	assert_eq(rows.size(), 2, "two friends")
	assert_eq(str(rows[0]["handle"]), "h_b", "the online friend first, by public handle")
	assert_true(bool(rows[0]["online"]) and float(rows[0]["last_seen"]) == 0.0, "b is online, no last-seen")
	assert_false(bool(rows[1]["online"]), "c is offline")
	assert_eq(float(rows[1]["last_seen"]), 1234.0, "with the time c left")
	assert_eq(str(rows[1]["name"]), "C", "and c's display name")
	for r in rows:
		assert_false((r as Dictionary).values().has("b") or (r as Dictionary).values().has("c"), "no raw player id in a row")
	f.free()

## A stand-in registry and networking: peers 2 (a), 3 (b) and 4 (c); the host body is "h".
func _fake_world() -> Array:
	var rs := GDScript.new()
	rs.source_code = """extends Node
var local_player_id := "h"
var peers := { "a": 2, "b": 3, "c": 4 }
func character_name(p: String) -> String: return p.to_upper()
func public_handle(p: String) -> String: return "h_" + p
func get_peer_id(p: String) -> int: return int(peers.get(p, 0))
"""
	rs.reload()
	var ns := GDScript.new()
	ns.source_code = """extends Node
func is_host() -> bool: return true
func is_client() -> bool: return false
func get_player_id(peer: int) -> String: return { 2: "a", 3: "b", 4: "c" }.get(peer, "")
func has_last_known_state(_peer: int) -> bool: return false
"""
	ns.reload()
	var reg: Node = rs.new()
	var net: Node = ns.new()
	add_child(reg)
	add_child(net)
	return [reg, net]

func _test_sync_owner_only() -> void:
	var world := _fake_world()
	var f: Node = FriendSlice.new()
	add_child(f)
	f.bind(null, world[0], world[1])
	for p in ["a", "b", "c"]:
		f.store.note_online(p, true)
	f.store.write_pair("a", ["b"], "b", ["a", "c"])
	f.store.write_pair("c", ["b"], "h", [])
	var sent: Array = []
	var cb := func(peer: int, payload: Dictionary) -> void: sent.append([peer, payload])
	GameBus.packet_send_requested.connect(cb)
	f.sync_list("b")
	GameBus.packet_send_requested.disconnect(cb)
	assert_eq(sent.size(), 1, "one packet")
	if sent.size() == 1:
		assert_eq(int(sent[0][0]), 3, "to b's peer alone")
		assert_eq(str(sent[0][1]["type"]), "friends_list", "the friends list")
		var handles: Array = []
		for r in sent[0][1]["list"]:
			handles.append(str(r["handle"]))
		handles.sort()
		assert_eq(handles, ["h_a", "h_c"], "b's friends, by public handle")
		assert_false(JSON.stringify(sent[0][1]).contains("\"a\""), "no raw player id on the wire")
	# The host's own body gets its list on the bus, never as a packet.
	var local: Array = []
	var lcb := func(rows: Array) -> void: local.append(rows)
	GameBus.friends_list_synced.connect(lcb)
	sent.clear()
	GameBus.packet_send_requested.connect(cb)
	f.store.write_pair("h", ["a"], "a", ["b", "h"])
	f.sync_list("player")
	GameBus.packet_send_requested.disconnect(cb)
	GameBus.friends_list_synced.disconnect(lcb)
	assert_eq(sent.size(), 0, "no packet for the host's own list")
	assert_eq(local.size(), 1, "it reaches the local UI")
	f.free()
	(world[0] as Node).free()
	(world[1] as Node).free()

func _test_presence() -> void:
	var f := _memory_slice()
	f.store.write_pair("player", ["b"], "b", ["player"])
	f.store.note_online("player", true)
	var lists: Array = []
	var notes: Array = []
	var lcb := func(rows: Array) -> void: lists.append(rows)
	var pcb := func(n: String, online: bool) -> void: notes.append([n, online])
	GameBus.friends_list_synced.connect(lcb)
	GameBus.friend_presence_changed.connect(pcb)
	f.note_presence("b", true)
	assert_eq(notes, [["B", true]], "the local friend is told b came online")
	assert_true(lists.size() >= 1 and bool(lists[-1][0]["online"]), "and its list shows b online")
	f.note_presence("b", false)
	assert_eq(notes[-1], ["B", false], "then that b left")
	assert_false(bool(lists[-1][0]["online"]), "and the list shows b offline")
	assert_true(float(lists[-1][0]["last_seen"]) > 0.0, "with a last-seen time")
	GameBus.friends_list_synced.disconnect(lcb)
	GameBus.friend_presence_changed.disconnect(pcb)
	f.free()


# --- unfriend -----------------------------------------------------------------------------------------------------

func _test_unfriend() -> void:
	var rig := _friend_records("friends336_unfriend", 2)
	var a := str(rig["ids"][0])
	var b := str(rig["ids"][1])
	var f: Node = rig["f"]
	f.handle_of = func(p: String) -> String: return str(rig["reg"].public_handle(p))
	_befriend(f, a, b)
	var told: Array = []
	var cb := func(key: String, args: Array, target: String) -> void:
		if key == "friend.removed_by":
			told.append([target, args])
	GameBus.system_message.connect(cb)
	var r: Dictionary = f.remove(a, str(rig["reg"].public_handle(b)))
	GameBus.system_message.disconnect(cb)
	assert_true(bool(r["success"]), "the unfriend goes through")
	assert_false(f.are_friends(a, b) or f.are_friends(b, a), "both sides are gone")
	assert_eq(_disk_friends(rig["per"], a), [], "on a's record")
	assert_eq(_disk_friends(rig["per"], b), [], "and on b's")
	assert_eq(told.size(), 1, "the other side is told once")
	if told.size() == 1:
		assert_eq(str(told[0][0]), b, "addressed to b, never broadcast")
	_free_rig(rig)

func _test_unfriend_refusals() -> void:
	var f := _memory_slice()
	f.store.write_pair("a", ["b"], "b", ["a"])
	assert_eq(str(f.remove("a", "h_z")["reason"]), "friend.refused.not_friend", "a stranger is not a friend")
	assert_eq(str(f.remove("a", "h_b")["reason"]), "friend.refused.rate", "a second intent inside the interval is refused")
	assert_true(f.are_friends("a", "b"), "nothing changed")
	f.get_meta("clock")[0] += FriendSlice.INTENT_INTERVAL
	assert_true(bool(f.remove("a", "h_b")["success"]), "after the interval it goes through")
	f.get_meta("clock")[0] += FriendSlice.INTENT_INTERVAL
	assert_eq(str(f.remove("a", "")["reason"]), "friend.refused.not_friend", "an empty handle names nobody")
	f.get_meta("clock")[0] += FriendSlice.INTENT_INTERVAL
	assert_eq(str(f.remove("a", "h_b")["reason"]), "friend.refused.not_friend", "and a removed friend is no longer one")
	# The host-side intent from a remote party answers with the key to that party only.
	var seen: Array = []
	var cb := func(key: String, _args: Array, target: String) -> void: seen.append([key, target])
	GameBus.system_message.connect(cb)
	f.get_meta("clock")[0] += FriendSlice.INTENT_INTERVAL
	GameBus.friend_remove_intent.emit("c", "h_a")
	GameBus.system_message.disconnect(cb)
	assert_eq(seen, [["friend.refused.not_friend", "c"]], "the refusal reaches the asker")
	f.free()

func _test_sanitize_rows() -> void:
	var raw: Array = [
		{ "handle": "h_z", "name": "Zed", "online": false, "last_seen": 5 },
		{ "handle": "h_a", "name": "Amy", "online": false, "last_seen": "x" },
		{ "handle": "h_m", "name": "Mo", "online": true },
		{ "name": "no handle", "online": true },
		"junk",
	]
	var rows: Array = FriendSlice.sanitize_rows(raw)
	assert_eq(rows.size(), 3, "malformed rows are dropped")
	assert_eq(str(rows[0]["handle"]), "h_m", "online first")
	assert_eq(str(rows[1]["name"]), "Amy", "then by name")
	assert_eq(float(rows[1]["last_seen"]), 0.0, "a bad last-seen reads as unknown")
	var many: Array = []
	for i in FriendSlice.MAX_LIST + 5:
		many.append({ "handle": "h_%d" % i, "name": "n", "online": false })
	assert_eq(FriendSlice.sanitize_rows(many).size(), FriendSlice.MAX_LIST, "bounded")


func _test_full_and_pruned() -> void:
	var f := _memory_slice()
	var many: Array = []
	for i in RecordSanitize.MAX_FRIENDS:
		many.append("p_%d" % i)
	f.store.write_pair("a", many, "zz", [])
	var id := str(f.request("a", "b")["id"])
	var r: Dictionary = f.answer(id, "b", true)
	assert_eq(str(r["reason"]), "friend.refused.full", "a full list is refused with its own key, not a save failure")
	assert_false(f.are_friends("a", "b"), "nothing recorded")
	# A remote answerer is told too, not only the asker.
	var seen: Array = []
	var cb := func(key: String, _args: Array, target: String) -> void: seen.append([key, target])
	GameBus.system_message.connect(cb)
	var id2 := str(f.request("a", "b")["id"])
	GameBus.friend_answer_intent.emit(id2, "b", true)
	GameBus.system_message.disconnect(cb)
	assert_true(seen.has(["friend.refused.full", "b"]), "the remote answerer hears the refusal")
	f.free()
	# A friend whose character was deleted: not listed, and pruned on the next write.
	var rig := _friend_records("friends336_pruned", 3)
	var a := str(rig["ids"][0])
	var b := str(rig["ids"][1])
	var c := str(rig["ids"][2])
	_befriend(rig["f"], a, c)
	rig["reg"].unbind_peer(4)   # c leaves ...
	rig["reg"].evict_player(c)
	rig["per"].delete_player(c)   # ... and the character is deleted
	assert_eq(rig["f"].friends_of(a), [], "a deleted friend is not listed")
	_befriend(rig["f"], a, b)
	assert_eq(_disk_friends(rig["per"], a), [b], "and its id is pruned when a's list is next written")
	_free_rig(rig)

func _test_review_guards() -> void:
	var f := _memory_slice()
	f.store.write_pair("a", ["b"], "b", ["a"])
	var seen: Array = []
	var cb := func(key: String, _args: Array, target: String) -> void: seen.append([key, target])
	GameBus.system_message.connect(cb)
	GameBus.friend_remove_intent.emit("a", "h_z")   # refused: not a friend (answered)
	GameBus.friend_remove_intent.emit("a", "h_z")   # refused: rate (silent)
	GameBus.system_message.disconnect(cb)
	assert_eq(seen, [["friend.refused.not_friend", "a"]], "one reply; the rate-limited intent is silent")
	f.free()
	# A players journal left behind by an unfinished rollback is settled before the next commit, not overwritten.
	var rig := _friend_records("friends336_journal", 2)
	var a := str(rig["ids"][0])
	var b := str(rig["ids"][1])
	var per: Node = rig["per"]
	var path: String = per.player_path(a)
	var before := FileAccess.get_file_as_string(path)
	DirAccess.rename_absolute(path, path + SaveTxnScript.BAK_EXT)   # the commit had moved a's record aside ...
	var j := FileAccess.open(per.players_journal_path(), FileAccess.WRITE)
	j.store_string(JSON.stringify({ "targets": [{ "path": path, "had": true }] }))
	j.close()
	FileAccess.open(path, FileAccess.WRITE).store_string("{}")   # ... and a half-written new one is in its place
	assert_true(bool(_befriend(rig["f"], a, b)["success"]), "the next friend write goes through")
	assert_false(FileAccess.file_exists(per.players_journal_path()), "the stale journal is gone")
	var rec: Dictionary = per.load_player(a)
	assert_eq(str(rec.get("player_id", "")), a, "a's record is the restored old one, not the half-written stub")
	assert_true(before != "", "(the old record existed)")
	_free_rig(rig)

# --- the window -------------------------------------------------------------------------------------------------

func _test_window() -> void:
	var ui := _new_hud_ui()
	var win: Control = ui._m2.friends_window
	assert_true(win != null, "the UI builds the Friends window")
	GameBus.friends_list_synced.emit([
		{ "handle": "h_off", "name": "Ada", "online": false, "last_seen": 1700000000.0 },
		{ "handle": "h_on", "name": "Zoe", "online": true, "last_seen": 0.0 },
	])
	var rows: Array = win.rows()
	assert_eq(rows.size(), 2, "both friends listed")
	assert_eq(str(rows[0]["handle"]), "h_on", "online first, even when its name sorts later")
	assert_eq(FriendsWindow.status_text(rows[0]), I18n.t("friends.online"), "online status")
	assert_true(FriendsWindow.status_text(rows[1]).contains(I18n.date(1700000000).left(4)), "the last-seen date shows")
	assert_eq(FriendsWindow.status_text({ "online": false, "last_seen": 0.0 }), I18n.t("friends.offline"), "unknown: offline")
	var filled: Array = []
	var cb := func(prefill: String) -> void: filled.append(prefill)
	GameBus.chat_compose_requested.connect(cb)
	win.whisper("h_on")
	GameBus.chat_compose_requested.disconnect(cb)
	assert_eq(filled, ["/msg h_on "], "Whisper fills the chat with the whisper command")
	win.ask_remove("h_off")
	assert_eq(win.confirming, "h_off", "Remove asks to confirm first")
	win.cancel_remove()
	assert_eq(win.confirming, "", "No cancels")
	GameBus.friends_list_synced.emit([])
	assert_eq(win.rows(), [], "an empty list")
	var shown := false
	for child in win._list.get_children():
		if child.visible and child is Label and (child as Label).text == I18n.t("friends.empty"):
			shown = true
	assert_true(shown, "shows the empty-list text")
	ui.free()

func _test_window_rules() -> void:
	var ui := _new_hud_ui()
	assert_true(UiSlice.WINDOW_KEYS.has("friends"), "friends is a window key")
	ui.open_window("inventory")
	ui.open_window("friends")
	assert_true(ui.is_window_open("friends"), "the Friends window opens")
	assert_false(ui.is_window_open("inventory"), "and the other window closes (one at a time)")
	ui.open_window("inventory")
	assert_false(ui.is_window_open("friends"), "opening another closes it")
	assert_eq(WindowShortcutsScript.window_for(KEY_F, true, false, false), "friends", "Alt+F opens it")
	var docked := false
	for e in WindowDockScript.ENTRIES:
		docked = docked or str(e["key"]) == "friends"
	assert_true(docked, "it has a dock box")
	assert_true(FileAccess.file_exists("res://assets/icons/ui/window/friends.png.raw"), "with an icon")
	ui.free()

func _test_keys() -> void:
	var cats: Dictionary = I18n.parse_csv("res://locale/ui.csv")["catalog"]
	for k in NEW_KEYS:
		for loc in ["en", "pt_BR"]:
			assert_true(str((cats[loc] as Dictionary).get(k, "")) != "", "%s has a %s string" % [k, loc])
