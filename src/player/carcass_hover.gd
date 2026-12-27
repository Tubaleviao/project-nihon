extends RefCounted
## Which body the pointer is over. A body's prompt shows, and the carry key acts, only while the pointer is on
## it (and the player is within harvest range), not whenever a body happens to be near. The interact key skins
## the body `InteractInput` targets instead (Phase 371).

const CarcassRules := preload("res://src/loot/carcass_rules.gd")
const I18n := preload("res://src/core/i18n.gd")
const InputLabels := preload("res://src/ui/input_labels.gd")

## The smallest pick radius (metres) around a body's centre; heavier bodies get a larger one (`radius_for`).
const RADIUS_M := 0.9
## Pick radius per cube root of carcass mass (kg): 900 kg -> about 2.9 m, 100 kg -> about 1.4 m.
const RADIUS_PER_CBRT_KG := 0.3
## The centre sits this fraction of the radius above the body's ground position.
const LIFT_FRACTION := 0.45

## The pick radius of a body of `mass_kg`.
static func radius_for(mass_kg: float) -> float:
	return maxf(RADIUS_M, RADIUS_PER_CBRT_KG * pow(maxf(mass_kg, 0.0), 1.0 / 3.0))

## The id of the candidate (`{ id, point, radius? }`, scene positions) the ray `from` + t·`dir` (t > 0) passes
## closest to, relative to its radius (`radius` when a candidate has none); "" when the ray misses all of them.
## A candidate whose nearest approach lies beyond `max_t` (the first terrain hit) is behind it and is skipped.
static func under_ray(from: Vector3, dir: Vector3, candidates: Array, radius: float = RADIUS_M, max_t: float = INF) -> String:
	var best := ""
	var best_score := 1.0
	var d := dir.normalized()
	for c in candidates:
		var r := float(c.get("radius", radius))
		var rel: Vector3 = (c["point"] as Vector3) - from
		var t := rel.dot(d)
		# The ray's terrain hit may land just past the body's centre (the ground under or behind it): allow one radius.
		if t <= 0.0 or t > max_t + r:
			continue
		var score := (rel - d * t).length() / r
		if score <= best_score:
			best_score = score
			best = str(c["id"])
	return best

## The uncarried bodies of `carcasses` within harvest range of `here` (world) as `under_ray` candidates
## (scene = world + `origin`). Reads positions in place: no record is copied.
static func candidates(carcasses: Node, here: Vector3, origin: Vector3) -> Array:
	var out: Array = []
	if carcasses == null:
		return out
	var reach := CarcassRules.rule_f("harvestRangeMetres", 3.0)
	for id in carcasses.ids():
		var sid := str(id)
		if carcasses.carrier_of(sid) != "":
			continue
		var pos: Vector3 = carcasses.position_of(sid)
		if here.distance_to(pos) > reach:
			continue
		var r := radius_for(carcasses.body_mass(sid))
		out.append({ "id": sid, "point": pos + origin + Vector3.UP * (r * LIFT_FRACTION), "radius": r })
	return out

## The uncarried body in harvest range of `here` (world) under the pointer ray `from`/`dir` (scene), not behind
## terrain nearer than `max_t`; "" when none. Bones answer only when the ray is on no body with something left.
static func hovered(carcasses: Node, here: Vector3, origin: Vector3, from: Vector3, dir: Vector3, max_t: float = INF) -> String:
	var list := candidates(carcasses, here, origin)
	if list.is_empty():
		return ""
	var full := list.filter(func(c: Dictionary) -> bool: return not carcasses.is_skeleton(str(c["id"])))
	var id := under_ray(from, dir, full, RADIUS_M, max_t)
	return id if id != "" else under_ray(from, dir, list, RADIUS_M, max_t)

## `id` while that body still exists and nobody carries it ("" otherwise).
static func live(carcasses: Node, id: String) -> String:
	if carcasses == null or id == "" or not carcasses.has_carcass(id) or carcasses.carrier_of(id) != "":
		return ""
	return id

## The tool names the player can work a body with: those of the held item (or the pack without a hand), a fully worn
## tool not counting, as on the host.
static func held_tools(inventory: Node) -> Array:
	var held: Array = []
	if inventory == null:
		return held
	var worn: Dictionary = inventory.get_durability_data()
	var pool: Array = inventory.get_contents().keys()
	if inventory.has_hand():
		# Phase 309 — only the held item counts, as on the host.
		pool = [inventory.held_item()] if inventory.held_item() != "" else []
	for item in pool:
		if not has_usable_copy(worn, str(item)):
			continue
		for t: Dictionary in CarcassRules.tools_of(str(item)):
			if not held.has(t["tool"]):
				held.append(t["tool"])
	return held

## The harvest prompt for body `cid` given the tools in `inventory`, through I18n; "" when `cid` is "".
## `e_acts`: whether the interact key acts on this body now. It acts on the target nearest the screen centre while
## this prompt follows the pointer, so when they differ the prompt offers only the carry.
static func prompt(carcasses: Node, cid: String, inventory: Node, e_acts: bool = true) -> String:
	if cid == "":
		return ""
	var held: Array = held_tools(inventory)
	var p: Array = CarcassRules.prompt_for(carcasses.view_of(cid)["entries"], held, false)
	var args: Array = []
	for a in p[1]:
		args.append(I18n.t(a) if str(a).begins_with("tool.") else I18n.resolve_arg(a))
	# Phase 371: the catalog holds no key letter; the keys follow the prompt's own arguments.
	if p[0] == "hud.carcass.harvest":
		if not e_acts:
			return I18n.t("hud.carcass.carry", [InputLabels.key_name(InputLabels.CARRY_KEY)])
		args.append(InputLabels.action_keys(InputLabels.INTERACT))
	args.append(InputLabels.key_name(InputLabels.CARRY_KEY))
	return I18n.t(p[0], args)

## True unless `item` is durable and every copy is at 0 durability.
static func has_usable_copy(durability: Dictionary, item: String) -> bool:
	if not durability.has(item):
		return true
	for v in durability[item]:
		if float(v) > 0.0:
			return true
	return false
