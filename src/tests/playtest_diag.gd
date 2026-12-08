extends RefCounted
## Follow-up #792 — the playtest bot's failure details: why a station placement or a research was refused, so a
## flake on a starved CI runner says what was missing instead of only that the step failed.

const StationRules := preload("res://src/world/station_rules.gd")

## Why a placement of `station_type` is refused now: the station slice's blocker at the aimed spot (or "none" when
## aim or the item was the problem), the station's placer item, the held placer item, the pack count and position.
static func refusal_detail(root: Node, station_type: String, pos: Vector3) -> String:
	var station = root._station
	var item := StationRules.placement_item(station_type)
	var why: String = station.placement_blocker(station_type, station.snap_to_grid(root._player._station_target()), str(root._registry.local_player_id))
	return "blocker %s; placer item '%s', held '%s', pack %d; at %s; input allowed %s, focused window '%s'" % [why if why != "" else "none (aim or item)", item, root._player._station_placer.item, int(root._inventory.get_item_count(item)), str(pos.snapped(Vector3.ONE * 0.1)), str(root._player.world_input_allowed()), str(root._ui.focused_window)]

## `reason` with, for "missing_materials", each research material short in the pack and the pack's weight.
static func research_detail(root: Node, tech: Dictionary, reason: String) -> String:
	if reason != "missing_materials":
		return reason
	var missing: Array = []
	for entry in tech.get("researchMaterials", []):
		var have: int = int(root._inventory.get_item_count(str(entry["item"])))
		if have < int(entry["quantity"]):
			missing.append("%s %d/%d" % [str(entry["item"]), have, int(entry["quantity"])])
	return reason + " [%s; pack %.1f of %.1f kg]" % [", ".join(missing), root._inventory.get_current_weight(), root._inventory.get_max_weight()]
