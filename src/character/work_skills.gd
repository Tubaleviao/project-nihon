extends RefCounted
## Phase 207 — skills grow from work: the pure half. Which skill a kind of work grows and by how much, read
## from the fabric's `WorkSkills` world system (`GameData.WORLD_SYSTEMS["WorkSkills"]`): crafting per recipe
## domain, gathering per material family (`families`), carcasses, building, dismantling, repairing and picking
## locks. The host's own slices call `grant` at the point the work succeeds; the kind of work and the XP come
## from this table and the host's own state, never from a client message, and only the worker gains.
##
## Phase 207 review — a grant also raises the worker's tier in that skill (`tiers`: cumulative XP per tier),
## so the recipe skill guards and the specialty tiers follow the work; a tier is never lowered. A grant's
## attribute sync is batched (`PlayerRegistry.flush_attribute_syncs`) unless an attribute gained a point.

const SkillTiers := preload("res://src/core/skill_tiers.gd")
const SkillFocus := preload("res://src/character/skill_focus.gd")

## Kinds of work with a single row.
const SINGLE_KINDS := ["build", "dismantle", "repair", "lockpick", "pave", "discover", "voyage", "trade", "lead"]
## Rows of the table with no grant site yet, and why. The suite fails on any other row with no grant site
## and on an entry here that gained one, so wiring a row means removing it from this list.
const UNWIRED := {}

static func _res() -> Resource:
	return GameData.WORLD_SYSTEMS.get("WorkSkills", null)

## The work table `{ craft {domain: row}, gather {family: row}, build, dismantle, repair, lockpick }` ({} when absent).
static func table() -> Dictionary:
	var res := _res()
	var r: Variant = res.get("rules") if res != null else null
	return r if r is Dictionary else {}

## `{ material: "metal" | "stone" | "wood" | "soil" }` ({} when absent).
static func families() -> Dictionary:
	var res := _res()
	var f: Variant = res.get("families") if res != null else null
	return f if f is Dictionary else {}

## A material's gather family, or "".
static func family_of(material: String) -> String:
	return str(families().get(material, ""))

## `{ skill, xp }` for crafting a recipe of `domain` ({} for a domain with no row).
static func craft_row(domain: String) -> Dictionary:
	return _row((table().get("craft", {}) as Dictionary).get(domain, null))

## `{ skill, xp }` for gathering `key`: a material (by its family), or `plant` / `carcass` ({} when unmapped).
static func gather_row(key: String) -> Dictionary:
	var gather: Dictionary = table().get("gather", {})
	var fam := family_of(key)
	return _row(gather.get(fam if fam != "" else key, null))

## `{ skill, xp }` for one of SINGLE_KINDS ({} otherwise).
static func row(kind: String) -> Dictionary:
	return _row(table().get(kind, null)) if SINGLE_KINDS.has(kind) else {}

## Phase 342 — the limits of a kind of work that can be repeated for ever (`cap`, `cellMetres`, `repeatDays`: see the
## fabric's CAPPED_KINDS), or {} for one with none.
static func limits(kind: String) -> Dictionary:
	var r: Variant = table().get(kind, null)
	if not r is Dictionary or not (r as Dictionary).has("cap"):
		return {}
	var out: Dictionary = (r as Dictionary).duplicate()
	out.erase("skill")
	out.erase("xp")
	return out

## Phase 274 — what each tier of a gathering skill gives: `{ skill: { work: [action], effect: "speed" | "yield",
## byTier: { tier: factor } } }` from the fabric's `bonuses` ({} when absent).
static func bonuses() -> Dictionary:
	var res := _res()
	var b: Variant = res.get("bonuses") if res != null else null
	return b if b is Dictionary else {}

## The skill whose tiers give `effect` ("speed" or "yield") on `work` (an action: dig, mine, chop, forage), or "".
static func bonus_skill(work: String, effect: String) -> String:
	var b := bonuses()
	for skill: String in b:
		var row: Variant = b[skill]
		if row is Dictionary and str(row.get("effect", "")) == effect and (row.get("work", []) as Array).has(work):
			return skill
	return ""

## The factor `tier` of `skill` gives (1.0 for an unknown skill or tier, and for a novice).
static func bonus_factor(skill: String, tier: String) -> float:
	var row: Variant = bonuses().get(skill, null)
	if not row is Dictionary:
		return 1.0
	var v: Variant = (row.get("byTier", {}) as Dictionary).get(tier, 1.0)
	return float(v) if (v is float or v is int) and float(v) > 0.0 else 1.0

## #646 — the units a gather of `base` units gives with a yield `factor`: the whole part always, and one more
## unit with the chance of the fraction (`roll` in [0, 1), from the host's own seeded hash). 1.15 on 1 unit gives
## 2 units 15% of the time, so the expected yield is `base * factor`.
static func yield_units(base: int, factor: float, roll: float) -> int:
	var want := float(maxi(base, 0)) * maxf(factor, 1.0)
	var whole := floori(want)
	return whole + (1 if roll < want - float(whole) else 0)

## #646 — host: the units `player_id` ("" = this machine's player) takes from one plant gathered by hand: the
## Foraging tier's `yield` factor (`bonuses`) over `base`, rolled with `roll`. Novice (or no registry) gives `base`.
static func forage_units(registry: Object, player_id: String, base: int, roll: float) -> int:
	var skill := bonus_skill("forage", "yield")
	var pid := _worker(registry, player_id, { "skill": skill })
	var tier := ""
	if skill != "" and pid != "" and registry.has_method("get_skill_tier"):
		tier = str(registry.get_skill_tier(pid, skill))
	return yield_units(base, bonus_factor(skill, tier) if skill != "" else 1.0, roll)

## `{ tier: cumulative XP }` from the fabric's `tiers` ({} when absent).
static func tiers() -> Dictionary:
	var res := _res()
	var t: Variant = res.get("tiers") if res != null else null
	return t if t is Dictionary else {}

## The highest tier `xp` reaches ("novice" below every threshold or without a table).
static func tier_for_xp(xp: int) -> String:
	var t := tiers()
	var best := "novice"
	for tier: String in SkillTiers.TIER_ORDER:
		if t.has(tier) and xp >= int(t[tier]):
			best = tier
	return best

static func _row(v: Variant) -> Dictionary:
	if not (v is Dictionary) or str(v.get("skill", "")) == "" or int(v.get("xp", 0)) < 1:
		return {}
	return { "skill": str(v["skill"]), "xp": int(v["xp"]) }

## Host: grant `work_row`'s XP to the worker (`player_id`, "" = this machine's player) through `registry`,
## `times` over (the units a mine banked), and raise their tier in the skill when the new total reaches the
## next one. No-op on an empty row, a missing registry or a non-authoritative registry (`grant_skill_xp`
## refuses there).
static func grant(registry: Object, player_id: String, work_row: Dictionary, times: int = 1) -> void:
	var pid := _worker(registry, player_id, work_row)
	if pid == "" or times < 1 or not registry.has_method("grant_skill_xp") or not bool(registry.get("is_authoritative")):
		return
	var skill := str(work_row["skill"])
	registry.grant_skill_xp(pid, skill, int(work_row["xp"]) * times, true)
	_promote(registry, pid, skill)

## Host: take back what one `grant` of `work_row` gave (a block its own builder took apart again: an undo).
## The focus bonus the grant paid comes back too. The tier and the attribute growth stay; the skill's XP never drops below 0.
static func revoke(registry: Object, player_id: String, work_row: Dictionary) -> void:
	var pid := _worker(registry, player_id, work_row)
	if pid == "" or not registry.has_method("add_skill_xp") or not bool(registry.get("is_authoritative")):
		return
	registry.add_skill_xp(pid, str(work_row["skill"]), -SkillFocus.revoke_amount(registry.get_record(pid), str(work_row["skill"]), int(work_row["xp"])))

static func _worker(registry: Object, player_id: String, work_row: Dictionary) -> String:
	if work_row.is_empty() or registry == null:
		return ""
	var pid := player_id
	if pid == "" and "local_player_id" in registry:
		pid = str(registry.local_player_id)
	return pid

## Record the tier `skill`'s XP has reached when it is above the recorded one (an unrecorded skill is novice),
## and announce it (`skill_tier_recorded`: specialties, the clan roster and professions recompute).
static func _promote(registry: Object, pid: String, skill: String) -> void:
	if not registry.has_method("get_skill_xp") or not registry.has_method("record_skill"):
		return
	var tier := tier_for_xp(int(registry.get_skill_xp(pid, skill)))
	var held := str(registry.get_skill_tier(pid, skill)) if registry.has_method("get_skill_tier") else ""
	if SkillTiers.rank(tier) <= (SkillTiers.rank(held) if SkillTiers.is_valid_tier(held) else 0):
		return
	registry.record_skill(pid, skill, tier)
	GameBus.skill_tier_recorded.emit(pid, skill, tier)

## Phase 340 — the combat block of the work table ({} when absent): see `fabric/gameplay/work.js` COMBAT.
static func combat() -> Dictionary:
	var c: Variant = table().get("combat", {})
	return c if c is Dictionary else {}

## Phase 340 — `{ skill: { reason, phase } }`: skills no work row grants yet ({} when absent). The suite audit fails on a
## skill that is neither granted by a wired row nor listed here, and on a listed skill that is granted.
static func without_source() -> Dictionary:
	var res := _res()
	var w: Variant = res.get("withoutSource") if res != null else null
	return w if w is Dictionary else {}

## Phase 340 — every skill some wired row of the work table grants (crafting domains, gathering, single kinds and the
## combat block). `{ skill: true }`.
static func granted_skills() -> Dictionary:
	var out := {}
	var t := table()
	for group: String in ["craft", "gather"]:
		for k: String in (t.get(group, {}) as Dictionary):
			out[str(_row(t[group][k]).get("skill", ""))] = true
	for k: String in SINGLE_KINDS:
		out[str(row(k).get("skill", ""))] = true
	var c := combat()
	for skill: Variant in (c.get("categories", {}) as Dictionary).values():
		out[str(skill)] = true
	out[str(c.get("bareHands", ""))] = true
	out[str(c.get("shield", ""))] = true
	out.erase("")
	return out

## Phase 340 — the skill-XP source audit: problems (strings) for each skill in `skills` that is neither in `granted`
## nor in `listed` (`without_source()`), and for each listed skill that is granted or unknown.
static func source_problems(skills: Array, granted: Dictionary, listed: Dictionary) -> Array:
	var out: Array = []
	for s: Variant in skills:
		if not granted.has(str(s)) and not listed.has(str(s)):
			out.append("%s has no XP source: add a work row or list it in SKILLS_WITHOUT_SOURCE" % s)
	for s: Variant in listed:
		if granted.has(str(s)):
			out.append("%s is granted now: remove it from SKILLS_WITHOUT_SOURCE" % s)
		elif not skills.has(s):
			out.append("%s is listed but is not a skill" % s)
	return out

## Phase 340 — `{ skill, xp }` for a combat grant of `xp` to `skill`: the skill must be one the fabric's combat block
## names (a weapon category, bare hands or the shield), so the host's grant site cannot invent a row ({} otherwise).
static func combat_row(skill: String, xp: int) -> Dictionary:
	var c := combat()
	var names: Array = (c.get("categories", {}) as Dictionary).values()
	names.append(c.get("bareHands", ""))
	names.append(c.get("shield", ""))
	return _row({ "skill": skill, "xp": xp }) if skill != "" and names.has(skill) else {}
