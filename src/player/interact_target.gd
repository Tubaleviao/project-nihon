extends RefCounted
## Phase 311 — the one thing E acts on. Every interactable in reach (a loose item, a crafting station, a chest, a
## door) is a candidate `{kind, id, pos, name_key}`; the target is the one nearest the centre of the screen: the
## smallest angle from the camera's forward ray, among those in line of sight. Pure functions, so the suite can
## aim a camera at a fixture.

const ChestRules := preload("res://src/world/chest_rules.gd")
const CraftCatalog := preload("res://src/crafting/craft_catalog.gd")

const REACH_M := 3.0

## The candidates within reach of `pos`. `stations` is `StationSlice.get_all_stations()`; `loose` the loose items
## near the player (`{id, pos: Vector3}`); `vehicles` the boats and rafts (`{id, pos: Vector3, aboard: bool}`, `pos`
## in the same scene frame as `pos`). A vehicle offers to board, or to disembark when the player is aboard it.
## `carcasses` the bodies E can act on (`{id, pos, creature, name_key?}`, Phase 371; bones name their own key, 378).
## `pickups` the dropped items in reach (`{id, pos, item_id, quantity}`, `LootSlice.pickups_in_reach`, Phase 403).
static func gather(pos: Vector3, stations: Array, loose: Array, vehicles: Array = [], carcasses: Array = [], pickups: Array = []) -> Array:
	var out: Array = []
	for s in stations:
		if not (s is Dictionary) or not ((s as Dictionary).get("position", null) is Vector3):
			continue
		var at: Vector3 = s["position"]
		var type := str(s.get("type", ""))
		if pos.distance_to(at) > REACH_M:
			continue
		if ChestRules.is_lock_type(type):
			out.append({ "kind": "lock", "id": str(s.get("id", "")), "pos": at, "name_key": "interact.open" })
		elif CraftCatalog.opens_window(type):
			out.append({ "kind": "station", "id": str(s.get("id", "")), "pos": at, "name_key": "interact.open" })
	for it in loose:
		out.append({ "kind": "loose", "id": str(it.get("id", "")), "pos": it["pos"], "name_key": "interact.pick_up" })
	for v: Dictionary in vehicles:
		var at: Vector3 = v["pos"]
		var aboard := bool(v.get("aboard", false))
		# The boat a rider is aboard is always offered: its back seat sits a full reach behind the helm.
		if not aboard and pos.distance_to(at) > REACH_M:
			continue
		out.append({ "kind": "vehicle", "id": str(v.get("id", "")), "pos": at, "aboard": aboard,
			"name_key": "vehicle.disembark" if aboard else "vehicle.board" })
	for b: Dictionary in carcasses:
		out.append({ "kind": "carcass", "id": str(b.get("id", "")), "pos": b["pos"], "name_key": str(b.get("name_key", "interact.skin")),
			"creature": str(b.get("creature", "")) })
	for p: Dictionary in pickups:
		var n := int(p.get("quantity", 1))
		out.append({ "kind": "pickup", "id": str(p.get("id", "")), "pos": p["pos"], "item": str(p.get("item_id", "")), "quantity": n,
			"name_key": "interact.pick_up_stack" if n > 1 else "interact.pick_up_item" })
	return out

## The angle in radians between `forward` and the direction from `eye` to `at`.
static func angle_to(eye: Vector3, forward: Vector3, at: Vector3) -> float:
	var d := at - eye
	if d.length() < 0.001 or forward.length() < 0.001:
		return 0.0
	return forward.normalized().angle_to(d.normalized())

## The candidate with the smallest angle from the forward ray whose `los(candidate) -> bool` is true ({} for none).
static func pick(cands: Array, eye: Vector3, forward: Vector3, los: Callable = Callable()) -> Dictionary:
	var best: Dictionary = {}
	var best_a := INF
	for c: Dictionary in cands:
		var a := angle_to(eye, forward, c["pos"] as Vector3)
		if a < best_a and (not los.is_valid() or bool(los.call(c))):
			best_a = a
			best = c
	return best
