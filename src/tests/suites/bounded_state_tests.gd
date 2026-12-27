extends "res://src/tests/test_support.gd"
## Phase 390 — the state every player is sent stays bounded: finished trades, open proposals, listings per seller.

const NetSession := preload("res://src/networking/net_session.gd")
const I18n := preload("res://src/core/i18n.gd")

func register() -> void:
	_run_test("bounded (390): 1000 finished trades leave the table empty", _test_finished_trades_pruned)
	_run_test("bounded (390): a finished trade is synced once and stays readable, moves nothing twice", _test_finished_trade_reported)
	_run_test("bounded (390): a save full of finished trades is cleaned on load", _test_old_save_pruned)
	_run_test("bounded (390): starting with the merchant again replaces the open offer", _test_merchant_trades_replaced)
	_run_test("bounded (390): a player is sent only its own trades, and only when they change", _test_trades_per_peer)
	_run_test("bounded (390): the next proposal over a cap is refused, and the author told", _test_proposal_caps)
	_run_test("bounded (390): closed proposals and the decisions log keep the newest", _test_closed_proposals_pruned)
	_run_test("bounded (390): the next listing over the seller's cap is refused, items kept", _test_listing_cap)
	_run_test("bounded (390): the refusals have a text in every locale", _test_refusal_texts)


func _test_finished_trades_pruned() -> void:
	var t := TradeSlice.new()
	add_child(t)
	var x := InventorySlice.new()
	add_child(x)
	var y := InventorySlice.new()
	add_child(y)
	x.add_item("wolf_fang", 1)
	t.set_party_inventory("x", x)
	t.set_party_inventory("y", y)
	t.set_skill("Trade", "master")
	var largest := [0]
	var on_sync := func(d: Dictionary) -> void: largest[0] = maxi(largest[0], d["trades"].size())
	GameBus.trade_synced.connect(on_sync)
	for i in 1000:
		var id := t.start_trade("x", "y")
		if i % 2 == 0:
			t.propose(id, "x", {}, {})
			t.propose(id, "y", {}, {})
			t.accept(id, "x")
			var done := bool(t.accept(id, "y")["success"])
			if not done:
				assert_true(done, "trade %d completes" % i)
		else:
			t.reject(id, "x")
	GameBus.trade_synced.disconnect(on_sync)
	assert_eq(t._trades.size(), 0, "the table is empty")
	assert_eq((t.get_trade_data()["trades"] as Dictionary).size(), 0, "so are the save and the snapshot")
	assert_true(t._finished.size() <= TradeSlice.FINISHED_KEPT, "the recent ones kept for a window are few (%d)" % t._finished.size())
	assert_eq(largest[0], 1, "no sync ever carried more than the one live trade")
	for n in [t, x, y]:
		n.free()


func _test_finished_trade_reported() -> void:
	var t := TradeSlice.new()
	add_child(t)
	var client := TradeSlice.new()
	add_child(client)
	client.is_authoritative = false
	var id := t.start_trade("x", "y")
	assert_eq(str(client.get_trade(id)["state"]), "pending", "the client has the open trade")
	t.reject(id, "y")
	assert_eq(str(client.get_trade(id)["state"]), "rejected", "the client learns how it ended")
	assert_eq(client._trades.size(), 0, "and keeps no live record of it")
	assert_eq(str(t.accept(id, "x")["reason"]), "rejected", "a late accept is told so")
	assert_eq(str(t.propose(id, "x", { "wolf_fang": 1 }, {})["reason"]), "rejected", "and so is a late offer")
	assert_eq(str(t.reject(id, "x")["reason"]), "rejected", "and a second reject")
	var other := t.start_trade("x", "z")
	assert_eq(str(client.get_trade(id)["state"]), "rejected", "the next sync does not take the ended trade from the window")
	assert_true(client._trades.has(other), "which has the new one")
	client.free()
	t.free()


func _test_old_save_pruned() -> void:
	var t := TradeSlice.new()
	add_child(t)
	var saved := {}
	for i in 200:
		saved["trade_%d" % i] = { "id": "trade_%d" % i, "parties": ["x", "y"], "offers": {}, "accepted": {},
			"state": "completed" if i % 2 == 0 else "rejected" }
	saved["trade_200"] = { "id": "trade_200", "parties": ["x", "y"], "offers": {}, "accepted": {}, "state": "pending" }
	saved["trade_201"] = "junk"
	t.apply_trade_data({ "trades": saved, "next_id": 202 })
	assert_eq(t._trades.keys(), ["trade_200"], "only the open trade stays")
	assert_eq(t.start_trade("x", "z"), "trade_202", "ids go on from the save")
	t.free()


func _test_merchant_trades_replaced() -> void:
	var t := TradeSlice.new()
	add_child(t)
	var last := ""
	for i in 50:
		last = t.start_trade("player", "merchant")
	assert_eq(t._trades.keys(), [last], "only the newest merchant trade is open")
	var other := t.start_trade("player", "y")
	t.start_trade("player", "merchant")
	assert_eq(str(t.get_trade(other)["state"]), "pending", "a trade with a player is not touched")
	t.free()


func _test_trades_per_peer() -> void:
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.HOST
	var wire := MemoryTransport.new([5, 6, 7])
	n.set_transport(wire)
	n.set_player_id(5, "a")
	n.set_player_id(6, "b")
	var trade := func(id: String, p: String, q: String) -> Dictionary:
		return { "id": id, "parties": [p, q], "offers": {}, "accepted": {}, "state": "pending" }
	var data := { "trades": { "trade_0": trade.call("trade_0", "a", "c"), "trade_1": trade.call("trade_1", "b", "c") }, "next_id": 2 }
	var sent := func(peer: int, type: String) -> Array:
		return wire.outbox.filter(func(o: Dictionary) -> bool: return int(o["peer_id"]) == peer and str(o["payload"].get("type", "")) == type)
	n._on_trade_synced(data)
	assert_eq((sent.call(5, "trade_synced")[0]["payload"]["data"]["trades"] as Dictionary).keys(), ["trade_0"], "a gets a's trade")
	assert_eq((sent.call(6, "trade_synced")[0]["payload"]["data"]["trades"] as Dictionary).keys(), ["trade_1"], "b gets b's")
	assert_eq(sent.call(7, "trade_synced").size(), 0, "a connection with no player gets none")
	data["trades"]["trade_1"]["state"] = "completed"
	n._on_trade_synced(data)
	assert_eq(sent.call(5, "trade_synced").size(), 1, "a is not told of b's change")
	assert_eq(sent.call(6, "trade_synced").size(), 2, "b is")
	data["trades"].erase("trade_0")
	n._on_trade_synced(data)
	assert_true((sent.call(5, "trade_synced").back()["payload"]["data"]["trades"] as Dictionary).is_empty(), "a trade that is gone is taken from its party")
	n._on_trade_completed(trade.call("trade_1", "b", "c"))
	assert_eq([sent.call(5, "trade_completed").size(), sent.call(6, "trade_completed").size()], [0, 1], "a completed trade goes to its parties")
	n._m1._on_peer_disconnected(5)
	assert_false(n._m3._trade_views.has(5), "a peer that left is forgotten")
	assert_eq(NetSession.trades_of(data, "")["trades"], {}, "no player, no trades")
	n.free()


func _test_proposal_caps() -> void:
	var p := ProposalSlice.new()
	add_child(p)
	var per: int = p.limits["openPerAuthor"]
	var cap: int = p.limits["open"]
	assert_eq(p.limits, GameData.WORLD_SYSTEMS["GovernanceSystem"].get("limits"), "the caps are the fabric's")
	var told: Array = []
	var on_msg := func(key: String, _args: Array, target: String) -> void: told.append([key, target])
	GameBus.system_message.connect(on_msg)
	for i in per:
		assert_true(p.submit_proposal("alice", "T%d" % i, "") != "", "proposal %d is taken" % i)
	assert_eq(p.submit_proposal("alice", "One more", ""), "", "the next one of the same author is not")
	GameBus.proposal_submit_intent.emit("alice", "One more", "")
	assert_eq(told, [["proposal.refused.author", "alice"]], "a client's author is told why")
	var i := 0
	while p.get_all_proposals().size() < cap:
		p.submit_proposal("author_%d" % i, "T", "")
		i += 1
	assert_eq(p.submit_proposal("zoe", "T", ""), "", "the next one over the total is refused")
	assert_eq(str(p.submit_refusal("zoe", "T", "")["key"]), "proposal.refused.full", "for that reason")
	told.clear()
	GameBus.proposal_submit_intent.emit("zoe", "  ", "a text")
	assert_eq(told, [["proposal.refused.title", "zoe"]], "a client's proposal with a blank title is refused by the host")
	assert_eq(str(p.submit_refusal("zoe", "x".repeat(int(p.limits["titleChars"]) + 1), "")["key"]), "proposal.refused.length", "a long title is refused")
	assert_eq(str(p.submit_refusal("zoe", "T", "x".repeat(int(p.limits["bodyChars"]) + 1))["key"]), "proposal.refused.length", "a long text is refused")
	for id in p._proposals:
		p._proposals[id]["expires_at"] = 0.0
	p.expire_proposals()
	assert_true(p.submit_proposal("alice", "Again", "") != "", "lapsed proposals free their places")
	GameBus.system_message.disconnect(on_msg)
	p.free()


func _test_closed_proposals_pruned() -> void:
	var p := ProposalSlice.new()
	add_child(p)
	var kept: int = p.limits["closedKept"]
	var logged: int = p.limits["decisionsKept"]
	var saved := {}
	for i in kept + 30:
		saved["proposal_%d" % i] = { "id": "proposal_%d" % i, "author": "a", "title": "T", "body": "", "votes": {},
			"state": "accepted" if i < 5 else "expired", "submitted_at": float(i), "expires_at": 0.0 }
	saved["proposal_900"] = { "id": "proposal_900", "author": "a", "title": "T", "body": "", "votes": {}, "state": "proposed",
		"submitted_at": 0.0, "expires_at": 9999999999.0 }
	var entries: Array = range(logged + 10).map(func(i: int) -> Dictionary: return { "proposal_id": "proposal_%d" % i })
	p.apply_governance_data({ "proposals": saved, "decisions_log": entries, "next_id": 901 })
	assert_eq(p._proposals.size(), kept + 1, "the closed ones past the cap go")
	assert_true(p.is_open("proposal_900"), "an open one is never pruned")
	assert_true(p._proposals.has("proposal_0"), "ratified ones outlast lapsed ones")
	assert_true(not p._proposals.has("proposal_5") and p._proposals.has("proposal_%d" % (kept + 29)), "the oldest lapsed ones go first")
	assert_eq(p.get_decisions_log().size(), logged, "the log is capped")
	assert_eq(str(p.get_decisions_log().back()["proposal_id"]), "proposal_%d" % (logged + 9), "keeping the newest")
	p.free()


func _test_listing_cap() -> void:
	var m := MarketSlice.new()
	add_child(m)
	var inv := InventorySlice.new()
	add_child(inv)
	assert_eq(m.max_per_seller, int(GameData.WORLD_SYSTEMS["MarketSystem"].get("maxListingsPerSeller")), "the cap is the fabric's")
	inv.add_item("wolf_fang", m.max_per_seller + 2)
	m.set_party_inventory("s", inv)
	m.set_party_inventory("other", inv)
	var first := ""
	for i in m.max_per_seller:
		var id := m.list_item("s", "wolf_fang", 1, 1.0)
		first = id if i == 0 else first
	assert_eq(m.get_listings().size(), m.max_per_seller, "every listing up to the cap is taken")
	assert_eq(m.list_item("s", "wolf_fang", 1, 1.0), "", "the next one is refused")
	assert_eq(inv.get_item_count("wolf_fang"), 2, "and its item stays in the bag")
	var told: Array = []
	var on_msg := func(key: String, args: Array, target: String) -> void: told.append([key, args, target])
	GameBus.system_message.connect(on_msg)
	GameBus.market_list_intent.emit("s", "wolf_fang", 1, 1.0)
	GameBus.system_message.disconnect(on_msg)
	assert_eq(told, [["market.refused.limit", [m.max_per_seller], "s"]], "a client's seller is told why")
	assert_true(m.list_item("other", "wolf_fang", 1, 1.0) != "", "another seller is not affected")
	assert_true(bool(m.buy(first, "other")["success"]), "one sells")
	assert_true(m.list_item("s", "wolf_fang", 1, 1.0) != "", "which frees its place")
	m.free()
	inv.free()


func _test_refusal_texts() -> void:
	var cat: Dictionary = I18n.parse_csv(I18n.CATALOG_PATH)["catalog"]
	for key in ["proposal.refused.author", "proposal.refused.full", "proposal.refused.length", "proposal.refused.title", "market.refused.limit"]:
		for loc in ["en", "pt_BR"]:
			assert_true(str((cat[loc] as Dictionary).get(key, "")) != "", "%s exists in %s" % [key, loc])
