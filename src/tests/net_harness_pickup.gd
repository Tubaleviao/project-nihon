extends RefCounted
## Phase 403 — net-harness step `drop_taken_with_e`: the host drops an ingot beside the client. The client draws it with the
## ingot's own model, aims at it and presses the interact key: the item arrives in its pack, and the drop and the node that
## drew it are gone on both sides.

const WorldPos := preload("res://src/terrain/world_pos.gd")
const PickupVisuals := preload("res://src/loot/pickup_visuals.gd")
const InputLabels := preload("res://src/ui/input_labels.gd")

const TAG := "drop_taken_with_e"
const DETAIL := "drawn-asked-taken-gone"
const ITEM := "FerriteIngot"
const QTY := 2

func drop_taken_with_e(h: Node) -> void:
	# Both processes are headless and draw no drops; the step turns the drawing on to see the nodes come and go.
	var loot: Node = h._root._loot
	var drew: bool = loot.render_visuals
	loot.render_visuals = true
	await h._await_settle(1.5 * h._time_scale)
	if h._role == "host":
		await _host(h, loot)
	else:
		await _client(h, loot)
	loot.render_visuals = drew

func _host(h: Node, loot: Node) -> void:
	var peer: int = h._peer_id()
	var pid: String = h._live_bound_id()
	if pid == "" or not await h._await_until(func() -> bool: return h._root._networking.has_last_known_state(peer), h._step_timeout()):
		h._report(TAG, "fail", "no_client_position")
		return
	var pack: Node = h._root._registry.get_inventory(pid)
	var had: int = pack.get_item_count(ITEM)
	var at: Vector3 = h._root._networking.get_last_known_state(peer) + Vector3(1.5, 0.0, 0.0)
	var id: String = loot.spawn_pickup(ITEM, QTY, at)
	loot.visuals.flush()
	var drawn: bool = loot.visuals.drawn().has(ITEM)
	var taken: bool = await h._await_until(func() -> bool: return loot.get_pickup(id).is_empty(), h._step_timeout() * 3.0)
	loot.visuals.flush()
	var gone: bool = not loot.visuals.drawn().has(ITEM)
	var given: bool = pack.get_item_count(ITEM) == had + QTY
	await h._await_settle(1.5 * h._time_scale)
	pack.consume_items({ ITEM: QTY })
	h._root._chest_wiring._push_inventory(pid)
	var ok: bool = drawn and taken and gone and given
	h._report(TAG, h.verdict(ok, true), DETAIL if ok else "drawn%d-taken%d-gone%d-given%d" % [int(drawn), int(taken), int(gone), int(given)])

func _client(h: Node, loot: Node) -> void:
	var player: Node = h._root._player
	var inv: Node = h._root._inventory
	var had: int = inv.get_item_count(ITEM)
	var seen := { "id": "" }
	var got: bool = await h._await_until(func() -> bool:
		for id in loot.ids():
			if str(loot.get_pickup(str(id))["item_id"]) == ITEM:
				seen["id"] = str(id)
				return true
		return false, h._step_timeout() * 3.0)
	if not got:
		h._report(TAG, "fail", "drop_never_seen")
		return
	loot.visuals.flush()
	var mm: MultiMesh = loot.visuals.drawn().get(ITEM, null)
	var drawn: bool = mm != null and mm.mesh == PickupVisuals.model_of(ITEM)
	# Stand the body by the drop and look at it from over the shoulder, then press the key.
	var spot: Vector3 = loot.visuals.spot_of(str(seen["id"]))
	var home: Dictionary = player.get_world_pos()
	var own_camera: Camera3D = player._camera
	var cam := Camera3D.new()
	h.add_child(cam)
	player._camera = cam
	player.place_at_world_pos(WorldPos.from_world(spot.x - 1.0, spot.y + 1.0, spot.z))
	var origin: Vector3 = player._origin.value
	cam.global_position = spot + origin + Vector3(-3.0, 3.0, 0.0)
	cam.look_at(spot + origin)
	player._interact.refresh(player, null, true)
	var aimed: bool = str(player._interact.target.get("id", "")) == str(seen["id"])
	var asked: Array = []
	var on_asked := func(id: String, _pid: String) -> void: asked.append(id)
	GameBus.pickup_intent.connect(on_asked)
	var key := InputEventKey.new()
	key.keycode = InputLabels.action_keycode(InputLabels.INTERACT)
	key.physical_keycode = key.keycode
	key.pressed = true
	player._interact.handle(key, true)
	player._interact.handle(key, true)   # a second press before the answer asks for nothing
	GameBus.pickup_intent.disconnect(on_asked)
	player._camera = own_camera
	cam.queue_free()
	player.place_at_world_pos(home)
	var taken: bool = await h._await_until(func() -> bool: return inv.get_item_count(ITEM) == had + QTY and loot.get_pickup(str(seen["id"])).is_empty(), h._step_timeout() * 3.0)
	loot.visuals.flush()
	var gone: bool = not loot.visuals.drawn().has(ITEM)
	var ok: bool = drawn and aimed and asked == [seen["id"]] and taken and gone
	h._report(TAG, h.verdict(ok, true), DETAIL if ok else "drawn%d-aimed%d-asked%d-taken%d-gone%d" % [int(drawn), int(aimed), asked.size(), int(taken), int(gone)])
