extends RefCounted
## Phase 338 — net-harness step `farm_harvest_synced`: the host gives the client a hoe and a seed and declares the ground
## soil nobody owns; the client tills a spot and plants it, the host's world clock is advanced past the last stage, the
## client sees the crop ripen and harvests it into its pack.

const FarmingSlice := preload("res://src/world/farming_slice.gd")
const FarmingRules := preload("res://src/world/farming_rules.gd")

const TAG := "farm_harvest_synced"
const DETAIL := "tilled-planted-ripened-harvested"
const HOE := "StoneHoe"
const SEED_ITEM := "SunwheatSeeds"
const PRODUCE := "Sunwheat"

func farm_harvest_synced(h: Node) -> void:
	await h._await_settle(1.0 * h._time_scale)
	if h._role == "host":
		await _host(h)
	else:
		await _client(h)

func _host(h: Node) -> void:
	var pid: String = h._live_bound_id()
	var pack: Node = h._root._registry.get_inventory(pid) if pid != "" else null
	if pack == null:
		h._report(TAG, "fail", "no_owner")
		return
	var wiring: RefCounted = h._root._farming_wiring
	var slice: Node = wiring.slice
	var was: Array = [slice.ground_of, slice.land_refusal, slice.days, slice.occupied]
	slice.ground_of = func(_cell: Vector2i, _near_y: float) -> Dictionary:
		var at: Array = wiring.exact_of(pid)
		return {} if at.is_empty() else { "material": "Soil", "y": at[1], "biome": "TemperateGrassland" }
	slice.land_refusal = func(_pid: String, _cell: Vector2i, _y: float) -> String: return ""
	slice.occupied = Callable()   # earlier steps leave their stations where this client stands
	var reasons: Array = []
	var planted: Array = []
	var on_done := func(_pid: String, action: String, reason: String) -> void:
		if reason != "":
			reasons.append(action + ":" + reason)
		elif action == "plant":
			planted.append(true)
	GameBus.farm_resolved.connect(on_done)
	pack.add_item(HOE, 1)
	pack.add_item(SEED_ITEM, 1)
	h._root._chest_wiring._push_inventory(pid)
	var grew: bool = await h._await_until(func() -> bool: return not planted.is_empty(), h._step_timeout() * 4.0)
	var clock: RefCounted = h._root._clock
	slice.days = func() -> float: return clock.time_days + 10.0   # the farm's clock alone: the later steps keep their day
	var harvested: bool = grew and await h._await_until(func() -> bool: return pack.get_item_count(PRODUCE) > 0, h._step_timeout() * 3.0)
	GameBus.farm_resolved.disconnect(on_done)
	slice.ground_of = was[0]
	slice.land_refusal = was[1]
	slice.days = was[2]
	slice.occupied = was[3]
	slice.clear_all()
	h._report(TAG, h.verdict(harvested, true), DETAIL if harvested else "planted%d-%s" % [int(grew), ",".join(reasons.slice(0, 3))])

func _client(h: Node) -> void:
	var inv: Node = h._root._inventory
	var wiring: RefCounted = h._root._farming_wiring
	var slice: Node = wiring.slice
	if not await h._await_until(func() -> bool: return inv.get_item_count(HOE) >= 1 and inv.get_item_count(SEED_ITEM) >= 1, h._step_timeout() * 2.0):
		h._report(TAG, "fail", "no_hoe_or_seed")
		return
	var at: Array = wiring.exact_of(str(h._root._registry.local_player_id))
	var cell := FarmingSlice.cell_at(float(at[0]) + 1.0, float(at[2]))
	GameBus.held_item_intent.emit(HOE, "")
	await h._await_until(func() -> bool: return str(inv.held_for_work("till")) == HOE, h._step_timeout())
	var tilled: bool = await _ask_until(h, "till", cell, func() -> bool: return not slice.spot_at(cell).is_empty())
	GameBus.held_item_intent.emit(SEED_ITEM, "")
	await h._await_until(func() -> bool: return str(inv.held_item()) == SEED_ITEM, h._step_timeout())
	var planted: bool = tilled and await _ask_until(h, "plant", cell, func() -> bool: return str(slice.spot_at(cell).get("crop", "")) == PRODUCE)
	var ripe: bool = planted and await h._await_until(func() -> bool: return bool(slice.spot_at(cell).get("ripe", false)), h._step_timeout() * 2.0)
	var got: bool = ripe and await _ask_until(h, "harvest", cell, func() -> bool: return inv.get_item_count(PRODUCE) >= 1)
	h._report(TAG, h.verdict(got, true), DETAIL if got else "tilled%d-planted%d-ripe%d" % [int(tilled), int(planted), int(ripe)])

## Send the intent up to four times until `done`: one lost to the rate limit or a slow host is asked again.
func _ask_until(h: Node, action: String, cell: Vector2i, done: Callable) -> bool:
	for i in 4:
		if bool(done.call()):
			return true
		GameBus.farm_intent.emit(action, { "sx": cell.x, "sz": cell.y }, "")
		if await h._await_until(done, 3.0):
			return true
	return false
