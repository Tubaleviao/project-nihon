extends RefCounted
## Phase 352 — the fabric's husbandry: the shared rules (`Husbandry` world system), what each species eats and gives
## (the creature's `husbandry` block) and the clock arithmetic. Hours are in-game hours; days are the world clock's.

const HOURS_PER_DAY := 24.0

## This machine's view for E: its animals with produce ready, [{ id, pos }] (the wiring fills it once a second).
static var ready: Array = []

static func rules() -> Dictionary:
	var r: Resource = GameData.WORLD_SYSTEMS.get("Husbandry", null)
	var v: Variant = r.get("rules") if r != null else null
	return v if v is Dictionary else {}

static func num(key: String) -> float:
	return float(rules().get(key, 0.0))

## The species' husbandry block, {} when it has none.
static func of(species: String) -> Dictionary:
	var res: Resource = GameData.CREATURES.get(species, null)
	if res == null:
		return {}
	var v: Variant = res.get("husbandry")
	if v is String and v != "":
		v = JSON.parse_string(v)
	return v if v is Dictionary else {}

## `[{ item, quantity }]` of the block's `key` as { item: quantity }.
static func items(species: String, key: String) -> Dictionary:
	var out: Dictionary = {}
	for e: Variant in of(species).get(key, []):
		out[str(e["item"])] = int(e["quantity"])
	return out

static func days(species: String, key: String) -> float:
	return float(of(species).get(key, 0.0)) / HOURS_PER_DAY

## Whether `rec` is still growing at `now` (`born` is -1 for an animal that was tamed).
static func is_young(rec: Dictionary, now: float) -> bool:
	var born := float(rec.get("born", -1.0))
	return born >= 0.0 and now - born < days(str(rec["species"]), "growthHours")

static func on_cooldown(rec: Dictionary, now: float) -> bool:
	var bred := float(rec.get("bred", -1.0))
	return bred >= 0.0 and now - bred < days(str(rec["species"]), "breedCooldownHours")

## Fed, grown, and an interval since it last gave.
static func is_due(rec: Dictionary, now: float) -> bool:
	var species := str(rec["species"])
	return bool(rec.get("fed", false)) and not items(species, "produce").is_empty() and not is_young(rec, now) \
		and now - float(rec.get("produced", 0.0)) >= days(species, "intervalHours")

## The due animals within reach of `here`, as `InteractTarget` candidates.
static func ready_targets(here: Vector3) -> Array:
	var out: Array = []
	for e: Dictionary in ready:
		if (e["pos"] as Vector3).distance_to(here) <= num("reach"):
			out.append({ "kind": "animal", "id": str(e["id"]), "pos": e["pos"], "name_key": "interact.collect" })
	return out
