extends RefCounted
## Phase 340 — fighting teaches: the host's combat skill XP. A landed melee hit on a creature grows the skill of
## what the attacker wields (the fabric's `WorkSkills` combat block: sword, greatsword and knife grow Swordsmanship,
## an empty hand or a broken weapon Unarmed), scaled by the target's band of base hit points; the killing blow adds a
## bonus once; a hit taken in a worn shield with wear left grows Shieldcraft. The XP from one creature instance stops
## after `maxHitsPerTarget` hits, so a creature that cannot die is not a farm, and inside a newcomer ground it is paid
## only while the skill is at or below `newcomerTier`. Everything is decided from the host's own records; a client
## never reports XP, and `WorkSkills.grant` does nothing on a non-authoritative registry.

const WorkSkills := preload("res://src/character/work_skills.gd")
const SkillTiers := preload("res://src/core/skill_tiers.gd")
const EquipmentRules := preload("res://src/character/equipment_rules.gd")

## Most (player, creature instance) pairs remembered; the table is cleared when full (a bound on memory).
const MAX_TRACKED := 1024

## "<player>|<instance>" -> hits that paid XP so far.
var _hits: Dictionary = {}

## The combat skill a swing with `weapon` ("" = bare hands) grows, or "" when the weapon is not a melee one.
static func skill_for_weapon(weapon: String) -> String:
	var c := WorkSkills.combat()
	if weapon == "":
		return str(c.get("bareHands", ""))
	return str((c.get("categories", {}) as Dictionary).get(EquipmentRules.category_of(weapon), ""))

## The factor of the first band that holds a creature of `base_hp` (the last band's when above them all).
static func band_factor(base_hp: float) -> float:
	var bands: Variant = WorkSkills.combat().get("bands", [])
	var factor := 1.0
	if not (bands is Array):
		return factor
	for b: Variant in bands:
		if b is Dictionary:
			factor = float(b.get("factor", 1.0))
			if base_hp <= float(b.get("maxHp", 0.0)):
				break
	return factor

## XP of one landed hit (`kind` "hit"), of the kill bonus ("kill") or of a hit taken in a shield ("shield") on a
## creature of `base_hp`.
static func xp_for(kind: String, base_hp: float) -> int:
	var c := WorkSkills.combat()
	var base := int(c.get({ "hit": "hit", "kill": "kill", "shield": "shieldHit" }.get(kind, "hit"), 0))
	var factor := band_factor(base_hp) if kind != "shield" else 1.0
	return int(round(float(base) * factor)) if base > 0 else 0

## Host: a player's (`pid`) hit with `weapon` on creature `instance_id` of `base_hp` resolved as `outcome`. Grants
## through `registry` and returns the XP granted. `in_newcomer`: the creature stands inside a newcomer ground.
## Misses, swings and anything that is not a hit grant nothing.
func on_hit(registry: Object, pid: String, instance_id: String, outcome: String, weapon: String, base_hp: float, in_newcomer: bool) -> int:
	if outcome != "hit" and outcome != "critical" and outcome != "kill":
		return 0
	var c := WorkSkills.combat()
	var skill := skill_for_weapon(weapon)
	if c.is_empty() or skill == "" or registry == null or not bool(registry.get("is_authoritative")):
		return 0
	if in_newcomer:
		var held: String = str(registry.get_skill_tier(pid, skill)) if registry.has_method("get_skill_tier") else ""
		if SkillTiers.rank(held if held != "" else "novice") > SkillTiers.rank(str(c.get("newcomerTier", "novice"))):
			return 0
	var key := "%s|%s" % [pid, instance_id]
	var n := int(_hits.get(key, 0))
	var xp := 0
	if n < int(c.get("maxHitsPerTarget", 1)):
		_hits[key] = n + 1
		xp += xp_for("hit", base_hp)
	if outcome == "kill":
		xp += xp_for("kill", base_hp)
		_hits.erase(key)
	elif _hits.size() > MAX_TRACKED:
		_hits.clear()
	if xp > 0:
		WorkSkills.grant(registry, pid, WorkSkills.combat_row(skill, xp))
	return xp

## Host: `pid` took a hit from a creature of `base_hp` while `shield_worn` (a shield with wear left in the off hand).
func on_hit_taken(registry: Object, pid: String, outcome: String, shield_worn: bool, base_hp: float = 0.0) -> int:
	if not shield_worn or (outcome != "hit" and outcome != "critical" and outcome != "kill"):
		return 0
	var skill := str(WorkSkills.combat().get("shield", ""))
	var xp := xp_for("shield", base_hp)
	if skill == "" or xp < 1:
		return 0
	WorkSkills.grant(registry, pid, WorkSkills.combat_row(skill, xp))
	return xp

## A creature's (re)spawn or despawn forgets the hits that paid on it.
func forget_target(instance_id: String) -> void:
	var drop: Array = []
	for k: String in _hits:
		if k.ends_with("|" + instance_id):
			drop.append(k)
	for k: String in drop:
		_hits.erase(k)
