extends RefCounted
## Phase 350 — net-harness step `campfire_synced`: the client places a campfire and feeds it a branch; it sees it lit,
## and a second fire the host lit (one it had no hand in) lit too. The host advances the world clock past both burn
## times and the client sees them out, then takes its own back up, after which the clock is set right again.

const LightRules := preload("res://src/world/light_rules.gd")

const TAG := "campfire_synced"
const DETAIL := "placed-fed-lit-out"
const ADVANCE_DAYS := 2.0
## How long the host-lit fire burns: past everything the client does before the clock moves, short of the advance.
const HOST_FIRE_DAYS := 1.0
const HOST_FIRE_M := 20.0

func campfire_synced(h: Node) -> void:
	await h._await_settle(1.0 * h._time_scale)
	if h._role == "host":
		await _host(h)
	else:
		await _client(h)

static func _fires(h: Node) -> Array:
	return h._root._station.get_all_stations().filter(func(s: Dictionary) -> bool: return str(s["type"]) == "campfire")

static func _lit(h: Node) -> int:
	var now: float = h._root._clock.time_days
	return _fires(h).filter(func(s: Dictionary) -> bool: return LightRules.is_lit(float(s.get("until", 0.0)), now)).size()

func _host(h: Node) -> void:
	var pid: String = h._live_bound_id()
	var pack: Node = h._root._registry.get_inventory(pid) if pid != "" else null
	if pack == null:
		h._report(TAG, "fail", "no_owner")
		return
	var here: Vector3 = h._root._player.get_position()
	var mine: String = h._root._station.place_station("campfire", here + Vector3(HOST_FIRE_M, 0.0, HOST_FIRE_M), str(h._root._registry.local_player_id))
	h._root._station.set_until(mine, h._root._clock.time_days + HOST_FIRE_DAYS)
	h._root._station_wiring.rebroadcast(mine)
	pack.add_item("Campfire", 1)
	pack.add_item("Branch", 1)
	h._root._station_wiring.push_inventory(pid)
	var both: bool = await h._await_until(func() -> bool: return _lit(h) >= 2, h._step_timeout() * 5.0)
	await h._await_settle(3.0 * h._time_scale)   # the client sees them lit before the clock moves
	h._root._clock.time_days += ADVANCE_DAYS
	h._root._networking.broadcast_world_clock(h._root._clock.time_days)
	var taken: bool = both and await h._await_until(func() -> bool: return _fires(h).size() == 1, h._step_timeout() * 4.0)
	h._root._clock.time_days -= ADVANCE_DAYS   # the later steps keep their day
	h._root._networking.broadcast_world_clock(h._root._clock.time_days)
	h._root._station.remove_station(mine)
	h._report(TAG, h.verdict(taken, true), DETAIL if taken else "both%d-fires%d" % [int(both), _fires(h).size()])

func _client(h: Node) -> void:
	var inv: Node = h._root._inventory
	if not await h._await_until(func() -> bool: return inv.get_item_count("Campfire") >= 1 and inv.get_item_count("Branch") >= 1, h._step_timeout() * 2.0):
		h._report(TAG, "fail", "no_campfire_or_branch")
		return
	var body: Vector3 = h._root._player.get_position()
	var nearby := func() -> Array:
		return _fires(h).filter(func(s: Dictionary) -> bool: return Vector2(s["position"].x - body.x, s["position"].z - body.z).length() < 4.0)   # flat: the two bodies need not share a height
	var why := []
	var heard := func(_pid: String, action: String, ok: bool, reason: String) -> void:
		if action == "place" and not ok:
			why.append(reason)
	GameBus.station_resolved.connect(heard)
	var placed := false
	for off: Vector2 in [Vector2(0.0, 2.5), Vector2(0.0, -2.5), Vector2(-2.5, 0.0), Vector2(2.5, 0.0), Vector2(2.5, 2.5), Vector2(-2.5, -2.5)]:
		await h._await_settle(1.0)   # the host's place rate limit
		GameBus.station_intent.emit("place", { "item": "Campfire", "ox": off.x, "oy": -0.9, "oz": off.y, "rot": 0 }, "")
		placed = await h._await_until(func() -> bool: return not (nearby.call() as Array).is_empty(), 3.0)
		if placed:
			break
	GameBus.station_resolved.disconnect(heard)
	var id := str((nearby.call() as Array)[0]["id"]) if placed else ""
	var fed := false
	var had: int = inv.get_item_count("Branch")   # the pack may hold more than the one the host gave
	for i in 4:
		if not placed or fed:
			break
		GameBus.station_intent.emit("fuel", { "id": id }, "")
		fed = await h._await_until(func() -> bool: return inv.get_item_count("Branch") < had, 3.0)
	var lit: bool = fed and await h._await_until(func() -> bool: return _lit(h) >= 2, h._step_timeout() * 2.0)
	var out: bool = lit and await h._await_until(func() -> bool: return _fires(h).size() >= 2 and _lit(h) == 0, h._step_timeout() * 3.0)
	for i in 4:
		if not out or (nearby.call() as Array).is_empty():
			break
		GameBus.station_intent.emit("pick_up", { "id": id }, "")
		await h._await_until(func() -> bool: return (nearby.call() as Array).is_empty(), 3.0)
	var ok: bool = out and (nearby.call() as Array).is_empty()
	h._report(TAG, h.verdict(ok, true), DETAIL if ok else "placed%d-fed%d-lit%d-out%d-%s" % [int(placed), int(fed), int(lit), int(out), ",".join(why)])
