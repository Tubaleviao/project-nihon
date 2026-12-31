## Net harness steps for settlements (Phases 140 and 198), split out of `net_harness.gd` for its line cap. They take the
## running harness `h` and use its role, root, waits and report exactly as a step there does.
extends RefCounted

const VoxelSlice := preload("res://src/terrain/voxel_slice.gd")

func run(h: Node) -> void:
	await settlement(h)
	await settlement_project(h)

## Phase 140 — a settlement: the host founds one on the client's spot, the client joins, deposits into the
## stockpile and then edits. Phase 205 — nothing is claimed: the client sees no edit before the host's own mine.
const SETTLEMENT_ITEM := "AethermiteDust"
const SETTLEMENT_QTY := 10
var _settlement_edits: int = 0

var _settlement_reasons: Array = []

func _on_settlement_resolved(_pid: String, action: String, _ok: bool, reason: String) -> void:
	_settlement_reasons.append("%s:%s" % [action, reason])

func _on_settlement_edit(_action: String, _pos: Vector3, _normal: Vector3, _material: String) -> void:
	_settlement_edits += 1

func settlement(h: Node) -> void:
	var settlements: Node = h._root._settlements
	GameBus.block_changed.connect(_on_settlement_edit)
	GameBus.settlement_resolved.connect(_on_settlement_resolved)
	# The client was just sent home by the step before: let the host's record of where it stands settle.
	# Scaled with the link, and the host waits for the record to be back home: on a slow link it lags the
	# teleport by seconds, and a claim founded at the stale spot leaves the client outside it.
	await h._await_settle(3.0 * h._time_scale)
	if h._role == "host":
		var peer: int = h._peer_id()
		if not h._client_home_exact.is_empty():
			await h._await_until(func():
				var now_at: Dictionary = h._root._networking.get_last_known_exact(peer)
				return not now_at.is_empty() and now_at["chunk"] == h._client_home_exact["chunk"] \
					and (now_at["local"] as Vector3).distance_to(h._client_home_exact["local"]) < 2.0, h._step_timeout())
		var bound: String = h._live_bound_id()
		var local: String = h._root._registry.local_player_id
		var voxel: VoxelSlice = h._root._voxel
		var got_pos: bool = await h._await_until(func(): return not h._root._networking.get_last_known_exact(peer).is_empty(), h._step_timeout())
		if not got_pos:
			h._report("settlement", "fail", "no_client_position")
			return
		var xz: Vector2 = settlements.xz_of_exact(h._root._networking.get_last_known_exact(peer))
		var target := Vector2(xz.x + 1.0, xz.y)
		var tile := Vector2i(floori(target.x / VoxelSlice.TILE_SIZE), floori(target.y / VoxelSlice.TILE_SIZE))
		var loaded: bool = await h._await_until(func(): return voxel.get_heightmaps().has(VoxelSlice._chunk_key(VoxelSlice._tile_to_chunk(tile))), h._step_timeout())
		if not loaded:
			h._report("settlement", "fail", "chunk_not_loaded")
			return
		var why: String = settlements.found(local, "Harness", xz)
		if why != "":
			h._report("settlement", "fail", "found_" + why)
			return
		var pos := Vector3(target.x, voxel.get_voxel_height_at(target), target.y)
		var invite_why: String = settlements.invite(local, bound)
		var joined: bool = await h._await_until(func(): return settlements.settlement_of(bound) != "", h._step_timeout())
		var inv: Node = h._root._registry.get_inventory(bound)
		inv.add_item(SETTLEMENT_ITEM, SETTLEMENT_QTY)
		GameBus.inventory_synced.emit(bound, inv.get_contents(), inv.get_durability_data())
		var sid: String = settlements.settlement_of(local)
		var deposited: bool = await h._await_until(func(): return int(settlements.stock_of(sid).get(SETTLEMENT_ITEM, 0)) == SETTLEMENT_QTY, h._step_timeout())
		await h._await_settle(1.5 * h._time_scale)   # the host's view push runs on a half-second tick: let the client see the stock
		var edited: bool = bool(voxel.mine_block(pos, Vector3.UP, bound).get("success", false))
		await h._await_settle(1.5 * h._time_scale)
		var ok: bool = joined and deposited and edited
		h._report("settlement", h.verdict(ok, true), "member-deposited" if ok else "invite_%s-%s-joined%d-deposited%d-edited%d" % [invite_why, "_".join(_settlement_reasons), int(joined), int(deposited), int(edited)])
		return
	var seen_claim: bool = await h._await_until(func(): return (settlements.view().get("claims", []) as Array).size() > 0, h._step_timeout())
	var invited: bool = await h._await_until(func(): return (settlements.view().get("invites", []) as Array).size() > 0, h._step_timeout())
	var refused_edits := _settlement_edits
	if invited:
		GameBus.settlement_intent.emit("join", { "id": str(settlements.view()["invites"][0]["id"]) }, "")
	var joined: bool = await h._await_until(func(): return not (settlements.view().get("mine", {}) as Dictionary).is_empty(), h._step_timeout())
	var has_item: bool = await h._await_until(func(): return h._root._inventory.get_item_count(SETTLEMENT_ITEM) >= SETTLEMENT_QTY, h._step_timeout())
	await h._await_settle(0.6)   # past the per-player intent interval after the join
	if has_item:
		GameBus.settlement_intent.emit("deposit", { "item": SETTLEMENT_ITEM, "qty": SETTLEMENT_QTY }, "")
	var deposited: bool = await h._await_until(func(): return int(((settlements.view().get("mine", {}) as Dictionary).get("stock", {}) as Dictionary).get(SETTLEMENT_ITEM, 0)) == SETTLEMENT_QTY, h._step_timeout())
	var edited: bool = await h._await_until(func(): return _settlement_edits > refused_edits, h._step_timeout())
	await h._await_settle(1.5 * h._time_scale)   # the host's closing settle: stay level so the next step's resends overlap its grant
	var ok: bool = seen_claim and refused_edits == 0 and joined and deposited and edited
	h._report("settlement", h.verdict(ok, true), "member-deposited" if ok else "claim%d-invited%d-refusedEdits%d-joined%d-deposited%d-edited%d" % [int(seen_claim), int(invited), refused_edits, int(joined), int(deposited), int(edited)])

## Phase 198 — a settlement project over the socket. The host starts a palisade on the client's spot (the
## client is a member since the step before) and fills it to a few planks short; the client brings the planks the
## host gives it, and that contribution completes it (Phase 207: no labour stage). The
## host checks completion and that an outsider's contribution is refused; the client checks it saw the
## project done in its view and the palisade's blocks arrive as world edits.
const PROJECT_KEY := "palisade"
const PROJECT_PLANKS := 4
var _project_edits: int = 0

func _on_project_edit(action: String, _pos: Vector3, normal: Vector3, _material: String) -> void:
	# Phase 212 review — a "fill" is a column span of the project's blocks: count its blocks.
	_project_edits += maxi(1, roundi(normal.y / 0.125)) if action == "fill" else 1

func _project_view(settlements: Node) -> Dictionary:
	for p: Variant in ((settlements.view().get("mine", {}) as Dictionary).get("projects", []) as Array):
		if p is Dictionary and str(p.get("key", "")) == PROJECT_KEY:
			return p
	return {}

func settlement_project(h: Node) -> void:
	var settlements: Node = h._root._settlements
	var ProjectRules: GDScript = load("res://src/settlement/project_rules.gd")
	if h._role == "host":
		var bound: String = h._live_bound_id()
		var local: String = h._root._registry.local_player_id
		var sid: String = settlements.settlement_of(local)
		var xz: Variant = settlements._player_xz(bound)
		if sid == "" or settlements.settlement_of(bound) != sid or not (xz is Vector2):
			h._report("settlement_project", "fail", "no_village_%s_%s" % [sid, settlements.settlement_of(bound)])
			return
		# Phase 209 — starting a project needs it known: the host's player has read its blueprint.
		h._root._technology.learn("project", PROJECT_KEY, local)
		var why: String = settlements.start_project(local, PROJECT_KEY, xz)
		if why != "":
			h._report("settlement_project", "fail", "start_" + why)
			return
		# Most of the palisade is already in: the client's share is the last few planks, which complete it (Phase 207).
		var def: Dictionary = ProjectRules.def_of(PROJECT_KEY)
		var state: Dictionary = settlements._settlements[sid]["projects"][PROJECT_KEY]
		var need: Dictionary = ProjectRules.needed_materials(def)
		for item: String in need:
			state["given"][item] = int(need[item]) - (PROJECT_PLANKS if item == "ThornwoodPlank" else 0)
		GameBus.settlements_changed.emit()
		var inv: Node = h._root._registry.get_inventory(bound)
		inv.add_item("ThornwoodPlank", PROJECT_PLANKS)
		GameBus.inventory_synced.emit(bound, inv.get_contents(), inv.get_durability_data())
		var done: bool = await h._await_until(func(): return str(settlements.projects_of(sid).get(PROJECT_KEY, {}).get("status", "")) == "done", h._step_timeout() * 2.0)
		var helped: Dictionary = settlements.projects_of(sid).get(PROJECT_KEY, {}).get("contributors", {}).get(bound, {})
		var outsider: Array = []
		var on_res := func(pid: String, action: String, _ok: bool, reason: String) -> void:
			if pid == "harness_outsider" and action == "project_give":
				outsider.append(reason)
		GameBus.settlement_resolved.connect(on_res)
		GameBus.settlement_intent.emit("project_give", { "project": PROJECT_KEY, "item": "ThornwoodPlank", "qty": 1 }, "harness_outsider")
		GameBus.settlement_resolved.disconnect(on_res)
		await h._await_settle(2.0 * h._time_scale)   # the closing view push reaches the client
		var ok: bool = done and int(helped.get("items", 0)) == PROJECT_PLANKS and outsider == ["not_member"]
		h._report("settlement_project", h.verdict(ok, true), "client-built-outsider-refused" if ok else "done%d-items%d-outsider_%s-%s" % [int(done), int(helped.get("items", 0)), "_".join(outsider), "_".join(_settlement_reasons)])
		return
	GameBus.block_changed.connect(_on_project_edit)
	var seen: bool = await h._await_until(func(): return not _project_view(settlements).is_empty(), h._step_timeout())
	var armed: bool = await h._await_until(func(): return h._root._inventory.get_item_count("ThornwoodPlank") >= PROJECT_PLANKS, h._step_timeout())
	await h._await_settle(0.6)
	GameBus.settlement_intent.emit("project_give", { "project": PROJECT_KEY, "item": "ThornwoodPlank", "qty": PROJECT_PLANKS, "from": "bag" }, "")
	var given: bool = await h._await_until(func(): return int((_project_view(settlements).get("given", {}) as Dictionary).get("ThornwoodPlank", 0)) >= 40, h._step_timeout())
	# Phase 207 — the last planks complete it: no labour stage.
	var built: bool = await h._await_until(func(): return str(_project_view(settlements).get("status", "")) == "done", h._step_timeout())
	var pl: Dictionary = ProjectRules.def_of(PROJECT_KEY)["places"]
	var blocks: int = ProjectRules.layout_cells(str(pl["layout"]), int(pl["floors"])).size()
	var placed: bool = await h._await_until(func(): return _project_edits >= blocks, h._step_timeout())
	GameBus.block_changed.disconnect(_on_project_edit)
	await h._await_settle(1.5 * h._time_scale)
	var ok: bool = seen and armed and given and built and placed
	h._report("settlement_project", h.verdict(ok, true), "client-built-outsider-refused" if ok else "seen%d-armed%d-given%d-built%d-edits%d" % [int(seen), int(armed), int(given), int(built), _project_edits])
