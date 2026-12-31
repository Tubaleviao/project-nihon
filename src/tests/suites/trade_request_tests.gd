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
	_run_test("trade 382: an offer that is not whole positive quantities is refused, no pack changes", _test_bad_quantities_382)
	_run_test("trade 382: an offer swapped after the accept takes nothing until both accept again", _test_swap_after_accept_382)
	_run_test("trade 382: an accept sent before the swap is refused", _test_stale_accept_382)
	_run_test("trade #1015: an accept that crosses a change and a reject is not told to look again", _test_accept_after_end)
	_run_test("trade 382: the same offer again keeps the accepts, so two players pressing accept finish", _test_same_offer_382)
	_run_test("trade 382: one press each finishes a trade with nothing offered", _test_two_presses_382)
	_run_test("trade 382: the open window redraws when the partner's offer changes", _test_window_redraws_382)
	_run_test("trade 382: a side that does not get what it asked for does not trade", _test_want_checked_382)
	_run_test("trade 382: an unusable saved offer or a negative consume moves nothing", _test_restored_offer_382)
	_run_test("trade 382: the merchant's offer still completes from the window", _test_merchant_window_382)
	_run_test("trade 382: a failed exchange tells both once, and a resent accept says nothing", _test_failed_exchange_told_382)
	_run_test("trade 382: an offer naming no real item is refused", _test_unknown_item_382)


## Two players on a host, `x` with 5 wolf fangs and `y` with 5 hawk feathers, in an open trade.
func _packs() -> Dictionary:
	var t := TradeSlice.new()
	add_child(t)
	var x := InventorySlice.new()
	add_child(x)
	x.add_item("wolf_fang", 5)
	var y := InventorySlice.new()
	add_child(y)
	y.add_item("hawk_feather", 5)
	t.set_party_inventory("x", x)
	t.set_party_inventory("y", y)
	return { "t": t, "x": x, "y": y, "id": t.start_trade("x", "y") }

func _held(r: Dictionary) -> Array:
	return [r["x"].get_contents(), r["y"].get_contents()]

func _free_packs(r: Dictionary) -> void:
	for k in ["t", "x", "y"]:
		(r[k] as Node).free()


func _test_bad_quantities_382() -> void:
	var r := _packs()
	var t: TradeSlice = r["t"]
	var id: String = r["id"]
	var before := _held(r)
	t.propose(id, "y", { "hawk_feather": 1 }, {})
	var too_many := {}
	for i in range(TradeSlice.MAX_OFFER_ITEMS + 1):
		too_many["item_%d" % i] = 1
	for bad: Dictionary in [{ "wolf_fang": -1000 }, { "wolf_fang": 0 }, { "wolf_fang": 1.5 }, { "wolf_fang": "3" }, { "wolf_fang": null }, { "wolf_fang": NAN },
			{ "wolf_fang": INF }, { "wolf_fang": TradeSlice.MAX_QUANTITY + 1 }, { "": 1 }, { 7: 1 }, { "w".repeat(TradeSlice.MAX_ITEM_ID_LENGTH + 1): 1 }, too_many]:
		for sides: Array in [[bad, {}], [{}, bad]]:
			GameBus.trade_propose_intent.emit(id, "x", sides[0], sides[1])
			assert_false(t.get_trade(id)["offers"].has("x"), "no offer recorded for %s" % str(bad).left(60))
			assert_eq(str(t.propose(id, "x", sides[0], sides[1])["reason"]), "trade.refused.quantity", "refused")
			assert_false(bool(t.accept(id, "x")["success"]), "and it cannot be accepted")
	t.accept(id, "y")
	assert_eq(_held(r), before, "no pack changed")
	t.propose(id, "x", { "wolf_fang": 2 }, {})
	assert_eq(str(t.counter_offer(id, "x", { "wolf_fang": -1 }, {})["reason"]), "trade.refused.quantity", "a counter-offer is checked too")
	assert_eq(t.get_trade(id)["offers"]["x"]["give"], { "wolf_fang": 2 }, "and the earlier offer stands")
	t.propose(id, "x", { "wolf_fang": 3.0 }, {})
	assert_true(t.get_trade(id)["offers"]["x"]["give"]["wolf_fang"] is int, "a whole number off the wire is an int")
	_free_packs(r)


func _test_swap_after_accept_382() -> void:
	for counter: bool in [false, true]:
		var r := _packs()
		var t: TradeSlice = r["t"]
		var id: String = r["id"]
		var before := _held(r)
		t.propose(id, "x", { "wolf_fang": 5 }, {})
		t.propose(id, "y", { "hawk_feather": 5 }, {})
		t.accept(id, "y")
		var told: Array = []
		var on_message := func(key: String, _params: Array, to: String) -> void: told.append([key, to])
		GameBus.system_message.connect(on_message)
		if counter:
			t.counter_offer(id, "x", {}, {})
		else:
			t.propose(id, "x", {}, {})
		t.propose(id, "x", {}, {})
		GameBus.system_message.disconnect(on_message)
		assert_eq(told, [["trade.refused.changed", "y"]], "the partner whose accept was dropped is told, once")
		assert_eq(t.get_trade(id)["accepted"], {}, "a changed offer clears both accepts")
		t.accept(id, "x")
		assert_eq(str(t.get_trade(id)["state"]), "pending", "the swapper's accept alone resolves nothing")
		assert_eq(_held(r), before, "both packs unchanged")
		t.accept(id, "y")
		assert_eq(str(t.get_trade(id)["state"]), "completed", "it resolves once the partner accepts the new offer")
		assert_eq(r["x"].get_item_count("hawk_feather"), 5, "on the terms both accepted")
		_free_packs(r)


func _test_stale_accept_382() -> void:
	var r := _packs()
	var t: TradeSlice = r["t"]
	var id: String = r["id"]
	t.propose(id, "x", { "wolf_fang": 5 }, {})
	t.propose(id, "y", { "hawk_feather": 5 }, {})
	var seen := t.partner_rev(id, "y")   # what y's machine shows
	t.propose(id, "x", {}, {})
	t.accept(id, "x")
	var told: Array = []
	var on_message := func(key: String, _params: Array, to: String) -> void: told.append([key, to])
	GameBus.system_message.connect(on_message)
	for stale in [seen, -1]:
		GameBus.trade_accept_intent.emit(id, "y", stale)
		assert_eq(str(t.get_trade(id)["state"]), "pending", "an accept of the old offer (rev %d) does not resolve the new one" % stale)
	GameBus.system_message.disconnect(on_message)
	assert_eq(told, [["trade.refused.changed", "y"], ["trade.refused.changed", "y"]], "and y is told")
	assert_eq(r["y"].get_item_count("hawk_feather"), 5, "y keeps its goods")
	GameBus.trade_accept_intent.emit(id, "y", t.partner_rev(id, "y"))
	assert_eq(str(t.get_trade(id)["state"]), "completed", "an accept of the offer as it stands does")
	_free_packs(r)


func _test_accept_after_end() -> void:
	var r := _packs()
	var t: TradeSlice = r["t"]
	var id: String = r["id"]
	t.propose(id, "y", { "hawk_feather": 5 }, {})
	var seen := t.partner_rev(id, "y")
	t.propose(id, "x", { "wolf_fang": 5 }, {})
	t.reject(id, "x")
	assert_true(seen != t.partner_rev(id, "y"), "the offer y was looking at has changed")
	var told: Array = []
	var on_message := func(key: String, _params: Array, _to: String) -> void: told.append(key)
	GameBus.system_message.connect(on_message)
	GameBus.trade_accept_intent.emit(id, "y", seen)
	GameBus.system_message.disconnect(on_message)
	assert_false("trade.refused.changed" in told, "the trade is over: there is nothing to look at again (told %s)" % [told])
	assert_eq(str(t.get_trade(id)["state"]), "rejected", "and it stays over")
	_free_packs(r)


func _test_same_offer_382() -> void:
	var r := _packs()
	var t: TradeSlice = r["t"]
	var id: String = r["id"]
	t.propose(id, "x", { "wolf_fang": 5 }, {})
	t.accept(id, "x")
	var rev := t.partner_rev(id, "y")
	t.propose(id, "x", { "wolf_fang": 5 }, {})
	assert_true(bool(t.get_trade(id)["accepted"].get("x", false)), "the same offer again keeps the accept")
	assert_eq(t.partner_rev(id, "y"), rev, "and is not a new revision")
	t.propose(id, "y", {}, {})
	t.accept(id, "y")
	assert_eq(str(t.get_trade(id)["state"]), "completed", "so the partner's accept finishes it")
	assert_false(bool(t.propose(id, "x", { "wolf_fang": 1 }, {})["success"]), "a finished trade takes no offer")
	_free_packs(r)


func _test_two_presses_382() -> void:
	var r := _packs()
	var t: TradeSlice = r["t"]
	var id: String = r["id"]
	for party in ["x", "y"]:
		t.propose(id, party, {}, {})
		t.accept(id, party)
	assert_eq(str(t.get_trade(id)["state"]), "completed", "one press each finishes it")
	_free_packs(r)


func _test_window_redraws_382() -> void:
	var r := _packs()
	var t: TradeSlice = r["t"]
	var ui := UiSlice.new()
	add_child(ui)
	ui.trade_slice = t
	ui._active_trade_id = r["id"]
	ui.open_window(UiSlice.WINDOW_TRADE)
	var box: VBoxContainer = ui._m2.trade_box
	assert_eq(_live_rows(box), 0, "nothing offered yet")
	t.propose(r["id"], "y", { "hawk_feather": 5 }, {})
	assert_eq(_live_rows(box), 1, "the partner's offer is drawn without a press")
	t.propose(r["id"], "y", {}, {})
	assert_eq(_live_rows(box), 0, "and its withdrawal")
	var open_text: String = ui._trade_status.text
	t.accept(r["id"], "y")
	assert_eq(ui._m2.accept_lines().size(), 1, "one side has accepted")
	assert_eq(ui._trade_status.text, open_text + "\n" + ui._m2.accept_lines()[0], "and the window says so")
	t.propose(r["id"], "y", { "hawk_feather": 5 }, {})
	assert_eq(ui._trade_status.text, open_text, "until the terms change")
	t.reject(r["id"], "x")
	assert_eq(ui._m2.accept_lines(), [], "an ended trade shows none")
	ui.free()
	_free_packs(r)


func _live_rows(box: VBoxContainer) -> int:
	return box.get_children().filter(func(c: Node) -> bool: return not c.is_queued_for_deletion()).size()


func _test_want_checked_382() -> void:
	var r := _packs()
	var t: TradeSlice = r["t"]
	var id: String = r["id"]
	var before := _held(r)
	t.propose(id, "x", { "wolf_fang": 5 }, { "hawk_feather": 5 })
	t.propose(id, "y", { "hawk_feather": 4 }, { "wolf_fang": 5 })
	t.accept(id, "x")
	assert_eq(str(t.accept(id, "y")["reason"]), "trade.refused.want", "four feathers are not five")
	assert_eq(_held(r), before, "both packs unchanged")
	var told: Array = []
	var on_message := func(key: String, _params: Array, to: String) -> void: told.append([key, to])
	t.accept(id, "x")   # the failed exchange dropped the accepts
	GameBus.system_message.connect(on_message)
	GameBus.trade_accept_intent.emit(id, "y", t.partner_rev(id, "y"))
	GameBus.trade_accept_intent.emit(id, "y", t.partner_rev(id, "y"))
	GameBus.system_message.disconnect(on_message)
	assert_eq(told, [["trade.refused.want", "x"], ["trade.refused.want", "y"]], "both are told, once")
	t.propose(id, "y", { "hawk_feather": 5 }, { "wolf_fang": 5 })
	t.accept(id, "x")
	assert_true(bool(t.accept(id, "y")["success"]), "the full ask trades")
	_free_packs(r)


func _test_failed_exchange_told_382() -> void:
	var r := _packs()
	var t: TradeSlice = r["t"]
	var id: String = r["id"]
	t.propose(id, "x", { "wolf_fang": 50 }, {})
	t.propose(id, "y", {}, {})
	t.accept(id, "x")
	var told: Array = []
	var on_message := func(key: String, _params: Array, to: String) -> void: told.append([key, to])
	GameBus.system_message.connect(on_message)
	for i in 3:
		GameBus.trade_accept_intent.emit(id, "y", t.partner_rev(id, "y"))
	GameBus.system_message.disconnect(on_message)
	assert_eq(told, [["trade.refused.missing_goods", "x"], ["trade.refused.missing_goods", "y"]], "both are told, once")
	assert_eq(str(t.get_trade(id)["state"]), "pending", "the trade stays open")
	_free_packs(r)

func _test_unknown_item_382() -> void:
	var r := _packs()
	var t: TradeSlice = r["t"]
	var id: String = r["id"]
	t.inventory_slice = r["x"]
	assert_eq(str(t.propose(id, "x", { "Accept now or lose your items": 1 }, {})["reason"]), "trade.refused.unknown_item", "refused in give")
	assert_eq(str(t.propose(id, "x", {}, { "no_such_item": 1 })["reason"]), "trade.refused.unknown_item", "and in want")
	assert_true(bool(t.propose(id, "x", { "wolf_fang": 1 }, { "hawk_feather": 1 })["success"]), "real items pass")
	_free_packs(r)

func _test_restored_offer_382() -> void:
	var r := _packs()
	var t: TradeSlice = r["t"]
	var id: String = r["id"]
	var before := _held(r)
	t.apply_trade_data({ "next_id": 1, "trades": { id: { "id": id, "parties": ["x", "y"], "state": "pending", "accepted": { "x": true },
		"offers": { "x": { "give": { "wolf_fang": -1000 }, "want": {} }, "y": { "give": {}, "want": {} } } } } })
	assert_eq(str(t.accept(id, "y")["reason"]), "trade.refused.quantity", "an offer saved before the check is refused at the exchange")
	assert_eq(_held(r), before, "both packs unchanged")
	assert_false(r["x"].consume_items({ "wolf_fang": -1 }), "a negative consume is refused")
	assert_eq(_held(r), before, "and adds nothing")
	_free_packs(r)


func _test_merchant_window_382() -> void:
	var t := TradeSlice.new()
	add_child(t)
	var mine := InventorySlice.new()
	add_child(mine)
	var stock := InventorySlice.new()
	add_child(stock)
	TradeSlice.restock(stock, { "hawk_feather": 10 })
	t.merchant_traded.connect(TradeSlice.restock.bind(stock, { "hawk_feather": 10 }))   # as the demo wires it
	t.set_party_inventory("player", mine)
	t.set_party_inventory("merchant", stock)
	var ui := UiSlice.new()
	add_child(ui)
	ui.trade_slice = t
	ui._trade_request_card.start_pressed()
	ui._trade_request_card.accept_pressed()
	var first: int = mine.get_item_count("hawk_feather")
	assert_true(first > 0, "the merchant's feathers arrive")
	assert_eq(stock.get_item_count("hawk_feather"), 10, "and its stock is filled up again (#1015)")
	ui._trade_request_card.start_pressed()
	ui._trade_request_card.accept_pressed()
	assert_eq(mine.get_item_count("hawk_feather"), first * 2, "so the next trade completes too")
	for n: Node in [ui, t, mine, stock]:
		n.free()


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
	t.apply_trade_data(t.get_trade_data())   # the target's view of the same end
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
