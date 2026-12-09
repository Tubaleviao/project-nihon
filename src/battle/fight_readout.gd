extends RefCounted
## Phase 312 — what the player reads in a fight, as data: the HP share of each creature they are fighting (shown as a
## bar until FIGHT_TIMEOUT_SEC after the last hit it dealt or took) and the floating numbers each hit spawns (the
## text, a style and a size). The host's numbers arrive on `combat_hit_detail_synced`; nothing here is computed from
## client state. The two options (`fight_bars`, `fight_numbers`) switch each half off.

const I18n := preload("res://src/core/i18n.gd")

## A bar stays this long after the last hit of a fight.
const FIGHT_TIMEOUT_SEC := 6.0
## Floating-number styles.
const STYLE_DEALT := "dealt"
const STYLE_TAKEN := "taken"
## A heavy (stagger) hit is drawn this much larger.
const HEAVY_SCALE := 1.6

## The local player's wire key ("p:<peer id>").
var local_key: String = "p:1"
var show_bars: bool = true
var show_numbers: bool = true
## creature key -> { share: float, at: float } (`at` = seconds, the caller's clock).
var _bars: Dictionary = {}
## Numbers spawned and not yet taken: { text, style, scale, defender_key }.
var numbers: Array = []

## A hit of the host's: `damage` and `hp_share` are the host's (-1.0 = not sent). Only a fight the local player is in
## counts: they hit a creature, or a creature hit them.
func on_detail(attacker_key: String, defender_key: String, outcome: String, damage: float, hp_share: float, now: float) -> void:
	if outcome == "swing":
		return
	var dealt := attacker_key == local_key and defender_key.begins_with("c:")
	var taken := defender_key == local_key and attacker_key.begins_with("c:")
	if not dealt and not taken:
		return
	var creature := defender_key if dealt else attacker_key
	for k in _bars.keys():   # drop bars past the timeout so a long session does not keep every creature fought
		if now - float((_bars[k] as Dictionary)["at"]) > FIGHT_TIMEOUT_SEC:
			_bars.erase(k)
	if dealt and outcome == "kill":
		_bars.erase(creature)   # a dead creature's bar goes at once, not after the timeout
	elif dealt and hp_share >= 0.0:
		_bars[creature] = { "share": hp_share, "at": now }
	elif creature in _bars:
		(_bars[creature] as Dictionary)["at"] = now   # a creature that hits back keeps its bar up
	elif taken:
		_bars[creature] = { "share": -1.0, "at": now }
	if not show_numbers:
		return
	var text := ""
	match outcome:
		"miss":
			text = I18n.t("fight.miss")
		_:
			if damage < 0.0:
				return
			text = I18n.number(damage, 0 if damage >= 10.0 else 1) if damage > 0.0 else I18n.t("fight.blocked")
	numbers.append({
		"text": text,
		"style": STYLE_DEALT if dealt else STYLE_TAKEN,
		"scale": HEAVY_SCALE if outcome == "stagger" else 1.0,
		"defender_key": defender_key,
		"creature_key": creature,   # where the number floats: the creature, whoever took the hit
	})

## The HP share (0..1) of `creature_key`'s bar, or -1.0 when no bar is shown (switched off, never fought, timed out
## or its share unknown).
func bar_share(creature_key: String, now: float) -> float:
	var b: Variant = _bars.get(creature_key, null)
	if not show_bars or b == null or now - float((b as Dictionary)["at"]) > FIGHT_TIMEOUT_SEC:
		return -1.0
	return float((b as Dictionary)["share"])

## The creature keys whose bar shows at `now`.
func bars_at(now: float) -> Array:
	var out: Array = []
	for k in _bars:
		if bar_share(str(k), now) >= 0.0:
			out.append(k)
	return out

## A creature's bar for a creature that died or left.
func forget(creature_key: String) -> void:
	_bars.erase(creature_key)

## The spawned numbers, emptied.
func take_numbers() -> Array:
	var out := numbers
	numbers = []
	return out
