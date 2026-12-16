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
	_run_test("trade request: nothing is offered before accepting", _test_no_offer_before_accept)
	_run_test("trade request: a restored request from a past clock expires", _test_restored_request_expires)
	_run_test("trade request: @nearest picks the closest other party", _test_nearest_token)
	_run_test("trade request: trade_hold is written only by the trade slice", _test_hold_source_audit)
	_run_test("trade request #887: an unknown position refuses the request and declines a waiting one", _test_unknown_pos_887)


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
	assert_true(t.get_trade(id).is_empty(), "declined when the target leaves range, leaving no record")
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


func _test_no_offer_before_accept() -> void:
	var rig := _rig()
	var t: TradeSlice = rig["t"]
	var id := str(t.request_trade("p", "q")["trade_id"])
	assert_eq(str(t.propose(id, "p", { "x": 1 }, {})["reason"]), "trade.refused.not_open", "propose refused on a request")
	assert_eq(str(t.counter_offer(id, "p", {}, {})["reason"]), "trade.refused.not_open", "counter refused on a request")
	assert_true(t.get_trade(id)["offers"].is_empty(), "no offer stored")
	_free(rig)


func _test_restored_request_expires() -> void:
	var rig := _rig()
	var t: TradeSlice = rig["t"]
	var id := str(t.request_trade("p", "q")["trade_id"])
	t.now_fn = func() -> float: return -500.0   # the clock began again after a restart
	t.expire_requests()
	assert_true(t.get_trade(id).is_empty(), "a request stamped by an older clock is dropped")
	_free(rig)


func _test_nearest_token() -> void:
	var rig := _rig()
	var t: TradeSlice = rig["t"]
	var pos := { "p": Vector3.ZERO, "q": Vector3(9, 0, 0), "r": Vector3(3, 0, 0), "me": Vector3(1, 0, 0) }
	t.position_of = func(party: String) -> Variant: return pos.get("me" if party == "player" else party)
	assert_eq(t.nearest_to("p"), "", "unbound: nobody")
	var src := GDScript.new()
	src.source_code = "extends Node\nvar local_player_id := 'me'\nfunc get_online_player_ids() -> Array:\n\treturn ['me', 'p', 'q', 'r']\n"
	src.reload()
	var reg := Node.new()
	reg.set_script(src)
	t._registry = reg
	assert_eq(t.nearest_to("p"), "player", "the host's own body (id 'me') is the party 'player'")
	pos["me"] = Vector3(50, 0, 0)
	assert_eq(t.nearest_to("p"), "r", "the closest other party")
	var r: Dictionary = t.request_trade("p", TradeSlice.NEAREST)
	assert_true(bool(r["success"]), "the token resolves on the host")
	assert_eq(str(t.get_trade(str(r["trade_id"]))["parties"][1]), "r", "the request names the resolved party")
	t._registry = null
	reg.free()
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


## #887: a remote party with no known position (its state has not reached the host) is not taken to be in range.
func _test_unknown_pos_887() -> void:
	var rig := _rig()
	var t: TradeSlice = rig["t"]
	var pos := { "p": Vector3.ZERO }
	t.position_of = func(party: String) -> Variant: return pos.get(party)
	assert_eq(str(t.request_trade("p", "q")["reason"]), "trade.refused.range", "refused while q's position is unknown")
	pos["q"] = Vector3(2, 0, 0)
	var id := str(t.request_trade("p", "q")["trade_id"])
	assert_false(t.get_trade(id).is_empty(), "known and near: recorded")
	pos.erase("q")
	t.expire_requests()
	assert_true(t.get_trade(id).is_empty(), "a waiting request is declined once the position is lost")
	_free(rig)
