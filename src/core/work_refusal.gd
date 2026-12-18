extends RefCounted
## Phase 325 — the reasons a host gives for refusing a dig (or, `pack_full`, a chop too) at its start (`GameBus.work_refused`), and their catalog
## lines. The host decides (`VoxelEdit.dig_refusal`, the reach check); a client shows only a reason listed here.

## The missing-tool reasons (`ToolRefusal.REASONS`: Phase 303's needs-pick, Phase 363's needs-shovel and needs-axe) are
## told by the host's own notice (`ToolRefusal.notice_key`) and `nothing` (no span to dig) needs no line, so none of them
## has a `work.refused.*` key; every other reason has one in both locales.
const ToolRefusal := preload("res://src/core/tool_refusal.gd")
const TOOL_REASONS := ToolRefusal.REASONS
const REASONS := ["nothing", "needs_pick", "needs_shovel", "needs_axe", "out_of_reach", "newcomer_ground", "foreign_circle",
	"no_permission", "pack_full"]
const SILENT := ["", "nothing", "needs_pick", "needs_shovel", "needs_axe"]

## The notice key of a missing-tool reason (`ToolRefusal.notice_key`), or "".
static func notice_key(reason: String) -> String:
	return ToolRefusal.notice_key(reason)

## Review of Phase 325 — a refusal names the tile of the start it answers (`work_hold.tile_of`, the host's own
## `_resolve_edit_tile` arithmetic), so a late answer for a start the hold has left never stops the next one.
## A chop's refusal names its tree instead (`tree_id`).
static func packet(reason: String, pos: Vector3, normal: Vector3, exact: Dictionary, tree_id: String = "") -> Dictionary:
	if tree_id != "":
		return { "type": "work_refused", "reason": reason, "tree": tree_id }
	var tile: Vector2i = preload("res://src/player/work_hold.gd").tile_of({ "position": pos, "normal": normal, "exact": exact })
	return { "type": "work_refused", "reason": reason, "tile": [tile.x, tile.y] }

## A client's read of a refusal packet's tile: `{ tile: Vector2i }`, or `{ tree: String }` for a chop, or `{}` when it is
## missing or malformed.
static func at_of(payload: Dictionary) -> Dictionary:
	var tree: Variant = payload.get("tree")
	if tree is String and tree != "" and (tree as String).length() <= MAX_TREE_ID:
		return { "tree": tree }
	var v: Variant = payload.get("tile")
	if not (v is Array) or (v as Array).size() != 2:
		return {}
	for x in v:
		if not (x is int or x is float) or not is_finite(float(x)) or float(x) != floorf(float(x)) or absf(float(x)) > 1.0e9:
			return {}
	return { "tile": Vector2i(int(v[0]), int(v[1])) }

## The catalog key for `reason`'s line, or "" when it is told elsewhere or not at all.
## Longest tree id a refusal packet may name (ids are short; anything longer is malformed).
const MAX_TREE_ID := 128

static func key(reason: String) -> String:
	if SILENT.has(reason) or not REASONS.has(reason):
		return ""
	return "work.refused.%s" % reason
