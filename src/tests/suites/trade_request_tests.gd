extends "res://src/tests/test_support.gd"
## Phase 331 — a trade is a request: the invited player keeps moving until accepting.


func register() -> void:
	_run_test("trade request: the target moves while it is pending", _test_request_holds_nobody)
	_run_test("trade request: accepting holds both, cancelling frees", _test_accept_holds_both)
	_run_test("trade request: busy target refused, expiry removes", _test_busy_and_expiry)
	_run_test("trade request: out of range is declined", _test_range_declines)
	_run_test("trade request: merchant trade never holds", _test_merchant_no_hold)
	_run_test("trade request: a departed party's trade is closed", _test_disconnect_releases)
	_run_test("trade request: one request per asker", _test_request_cap)
	_run_test("trade request: a declined request leaves no record", _test_decline_erases)
	_run_test("trade request: trade_hold is written only by the trade slice", _test_hold_source_audit)


func _rig() -> Dictionary:
	var t := TradeSlice.new()
	add_child(t)
	var clock := [0.0]
	t.now_fn = func() -> float: return clock[0]
	var a := PlayerSlice.new()
	a.render_visuals = false
	add_child(a)
	var b := PlayerSlice.new()
	b.render_visuals = false
	add_child(b)
	return { "t": t, "a": a, "b": b, "clock": clock }


func _free(rig: Dictionary) -> void:
	for k in ["t", "a", "b"]:
		(rig[k] as Node).free()


func _test_request_holds_nobody() -> void:
	var rig := _rig()
	var t: TradeSlice = rig["t"]
	var target: PlayerSlice = rig["b"]
	t.player_slice = target   # the target's own view: it is party "player"
	var r: Dictionary = t.request_trade("peer", "player")
	assert_true(bool(r["success"]), "request made")
	assert_eq(str(t.get_trade(str(r["trade_id"]))["state"]), "request", "state is request")
	assert_true(target.world_input_allowed(), "target's world_input_allowed is true while pending")
	assert_true(target.keys_live(), "keys stay live")
	assert_false(target.trade_hold, "no hold")
	assert_false(t.in_trade("player"), "a request is not a trade")
	_free(rig)


func _test_accept_holds_both() -> void:
	var rig := _rig()
	var t: TradeSlice = rig["t"]
	var a: PlayerSlice = rig["a"]
	var b: PlayerSlice = rig["b"]
	t.player_slice = b
	var id := str(t.request_trade("peer", "player")["trade_id"])
	assert_false(bool(t.accept(id, "peer")["success"]), "the asker cannot accept their own request")
	assert_true(bool(t.accept(id, "player")["success"]), "the target accepts")
	assert_eq(str(t.get_trade(id)["state"]), "pending", "the trade is open")
	assert_false(b.world_input_allowed(), "target held")
	assert_false(b.keys_live(), "target keys off")
	assert_false(b.window_focus_hold, "window_focus_hold untouched")
	t.player_slice = a   # the asker's view
	t.apply_trade_data(t.get_trade_data())
	t.is_authoritative = false
	t.apply_trade_data(t.get_trade_data())
	t.is_authoritative = true
	assert_true(a.trade_hold, "the other side is held too")
	t.reject(id, "peer")
	assert_false(a.trade_hold, "cancelling returns movement")
	t.player_slice = b
	t.reject(id, "peer")
	assert_false(b.trade_hold, "cancelling returns movement for both")
	assert_true(b.world_input_allowed(), "and the input")
	_free(rig)


func _test_decline_erases() -> void:
	var rig := _rig()
	var t: TradeSlice = rig["t"]
	for i in 5:
		var id := str(t.request_trade("x", "y")["trade_id"])
		t.reject(id, "y")
	assert_eq(t.get_trade_data()["trades"].size(), 0, "ask/decline loops leave nothing behind")
	_free(rig)


func _test_busy_and_expiry() -> void:
	var rig := _rig()
	var t: TradeSlice = rig["t"]
	var clock: Array = rig["clock"]
	var id := str(t.request_trade("x", "y")["trade_id"])
	t.accept(id, "y")
	var r: Dictionary = t.request_trade("z", "y")
	assert_false(bool(r["success"]), "target already trading")
	assert_eq(str(r["reason"]), "trade.refused.busy", "with a key")
	var id2 := str(t.request_trade("p", "q")["trade_id"])
	clock[0] = TradeSlice.REQUEST_TTL - 1.0
	t.expire_requests()
	assert_false(t.get_trade(id2).is_empty(), "alive before the time")
	clock[0] = TradeSlice.REQUEST_TTL + 1.0
	t.expire_requests()
	assert_true(t.get_trade(id2).is_empty(), "expired request removed")
	assert_false(t.get_trade(id).is_empty(), "an open trade does not expire")
	_free(rig)


func _test_range_declines() -> void:
	var rig := _rig()
	var t: TradeSlice = rig["t"]
	var pos := { "p": Vector3.ZERO, "q": Vector3(5, 0, 0) }
	t.position_of = func(party: String) -> Variant: return pos.get(party)
	var id := str(t.request_trade("p", "q")["trade_id"])
	pos["q"] = Vector3(TradeSlice.REQUEST_RANGE + 10.0, 0, 0)
	t.expire_requests()
	assert_eq(str(t.get_trade(id)["state"]), "rejected", "declined when the target leaves range")
	var r: Dictionary = t.request_trade("p", "q")
	assert_eq(str(r["reason"]), "trade.refused.range", "a far request is refused with a key")
	_free(rig)


func _test_merchant_no_hold() -> void:
	var rig := _rig()
	var t: TradeSlice = rig["t"]
	var a: PlayerSlice = rig["a"]
	t.player_slice = a
	var id := t.start_trade("player", "merchant")
	assert_eq(str(t.get_trade(id)["state"]), "pending", "merchant trade is open")
	assert_false(a.trade_hold, "but never holds the body")
	assert_false(t.in_trade("player"), "and is not busy")
	_free(rig)


func _test_disconnect_releases() -> void:
	var rig := _rig()
	var t: TradeSlice = rig["t"]
	var a: PlayerSlice = rig["a"]
	t.player_slice = a
	var id := str(t.request_trade("peer", "player")["trade_id"])
	t.accept(id, "player")
	assert_true(a.trade_hold, "held while the trade is open")
	t.reject_open_for("peer")
	assert_false(a.trade_hold, "the peer left: movement returns")
	assert_eq(str(t.get_trade(id)["state"]), "rejected", "trade closed")
	_free(rig)


func _test_request_cap() -> void:
	var rig := _rig()
	var t: TradeSlice = rig["t"]
	assert_true(bool(t.request_trade("p", "q")["success"]), "first request")
	assert_false(bool(t.request_trade("p", "q")["success"]), "same pair refused")
	assert_false(bool(t.request_trade("p", "r")["success"]), "one outgoing request per asker")
	assert_false(bool(t.request_trade("q", "p")["success"]), "reverse refused")
	_free(rig)


func _test_hold_source_audit() -> void:
	var offenders: Array = []
	var dir := DirAccess.open("res://src")
	var stack: Array = ["res://src"]
	while not stack.is_empty():
		var path: String = stack.pop_back()
		var d := DirAccess.open(path)
		if d == null:
			continue
		for sub in d.get_directories():
			stack.append(path + "/" + sub)
		for f in d.get_files():
			if not f.ends_with(".gd") or path.begins_with("res://src/tests"):
				continue
			var src := FileAccess.get_file_as_string(path + "/" + f)
			if src.find(".trade_hold =") != -1 and not path.ends_with("/trade"):
				offenders.append(path + "/" + f)
	assert_eq(offenders, [], "trade_hold assigned only from the trade slice")
	var trade_src := FileAccess.get_file_as_string("res://src/trade/trade_slice.gd")
	assert_false(trade_src.find("window_focus_hold") != -1, "trade code never touches window_focus_hold")
	assert_true(dir != null, "src readable")
