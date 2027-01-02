extends Node
## Loot slice — world-space pickups for items dropped on the ground (a creature's body is the CarcassSlice's, Phase 161).
##
## Plug contract (GameBus signals consumed / emitted):
##   OUT : loot_dropped(pickup_id, item_id, position, quantity)
##         loot_expired(pickup_id)
##         loot_removed(pickup_id)   — taken (host); LootWiring tells the clients that could see it
##
## On a client (`is_authoritative` false) the pickups are views of the host's, kept by LootWiring
## (`apply_view` / `remove_view`): nothing despawns here and nothing is taken here.
##
## Public API:
##   get_pickups_near(pos: Vector3, radius: float) -> Array[Dictionary]
##   consume_pickup(pickup_id: String)              -> Dictionary  (empty on miss)
##   pickups_in_reach(here, reach)                 -> Array[Dictionary]  (what the interact key can take, Phase 403)
##
## Despawn timer is read from GameData.LOOTS["LootTable"].despawnSeconds.
## DESPAWN_SECONDS is a fallback only (matches the fabric defaultValue).
const DESPAWN_SECONDS := 120.0  # LootTable.despawnSeconds defaultValue (fallback)

## Physics layer for pickup bodies (layer 3 / bit 2). PlayerSlice aims with a
## ray whose collision mask targets this layer.
const PICKUP_COLLISION_LAYER := 4

## Active pickups keyed by pickup_id.
## Each entry: { "item_id", "quantity", "position", "spawned_at" }
var _pickups: Dictionary = {}
var _next_id: int = 0

const PickupVisuals := preload("res://src/loot/pickup_visuals.gd")

## Despawn threshold in milliseconds, cached at startup from the fabric.
var _despawn_ms: float = DESPAWN_SECONDS * 1000.0

## Set by game_root so instance IDs can be resolved to fabric creature keys.
var creature_slice: Node = null

## False on a client: its pickups mirror the host's.
var is_authoritative: bool = true

func _ready() -> void:
	var res: Resource = GameData.LOOTS.get("LootTable", null)
	if res != null:
		_despawn_ms = float(res.get("despawnSeconds")) * 1000.0

func _process(_delta: float) -> void:
	if is_authoritative:
		_tick_despawn()

## Return all active pickups within radius of pos.
func get_pickups_near(pos: Vector3, radius: float) -> Array:
	var result: Array = []
	for pid in _pickups:
		var p: Dictionary = _pickups[pid]
		if p["position"].distance_to(pos) <= radius:
			result.append({ "id": pid, "item_id": p["item_id"], "quantity": p["quantity"], "position": p["position"] })
	return result

## Remove and return a pickup by id; returns empty dict if not found.
func consume_pickup(pickup_id: String) -> Dictionary:
	if not _pickups.has(pickup_id):
		return {}
	var p: Dictionary = _pickups[pickup_id]
	_pickups.erase(pickup_id)
	_hide(pickup_id, p.get("body"))
	if is_authoritative:
		GameBus.loot_removed.emit(pickup_id)
	return p

## Every pickup id on the ground.
func ids() -> Array:
	return _pickups.keys()

## What a client is told about a pickup: { id, item_id, quantity, position } (empty when unknown).
func view_of(pickup_id: String) -> Dictionary:
	if not _pickups.has(pickup_id):
		return {}
	var p: Dictionary = _pickups[pickup_id]
	return { "id": pickup_id, "item_id": p["item_id"], "quantity": p["quantity"], "position": p["position"] }

## Client: show (or update) the host's pickup `record` (a `view_of`).
func apply_view(record: Dictionary) -> void:
	var pid := str(record.get("id", ""))
	if pid == "":
		return
	remove_view(pid)
	var pos: Vector3 = record.get("position", Vector3.ZERO)
	var item_id := str(record.get("item_id", ""))
	var body := _show(pid, item_id, pos)
	_pickups[pid] = { "item_id": item_id, "quantity": int(record.get("quantity", 0)), "position": pos,
		"spawned_at": Time.get_ticks_msec(), "body": body, "durabilities": [] }

## Client: the host's pickup is gone (taken, expired or out of view).
func remove_view(pickup_id: String) -> void:
	if not _pickups.has(pickup_id):
		return
	var p: Dictionary = _pickups[pickup_id]
	_pickups.erase(pickup_id)
	_hide(pickup_id, p.get("body"))

## Return the pickup record for an id without consuming it (empty dict if unknown).
func get_pickup(pickup_id: String) -> Dictionary:
	if not _pickups.has(pickup_id):
		return {}
	return _pickups[pickup_id]

# ---------------------------------------------------------------------------
# Private
# ---------------------------------------------------------------------------

## Put `quantity` of `item_id` on the ground at `position` and return its pickup id.
## `durabilities` (one per unit, worst first) is what the pickup hands back to whoever collects it,
## so a worn tool keeps its wear; empty means fresh.
func spawn_pickup(item_id: String, quantity: int, position: Vector3, durabilities: Array = []) -> String:
	var pid := "pickup_%d" % _next_id
	_next_id += 1
	var body := _show(pid, item_id, position)
	_pickups[pid] = {
		"item_id":      item_id,
		"quantity":     quantity,
		"position":     position,
		"spawned_at":   Time.get_ticks_msec(),
		"body":         body,
		"durabilities": durabilities,
	}
	GameBus.loot_dropped.emit(pid, item_id, position, quantity)
	return pid

func _tick_despawn() -> void:
	var now := Time.get_ticks_msec()
	var expired: Array = []
	for pid in _pickups:
		var age_ms: float = float(now - _pickups[pid]["spawned_at"])
		if age_ms >= _despawn_ms:
			expired.append(pid)
	for pid in expired:
		var p: Dictionary = _pickups[pid]
		_hide(pid, p.get("body"))
		_pickups.erase(pid)
		GameBus.loot_expired.emit(pid)

# ---------------------------------------------------------------------------
# Visuals
# ---------------------------------------------------------------------------

## Phase 63: the scene-origin offset a client rebase has applied (see `shift_scene`).
const SceneOffset := preload("res://src/core/scene_offset.gd")
var _origin: SceneOffset = SceneOffset.new()

## Phase 80 — the pickup nodes this slice spawned in world space. `shift_scene` moves exactly
## these, so a helper node parented under the slice is never shifted by accident.
var _world_nodes: Array = []

## Shift every pickup node by `shift`; its world position is unchanged. Freed nodes drop out.
func shift_scene(shift: Vector3) -> void:
	_origin.value += shift
	var live: Array = []
	for n in _world_nodes:
		if is_instance_valid(n):
			(n as Node3D).position += shift
			live.append(n)
	_world_nodes = live
	if visuals != null:
		visuals.set_origin(_origin.value)

## Drop a freed world node from the shift set.
func _forget_world_node(node: Node) -> void:
	_world_nodes.erase(node)

func scene_offset() -> Vector3:
	return _origin.value

## The node that draws the drops (Phase 403), made with the first one; null where nothing is drawn.
var visuals: PickupVisuals = null
## False on a server and on a headless boot: no node is built for a pickup.
var render_visuals: bool = true
## `(logical position) -> float`, the height a drop lies at (LootWiring); NAN or unset, its own.
var ground_fn: Callable = Callable()
## Smallest side of the box a click finds a drop by, m.
const CLICK_BOX_MIN_M := 0.4

## Draw the pickup and give it the body a click finds; null when nothing is drawn here.
func _show(pid: String, item_id: String, pos: Vector3) -> Node3D:
	if not render_visuals:
		return null
	if visuals == null:
		visuals = PickupVisuals.new()
		visuals.name = "PickupVisuals"
		visuals.ground_fn = func(at: Vector3) -> float: return float(ground_fn.call(at)) if ground_fn.is_valid() else NAN
		visuals.moved.connect(_on_drop_moved)
		visuals.set_origin(_origin.value)
		add_child(visuals)
	visuals.put(pid, item_id, pos)
	var node := _make_click_body(pid, item_id, visuals.spot_of(pid))
	add_child(node)
	_world_nodes.append(node)
	node.tree_exited.connect(_forget_world_node.bind(node))
	return node

func _hide(pid: String, body: Variant) -> void:
	if visuals != null:
		visuals.remove(pid)
	if body != null and is_instance_valid(body):
		(body as Node).queue_free()

## The ground under a drop changed: the click body goes where the model went.
func _on_drop_moved(pid: String) -> void:
	var body: Variant = (_pickups.get(pid, {}) as Dictionary).get("body")
	if body != null and is_instance_valid(body):
		(body as Node3D).position = visuals.spot_of(pid) + _origin.value

## The body the player's aim ray finds the pickup by, round the drawn model at its spot on the ground.
func _make_click_body(pid: String, item_id: String, spot: Vector3) -> Node3D:
	var node := Node3D.new()
	node.name = "Pickup_%s" % item_id
	node.position = spot + _origin.value
	var col_body := StaticBody3D.new()
	col_body.collision_layer = PICKUP_COLLISION_LAYER
	col_body.collision_mask = 0
	col_body.set_meta("pickup_id", pid)
	col_body.set_meta("item_id", item_id)
	var bb := PickupVisuals.bounds_of(pid, item_id)
	var shape := CollisionShape3D.new()
	var box_shape := BoxShape3D.new()
	box_shape.size = bb.size.max(Vector3.ONE * CLICK_BOX_MIN_M)
	shape.shape = box_shape
	shape.position = Vector3(0.0, box_shape.size.y * 0.5, 0.0)
	col_body.add_child(shape)
	node.add_child(col_body)
	return node

## Phase 403 — the pickups the interact key reaches from `here`: within `reach` on the ground and in height, as
## `InteractTarget.gather` candidates `{ id, pos (over the drawn item), item_id, quantity }`.
func pickups_in_reach(here: Vector3, reach: float) -> Array:
	var out: Array = []
	for pid: String in _pickups:
		var p: Dictionary = _pickups[pid]
		var at: Vector3 = p["position"]
		if visuals != null and visuals.spot_of(pid).is_finite():
			at = visuals.spot_of(pid)
		if Vector2(at.x - here.x, at.z - here.z).length() > reach or absf(at.y - here.y) > reach:
			continue
		out.append({ "id": pid, "pos": at + Vector3(0.0, 0.3, 0.0), "item_id": str(p["item_id"]), "quantity": int(p["quantity"]) })
	return out
