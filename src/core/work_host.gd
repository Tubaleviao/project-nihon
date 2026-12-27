extends RefCounted
## Phase 259 — the host's side of timed work. Resolves a work target (a tree, or the span a mine would remove),
## computes the duration itself from the worker's own held tool (`WorkTime`), records it in a `WorkSession`, and
## answers a completion claim. Nothing here is read from a client: the client names only a target.

const WorkTime := preload("res://src/core/work_time.gd")
const WorkSession := preload("res://src/core/work_session.gd")
const WorkMarks := preload("res://src/world/work_marks.gd")
const Diag := preload("res://src/core/diag.gd")
const ClientInput := preload("res://src/networking/client_input.gd")   # Phase 397
const GroundShaping := preload("res://src/terrain/ground_shaping.gd")
const RoadRules := preload("res://src/roads/road_rules.gd")
const ToolRefusal := preload("res://src/core/tool_refusal.gd")
const TreeSlice := preload("res://src/world/tree_slice.gd")

var sessions := WorkSession.new()
## Phase 357 — seconds, for a cancel (a start and a claim carry their own `now`); the suite sets a fake clock.
var clock: Callable = func() -> float: return Time.get_ticks_msec() * 0.001
## Phase 357 — set by the wiring: does the chunk of a block tile (Vector2i) stay streamed? Invalid = always.
var chunk_loaded: Callable = Callable()

func _init() -> void:
	# Phase 357 — how long a half-done job is kept comes from the fabric `WorkClips` world system.
	var res: Resource = GameData.WORLD_SYSTEMS.get("WorkClips", null)
	var d: Variant = res.get("keptDecaySeconds") if res != null else null
	if d is float or d is int:
		sessions.decay_seconds = float(d)
var tree_slice: Node = null
var voxel_slice: Node = null
## Off only for a test that must probe the wire with bare intents; production always enforces.
var enforce := true
## Phase 325 — why the last `resolve` found nothing to work ("" when it found a target, or had no reason to give):
## a `VoxelEdit.dig_refusal` reason for a block. `start` answers it, so the worker is told before any time is spent.
var last_refusal := ""

## Tree key for a completion claim.
static func tree_key(tree_id: String) -> String:
	return "tree:" + tree_id

## Starts work. `kind` is "tree" (target `tree_id`) or "block" (position/normal/exact). Returns
## `{ ok, key, duration, action, material }`; `ok` is false for a target that cannot be worked.
## #629 — a session that begins on a new target announces its work mark (`GameBus.work_mark_changed`), and the
## session it replaced (a retarget) announces its stop; a repeated start on the same target announces nothing.
## Phase 325 — a refused start is `{ ok: false, reason }` (`last_refusal`, "" when there is nothing to tell).
func start(player_id: String, kind: String, tree_id: String, pos: Vector3, normal: Vector3, exact: Dictionary, now: float) -> Dictionary:
	var t := resolve(player_id, kind, tree_id, pos, normal, exact)
	var before := str(sessions.session(player_id).get("target", ""))
	sessions.prune(now, _target_live)
	if t.is_empty() or not sessions.start(player_id, str(t["key"]), str(t["action"]), float(t["duration"]), now, str(t.get("plan", "")),
			str(t.get("stamp", ""))):
		var why := last_refusal if t.is_empty() else ""
		if kind == "block" and why != "" and why != "nothing":
			ClientInput.warn("dig_start", "[Dig] start by %s refused: %s %s" % [player_id, why, dig_context(player_id, pos, normal, exact)])
		return { "ok": false, "reason": why }
	if before != str(t["key"]):
		if before != "":
			GameBus.work_mark_changed.emit(player_id, before, 0.0, 0.0)
		GameBus.work_mark_changed.emit(player_id, str(t["key"]), float(t["duration"]), sessions.resumed(player_id))
	t["ok"] = true
	return t

## #913 — what a kept job is bound to besides its key: the block's material and span top, so another block at the
## same key (removed by other means, then placed again) does not resume the old one's progress.
static func block_stamp(material: String, top: float) -> String:
	return "%s|%.2f" % [material, top]

## #913 — a host edit of span [`bottom`, `top`] of block tile `tile` (`GameBus.block_span_edited`): what was kept on
## the blocks it overlaps is dropped.
func on_tile_edited(tile: Vector2i, bottom: float = -INF, top: float = INF) -> int:
	return sessions.forget_tile(tile, bottom, top)

## The target a start or a claim names: `{ key, action, material, duration, plan, stamp }` or `{}`.
func resolve(player_id: String, kind: String, tree_id: String, pos: Vector3, normal: Vector3, exact: Dictionary) -> Dictionary:
	last_refusal = ""
	var material := ""
	var key := ""
	var plan := ""
	var stamp := ""
	var action := ""
	var skill_action := ""
	var inventory: Node = null
	var registry: Object = null
	if kind == "tree":
		if tree_slice == null:
			return {}
		var rec: Dictionary = tree_slice.get_tree_record(tree_id)
		if rec.is_empty() or str(rec.get("state", "")) != "standing":
			return {}
		material = str(rec["wood"])
		key = tree_key(tree_id)
		action = "chop"
		skill_action = action
		inventory = tree_slice.inventory_for(player_id)
		registry = tree_slice.player_registry
		# Phase 363 — only an axe fells a tree: no work bar starts for bare hands or an item that cannot fell.
		if bool(tree_slice.get("axe_only") if "axe_only" in tree_slice else TreeSlice.axe_only_default) and WorkTime.held_tool(inventory, action) == "":
			last_refusal = "needs_axe"
			GameBus.system_message.emit(ToolRefusal.notice_key(last_refusal), [], player_id)
			return {}
		# A pack with no room for the wood is refused before any time is spent (`chop_tree` would refuse the felling).
		if inventory != null and inventory.has_method("can_add_items") and not inventory.can_add_items({ material: tree_slice.CHOP_YIELD }):
			last_refusal = "pack_full"
			return {}
	elif kind == "block":
		if voxel_slice == null:
			return {}
		var tgt: Dictionary = voxel_slice.work_target(pos, normal, exact)
		if tgt.is_empty():
			last_refusal = "nothing"
			return {}
		material = str(tgt["material"])
		key = str(tgt["key"])
		stamp = block_stamp(material, float(tgt.get("top", 0.0)))
		action = WorkTime.action_for_material(material)
		if action == "":
			action = "mine"
		skill_action = action
		inventory = voxel_slice.inventory_for(player_id)
		registry = voxel_slice.player_registry
		# Phase 325 — every check a dig can fail is made here, before any time is spent (and again at the completion,
		# which resolves the same way): the land, the block's structure, the tool. Phase 303: only a pick takes natural
		# rock or ore; no work bar starts for hands or a shovel. Phase 363: only a shovel digs soil.
		var why: String = voxel_slice._edit.dig_refusal(player_id, pos, normal, exact)
		if why != "":
			last_refusal = why
			if ToolRefusal.REASONS.has(why):
				GameBus.system_message.emit(ToolRefusal.notice_key(why), [], player_id)
			return {}
		# `mine_block` spends the held pick on any block and the axe only when no pick is held, so a wood block
		# is timed with the pick when one is held.
		if action == "chop" and WorkTime.held_tool(inventory, "mine") != "":
			action = "mine"
	elif GroundShaping.OPS.has(kind):
		# Phase 301 — a fill, flatten or smooth hold: the host's own op (refused when the held tool cannot do it),
		# timed `shapeSeconds` over Mining; the plan binds the claim to that op and tool.
		if voxel_slice == null or not voxel_slice._edit.brush_enabled:
			return {}
		var st: Dictionary = voxel_slice._edit._shape.work_target(kind, pos, normal, player_id, exact)
		if st.is_empty():
			return {}
		return { "key": str(st["key"]), "action": "dig", "material": str(st["material"]), "duration": float(st["seconds"]),
			"plan": str(st["plan"]) }
	elif kind == RoadRules.OP:
		# Phase 235 — a pave hold: the host's own plan (a tool that can pave, natural ground, a road item in the pack, a
		# tile the actor may build on), timed by the surface it would lay; the plan binds the claim to that tile and item.
		if voxel_slice == null:
			return {}
		var rt: Dictionary = voxel_slice._edit._roads.work_target(pos, normal, player_id, exact)
		if rt.is_empty():
			return {}
		return { "key": str(rt["key"]), "action": "dig", "material": str(rt["material"]), "duration": float(rt["seconds"]),
			"plan": str(rt["plan"]) }
	else:
		return {}
	var tool := WorkTime.held_tool(inventory, action)
	# Phase 274 — the worker's tier shortens the work, from the host's own record. The tier is read in the skill
	# the material's work grows (Woodcutting for wood, Mining for stone, ore and soil), not the held tool's, so the
	# skill that speeds a job is the one that grows from it: a wood block mined with a pick takes the pick's speed
	# and the Woodcutting tier.
	var tier := WorkTime.worker_tier(registry, player_id, skill_action)
	var duration := WorkTime.duration(material, action, tool, tier, skill_action)
	if kind == "block":
		# Phase 300 — a brush dig takes the time of the volume it removes (never less than one slab), the host's
		# own plan from its own tool and tier; the key stays the aimed slab's, so marks are unchanged. The plan's own
		# key (centre and radius) binds the claim to the brush that was timed: a completion aimed with another normal
		# or holding another tool plans another op and is refused.
		var brush: Dictionary = voxel_slice._edit._dig.work_target(pos, normal, player_id, exact) if voxel_slice._edit.brush_enabled else {}
		if not brush.is_empty():
			duration = maxf(duration, float(brush["seconds"]))
			plan = str(brush["key"]) + "|" + str(voxel_slice._edit._dig.plan(pos, normal, player_id, exact).get("tool", ""))
	return { "key": key, "action": action, "material": material, "duration": duration, "plan": plan, "stamp": stamp }

## A completion claim for `key`: true once the host's own timer has run out with the work still held and in reach.
## `in_reach` is the caller's own check; a claim is "held" while its session exists (a release cancels it).
## #629 — a claim that ends the session (completed, or out of reach) announces the mark's stop.
## Phase 300 — `plan` is the claim's own resolved plan (`resolve(...)["plan"]`); it must equal the session's.
## #913 review — `stamp` is the claim's own resolved stamp: a block swapped or edited under the hold is refused.
func claim(player_id: String, key: String, now: float, in_reach: bool = true, plan: String = "", stamp: String = "") -> bool:
	var target := str(sessions.session(player_id).get("target", ""))
	var done := sessions.try_complete(player_id, key, now, true, in_reach, plan, stamp)
	if target != "" and not sessions.has_session(player_id):
		GameBus.work_mark_changed.emit(player_id, target, 0.0, 0.0)
	return done

## Phase 325 — reasons a start check gives that mean the land or a block's structure is closed to the actor: found
## only at the completion, they say the dig was `claimed` meanwhile.
const CLAIM_REFUSALS := ["newcomer_ground", "foreign_circle", "no_permission"]

## Phase 325 — why a completion claim failed, for the answer to the client (`EditPrediction.ROLLBACK_REASONS`), from the
## worker's `session` as it was before the claim and the claim's own resolve `t` (whose `last_refusal` is still set):
## `claimed` (the land or a block's structure closed during the hold), `changed` (the target or the hold's plan changed
## under it), else `refused` (no hold ran for it, or its time has not run out).
## Only a dig's target can have `changed` (a fill, flatten or road hold whose plan is gone is the generic refusal),
## and a pick put away during the hold is told by the needs-pick notice `resolve` sends again.
func claim_refusal(session: Dictionary, t: Dictionary, kind: String = "block") -> String:
	if session.is_empty():
		return "refused"
	if t.is_empty():
		if CLAIM_REFUSALS.has(last_refusal):
			return "claimed"
		return "changed" if kind == "block" and not ToolRefusal.REASONS.has(last_refusal) else "refused"
	if str(session.get("target", "")) != str(t["key"]) or str(session.get("plan", "")) != str(t.get("plan", "")) \
			or str(session.get("stamp", "")) != str(t.get("stamp", "")) or bool(session.get("stale", false)):
		return "changed"   # #913 review: also a block swapped or edited under the hold
	return "refused"

## Phase 325 — `VoxelEdit.dig_context` for the host's log ("" without a voxel slice).
func dig_context(player_id: String, pos: Vector3, normal: Vector3, exact: Dictionary) -> String:
	return "" if voxel_slice == null else str(voxel_slice._edit.dig_context(player_id, pos, normal, exact))

## Phase 325 — the host's log line for a dig refused at its completion: the edit number, the actor, the reason and
## what is at the tile.
func log_refusal(seq: int, player_id: String, why: String, pos: Vector3, normal: Vector3, exact: Dictionary) -> void:
	ClientInput.warn("dig_completion", "[Dig] edit %d by %s refused at the completion: %s %s" % [seq, player_id, why, dig_context(player_id, pos, normal, exact)])

func cancel(player_id: String) -> bool:
	var target := str(sessions.session(player_id).get("target", ""))
	if not sessions.cancel(player_id, clock.call()):
		return false
	GameBus.work_mark_changed.emit(player_id, target, 0.0, 0.0)   # #629
	return true

## Phase 357 — whether a kept target still exists on this host: a tree that stands; a block key is live while its chunk
## is loaded (an unloaded chunk drops its progress, which keeps the table bounded by the loaded world).
func _target_live(key: String) -> bool:
	if key.begins_with("tree:"):
		if tree_slice == null:
			return false
		var rec: Dictionary = tree_slice.get_tree_record(key.substr(5))
		return not rec.is_empty() and str(rec.get("state", "")) == "standing"
	var parsed := WorkMarks.parse_key(key)
	if parsed.is_empty():
		return false
	return not chunk_loaded.is_valid() or bool(chunk_loaded.call(parsed["tile"]))
