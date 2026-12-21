## Net harness step for Phase 340 (fighting teaches), split out of `net_harness.gd` for its line cap. The host stands a
## creature beside the bound peer (one hit point left, so the first landed hit kills it), gives the peer a knife and
## resolves rounds from the peer at it until it dies, exactly as the swing's impact does. The host's own records grant
## the Swordsmanship XP (the hit and the kill bonus, by the fabric row), and the client sees its synced XP rise by that
## expected amount.
extends RefCounted

const TAG := "combat_xp_synced"
const DETAIL := "kill_xp_synced"
const PROBE_ID := "creature_harness_xp_probe"
const SPECIES := "ForestBoar"
const WEAPON := "StoneKnife"
const SKILL := "Swordsmanship"

static func expected_xp() -> int:
	var hp := float((GameData.CREATURES[SPECIES] as Resource).get("baseHp"))
	return CombatXp.xp_for("hit", hp) + CombatXp.xp_for("kill", hp)

const CombatXp := preload("res://src/battle/combat_xp.gd")
const SkillPage := preload("res://src/character/skill_page.gd")

func combat_xp_synced(h: Node) -> void:
	if h._role == "host":
		await _host(h)
	else:
		await _client(h)

func _host(h: Node) -> void:
	var peer: int = h._peer_id()
	var pid: String = h._root._networking.get_player_id(peer)
	if pid == "" or not h._root._networking.has_last_known_state(peer):
		h._report(TAG, "fail", "no_connected_peer")
		return
	var reg: Object = h._root._registry
	var before: int = reg.get_skill_xp(pid, SKILL)
	reg.record_equipment(pid, { "MainHand": WEAPON })
	h._root._held_item_wiring._held[pid] = WEAPON   # an earlier step may have chosen an empty hand
	var from: Vector3 = h._root._networking.get_last_known_state(peer) + Vector3(3.0, 0.0, 0.0)
	h._root._creature.apply_creature_state(PROBE_ID, SPECIES, "idle", from)
	h._root._battle._hp_state[PROBE_ID] = 0.5
	await h._await_settle(1.0 * h._time_scale)
	var killed := false
	for i in 200:
		var result: Dictionary = h._root._battle.resolve_round(pid, PROBE_ID, WEAPON)
		if str(result.get("outcome", "")) == "kill":
			killed = true
			break
	await h._await_settle(2.0 * h._time_scale)
	var gained: int = reg.get_skill_xp(pid, SKILL) - before
	var ok := killed and gained == expected_xp()
	h._report(TAG, h.verdict(ok, true), DETAIL if ok else ("not_killed" if not killed else "xp-%d-wanted-%d" % [gained, expected_xp()]))

func _client(h: Node) -> void:
	# The client's own XP is the host's synced view (`SkillPage.local_xp`), refreshed on the host's attribute flush.
	var before: int = int(SkillPage.local_xp.get(SKILL, 0))
	var want := before + expected_xp()
	var seen: bool = await h._await_until(func(): return int(SkillPage.local_xp.get(SKILL, 0)) == want, h._step_timeout() * 3.0)
	h._report(TAG, h.verdict(seen, true), DETAIL if seen else "xp-%d-wanted-%d" % [int(SkillPage.local_xp.get(SKILL, 0)), want])
