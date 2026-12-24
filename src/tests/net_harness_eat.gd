## Net harness step for Phase 341 (eating), split out of `net_harness.gd` for its line cap. The host hurts the client's
## body and gives it two cooked fish; the client eats one and its health rises by the fabric amount on both sides, and a
## second bite inside the cooldown is refused with its key and keeps the fish.
extends RefCounted

const ConsumableRules := preload("res://src/inventory/consumable_rules.gd")
const LateSteps := preload("res://src/tests/net_harness_steps.gd")
const TAG := "eat_cooked_fish"
const DETAIL := "healed-then-cooldown"
const FOOD := "CookedFish"
const HURT := 40.0

static func _heals() -> float:
	return float(ConsumableRules.use(FOOD, false, {}, 0.0)["effect"]["amount"])

func eat_cooked_fish(h: Node) -> void:
	await h._await_settle(1.0 * h._time_scale)
	if h._role == "host":
		await _host(h)
	else:
		await _client(h)

func _host(h: Node) -> void:
	var pid: String = h._live_bound_id()
	var reg: Node = h._root._registry
	var pack: Node = reg.get_inventory(pid) if pid != "" else null
	if pack == null:
		h._report(TAG, "fail", "no_owner")
		return
	var keep_clear := func() -> void: LateSteps._clear_creatures_near(h, pid)
	h.get_tree().process_frame.connect(keep_clear)
	var told: Array = []
	var on_message := func(key: String, _args: Array, target: String) -> void:
		if target == pid:
			told.append(key)
	GameBus.system_message.connect(on_message)
	GameBus.player_damaged.emit(HURT, "harness", pid)
	var hurt: float = reg.get_hp(pid)
	pack.add_item(FOOD, 2)
	h._root._chest_wiring._push_inventory(pid)
	var healed: bool = await h._await_until(func() -> bool: return is_equal_approx(reg.get_hp(pid), hurt + _heals()), h._step_timeout() * 3.0)
	var refused: bool = healed and await h._await_until(func() -> bool: return told.has(ConsumableRules.REASON_COOLDOWN), h._step_timeout() * 2.0)
	var left := int(pack.get_item_count(FOOD))
	GameBus.system_message.disconnect(on_message)
	h.get_tree().process_frame.disconnect(keep_clear)
	var ok: bool = healed and refused and left == 1
	h._report(TAG, h.verdict(ok, true), DETAIL if ok else "healed%d-refused%d-left%d-hp%.1f-from%.1f" % [int(healed), int(refused), left, reg.get_hp(pid), hurt])

func _client(h: Node) -> void:
	var inv: Node = h._root._inventory
	var player: Node = h._root._player
	if not await h._await_until(func() -> bool: return inv.get_item_count(FOOD) >= 2 and player.get_hp() <= player.max_hp - _heals(), h._step_timeout() * 2.0):
		h._report(TAG, "fail", "not_hurt_or_fed-hp%.1f-fish%d" % [player.get_hp(), inv.get_item_count(FOOD)])
		return
	var told: Array = []
	var on_message := func(key: String, _args: Array, _target: String) -> void: told.append(key)
	GameBus.system_message.connect(on_message)
	var before: float = player.get_hp()
	GameBus.use_item_intent.emit(FOOD, "")
	var ate: bool = await h._await_until(func() -> bool: return is_equal_approx(player.get_hp(), before + _heals()) and inv.get_item_count(FOOD) == 1, h._step_timeout() * 2.0)
	await h._await_settle(0.5)   # past the rate limit, well inside the cooldown
	GameBus.use_item_intent.emit(FOOD, "")
	var refused: bool = await h._await_until(func() -> bool: return told.has(ConsumableRules.REASON_COOLDOWN), h._step_timeout())
	GameBus.system_message.disconnect(on_message)
	var ok: bool = ate and refused and inv.get_item_count(FOOD) == 1
	h._report(TAG, h.verdict(ok, true), DETAIL if ok else "ate%d-refused%d-left%d-hp%.1f-from%.1f" % [int(ate), int(refused), inv.get_item_count(FOOD), player.get_hp(), before])
