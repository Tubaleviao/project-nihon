## Net harness step for writing at a Writing Station (Phase 332), split out of `net_harness.gd` for its line cap.
## The host gives the client's player a known technology and the book's cost and stands a writing station beside the
## body; the client asks to write the book and receives it, and the host's record shows the cost paid.
extends RefCounted

const WritingRules := preload("res://src/technology/writing_rules.gd")
const TAG := "write_book_at_station"
const READY := "book_write"   # the ready id is "harness_ready:" + this, and a harvest id is at most 32 characters
const DETAIL := "book-written-at-station"
const BOOK := "BookTechBasicCarpentry"
const TECH := "TechBasicCarpentry"
const STATION := "writing station"

func write_book_at_station(h: Node) -> void:
	await h._await_settle(1.0 * h._time_scale)
	var cost: Dictionary = WritingRules.cost("Book")
	if h._role == "host":
		var bound: String = h._live_bound_id()
		var pack: Node = h._root._registry.get_inventory(bound) if bound != "" else null
		if pack == null:
			h._report(TAG, "fail", "no_owner")
			return
		for item: String in cost:
			pack.add_item(item, int(cost[item]))
		h._root._technology.learn("technology", TECH, bound)
		h._root._chest_wiring._push_inventory(bound)
		var came: bool = await h._await_client_ready(READY, bound)
		await h._await_settle(1.0 * h._time_scale)
		var at: Variant = h._root._chest_wiring.player_pos(bound)
		var placed := ""
		if came and at is Vector3:
			placed = h._root._station.place_station(STATION, (at as Vector3) + Vector3(1.5, 0.0, 0.0))
		var wrote: bool = placed != "" and await h._await_until(func() -> bool: return int(pack.get_item_count(BOOK)) >= 1, h._step_timeout() * 3.0)
		var paid := true
		for item: String in cost:
			paid = paid and int(pack.get_item_count(item)) == 0
		if placed != "":
			h._root._station.remove_station(placed)
		var ok: bool = wrote and paid
		h._report(TAG, h.verdict(ok, true), DETAIL if ok else "came%d-placed%d-wrote%d-paid%d" % [int(came), int(placed != ""), int(wrote), int(paid)])
		return
	var inv: Node = h._root._inventory
	var have: bool = await h._await_until(func() -> bool:
		for item: String in cost:
			if inv.get_item_count(item) < int(cost[item]):
				return false
		return h._root._technology.is_unlocked(TECH), h._step_timeout() * 2.0)
	if not have:
		h._report(TAG, "fail", "no_inputs")
		return
	h._report_actual = true
	h._report_position()
	await h._await_settle(2.0 * h._time_scale)
	var announced := {}
	var found: bool = await h._await_until(func() -> bool:
		h._announce_ready(READY, announced)
		for st: Dictionary in h._root._station.get_all_stations():
			if str(st.get("type", "")) == STATION:
				return true
		return false, h._step_timeout() * 4.0)
	if found:
		GameBus.writing_intent.emit("write", BOOK, "")
	var got: bool = found and await h._await_until(func() -> bool: return inv.get_item_count(BOOK) >= 1, h._step_timeout() * 3.0)
	h._report_actual = false
	h._report(TAG, h.verdict(got, true), DETAIL if got else "station%d-got%d" % [int(found), int(got)])
