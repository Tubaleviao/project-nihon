extends "res://src/tests/test_support.gd"
## Phase 325 — a refused dig is refused before the dig. The owner's playtest (2026-12-12): ferrite under the pale
## vein markers, a full five-second hold, then "the host refused that edit". The cause the reproduction showed: the
## drawn smooth ground lies over the voxel columns, so the crosshair's point can float above the slab the host
## resolves under it. The start timed that slab (the brush, centred in the air, previewed empty, so the hold was timed
## as a slab); the completion's brush was still planned at the aim, cut nothing, and the dig failed after the hold.
## The marker itself is no tile: it has no collision and the host never resolves it. The fix lowers the brush onto
## the timed block (`VoxelDig.plan`) and falls back to the slab when a brush still cuts nothing; every check a dig can
## fail is made at the start (`VoxelEdit.dig_refusal`, `work_refused`), and a completion refusal names its own reason.

const NetPackets := preload("res://src/networking/net_packets.gd")
const WorkHost := preload("res://src/core/work_host.gd")
const WorkRefusal := preload("res://src/core/work_refusal.gd")
const EditPrediction := preload("res://src/terrain/edit_prediction.gd")
const NG := preload("res://src/world/newcomer_grounds.gd")
const Hold := preload("res://src/player/work_hold.gd")
const I18n := preload("res://src/core/i18n.gd")

const PID := "player_7_1_cafe"
const PEER := 7
const HOME := Vector2i(0, 0)

func register() -> void:
	_run_test("dig refusal: a dig on another clan's land is refused at the start, no progress, the reason to the asker", _test_claimed_refused_at_start)
	_run_test("dig refusal: ferrite under the vein markers, aimed on the drawn ground above it, starts, completes and stays (the 2026-12-12 report)", _test_ferrite_under_markers)
	_run_test("dig refusal: the brush cuts the timed block from an aim above it; a brush that cuts nothing takes the slab, on the host and in the prediction", _test_brush_lowered_onto_block)
	_run_test("dig refusal: a dig on a newcomer ground's heart is refused at the start with its own reason", _test_newcomer_zone_refused_at_start)
	_run_test("dig refusal: a completion refused for what changed during the hold names a reason distinct from the start's", _test_completion_reason_distinct)
	_run_test("dig refusal: a client rolls back with the host's reason, an unknown one as refused", _test_client_rollback_reason)
	_run_test("dig refusal: a refused start stops the hold before any bar fills", _test_hold_stops_on_refusal)
	_run_test("dig refusal: every refusal line exists in en and pt_BR", _test_keys_in_both_locales)
	_run_test("dig refusal: a chop with a full pack is refused at the start, no progress", _test_chop_full_pack_refused)
	_run_test("dig refusal: a chop's refusal names its tree and stops only that hold", _test_chop_refusal_stops_hold)
	_run_test("dig refusal: a dig with a full pack is refused at the start; one that fills during the hold still digs", _test_dig_full_pack_refused)

# --- rig ---------------------------------------------------------------------------

## Another clan's land, as `StructureSlice` answers it: `sid` != 0 is the circle over every point.
class _Claims extends Node:
	var sid := 0
	func foreign_circle_at(_pid: String, _xz: Vector2) -> int:
		return sid
	func plan_mine(_pid: String, _tile: Vector2i, _b: float, _t: float, _m: String) -> Dictionary:
		return { "verdict": "free" }
	func commit_mine(_plan: Dictionary) -> void:
		pass
	func drop_span(_tile: Vector2i, _b: float, _t: float) -> void:
		pass
	func shift_span(_tile: Vector2i, _b: float, _t: float, _d: float) -> void:
		pass
	func structure_at(_tile: Vector2i, _y: float) -> int:
		return 0
	func may_edit(_pid: String, _sid: int) -> bool:
		return true

## A host: a brush voxel slice over a flat 2.0 chunk, a pick in the pack, a real work host and the router.
func _rig(chunk: Vector2i, body: Vector3) -> Dictionary:
	var v := VoxelSlice.new()
	add_child(v)
	v._edit.brush_enabled = true
	v.build_chunk(chunk, _flat_heightmap(2.0))
	var inv := InventorySlice.new()
	add_child(inv)
	v.inventory_slice = inv
	inv.add_item("StonePick", 1)
	_rig_hand(inv, "StonePick")
	var claims := _Claims.new()
	add_child(claims)
	v.structures = claims
	var host = WorkHost.new()
	host.voxel_slice = v
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.HOST
	var transport := MemoryTransport.new([PEER])
	n.set_transport(transport)
	n.set_player_id(PEER, PID)
	n.remember_player_state(PEER, body)
	n.set_meta("work_host", host)
	transport.outbox.clear()
	return { "voxel": v, "inv": inv, "claims": claims, "host": host, "net": n, "transport": transport }

func _free_rig(r: Dictionary) -> void:
	for k in ["net", "inv", "claims", "voxel"]:
		(r[k] as Node).free()

func _sent(r: Dictionary) -> Array:
	return (r["transport"].outbox as Array).map(func(e: Dictionary) -> Dictionary: return e["payload"])

func _of_type(r: Dictionary, type: String) -> Array:
	return _sent(r).filter(func(p: Dictionary) -> bool: return str(p.get("type", "")) == type)

func _start(r: Dictionary, aim: Vector3, normal := Vector3.UP) -> void:
	r["net"]._route_c2h(PEER, { "type": "work_start_intent", "work": "block", "tree_id": "", "normal": [normal.x, normal.y, normal.z],
		"position": [aim.x, aim.y, aim.z] })

## The host's own timer run out (its sessions read the engine clock).
func _run_out(r: Dictionary) -> void:
	var s: Dictionary = r["host"].sessions._sessions.get(PID, {})
	if not s.is_empty():
		s["started"] = float(s["started"]) - 1000.0

func _complete(r: Dictionary, aim: Vector3, seq: int, normal := Vector3.UP) -> void:
	r["net"]._route_c2h(PEER, { "type": "block_edit_intent", "action": "mine", "position": [aim.x, aim.y, aim.z],
		"normal": [normal.x, normal.y, normal.z], "edit_seq": seq })

const AIM := Vector3(16.25, 2.0, 16.25)

# --- tests -------------------------------------------------------------------------

func _test_claimed_refused_at_start() -> void:
	var r := _rig(HOME, AIM + Vector3(1.0, 0.0, 0.0))
	r["claims"].sid = 9
	var logs := (r["voxel"] as VoxelSlice)._edits.duplicate(true)
	_start(r, AIM)
	var refused := _of_type(r, "work_refused")
	assert_eq(refused.size(), 1, "the start is answered at once")
	assert_eq(str(refused[0].get("reason", "")) if refused.size() == 1 else "", "foreign_circle", "with the claim's reason")
	assert_eq(WorkRefusal.at_of(refused[0]) if refused.size() == 1 else {}, { "tile": Hold.tile_of({ "position": AIM, "normal": Vector3.UP }) },
		"naming the tile of the start it answers")
	assert_eq(r["transport"].outbox[0]["peer_id"], PEER, "to the asker")
	assert_eq(_of_type(r, "work_started").size(), 0, "no work starts")
	assert_false(r["host"].sessions.has_session(PID), "no progress is created")
	assert_eq(WorkRefusal.key("foreign_circle"), "work.refused.foreign_circle", "the client's line for it")
	# A completion sent anyway (a client that never waited) is refused too, and changes nothing.
	r["transport"].outbox.clear()
	_complete(r, AIM, 4)
	assert_eq(_of_type(r, "block_changed").size(), 0, "nothing is dug")
	assert_eq((r["voxel"] as VoxelSlice)._edits, logs, "the ground is as it was")
	# The same tile with the circle gone digs.
	r["claims"].sid = 0
	r["transport"].outbox.clear()
	_start(r, AIM)
	assert_eq(_of_type(r, "work_started").size(), 1, "unclaimed, the dig starts")
	_free_rig(r)

func _test_ferrite_under_markers() -> void:
	var found := _find_surface_vein(0)
	assert_false(found.is_empty(), "a vein breaks the surface somewhere")
	if found.is_empty():
		return
	var chunk: Vector2i = found["chunk"]
	var g: Vector2i = chunk * 64 + (found["tile"] as Vector2i)
	var ground := Vector3(g.x * 0.5 + 0.25, 2.0, g.y * 0.5 + 0.25)
	var r := _rig(chunk, ground + Vector3(1.0, 0.0, 0.0))
	var v: VoxelSlice = r["voxel"]
	assert_true(v.vein_deposits(chunk, _flat_heightmap(2.0)).size() > 0, "the vein shows its markers")
	# The marker is no tile: an aim on its top resolves the ground's own top slab under it.
	var on_marker: Dictionary = v.work_target(ground + Vector3(0.0, VoxelSlice.VEIN_DEPOSIT_HEIGHT, 0.0), Vector3.UP, {})
	assert_eq(on_marker, v.work_target(ground, Vector3.UP, {}), "the marker's top names the ground's slab")
	assert_eq(str(on_marker.get("material", "")), str(found["vein"]["material"]), "which yields the vein's ore")
	# The playtest: the crosshair on the drawn ground, which lies over the column here.
	for dy in [0.0, 0.6, 1.2]:
		var aim := ground + Vector3(0.0, dy, 0.0)
		r["transport"].outbox.clear()
		_start(r, aim)
		assert_eq(_of_type(r, "work_started").size(), 1, "aimed %.1f m over the column, the dig starts" % dy)
		_run_out(r)
		var before := v.column_top_at_tile(g)
		r["transport"].outbox.clear()
		_complete(r, aim, 10 + int(dy * 10.0))
		var changed := _of_type(r, "block_changed")
		assert_eq(_of_type(r, "block_edit_refused").size(), 0, "aimed %.1f m over the column, the completion is not refused" % dy)
		assert_eq(changed.size(), 1, "the edit goes out")
		assert_eq(int(changed[0].get("edit_seq", 0)) if changed.size() == 1 else 0, 10 + int(dy * 10.0), "as that dig's confirmation")
		assert_true(v.column_top_at_tile(g) < before, "and the column is lower (%.2f -> %.2f)" % [before, v.column_top_at_tile(g)])
	assert_true(r["inv"].get_item_count(str(found["vein"]["material"])) > 0, "the ore reached the pack")
	_free_rig(r)
	# A pick put away during a hold on the ore: the needs-pick notice tells it, the answer is the generic refusal.
	r = _rig(chunk, ground + Vector3(1.0, 0.0, 0.0))
	_start(r, ground)
	assert_eq(_of_type(r, "work_started").size(), 1, "a hold on the ore starts")
	_run_out(r)
	_rig_hand(r["inv"], "")
	r["transport"].outbox.clear()
	_complete(r, ground, 30)
	var put_away := _of_type(r, "block_edit_refused")
	assert_eq(put_away.map(func(p: Dictionary) -> String: return str(p.get("reason", ""))), ["refused"], "a tool put away is not a changed target")
	_free_rig(r)

func _test_brush_lowered_onto_block() -> void:
	var r := _rig(HOME, AIM)
	var v: VoxelSlice = r["voxel"]
	var at: Dictionary = v._edit._dig.plan(AIM, Vector3.UP, "")
	var over: Dictionary = v._edit._dig.plan(AIM + Vector3(0.0, 0.9, 0.0), Vector3.UP, "")
	assert_false(over.is_empty(), "an aim above the column still plans a brush")
	assert_eq(over.get("op", {}), at.get("op", {}), "centred on the block the hold names, as from its top")
	assert_false((v._edit._dig.preview(over["op"], str(over["tool"]))["tiles"] as Array).is_empty(), "which cuts it")
	# A brush that cuts nothing (a stand-in plan in the air) falls back to the slab the timer resolved.
	var air := { "op": { "shape": at["op"]["shape"], "centre": [16250, 9000, 16250], "radius": at["op"]["radius"], "k": at["op"]["k"] }, "tool": at["tool"] }
	var res: Dictionary = v._edit._dig.dig(air, AIM, Vector3.UP, "")
	assert_true(bool(res.get("no_cut", false)), "an empty cut says so")
	_free_rig(r)
	# The client's prediction makes the same fallback: a prediction whose brush cut nothing becomes the slab.
	var c := VoxelSlice.new()
	add_child(c)
	c.is_authoritative = false
	c._edit.brush_enabled = true
	c.build_chunk(HOME, _flat_heightmap(2.0))
	var e := { "action": "mine", "position": AIM, "normal": Vector3.UP, "material": "", "dig": air }
	var top := c.column_top_at_tile(Vector2i(32, 32))
	assert_true(c._predict._as_slab(e) and not e.has("dig"), "the prediction falls back to the slab")
	assert_true(c.column_top_at_tile(Vector2i(32, 32)) < top, "which takes the slab off (%.3f -> %.3f)" % [top, c.column_top_at_tile(Vector2i(32, 32))])
	c.free()

func _test_newcomer_zone_refused_at_start() -> void:
	var r := _rig(HOME, AIM + Vector3(1.0, 0.0, 0.0))
	var v: VoxelSlice = r["voxel"]
	var seed_v: int = v._world_seed()
	var had: bool = NG._cache.has(seed_v)
	var was: Variant = NG._cache.get(seed_v, [])
	NG._cache[seed_v] = [Vector2(AIM.x, AIM.z)]
	_start(r, AIM)
	var refused := _of_type(r, "work_refused")
	assert_eq(refused.map(func(p: Dictionary) -> String: return str(p.get("reason", ""))), ["newcomer_ground"], "refused with the ground's own reason")
	assert_false(r["host"].sessions.has_session(PID), "no progress is created")
	assert_true(WorkRefusal.key("newcomer_ground") != WorkRefusal.key("foreign_circle"), "a line of its own")
	# The host's own player is refused there too, and told.
	var lines: Array = []
	var on_line := func(key: String, _a: Array, _t: String) -> void: lines.append(key)
	GameBus.system_message.connect(on_line)
	var res := v.mine_block(AIM, Vector3.UP, "")
	GameBus.system_message.disconnect(on_line)
	assert_false(bool(res["success"]), "a mine there does nothing")
	assert_eq(lines, ["work.refused.newcomer_ground"], "and says why")
	if had:
		NG._cache[seed_v] = was
	else:
		NG._cache.erase(seed_v)
	_free_rig(r)

func _test_completion_reason_distinct() -> void:
	# Claimed during the hold.
	var r := _rig(HOME, AIM + Vector3(1.0, 0.0, 0.0))
	_start(r, AIM)
	assert_eq(_of_type(r, "work_started").size(), 1, "the dig starts on free land")
	_run_out(r)
	r["claims"].sid = 4   # another clan builds beside it meanwhile
	r["transport"].outbox.clear()
	_complete(r, AIM, 21)
	var refused := _of_type(r, "block_edit_refused")
	assert_eq(refused.map(func(p: Dictionary) -> Array: return [int(p["edit_seq"]), str(p.get("reason", ""))]), [[21, "claimed"]], "refused as claimed meanwhile")
	assert_true("edit.rolled_back.claimed" != str(WorkRefusal.key("foreign_circle")), "a key distinct from the start's refusal")
	r["claims"].sid = 0
	# The block changed under the hold: someone else dug it.
	r["transport"].outbox.clear()
	_start(r, AIM)
	_run_out(r)
	(r["voxel"] as VoxelSlice).mine_block(AIM, Vector3.UP, "")
	r["transport"].outbox.clear()
	_complete(r, AIM, 22)
	refused = _of_type(r, "block_edit_refused")
	assert_eq(refused.map(func(p: Dictionary) -> Array: return [int(p["edit_seq"]), str(p.get("reason", ""))]), [[22, "changed"]], "refused as changed")
	# No timer at all (the hold was let go) is the generic refusal.
	r["host"].cancel(PID)
	r["transport"].outbox.clear()
	_complete(r, AIM - Vector3(0.0, 0.5, 0.0), 23)
	refused = _of_type(r, "block_edit_refused")
	assert_eq(refused.map(func(p: Dictionary) -> String: return str(p.get("reason", ""))), ["refused"], "no hold: the generic refusal")
	_free_rig(r)

func _test_client_rollback_reason() -> void:
	var c := VoxelSlice.new()
	add_child(c)
	c.is_authoritative = false
	c.build_chunk(HOME, _flat_heightmap(2.0))
	var reasons: Array = []
	var lines: Array = []
	var on_back := func(_a: String, why: String) -> void: reasons.append(why)
	var on_line := func(key: String, _a: Array, _t: String) -> void: lines.append(key)
	GameBus.block_edit_rolled_back.connect(on_back)
	GameBus.system_message.connect(on_line)
	for why in ["claimed", "changed", "nonsense"]:
		var seq: int = c._predict.predict("mine", AIM, Vector3.UP, "")
		assert_true(seq > 0, "predicted")
		c._predict.on_acked(seq, false, { "reason": why })
	GameBus.block_edit_rolled_back.disconnect(on_back)
	GameBus.system_message.disconnect(on_line)
	assert_eq(reasons, ["claimed", "changed", "refused"], "the host's reason, an unknown one as refused")
	assert_eq(lines, ["edit.rolled_back.claimed", "edit.rolled_back.changed", "edit.rolled_back.refused"], "each with its line")
	c.free()

func _test_hold_stops_on_refusal() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(1280, 720)
	add_child(vp)
	var wh: Control = Hold.new()
	vp.add_child(wh)
	var block := { "kind": "block", "position": AIM, "normal": Vector3.UP, "exact": {} }
	var cancels := [0]
	var on_cancel := func(_p: String) -> void: cancels[0] += 1
	GameBus.work_cancel_requested.connect(on_cancel)
	wh.press(block)
	GameBus.work_refused.emit("foreign_circle", { "tile": Hold.tile_of(block) + Vector2i(3, 0) })
	assert_false((wh._target as Dictionary).is_empty(), "an answer for another tile's start leaves this hold waiting")
	GameBus.work_refused.emit("foreign_circle", { "tile": Hold.tile_of(block) })
	assert_true((wh._target as Dictionary).is_empty(), "the answer for this start stops it")
	wh.tick(0.5, "", block)
	assert_false(wh.bar().visible, "no bar fills")
	assert_eq(wh.progress(), 0.0, "no progress")
	GameBus.work_started.emit("block:1", 1.0, "dig", "Soil")   # a late answer for the start left
	wh.tick(2.0, "", block)
	assert_eq(wh.progress(), 0.0, "nothing runs on")
	GameBus.work_cancel_requested.disconnect(on_cancel)
	assert_eq(cancels[0], 0, "nothing to cancel: the host holds no session")
	wh.release()
	vp.free()

func _test_keys_in_both_locales() -> void:
	I18n.ensure_loaded()
	var keys: Array = []
	for why in WorkRefusal.REASONS:
		if WorkRefusal.key(why) != "":
			keys.append(WorkRefusal.key(why))
	for why in EditPrediction.ROLLBACK_REASONS:
		keys.append("edit.rolled_back.%s" % why)
	assert_eq(keys.size(), 5 + 4, "five start lines, four rollback lines")
	for k in keys:
		for loc in ["en", "pt_BR"]:
			assert_true((I18n._catalog.get(loc, {}) as Dictionary).has(k), "%s has %s" % [loc, k])

## A tree slice stand-in: one standing tree, and the pack a chop resolves against.
class _Trees extends Node:
	const CHOP_YIELD := 2
	var player_registry: Object = null
	var pack: Node = null
	func get_tree_record(tree_id: String) -> Dictionary:
		return { "state": "standing", "wood": "Oak" } if tree_id == "t1" else {}
	func inventory_for(_player_id: String) -> Node:
		return pack

## A pack with no room for the wood refuses the chop before any time is spent (the felling would be refused anyway,
## and the bar filled for nothing — the owner's 2026-12-18 report), and tells why; with room it starts.
func _test_chop_full_pack_refused() -> void:
	var trees := _Trees.new()
	add_child(trees)
	var inv := InventorySlice.new()
	add_child(inv)
	trees.pack = inv
	var host = WorkHost.new()
	host.tree_slice = trees
	inv._max_slots = 0   # no room for a new stack
	var r: Dictionary = host.start(PID, "tree", "t1", Vector3.ZERO, Vector3.UP, {}, 1.0)
	assert_false(bool(r["ok"]), "a full pack refuses the chop")
	assert_eq(str(r.get("reason", "")), "pack_full", "with the full-pack reason")
	assert_false(host.sessions.has_session(PID), "no progress is created")
	assert_eq(WorkRefusal.key("pack_full"), "work.refused.pack_full", "the player's line for it")
	inv._max_slots = 30
	assert_true(bool(host.start(PID, "tree", "t1", Vector3.ZERO, Vector3.UP, {}, 2.0)["ok"]), "with room the chop starts")
	inv.free()
	trees.free()

func _test_chop_refusal_stops_hold() -> void:
	var pk := WorkRefusal.packet("pack_full", Vector3.ZERO, Vector3.UP, {}, "t1")
	assert_eq(WorkRefusal.at_of(pk), { "tree": "t1" }, "the refusal names the tree")
	assert_eq(WorkRefusal.at_of({ "tree": "x".repeat(WorkRefusal.MAX_TREE_ID + 1) }), {}, "an overlong tree id is malformed")
	var vp := SubViewport.new()
	vp.size = Vector2i(1280, 720)
	add_child(vp)
	var wh: Control = Hold.new()
	vp.add_child(wh)
	var tree := { "kind": "tree", "tree_id": "t1" }
	wh.press(tree)
	GameBus.work_refused.emit("pack_full", { "tree": "t2" })
	assert_false((wh._target as Dictionary).is_empty(), "another tree's refusal leaves this hold waiting")
	GameBus.work_refused.emit("pack_full", { "tile": Vector2i(0, 0) })
	assert_false((wh._target as Dictionary).is_empty(), "a dig's refusal leaves it too")
	GameBus.work_refused.emit("pack_full", { "tree": "t1" })
	assert_true((wh._target as Dictionary).is_empty(), "this tree's refusal stops it")
	wh.tick(0.5, "", tree)
	assert_false(wh.bar().visible, "no bar fills")
	wh.release()
	wh.press(tree)
	GameBus.work_refused.emit("pack_full", {})
	assert_true((wh._target as Dictionary).is_empty(), "the listen host's own refusal (no packet) stops it too")
	wh.release()
	vp.free()

## The same for a dig or a mine: no room for one unit of the block's material refuses the start, told to the asker.
## The completion does not ask (a pack that filled during the hold digs and keeps what fits).
func _test_dig_full_pack_refused() -> void:
	var r := _rig(HOME, AIM + Vector3(1.0, 0.0, 0.0))
	var inv: InventorySlice = r["inv"]
	var room := inv._max_slots
	inv._max_slots = inv.get_total_slots_used()   # no room for a new stack
	_start(r, AIM)
	var refused := _of_type(r, "work_refused")
	assert_eq(refused.size(), 1, "the start is answered at once")
	assert_eq(str(refused[0].get("reason", "")) if refused.size() == 1 else "", "pack_full", "with the full-pack reason")
	assert_eq(_of_type(r, "work_started").size(), 0, "no work starts")
	assert_false(r["host"].sessions.has_session(PID), "no progress is created")
	var mined: Dictionary = (r["voxel"] as VoxelSlice).mine_block(AIM, Vector3.UP, PID)
	assert_true(bool(mined.get("success", false)), "a completion with a full pack still digs")
	inv._max_slots = room
	r["transport"].outbox.clear()
	_start(r, AIM + Vector3(0.5, 0.0, 0.0))
	assert_eq(_of_type(r, "work_started").size(), 1, "with room the dig starts")
	_free_rig(r)
