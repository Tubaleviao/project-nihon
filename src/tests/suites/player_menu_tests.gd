extends "res://src/tests/test_support.gd"
## Phase 330 — right-click another player: a menu with Trade and Friend request.

const FriendSlice := preload("res://src/social/friend_slice.gd")
const PlayerMenu := preload("res://src/ui/player_menu.gd")

func register() -> void:
	_run_test("player menu: right-click picks another player's body, not creatures or ground", _test_pick)
	_run_test("player menu: it lists Trade then Friend request and closes when a window opens", _test_entries_and_close)
	_run_test("player menu: no trade window in the dock or the Alt shortcuts", _test_no_trade_window_entry)
	_run_test("friend request: in range is recorded and the target is told", _test_friend_request)
	_run_test("friend request: self, out of range and duplicates are refused with a key", _test_friend_refusals)
	_run_test("friend request: accepting records both characters; only the target answers", _test_friend_accept)
	_run_test("friend request: a host asker's acceptance notice is not broadcast", _test_accept_notice_target)
	_run_test("player menu: a disconnected peer is forgotten", _test_peer_disconnect)
	_run_test("friend request: an unanswered request expires", _test_friend_expiry)
	_run_test("player menu: every label exists in en and pt_BR", _test_labels)


func _friend_rig() -> Dictionary:
	var f := FriendSlice.new()
	add_child(f)
	var clock := [0.0]
	f.now_fn = func() -> float: return clock[0]
	var pos := { "a": Vector3.ZERO, "b": Vector3(3, 0, 0) }
	f.position_of = func(p: String) -> Variant: return pos.get(p, null)
	f.party_of_peer = func(peer: int) -> String: return { 2: "b", 1: "player" }.get(peer, "")
	f.is_local = func(p: String) -> bool: return p == "a"
	return { "f": f, "clock": clock, "pos": pos }


func _test_pick() -> void:
	var ui := _new_hud_ui()
	var m: RefCounted = ui.player_menu
	m.positions[7] = Vector3(0, 0, -6)
	assert_eq(m.pick(Vector3(0, 0.9, 0), Vector3(0, 0, -1), Vector3.ZERO), 7, "a ray through the body picks its peer")
	assert_eq(m.pick(Vector3(0, 0.9, 0), Vector3(0, 0, 1), Vector3.ZERO), -1, "a ray away from it picks nothing")
	assert_eq(m.pick(Vector3(0, 0.9, 0), Vector3(1, 0, -1), Vector3.ZERO), -1, "the ground or a creature elsewhere opens nothing")
	ui.free()


func _test_entries_and_close() -> void:
	var ui := _new_hud_ui()
	var m: RefCounted = ui.player_menu
	m.open_for(7, Vector2(10, 10))
	assert_true(m.is_open(), "the menu opens")
	assert_eq(m.open_entries(), ["trade", "friend"], "exactly Trade, then Friend request")
	ui.open_window("inventory")
	assert_false(m.is_open(), "a window opening closes it")
	ui.free()


func _test_no_trade_window_entry() -> void:
	for e in load("res://src/ui/window_dock.gd").ENTRIES:
		assert_true(str(e["key"]) != "trade", "the dock lists no trade window")
	for s in load("res://src/ui/window_shortcuts.gd").TABLE:
		assert_true(str(s["window"]) != "trade", "no Alt shortcut opens a trade window")


func _test_friend_request() -> void:
	var rig := _friend_rig()
	var f: Node = rig["f"]
	var r: Dictionary = f.request("b", "a")
	assert_true(bool(r["success"]), "a request in range is recorded")
	assert_eq(str(f.request_for("a").get("from", "")), "b", "the target has the request")
	var peer_r: Dictionary = f.request("player", "@peer:2")
	assert_true(bool(peer_r["success"]), "a peer token resolves on the host")
	f.free()


func _test_friend_refusals() -> void:
	var rig := _friend_rig()
	var f: Node = rig["f"]
	assert_eq(str(f.request("a", "a")["reason"]), "friend.refused.self", "oneself")
	rig["pos"]["b"] = Vector3(500, 0, 0)
	assert_eq(str(f.request("a", "b")["reason"]), "friend.refused.range", "out of range")
	rig["pos"]["b"] = Vector3(3, 0, 0)
	assert_true(bool(f.request("a", "b")["success"]), "in range works")
	assert_eq(str(f.request("a", "b")["reason"]), "friend.refused.busy", "a duplicate")
	assert_eq(str(f.request("a", "@peer:99")["reason"]), "friend.refused.nobody", "an unknown peer")
	f.free()


func _test_friend_accept() -> void:
	var rig := _friend_rig()
	var f: Node = rig["f"]
	var id := str(f.request("a", "b")["id"])
	assert_false(bool(f.answer(id, "a", true)["success"]), "the asker cannot answer for the target")
	assert_true(bool(f.answer(id, "b", true)["success"]), "the target accepts")
	assert_true(f.are_friends("a", "b") and f.are_friends("b", "a"), "recorded on both characters")
	assert_eq(str(f.request("a", "b")["reason"]), "friend.refused.already", "no second request")
	f.free()


func _test_accept_notice_target() -> void:
	var rig := _friend_rig()
	var f: Node = rig["f"]
	var seen: Array = []
	var cb := func(key: String, _a: Array, target: String) -> void:
		if key == "friend.accepted":
			seen.append(target)
	GameBus.system_message.connect(cb)
	var id := str(f.request("a", "b")["id"])
	f.answer(id, "b", true)
	GameBus.system_message.disconnect(cb)
	assert_eq(seen.size(), 1, "one notice")
	assert_true(str(seen[0]) != "", "never an empty (broadcast) target")
	f.free()


func _test_peer_disconnect() -> void:
	var ui := _new_hud_ui()
	var m: RefCounted = ui.player_menu
	m.positions[7] = Vector3(0, 0, -6)
	m.open_for(7, Vector2(10, 10))
	GameBus.peer_disconnected.emit(7)
	assert_false(m.positions.has(7), "position forgotten")
	assert_false(m.is_open(), "the menu for that peer closes")
	assert_eq(m.pick(Vector3(0, 0.9, 0), Vector3(0, 0, -1), Vector3.ZERO), -1, "nothing to pick")
	ui.free()


func _test_friend_expiry() -> void:
	var rig := _friend_rig()
	var f: Node = rig["f"]
	f.request("a", "b")
	rig["clock"][0] = FriendSlice.REQUEST_TTL + 1.0
	f.expire()
	assert_true(f.request_for("b").is_empty(), "expired")
	f.free()


func _test_labels() -> void:
	var csv := FileAccess.get_file_as_string("res://locale/ui.csv")
	for key in ["playermenu.trade", "playermenu.friend", "friend.request.sent", "friend.request.text", "friend.accepted",
			"friend.refused.nobody", "friend.refused.self", "friend.refused.already", "friend.refused.busy",
			"friend.refused.range", "friend.refused.not_target"]:
		assert_true(csv.contains("\n" + key + ","), key + " has a row (en and pt_BR columns are checked by the locale lint)")
