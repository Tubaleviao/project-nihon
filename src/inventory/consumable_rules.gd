extends RefCounted
## Phase 341 — eating and drinking, as pure reads of the fabric's `Consumables` world system. No state and no node: the
## host keeps each character's cooldown clocks and running effects and asks here what one use does and what is due.
## An effect over time ends on death and is not saved across a restart.

const REASON_NOT_EDIBLE := "hud.use.refused.not_edible"
const REASON_SPOILED := "hud.use.refused.spoiled"
const REASON_COOLDOWN := "hud.use.refused.cooldown"

static func _table(field: String) -> Dictionary:
	var r: Resource = GameData.WORLD_SYSTEMS.get("Consumables", null)
	var v: Variant = r.get(field) if r != null else null
	return v if v is Dictionary else {}

static func is_edible(item_id: String) -> bool:
	return _table("effects").has(item_id)

## Seconds before another item of this effect kind works; one clock per kind, whatever the item.
static func cooldown_of(kind: String) -> float:
	return float(_table("cooldowns").get(kind, 0.0))

## What one use of `item_id` does: `{ reason, use, effect, cooldown_kind }`, `reason` a catalog key or "". `broken`: the
## unit is spoiled or its durability is gone. `ready_at`: effect kind -> the time (s) it works again. A broken unit
## with its own effect (a potion's poison) starts the clock of the effect it would have had, so it is no way round it.
static func use(item_id: String, broken: bool, ready_at: Dictionary, now: float) -> Dictionary:
	var out := { "reason": "", "use": "", "effect": {}, "cooldown_kind": "" }
	var row: Variant = _table("effects").get(item_id, null)
	if not row is Dictionary:
		out["reason"] = REASON_NOT_EDIBLE
		return out
	var effect: Dictionary = row["effect"]
	if broken and not row.get("broken") is Dictionary:
		out["reason"] = REASON_SPOILED
		return out
	var kind := str(effect["kind"])
	if now < float(ready_at.get(kind, -INF)):
		out["reason"] = REASON_COOLDOWN
		return out
	out["use"] = str(row["use"])
	out["effect"] = (row["broken"] if broken else effect).duplicate()
	out["cooldown_kind"] = kind
	return out

## Health an effect gives (above 0) or takes (below 0) over the slice of its life from `from_s` to `to_s` seconds after
## it began. The slices of any split add up to the whole amount. A `heal` is all at its first moment.
static func health_between(effect: Dictionary, from_s: float, to_s: float) -> float:
	var amount := float(effect.get("amount", 0.0))
	match str(effect.get("kind", "")):
		"heal":
			return amount if from_s <= 0.0 and to_s >= 0.0 else 0.0
		"heal_over_time", "poison":
			var seconds := maxf(float(effect.get("seconds", 0.0)), 0.001)
			var part := (clampf(to_s, 0.0, seconds) - clampf(from_s, 0.0, seconds)) / seconds
			return maxf(part, 0.0) * (amount if str(effect["kind"]) == "heal_over_time" else -amount)
	return 0.0

## The factor `effect` puts on rest regeneration `at_s` seconds after it began (1 when it is none, or over).
static func regen_factor(effect: Dictionary, at_s: float) -> float:
	if str(effect.get("kind", "")) != "regen" or at_s < 0.0 or at_s >= float(effect.get("seconds", 0.0)):
		return 1.0
	return maxf(float(effect.get("factor", 1.0)), 1.0)

## Seconds an effect still has `at_s` seconds after it began; 0 for one that is instant or over.
static func remaining(effect: Dictionary, at_s: float) -> float:
	return maxf(float(effect.get("seconds", 0.0)) - at_s, 0.0)
