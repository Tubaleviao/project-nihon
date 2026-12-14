extends RefCounted
## Phase 325 — the reasons a host gives for refusing a dig at its start (`GameBus.work_refused`), and their catalog
## lines. The host decides (`VoxelEdit.dig_refusal`, the reach check); a client shows only a reason listed here.

## `needs_pick` is told by the host's own Phase 303 notice and `nothing` (no span to dig) needs no line, so neither
## has a `work.refused.*` key; every other reason has one in both locales.
const REASONS := ["nothing", "needs_pick", "out_of_reach", "newcomer_ground", "foreign_circle", "no_permission"]
const SILENT := ["", "nothing", "needs_pick"]

## Review of Phase 325 — a refusal names the tile of the start it answers (`work_hold.tile_of`, the host's own
## `_resolve_edit_tile` arithmetic), so a late answer for a start the hold has left never stops the next one.
static func packet(reason: String, pos: Vector3, normal: Vector3, exact: Dictionary) -> Dictionary:
	var tile: Vector2i = preload("res://src/player/work_hold.gd").tile_of({ "position": pos, "normal": normal, "exact": exact })
	return { "type": "work_refused", "reason": reason, "tile": [tile.x, tile.y] }

## A client's read of a refusal packet's tile: `{ tile: Vector2i }`, or `{}` when it is missing or malformed.
static func at_of(payload: Dictionary) -> Dictionary:
	var v: Variant = payload.get("tile")
	if not (v is Array) or (v as Array).size() != 2:
		return {}
	for x in v:
		if not (x is int or x is float) or not is_finite(float(x)) or float(x) != floorf(float(x)) or absf(float(x)) > 1.0e9:
			return {}
	return { "tile": Vector2i(int(v[0]), int(v[1])) }

## The catalog key for `reason`'s line, or "" when it is told elsewhere or not at all.
static func key(reason: String) -> String:
	if SILENT.has(reason) or not REASONS.has(reason):
		return ""
	return "work.refused.%s" % reason
