extends RefCounted
## Phase 236 — the Barber's pure rules: pure reads of the fabric's `Barber` world system (`fabric/gameplay/barber.js`).
## A hair style needs scissors and a placed Stylist Bench in reach; a hair colour needs the dye of its colour family.
## The styles and colours are the creation screen's (`CreationRules`). No state.

## Refusal codes; each has a `barber.refused.<code>` key in locale/ui.csv.
const REASONS := ["needs_scissors", "needs_dye", "needs_stylist_bench", "unknown_style", "unknown_color", "unknown_kind", "not_created", "rate"]

static func rules() -> Dictionary:
	var res: Resource = GameData.WORLD_SYSTEMS.get("Barber", null)
	var r: Variant = res.get("rules") if res != null else null
	return r if r is Dictionary else {}

static func refusal_key(reason: String) -> String:
	return "barber.refused." + reason

## The scissors item id.
static func scissors() -> String:
	return str(rules().get("scissors", ""))

## The station type a style change needs.
static func station() -> String:
	return str(rules().get("station", ""))

## Durability points one haircut wears off the scissors.
static func wear() -> int:
	return int(rules().get("scissorsWear", 1))

## The dye item that paints `color` (a creation palette index), "" for a colour no dye paints.
static func dye_for(color: int) -> String:
	var dyes: Variant = rules().get("dyes", {})
	if not (dyes is Dictionary):
		return ""
	for dye: String in (dyes as Dictionary).keys():
		var row: Variant = dyes[dye]
		if row is Dictionary:
			for c: Variant in (row as Dictionary).get("colors", []):
				if int(c) == color:
					return dye
	return ""

## The dye items, sorted.
static func dye_items() -> Array:
	var dyes: Variant = rules().get("dyes", {})
	var out: Array = (dyes as Dictionary).keys() if dyes is Dictionary else []
	out.sort()
	return out
