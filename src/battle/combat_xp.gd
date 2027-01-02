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

## Most (player, creature instance) pairs remembered; the least recently used entries go when full (a bound on memory).
const MAX_TRACKED := 1024
## Entries dropped at once when the table is full (least recently used first).
const EVICT_BATCH := 64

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

## XP of one landed hit (`kind` "hit"), of the kill bonus ("kill") on a creature of `base_hp`, or of a hit taken in
## a shield ("shield"; flat, `base_hp` is ignored).
static func xp_for(kind: String, base_hp: float) -> int:
	var c := WorkSkills.combat()
	var base := int(c.get({ "hit": "hit", "kill": "kill", "shield": "shieldHit" }.get(kind, "hit"), 0))
	var factor := band_factor(base_hp) if kind != "shield" else 1.0
	return int(round(float(base) * factor)) if base > 0 else 0

## True when the newcomer rule lets `pid` earn `skill` XP: outside a newcomer ground always, inside only while the
## skill is at or below `newcomerTier`.
func _newcomer_ok(registry: Object, pid: String, skill: String, in_newcomer: bool) -> bool:
	if not in_newcomer:
		return true
	var held: String = str(registry.get_skill_tier(pid, skill)) if registry.has_method("get_skill_tier") else ""
	return SkillTiers.rank(held if held != "" else "novice") <= SkillTiers.rank(str(WorkSkills.combat().get("newcomerTier", "novice")))

## Counts one more paying hit under `key`; false once `maxHitsPerTarget` is spent. The table drops its oldest entry
## when full, never everyone's caps at once.
func _take_hit(key: String, cap: int = -1) -> bool:
	var n := int(_hits.get(key, 0))
	var capped := n >= (cap if cap >= 0 else int(WorkSkills.combat().get("maxHitsPerTarget", 1)))
	_hits.erase(key)   # re-insert at the end: the table's order follows recency, so a pair in use is the last to go
	_hits[key] = n if capped else n + 1
	if capped:
		return false
	if _hits.size() > MAX_TRACKED:
		for k: Variant in _hits.keys().slice(0, EVICT_BATCH):   # one key array per batch, not per insert
			_hits.erase(k)
	return true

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
	if not _newcomer_ok(registry, pid, skill, in_newcomer):
		return 0
	var key := "%s|%s" % [pid, instance_id]
	var xp := 0
	if _take_hit(key):
		xp += xp_for("hit", base_hp)
	if outcome == "kill":
		xp += xp_for("kill", base_hp)
		_hits.erase(key)
	if xp > 0:
		WorkSkills.grant(registry, pid, WorkSkills.combat_row(skill, xp))
	return xp

## Host: `pid` took a hit from creature `instance_id` while `shield_worn` (a shield with wear left in the off hand).
## Capped per creature instance like `on_hit`, and under the same newcomer rule (`in_newcomer`: the creature stands
## inside a newcomer ground), so a weak creature is no Shieldcraft farm.
func on_hit_taken(registry: Object, pid: String, instance_id: String, outcome: String, shield_worn: bool, in_newcomer: bool = false) -> int:
	if not shield_worn or (outcome != "hit" and outcome != "critical" and outcome != "kill"):
		return 0
	var skill := str(WorkSkills.combat().get("shield", ""))
	var xp := xp_for("shield", 0.0)
	if skill == "" or xp < 1 or registry == null or not bool(registry.get("is_authoritative")):
		return 0
	if not _newcomer_ok(registry, pid, skill, in_newcomer) or not _take_hit("s|%s|%s" % [pid, instance_id]):
		return 0
	WorkSkills.grant(registry, pid, WorkSkills.combat_row(skill, xp))
	return xp

## Phase 343 — host: an arrow of `pid`'s that hit creature `instance_id`, resolved as `outcome`. `row` is the fabric's
## `Ranged.xp` ({ hit, kill, maxHitsPerTarget }); the skill is the combat block's `bow`. Banded and capped per creature
## like a melee hit, under the same newcomer rule. Returns the XP granted.
func on_arrow_hit(registry: Object, pid: String, instance_id: String, outcome: String, row: Dictionary, base_hp: float, in_newcomer: bool) -> int:
	if outcome != "hit" and outcome != "critical" and outcome != "kill":
		return 0
	var skill := str(WorkSkills.combat().get("bow", ""))
	if skill == "" or registry == null or not bool(registry.get("is_authoritative")):
		return 0
	if not _newcomer_ok(registry, pid, skill, in_newcomer):
		return 0
	var key := "a|%s|%s" % [pid, instance_id]
	var xp := 0
	if _take_hit(key, int(row.get("maxHitsPerTarget", 1))):
		xp += int(round(float(row.get("hit", 0)) * band_factor(base_hp)))
	if outcome == "kill":
		xp += int(round(float(row.get("kill", 0)) * band_factor(base_hp)))
		_hits.erase(key)
	if xp > 0:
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
