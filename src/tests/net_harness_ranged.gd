## Net harness step for Phase 343 (bows), split out of `net_harness.gd` for its line cap. The host gives the client a
## bow and arrows and pins a creature beside it; the client draws and shoots at it over the wire. The host flies the
## arrow and resolves the hit; the client sees the arrow, the creature's health share drop and its Archery XP rise.
extends RefCounted

const TAG := "bow_shot_synced"
const DETAIL := "hit-health-and-xp-synced"
const PROBE_ID := "creature_harness_bow_probe"
const SPECIES := "ForestBoar"
const BOW := "AethermiteBow"
const SKILL := "Archery"

const WorldPos := preload("res://src/terrain/world_pos.gd")
const SkillPage := preload("res://src/character/skill_page.gd")
const CombatXp := preload("res://src/battle/combat_xp.gd")
const RangedSlice := preload("res://src/battle/ranged_slice.gd")

static func expected_xp() -> int:
	var hp := float((GameData.CREATURES[SPECIES] as Resource).get("baseHp"))
	return int(round(float((RangedSlice.rules()["xp"] as Dictionary)["hit"]) * CombatXp.band_factor(hp)))

func bow_shot_synced(h: Node) -> void:
	if h._role == "host":
		await _host(h)
	else:
		await _client(h)

func _host(h: Node) -> void:
	var peer: int = h._peer_id()
	var pid: String = h._root._networking.get_player_id(peer)
	var pack: Node = h._root._registry.get_inventory(pid) if pid != "" else null
	if pack == null or not h._root._networking.has_last_known_state(peer):
		h._report(TAG, "fail", "no_connected_peer")
		return
	if not await h._await_client_ready("client_bow", pid):
		h._report(TAG, "fail", "client_never_ready")
		return
	# The carcass step leaves the client carrying a body, and a carried body blocks attacks.
	h._root._carcass_wiring._on_drop_intent(pid)
	var before: int = h._root._registry.get_skill_xp(pid, SKILL)
	pack.add_item(BOW, 1)
	pack.add_item("Arrow", 10)
	GameBus.inventory_synced.emit(pid, pack.get_contents(), pack.get_durability_data())
	h._root._registry.record_equipment(pid, { "MainHand": BOW })
	h._root._held_item_wiring._held[pid] = BOW
	var struck := [false]
	var cb := func(attacker: String, defender: String, outcome: String, _damage: float) -> void:
		if attacker == pid and defender == PROBE_ID and outcome != "miss":
			struck[0] = true
	GameBus.combat_hit_resolved.connect(cb)
	var deadline: int = Time.get_ticks_msec() + int(h._step_timeout() * 6.0 * 1000.0)
	while Time.get_ticks_msec() < deadline and not struck[0]:
		var at: Dictionary = h._root._peer_wiring.peer_exact_pos(peer)
		at = { "chunk": at["chunk"], "local": (at["local"] as Vector3) + Vector3(3.0, 0.0, 0.0) }
		if not h._root._creature._instances.has(PROBE_ID):
			h._root._creature.apply_creature_state(PROBE_ID, SPECIES, "idle", WorldPos.to_scene(at, Vector2i.ZERO))
		h._root._creature.set_instance_pos(PROBE_ID, at, false)
		await h.get_tree().process_frame
	GameBus.combat_hit_resolved.disconnect(cb)
	await h._await_settle(2.0 * h._time_scale)
	var gained: int = h._root._registry.get_skill_xp(pid, SKILL) - before
	var spent: int = 10 - int(pack.get_item_count("Arrow"))
	h._root._creature.despawn_instance(PROBE_ID)
	var ok: bool = struck[0] and spent >= 1 and gained >= expected_xp()
	h._report(TAG, h.verdict(ok, true), DETAIL if ok else "struck%d-spent%d-xp%d" % [int(struck[0]), spent, gained])

func _client(h: Node) -> void:
	var share := [1.0]
	var cb := func(_attacker: String, defender: String, _outcome: String, _damage: float, hp_share: float) -> void:
		if defender == "c:" + PROBE_ID and hp_share >= 0.0:
			share[0] = minf(share[0], hp_share)
	GameBus.combat_hit_detail_synced.connect(cb)
	var wiring: RefCounted = h._root._ranged_wiring
	var before: int = int(SkillPage.local_xp.get(SKILL, 0))
	var seen_before: int = wiring.seen
	var folds: Array = h._root._creature._fold_log
	h._root._creature._fold_log = []
	h._report_actual = true
	var announced := {}
	var state := { "shot": 0 }
	var done: bool = await h._await_until(func() -> bool:
		h._announce_ready("client_bow", announced)
		if share[0] < 1.0 and int(SkillPage.local_xp.get(SKILL, 0)) >= before + expected_xp():
			return true
		if share[0] < 1.0 or Time.get_ticks_msec() - int(state["shot"]) < 2000:
			return false
		var probe: Dictionary = h._root._creature.get_instance_pos(PROBE_ID)
		if probe.is_empty() or int(h._root._inventory.get_item_count("Arrow")) < 1:
			return false
		h._report_position()
		if not state.has("drawn"):
			state["drawn"] = Time.get_ticks_msec()
			GameBus.bow_intent.emit("draw", Vector3.ZERO, "")
		elif Time.get_ticks_msec() - int(state["drawn"]) >= 1200:
			var to: Vector3 = WorldPos.offset_between(h._root._player.get_world_pos(), probe)
			GameBus.bow_intent.emit("fire", (to + Vector3.UP * (1.0 - RangedSlice.EYE_HEIGHT_M)).normalized(), "")
			state.erase("drawn")
			state["shot"] = Time.get_ticks_msec()
		return false, h._step_timeout() * 6.0)
	GameBus.combat_hit_detail_synced.disconnect(cb)
	h._root._creature._fold_log = folds
	h._report_actual = false
	h._report_position()
	var ok: bool = done and wiring.seen > seen_before
	h._report(TAG, h.verdict(ok, true), DETAIL if ok else "share%.2f-xp%d-arrows%d" % [share[0],
		int(SkillPage.local_xp.get(SKILL, 0)) - before, wiring.seen - seen_before])
