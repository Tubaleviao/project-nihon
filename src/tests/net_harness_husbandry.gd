extends RefCounted
## Phase 352 — net-harness step `husbandry_young_collect`: the host gives the client two tame boars and their food; the
## client feeds both and sees a small young one. The host advances the world clock past the growth time and the client
## sees it grown, then collects a parent's produce into its pack. The clock and the animals are put back after.

const HusbandryRules := preload("res://src/creature/husbandry_rules.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")

const TAG := "husbandry_young_collect"
const DETAIL := "fed-young-grown-collected"
const ADVANCE_DAYS := 2.0

func husbandry_young_collect(h: Node) -> void:
	await h._await_settle(1.0 * h._time_scale)
	if h._role == "host":
		await _host(h)
	else:
		await _client(h)

func _host(h: Node) -> void:
	var w: Object = h._root._husbandry_wiring
	var pid: String = h._live_bound_id()
	var pack: Node = h._root._registry.get_inventory(pid) if pid != "" else null
	var at: Variant = h._root._chest_wiring.player_pos(pid) if pid != "" else null
	if pack == null or not (at is Vector3):
		h._report(TAG, "fail", "no_owner")
		return
	var ids: Array = ["creature_harness_boar_a", "creature_harness_boar_b"]
	for i in ids.size():
		var spot: Vector3 = (at as Vector3) + Vector3(1.0 + i, 0.0, 0.0)
		w.records[ids[i]] = w._record("ForestBoar", pid, WorldPos.from_world(spot.x, spot.y, spot.z))
		w._place(ids[i], w.records[ids[i]])
	# The harness client's recorded height is not the ground under its boars: reach is measured level here (the suite
	# holds the real check).
	w.position_of = func(who: String) -> Variant:
		var p: Variant = h._root._chest_wiring.player_pos(who)
		if who == pid and p is Vector3:
			p.y = h._root._creature.get_instance_position(ids[0]).y
		return p
	pack.add_item("Marrowroot", 2)
	h._root._station_wiring.push_inventory(pid)
	var born: bool = await h._await_until(func() -> bool:
		return w.records.keys().any(func(id: String) -> bool: return id.begins_with("creature_young")), h._step_timeout() * 5.0)
	await h._await_settle(4.0 * h._time_scale)   # the client sees the young one small before the clock moves
	h._root._clock.time_days += ADVANCE_DAYS
	h._root._networking.broadcast_world_clock(h._root._clock.time_days)
	var gave: bool = born and await h._await_until(func() -> bool:
		return ids.any(func(id: String) -> bool: return not bool(w.records[id]["fed"])), h._step_timeout() * 5.0)
	await h._await_settle(1.0 * h._time_scale)
	h._root._clock.time_days -= ADVANCE_DAYS   # the later steps keep their day
	h._root._networking.broadcast_world_clock(h._root._clock.time_days)
	w.position_of = Callable()
	for id: String in w.records.keys():
		w.records.erase(id)
		h._root._creature.despawn_instance(id)
		GameBus.creature_retired.emit(id)
	h._report(TAG, h.verdict(gave, true), DETAIL if gave else "born%d-records%d" % [int(born), w.records.size()])

func _client(h: Node) -> void:
	var w: Object = h._root._husbandry_wiring
	var inv: Node = h._root._inventory
	var adults := func() -> Array:
		return w.view.keys().filter(func(id: String) -> bool: return bool(w.view[id].get("mine", false)) and str(id).begins_with("creature_harness"))
	var young := func() -> String:
		for id: String in w.view:
			if bool(w.view[id].get("mine", false)) and id.begins_with("creature_young"):
				return id
		return ""
	var scale_of := func(id: String) -> float:
		var inst: Dictionary = h._root._creature.instance_record(id)
		return float(inst.get("scale", 1.0)) if not inst.is_empty() else -1.0
	if not await h._await_until(func() -> bool: return inv.get_item_count("Marrowroot") >= 2 and (adults.call() as Array).size() >= 2, h._step_timeout() * 2.0):
		h._report(TAG, "fail", "no_food_or_animals-%d" % (adults.call() as Array).size())
		return
	var pair: Array = adults.call()
	pair.sort()
	var had: int = inv.get_item_count("Marrowroot")
	for i in 2:
		for attempt in 4:
			if inv.get_item_count("Marrowroot") <= had - i - 1:
				break
			await h._await_settle(1.0)
			GameBus.husbandry_intent.emit("feed", { "id": pair[i] }, "")
			await h._await_until(func() -> bool: return inv.get_item_count("Marrowroot") <= had - i - 1, 3.0)
	var small: bool = await h._await_until(func() -> bool:
		return young.call() != "" and bool(w.view[young.call()].get("young", false)) and is_equal_approx(scale_of.call(young.call()), HusbandryRules.num("youngScale")), h._step_timeout() * 2.0)
	var grown: bool = small and await h._await_until(func() -> bool:
		return young.call() != "" and not bool(w.view[young.call()].get("young", true)) and is_equal_approx(scale_of.call(young.call()), 1.0), h._step_timeout() * 4.0)
	var got := false
	for attempt in 4:
		if not grown or got:
			break
		await h._await_settle(1.0)
		GameBus.husbandry_intent.emit("collect", { "id": pair[0] }, "")
		got = await h._await_until(func() -> bool: return inv.get_item_count("Truffle") >= 1, 3.0)
	h._report(TAG, h.verdict(got, true), DETAIL if got else "had%d-left%d-small%d-grown%d" % [had, inv.get_item_count("Marrowroot"), int(small), int(grown)])
