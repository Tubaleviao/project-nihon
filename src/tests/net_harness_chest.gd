extends RefCounted
## Phase 404 — net-harness step `chest_stored`: the host stands a chest that belongs to the client at the client's feet and
## gives it two Ferrite. The client opens it and asks to store more than it holds (refused: its tutorial hears nothing),
## then stores the two, and its own `store_item` step completes from the host's word that the deposit was accepted.

const TutorialRules := preload("res://src/tutorial/tutorial_rules.gd")

const TAG := "chest_stored"
const DETAIL := "refused-silent-accepted-completes"
const ITEM := "Ferrite"
const QTY := 2
const STEP_ID := "store_item"
const FIXTURE := "user://net_harness/tutorial_chest.json"

func chest_stored(h: Node) -> void:
	await h._await_settle(1.0 * h._time_scale)
	if h._role == "host":
		await _host(h)
	else:
		await _client(h)

func _host(h: Node) -> void:
	var pid: String = h._live_bound_id()
	var peer: int = h._peer_id()
	var got_pos: bool = await h._await_until(func() -> bool: return not h._root._networking.get_last_known_exact(peer).is_empty(), h._step_timeout())
	var at: Variant = h._root._chest_wiring.player_pos(pid) if got_pos else null
	if not (at is Vector3) or pid == "":
		h._report(TAG, "fail", "no_client_position")
		return
	h._root._chest_wiring._placing_for = pid   # as `place_for` registers a chest to its placer
	var id: String = h._root._station.place_station("chest", h._root._station.snap_to_grid(at))
	h._root._chest_wiring._placing_for = ""
	var pack: Node = h._root._registry.get_inventory(pid)
	var had: int = pack.get_item_count(ITEM)
	pack.add_item(ITEM, QTY)
	h._root._chest_wiring._push_inventory(pid)
	var results: Array = []
	var on_resolved := func(who: String, action: String, ok: bool, _reason: String) -> void:
		if who == pid and action == "put":
			results.append(ok)
	GameBus.chest_resolved.connect(on_resolved)
	var stored: bool = await h._await_until(func() -> bool: return results.has(true), h._step_timeout() * 3.0)
	await h._await_settle(1.0 * h._time_scale)
	GameBus.chest_resolved.disconnect(on_resolved)
	var held: bool = h._root._chests.items_of(id) == { ITEM: QTY } and pack.get_item_count(ITEM) == had
	var refused_first: bool = not results.is_empty() and results[0] == false
	h._root._chests.take(pid, id, ITEM, QTY)
	pack.consume_items({ ITEM: QTY })
	h._root._station.remove_station(id)
	h._root._chest_wiring._push_inventory(pid)
	var ok: bool = stored and held and refused_first
	h._report(TAG, h.verdict(ok, true), DETAIL if ok else "chest_%s-stored%d-held%d-refused%d" % [id, int(stored), int(held), int(refused_first)])

func _client(h: Node) -> void:
	var slice: Node = h._root._tutorial_wiring.slice
	var inv: Node = h._root._inventory
	var kept: Array = [slice.path, slice.state]
	slice.path = FIXTURE
	slice.state = { "enabled": true, "done": _ids_before(STEP_ID), "dismissed": [] }
	var heard: Array = []
	var on_event := func(kind: String, _params: Dictionary) -> void:
		if kind == TAG:
			heard.append(true)
	GameBus.tutorial_event.connect(on_event)
	var armed: bool = await h._await_until(func() -> bool: return inv.get_item_count(ITEM) >= QTY, h._step_timeout() * 2.0)
	var open: bool = false
	for _try in 4:
		GameBus.chest_intent.emit("use", {}, "")
		open = await h._await_until(func() -> bool: return not h._root._chest_wiring.view().is_empty(), 3.0)
		if open:
			break
	GameBus.chest_intent.emit("put", { "item": ITEM, "qty": inv.get_item_count(ITEM) + 50 }, "")
	await h._await_settle(1.5 * h._time_scale)
	var silent: bool = heard.is_empty() and not slice.is_done(STEP_ID)
	GameBus.chest_intent.emit("put", { "item": ITEM, "qty": QTY }, "")
	var done: bool = await h._await_until(func() -> bool: return slice.is_done(STEP_ID), h._step_timeout() * 2.0)
	GameBus.tutorial_event.disconnect(on_event)
	GameBus.chest_intent.emit("close", {}, "")
	slice.path = kept[0]
	slice.state = kept[1]
	DirAccess.remove_absolute(ProjectSettings.globalize_path(FIXTURE))
	await h._await_settle(1.0 * h._time_scale)
	var ok: bool = armed and open and silent and done
	h._report(TAG, h.verdict(ok, true), DETAIL if ok else "armed%d-open%d-silent%d-done%d" % [int(armed), int(open), int(silent), int(done)])

## Every step before `id` in fabric order.
static func _ids_before(id: String) -> Array:
	var out: Array = []
	for s: Dictionary in TutorialRules.steps():
		if str(s["id"]) == id:
			break
		out.append(str(s["id"]))
	return out
