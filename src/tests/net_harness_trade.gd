extends RefCounted
## Phase 382 — a client sends an offer with a negative quantity: the host refuses it (the client is told why), no
## offer is recorded and its pack does not change. An honest offer in the same trade then completes, so the refusal is
## the quantity's and not a broken trade.
## Phase 395 — `trade_packs_match`: that trade's completion is the moment both sides read the client's pack, the host its
## record and the client the pack it shows, and the two are the same without waiting for any later sync.

const ITEM := "wolf_fang"
const DETAIL := "tampered-refused-honest-completed"

## The client's pack when its trade completed, "" before that.
var _pack_then: String = ""

func trade_tampered_refused(h: Node) -> void:
	var host: bool = h._role == "host"
	var pid: String = h._live_bound_id() if host else ""
	var on_completed := func(_trade: Dictionary) -> void:
		var pack: Node = h._root._trade._inventory_for(pid) if host else h._root._inventory
		if pack != null and _pack_then == "":
			_pack_then = pack_text(pack.get_contents())
	GameBus.trade_completed.connect(on_completed)
	if host:
		await _host(h)
	else:
		await _client(h)
	# The trade reaches the client before its completion packet does.
	var read: bool = await h._await_until(func() -> bool: return _pack_then != "", h._step_timeout() * 3.0)
	GameBus.trade_completed.disconnect(on_completed)
	h._report("trade_packs_match", h.verdict(read and _pack_then.contains(ITEM + ":"), true), _pack_then if read else "never_completed")

## Every item and its count, in one order on both sides, on one line.
static func pack_text(contents: Dictionary) -> String:
	var ids := contents.keys().filter(func(id: Variant) -> bool: return int(contents[id]) > 0)
	ids.sort()
	return ",".join(ids.map(func(id: Variant) -> String: return "%s:%d" % [id, int(contents[id])]))

func _host(h: Node) -> void:
	var trade: Node = h._root._trade
	var pid: String = h._live_bound_id()
	var pack: Node = trade._inventory_for(pid) if pid != "" else null
	if pack == null:
		h._report("trade_tampered_refused", "fail", "no_connected_peer")
		return
	trade.position_of = Callable()   # the dedicated host has no body: the range rule is the suite's
	var had: int = pack.get_item_count(ITEM)
	h._root._inventory.add_item(ITEM, 1)
	var made: Dictionary = trade.request_trade("player", pid)
	var id := str(made.get("trade_id", ""))
	if not bool(made.get("success", false)):
		h._report("trade_tampered_refused", "fail", "request_refused:" + str(made.get("reason", "")))
		return
	if not await h._await_until(func() -> bool: return str(trade.get_trade(id).get("state", "")) == "pending", h._step_timeout() * 3.0):
		h._report("trade_tampered_refused", "fail", "never_opened")
		return
	trade.propose(id, "player", { ITEM: 1 }, {})
	# The first offer the host records from the client must be the honest one, sent after the refusal came back.
	if not await h._await_until(func() -> bool: return trade.get_trade(id).get("offers", {}).has(pid), h._step_timeout() * 3.0):
		h._report("trade_tampered_refused", "fail", "no_honest_offer")
		return
	var offer: Dictionary = trade.get_trade(id)["offers"][pid]
	var clean: bool = (offer["give"] as Dictionary).is_empty() and pack.get_item_count(ITEM) == had
	trade.accept(id, "player")
	var done: bool = await h._await_until(func() -> bool: return str(trade.get_trade(id).get("state", "")) == "completed", h._step_timeout() * 3.0)
	var got: int = pack.get_item_count(ITEM) - had
	var ok: bool = clean and done and got == 1
	h._report("trade_tampered_refused", h.verdict(ok, true), DETAIL if ok else "clean=%s done=%s got=%d" % [clean, done, got])

func _client(h: Node) -> void:
	var trade: Node = h._root._trade
	if not await h._await_until(func() -> bool: return not trade.request_for("player").is_empty(), h._step_timeout() * 3.0):
		h._report("trade_tampered_refused", "fail", "request_not_synced")
		return
	var id := str(trade.request_for("player")["id"])
	var told: Array = []
	var on_message := func(key: String, _params: Array, _to: String) -> void: told.append(key)
	GameBus.system_message.connect(on_message)
	trade.accept(id, "player")
	var offered: bool = await h._await_until(func() -> bool: return trade.partner_rev(id, "player") > 0, h._step_timeout() * 3.0)
	trade.propose(id, "player", { ITEM: -1000 }, {})
	var refused: bool = offered and await h._await_until(func() -> bool: return told.has("trade.refused.quantity"), h._step_timeout() * 3.0)
	GameBus.system_message.disconnect(on_message)
	if not refused:
		h._report("trade_tampered_refused", "fail", "offered=%s told=%s" % [offered, told])
		return
	trade.propose(id, "player", {}, { ITEM: 1 })
	trade.accept(id, "player")
	var done: bool = await h._await_until(func() -> bool: return str(trade.get_trade(id).get("state", "")) == "completed", h._step_timeout() * 3.0)
	h._report("trade_tampered_refused", h.verdict(done, true), DETAIL if done else "never_completed")
