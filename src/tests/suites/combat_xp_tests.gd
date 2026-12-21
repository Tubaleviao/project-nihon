extends "res://src/tests/test_support.gd"
## Phase 340 — fighting teaches: a landed melee hit on a creature grows the wielder's combat skill by the fabric row,
## a kill adds its bonus once, the XP from one creature stops at the cap, a hit taken in a shield grows Shieldcraft,
## and the skill-XP source audit lists every skill that nothing grants yet.

const GameRoot := preload("res://src/core/game_root.gd")
const CombatWiring := preload("res://src/battle/combat_wiring.gd")
const CombatXp := preload("res://src/battle/combat_xp.gd")
const WorkSkills := preload("res://src/character/work_skills.gd")
const SkillPage := preload("res://src/character/skill_page.gd")
const I18n := preload("res://src/core/i18n.gd")

func register() -> void:
	_run_test("combat xp: a sword hit grows Swordsmanship by the fabric row, bare hands Unarmed, a bow nothing", _test_rows)
	_run_test("combat xp: a kill adds its bonus once; hits past the per-target cap grant nothing", _test_kill_and_cap)
	_run_test("combat xp: a despawn forgets a creature's cap, and a full table drops the least recently used pair", _test_forget_and_lru)
	_run_test("combat xp: a miss, a swing, a client registry and a newcomer-ground veteran grant nothing", _test_nothing)
	_run_test("combat xp: a hit taken in a shield with wear left grows Shieldcraft; a broken shield grows none", _test_shield)
	_run_test("combat xp: the host's resolved hits grant by its own records; a hit on a player grants nothing", _test_wiring)
	_run_test("combat xp: enough Swordsmanship XP passes the apprentice ability gate that refused it before", _test_gate_end_to_end)
	_run_test("combat xp: the skill page says how a combat skill is earned, from a key in both locales", _test_skill_page)
	_run_test("combat xp: the skill-XP source audit passes, and fails for an unsourced and for a granted listed skill", _test_audit)

func _registry() -> PlayerRegistry:
	var reg := PlayerRegistry.new()
	add_child(reg)
	reg.set_local_player("host")
	reg.ensure_player("p1")
	return reg

func _xp(reg: PlayerRegistry, skill: String) -> int:
	return reg.get_skill_xp("p1", skill)

func _test_rows() -> void:
	var c := WorkSkills.combat()
	assert_false(c.is_empty(), "the fabric ships a combat block")
	assert_eq(CombatXp.skill_for_weapon("StoneKnife"), "Swordsmanship", "a knife is a Swordsmanship weapon")
	assert_eq(CombatXp.skill_for_weapon("FerriteShortSword"), "Swordsmanship", "so is a sword")
	assert_eq(CombatXp.skill_for_weapon(""), "Unarmed", "bare hands are Unarmed")
	assert_eq(CombatXp.skill_for_weapon("AethermiteBow"), "", "a bow grows no melee skill")
	assert_eq(CombatXp.skill_for_weapon("StonePick"), "", "nor does a pick")
	assert_eq(CombatXp.band_factor(60.0), 1.0, "a weak creature is the first band")
	assert_true(CombatXp.band_factor(150.0) > 1.0, "a tougher one pays more")
	assert_true(CombatXp.band_factor(100000.0) >= CombatXp.band_factor(150.0), "the last band holds the rest")
	var reg := _registry()
	var xp := CombatXp.new()
	var want := CombatXp.xp_for("hit", 60.0)
	assert_eq(want, int(c["hit"]), "a first-band hit pays the fabric's hit XP")
	assert_eq(xp.on_hit(reg, "p1", "boar1", "hit", "FerriteShortSword", 60.0, false), want, "the hit reports its XP")
	assert_eq(_xp(reg, "Swordsmanship"), want, "a sword hit grants Swordsmanship by the fabric row")
	xp.on_hit(reg, "p1", "boar1", "critical", "", 60.0, false)
	assert_eq(_xp(reg, "Unarmed"), want, "a bare-handed hit grants Unarmed")
	xp.on_hit(reg, "p1", "boar1", "hit", "AethermiteBow", 60.0, false)
	assert_eq(_xp(reg, "Swordsmanship"), want, "a bow hit grants nothing")
	reg.free()

func _test_kill_and_cap() -> void:
	var reg := _registry()
	var xp := CombatXp.new()
	var c := WorkSkills.combat()
	var cap := int(c["maxHitsPerTarget"])
	var hit := CombatXp.xp_for("hit", 60.0)
	for i in cap + 5:
		xp.on_hit(reg, "p1", "wall1", "hit", "StoneKnife", 60.0, false)
	assert_eq(_xp(reg, "Swordsmanship"), hit * cap, "hits past the cap on one creature grant nothing")
	var before := _xp(reg, "Swordsmanship")
	var got := xp.on_hit(reg, "p1", "wall1", "kill", "StoneKnife", 60.0, false)
	assert_eq(got, CombatXp.xp_for("kill", 60.0), "the kill pays its bonus even past the cap, and no hit XP")
	assert_eq(_xp(reg, "Swordsmanship"), before + int(c["kill"]), "the bonus is the fabric's")
	var fresh := xp.on_hit(reg, "p1", "boar2", "kill", "StoneKnife", 60.0, false)
	assert_eq(fresh, hit + int(c["kill"]), "a one-hit kill pays the hit and the bonus once")
	assert_eq(CombatXp.xp_for("hit", 150.0), int(round(float(c["hit"]) * CombatXp.band_factor(150.0))), "XP scales with the band")
	reg.free()

func _test_forget_and_lru() -> void:
	var reg := _registry()
	var xp := CombatXp.new()
	var cap := int(WorkSkills.combat()["maxHitsPerTarget"])
	for i in cap:
		xp.on_hit(reg, "p1", "wolf1", "hit", "StoneKnife", 60.0, false)
	assert_eq(xp.on_hit(reg, "p1", "wolf1", "hit", "StoneKnife", 60.0, false), 0, "the cap is spent")
	xp.forget_target("wolf1")
	assert_true(xp.on_hit(reg, "p1", "wolf1", "hit", "StoneKnife", 60.0, false) > 0, "a forgotten creature pays again")
	# A pair in use survives a flood of others: its cap stays spent.
	for i in cap:
		xp.on_hit(reg, "p1", "wolf2", "hit", "StoneKnife", 60.0, false)
	for i in CombatXp.MAX_TRACKED:
		xp.on_hit(reg, "p1", "f%d" % i, "hit", "StoneKnife", 60.0, false)
		xp.on_hit(reg, "p1", "wolf2", "hit", "StoneKnife", 60.0, false)
	assert_eq(xp.on_hit(reg, "p1", "wolf2", "hit", "StoneKnife", 60.0, false), 0, "an entry in use is not evicted")
	reg.free()

func _test_nothing() -> void:
	var reg := _registry()
	var xp := CombatXp.new()
	for outcome in ["miss", "swing", "dodged", ""]:
		assert_eq(xp.on_hit(reg, "p1", "boar1", outcome, "StoneKnife", 60.0, false), 0, "%s grants nothing" % outcome)
	assert_eq(_xp(reg, "Swordsmanship"), 0, "no XP gained")
	reg.is_authoritative = false
	xp.on_hit(reg, "p1", "boar1", "hit", "StoneKnife", 60.0, false)
	assert_eq(_xp(reg, "Swordsmanship"), 0, "a non-authoritative registry (a client) grows nothing: a client never reports its own XP")
	reg.is_authoritative = true
	reg.record_skill("p1", "Swordsmanship", "apprentice")
	assert_eq(xp.on_hit(reg, "p1", "boar3", "hit", "StoneKnife", 60.0, true), 0, "a veteran in a newcomer ground grows nothing")
	assert_true(xp.on_hit(reg, "p1", "boar3", "hit", "StoneKnife", 60.0, false) > 0, "outside it the same hit pays")
	reg.record_skill("p1", "Unarmed", "novice")
	assert_true(xp.on_hit(reg, "p1", "boar4", "hit", "", 60.0, true) > 0, "a novice in a newcomer ground still learns")
	reg.free()

func _test_shield() -> void:
	var reg := _registry()
	var xp := CombatXp.new()
	var n := xp.on_hit_taken(reg, "p1", "c1", "hit", true)
	assert_eq(n, int(WorkSkills.combat()["shieldHit"]), "a hit taken in a shield pays the fabric's shield XP")
	assert_eq(_xp(reg, "Shieldcraft"), n, "to Shieldcraft")
	assert_eq(xp.on_hit_taken(reg, "p1", "c1", "hit", false), 0, "no shield (or a broken one) pays nothing")
	assert_eq(xp.on_hit_taken(reg, "p1", "c1", "miss", true), 0, "a miss pays nothing")
	assert_eq(_xp(reg, "Shieldcraft"), n, "Shieldcraft unchanged")
	var cap := int(WorkSkills.combat()["maxHitsPerTarget"])
	for i in cap + 3:
		xp.on_hit_taken(reg, "p1", "c1", "hit", true)
	assert_eq(_xp(reg, "Shieldcraft"), n * cap, "shield XP stops after maxHitsPerTarget hits from one creature")
	assert_eq(xp.on_hit_taken(reg, "p1", "c2", "hit", true), n, "another creature pays again")
	reg.free()

## A host root with a registry ("host" local, a minted player on peer 5), a creature slice with one chunk's
## population, a battle slice and the combat wiring.
func _host_rig() -> Dictionary:
	var root: GameRoot = GameRoot.new()
	root._is_client = false
	var reg := PlayerRegistry.new()
	reg.is_authoritative = true
	add_child(reg)
	reg.set_local_player("host")
	var pid := reg.resolve_identity(5, "")
	var c := CreatureSlice.new()
	add_child(c)
	c.spawn_for_chunk(Vector2i(0, 0))
	var b := BattleSlice.new()
	add_child(b)
	root._registry = reg
	root._creature = c
	root._battle = b
	var w: CombatWiring = root._combat_wiring
	w.root = root
	root._held_item_wiring.root = root
	return { "root": root, "reg": reg, "c": c, "b": b, "w": w, "pid": pid }

func _free_host_rig(r: Dictionary) -> void:
	r["b"].free()
	r["c"].free()
	r["reg"].free()
	r["root"].free()

func _test_wiring() -> void:
	var r := _host_rig()
	var w: CombatWiring = r["w"]
	var reg: PlayerRegistry = r["reg"]
	var pid: String = r["pid"]
	var iid: String = r["c"]._instances.keys()[0]
	r["b"]._max_hp_state[iid] = 60.0
	reg.record_equipment(pid, { "MainHand": "StoneKnife" })
	var hit := CombatXp.xp_for("hit", 60.0)
	w._grant_combat_xp(pid, iid, "hit")
	assert_eq(reg.get_skill_xp(pid, "Swordsmanship"), hit, "the host's resolved sword hit grants Swordsmanship")
	w._grant_combat_xp(pid, iid, "miss")
	w._grant_combat_xp(pid, iid, "swing")
	assert_eq(reg.get_skill_xp(pid, "Swordsmanship"), hit, "a miss and a swing grant nothing")
	var before := reg.get_skill_xp(pid, "Swordsmanship")
	w._grant_combat_xp(pid, pid, "hit")
	assert_eq(reg.get_skill_xp(pid, "Swordsmanship"), before, "a hit on a player grants nothing")
	var other := reg.resolve_identity(6, "")
	reg.record_equipment(other, { "MainHand": "StoneKnife" })
	w._grant_combat_xp(iid, other, "hit")
	assert_eq(reg.get_skill_xp(other, "Shieldcraft"), 0, "a creature's hit on a player with no shield grows no Shieldcraft")
	reg.record_equipment(other, { "OffHand": "FerriteShield" })
	w._grant_combat_xp(iid, other, "hit")
	assert_eq(reg.get_skill_xp(other, "Shieldcraft"), int(WorkSkills.combat()["shieldHit"]), "with a shield worn it does")
	var broken := reg.resolve_identity(7, "")
	reg.record_equipment(broken, { "OffHand": "FerriteShield" })
	reg.get_inventory(broken).add_item("FerriteShield", 1, [0.0])
	w._grant_combat_xp(iid, broken, "hit")
	assert_eq(reg.get_skill_xp(broken, "Shieldcraft"), 0, "a broken shield grows no Shieldcraft")
	_free_host_rig(r)

func _test_gate_end_to_end() -> void:
	var r := _host_rig()
	var w: CombatWiring = r["w"]
	var reg: PlayerRegistry = r["reg"]
	var iid: String = r["c"]._instances.keys()[0]
	reg.record_equipment("host", { "MainHand": "VeilsteelLongsword" })
	r["c"].set_instance_position(iid, Vector3(1.0, 0.0, 0.0))
	var refused := w.on_ability_intent("executePowerStrike", iid, "")
	assert_true(str(refused["reason"]).begins_with("combat.refuse.skill_tier"), "a novice is refused the apprentice ability")
	var need := int(WorkSkills.tiers()["apprentice"])
	var xp := CombatXp.new()
	var n := 0
	while reg.get_skill_xp("host", "Swordsmanship") < need and n < 1000:
		xp.on_hit(reg, "host", "dummy%d" % n, "kill", "VeilsteelLongsword", 60.0, false)
		n += 1
	assert_eq(reg.get_skill_tier("host", "Swordsmanship"), "apprentice", "the work raised the tier")
	var ok := w.on_ability_intent("executePowerStrike", iid, "")
	assert_false(str(ok["reason"]).begins_with("combat.refuse.skill_tier"), "the skill gate that refused it now passes")
	_free_host_rig(r)

func _test_skill_page() -> void:
	var cats: Dictionary = I18n.parse_csv("res://locale/ui.csv")["catalog"]
	for skill in ["Swordsmanship", "Unarmed", "Shieldcraft"]:
		var trainers := SkillPage.trainers(skill)
		assert_false(trainers.is_empty(), "%s has a way to earn it on its page" % skill)
		for k: String in trainers:
			for loc in ["en", "pt_BR"]:
				assert_true(str((cats.get(loc, {}) as Dictionary).get("ui.work." + k, "")).strip_edges() != "", "%s has ui.work.%s" % [loc, k])
	assert_true(SkillPage.trainers("Shieldcraft").has("combat.shield"), "a shield skill is earned by taking hits in one")

func _test_audit() -> void:
	var skills: Array = GameData.SKILLS.keys()
	var granted := WorkSkills.granted_skills()
	var listed := WorkSkills.without_source()
	assert_eq(WorkSkills.source_problems(skills, granted, listed), [], "every skill is granted or listed")
	assert_true(granted.has("Swordsmanship") and granted.has("Unarmed") and granted.has("Shieldcraft"), "the combat skills are granted now")
	assert_false(listed.has("Swordsmanship"), "and not listed")
	var bad := WorkSkills.source_problems(skills + ["Juggling"], granted, listed)
	assert_eq(bad.size(), 1, "a skill with neither a row nor an entry fails")
	var l2 := listed.duplicate()
	l2["Swordsmanship"] = { "reason": "x", "phase": 0 }
	assert_eq(WorkSkills.source_problems(skills, granted, l2).size(), 1, "a listed skill that is granted fails")
	for s: String in listed:
		assert_true(str((listed[s] as Dictionary).get("reason", "")) != "", "%s has a reason" % s)
