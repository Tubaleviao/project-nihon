## Net harness step for Phase 236 (the Barber), split out of `net_harness.gd` for its line cap. The harness runs one
## client process, so the host's view of the client's body is the "second viewer" of the roadmap criterion: the client
## changes its hair colour with a dye the host gave it, and the host's record (what it tells every peer in range) and
## the client's own avatar both show the new colour, and the dye is used up. Phase 375: the host stands a Stylist Bench
## beside the client first; without one in reach the dye would be refused.
extends RefCounted

const BarberRules := preload("res://src/character/barber_rules.gd")

const TAG := "barber_color_synced"
const DETAIL := "dye_used_colour_seen"
const DYE := "GoldHairDye"
const COLOR := 49   # the gold family's first colour; the client was created with 41 (chestnut)

func barber_color_synced(h: Node) -> void:
	if h._role == "host":
		await _host(h)
	else:
		await _client(h)

func _host(h: Node) -> void:
	await h._await_settle(1.0 * h._time_scale)
	var pid: String = h._live_bound_id()
	if pid == "":
		h._report(TAG, "fail", "no_connected_peer")
		return
	var bag: Node = h._root._registry.get_inventory(pid)
	var at: Variant = h._root._chest_wiring.player_pos(pid)
	var bench: String = h._root._station.place_station(BarberRules.station(), (at as Vector3) + Vector3(1.5, 0.0, 0.0)) if at is Vector3 else ""
	if bag == null or bench == "" or not bag.add_item(DYE, 1):
		h._report(TAG, "fail", "grant_failed")
		return
	h._root._chest_wiring._push_inventory(pid)
	var ok: bool = await h._await_until(func(): return int(h._root._registry.look_of(pid).get("hairColor", -1)) == COLOR, h._step_timeout() * 2.0)
	var used: bool = ok and int(bag.get_item_count(DYE)) == 0
	h._root._station.remove_station(bench)
	h._report(TAG, h.verdict(ok and used, true), DETAIL if ok and used else ("colour_not_changed-%s" % str(h._root._registry.look_of(pid).get("hairColor", -1)) if not ok else "dye_not_used"))

func _client(h: Node) -> void:
	await h._await_settle(1.0 * h._time_scale)
	var held: bool = await h._await_until(func(): return int(h._root._inventory.get_item_count(DYE)) > 0, h._step_timeout())
	if not held:
		h._report(TAG, "fail", "dye_not_received")
		return
	GameBus.barber_intent.emit("color", COLOR, "")
	var seen: bool = await h._await_until(func(): return int(h._root._creation_wiring.own_state().get("hairColor", -1)) == COLOR, h._step_timeout() * 2.0)
	var iid: String = h._root._character.get_player_character()
	var app: Dictionary = h._root._character.get_appearance(iid) if iid != "" else {}
	var body: bool = seen and int(app.get("hairColor", -1)) == COLOR
	var used: bool = await h._await_until(func(): return int(h._root._inventory.get_item_count(DYE)) == 0, h._step_timeout())
	h._report(TAG, h.verdict(seen and body and used, true), DETAIL if seen and body and used else ("not_seen" if not seen else ("body_not_dressed-%s" % str(app.get("hairColor", -1)) if not body else "dye_kept")))
