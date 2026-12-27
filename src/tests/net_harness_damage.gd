extends RefCounted
## Phase 319 — net harness steps split out of `net_harness.gd` for its line cap; `h` is the running harness.
const VoxelSlice := preload("res://src/terrain/voxel_slice.gd")

static func run_structure_damage(h: Node) -> void:
	var st: Node = h._root._structures
	var voxel: VoxelSlice = h._root._voxel
	h._structure_places.clear()
	GameBus.block_changed.connect(h._on_structure_edit)
	await h._await_settle(2.0 * h._time_scale)
	if h._role == "host":
		GameBus.block_place_requested.connect(h._on_structure_place_requested)
		var peer: int = h._peer_id()
		var bound: String = h._live_bound_id()
		h._structure_actor = bound
		var got_pos: bool = await h._await_until(func(): return not h._root._networking.get_last_known_exact(peer).is_empty(), h._step_timeout())
		h._structure_home = h._root._networking.get_last_known_exact(peer)
		var xz: Vector2 = h._root._settlements.xz_of_exact(h._root._networking.get_last_known_exact(peer)) if got_pos else Vector2.ZERO
		var target := Vector2(xz.x + 1.0, xz.y)
		var tile := Vector2i(floori(target.x / VoxelSlice.TILE_SIZE), floori(target.y / VoxelSlice.TILE_SIZE))
		var loaded := false
		if got_pos:
			loaded = await h._await_until(func(): return voxel.get_heightmaps().has(VoxelSlice._chunk_key(VoxelSlice._tile_to_chunk(tile))), h._step_timeout())
		if not loaded:
			GameBus.block_place_requested.disconnect(h._on_structure_place_requested)
			GameBus.block_changed.disconnect(h._on_structure_edit)
			h._report("structure_damage", "fail", "no_client_position" if not got_pos else "chunk_not_loaded")
			return
		h._root._registry.get_inventory(bound).add_item(h.STRUCTURE_TRY_MAT, 1)
		GameBus.inventory_synced.emit(bound, h._root._registry.get_inventory(bound).get_contents(), h._root._registry.get_inventory(bound).get_durability_data())
		h._root._inventory.add_item(h.STRUCTURE_MAT, 1)
		if h._root._inventory.get_item_count("StoneHammer") < 1:
			h._root._inventory.add_item("StoneHammer", 1)
		GameBus.held_item_intent.emit("StoneHammer", "")   # Phase 309: building reads the held item
		var ground: float = voxel.get_voxel_height_at(target)
		var placed: bool = voxel.place_block(Vector3(target.x, ground, target.y), Vector3.UP, h.STRUCTURE_MAT)
		var sid: int = st.structure_at(tile, ground + 0.0625)
		var damaged := false
		if placed and sid != 0:
			damaged = await h._await_until(func(): return int(st.damage_seen) > 0, h._step_timeout())
		var tried: bool = await h._await_until(func(): return h._structure_place_requests > 0, h._step_timeout())
		await h._await_settle(1.0 * h._time_scale)
		var standing: bool = st.structure_at(tile, ground + 0.0625) == sid
		var left: Dictionary = st.block_durability(tile, ground + 0.0625)
		var worn: bool = not left.is_empty() and float(left["fraction"]) < 1.0
		var refused: bool = tried and st.structure_at(tile, ground + 0.1875) == 0 and h._root._registry.get_inventory(bound).get_item_count(h.STRUCTURE_TRY_MAT) == 1
		await h._await_settle(1.5 * h._time_scale)
		GameBus.block_place_requested.disconnect(h._on_structure_place_requested)
		GameBus.block_changed.disconnect(h._on_structure_edit)
		var ok: bool = placed and damaged and standing and worn and refused
		h._report("structure_damage", h.verdict(ok, true), "damage-seen-place-refused" if ok else "placed%d-damaged%d-standing%d-worn%d-tried%d-refused%d" % [int(placed), int(damaged), int(standing), int(worn), int(tried), int(refused)])
		return
	h._teleports_before_wall = h._teleports_seen.size()
	var built: bool = await h._await_until(func():
		for e: Array in h._structure_places:
			if str(e[1]) == h.STRUCTURE_MAT:
				return true
		return false, h._step_timeout())
	var has_try: bool = await h._await_until(func(): return h._root._inventory.get_item_count(h.STRUCTURE_TRY_MAT) >= 1, h._step_timeout())
	var hit_seen := false
	var refused := false
	if built:
		var at: Vector3 = Vector3.ZERO
		for e: Array in h._structure_places:
			if str(e[1]) == h.STRUCTURE_MAT:
				at = e[0]
		var top := at + Vector3(0.0, VoxelSlice.STEP_HEIGHT, 0.0)
		GameBus.block_mine_requested.emit(top, Vector3.UP, "", {})
		hit_seen = await h._await_until(func(): return int(h._root._structures.damage_seen) > 0, h._step_timeout())
		await h._await_settle(0.6)   # past the edit rate limit
		var before: int = h._structure_places.size()
		if has_try:
			GameBus.block_place_requested.emit(top, Vector3.UP, "", h.STRUCTURE_TRY_MAT, {})
		await h._await_settle(2.0 * h._time_scale)
		refused = has_try and h._structure_places.size() == before
	GameBus.block_changed.disconnect(h._on_structure_edit)
	var ok: bool = built and hit_seen and refused
	h._report("structure_damage", h.verdict(ok, true), "damage-seen-place-refused" if ok else "built%d-try%d-hit%d-refused%d" % [int(built), int(has_try), int(hit_seen), int(refused)])

## Phase 161 — a carcass the host works loses those entries on the client, and a carcass the peer carries
## follows it. The host plants a body beside the peer, takes its knife entries, then hands it to the peer
## to carry and walks the peer's reported position; the client reads both through the carcass view.
static func run_carcass_synced(h: Node) -> void:
	if h._role == "host":
		var peer: int = h._peer_id()
		if peer == 0 or not h._root._networking.has_last_known_state(peer):
			h._report("carcass_synced", "fail", "no_peer_position")
			return
		var pid: String = h._root._networking.get_player_id(peer)
		# Under wan_bad the client ran this step 25 s behind the host: the whole carry was over before it looked.
		if not await h._await_client_ready("carcass", pid):
			h._report("carcass_synced", "fail", "client_never_arrived")
			return
		var at: Vector3 = h._root._networking.get_last_known_state(peer) + Vector3(2.0, 0.0, 0.0)
		var cid: String = h._root._carcass.create_for_death("ForestBoar", at, "harness")
		# Phase 378: a second body worked to the bones stays, and the other machine sees it as a skeleton.
		var bones: String = h._root._carcass.create_for_death("GlimmerFox", at + Vector3(0.0, 0.0, 2.0), "harness")
		for tool: String in ["knife", "bonetool"]:
			h._root._carcass.resolve_harvest(bones, tool, 1.0, 10, RandomNumberGenerator.new())
		var boned: bool = h._root._carcass.is_skeleton(bones)
		await h._await_settle(2.0)
		var pool: Array = h._root._carcass.workable_entries(cid, "knife")
		var rolls := RandomNumberGenerator.new()
		h._root._carcass.resolve_harvest(cid, "knife", 1.0, 10, rolls)
		await h._await_settle(2.0)
		# Read the carry at once: the intent resolves synchronously, and a client that has already seen the
		# follow may finish and disconnect (which drops the body) during any wait after this.
		GameBus.carry_intent.emit(cid, pid)
		var carried: bool = h._root._carcass.carried_by(pid) == cid
		# The peer walks 6 m; the body follows it on the host (the wiring tick reads the reported position).
		var walked: Vector3 = h._root._networking.get_last_known_state(peer) + Vector3(6.0, 0.0, 0.0)
		h._root._carcass_wiring.position_probe = func(who: String) -> Vector3: return walked if who == pid else Vector3.ZERO
		# Read the follow as soon as it lands: the client, once it has seen it, finishes and disconnects, and a
		# disconnect drops the body where the host has it at that moment (possibly short of `walked`).
		var followed: bool = carried and await h._await_until(func() -> bool:
			return h._root._carcass.has_carcass(cid) and h._root._carcass.position_of(cid).distance_to(walked) < 0.5, 4.0)
		# The peer stays "walked" while the client watches the body arrive. Scaled with the link like every
		# other wait: once the probe resets, the carrier is back past the leash and lets go of the body, so a
		# fixed 4 s was the client's whole window to see it carried, too short under a lossy link.
		await h._await_settle(6.0 * h._time_scale)
		h._root._carcass_wiring.position_probe = Callable()
		h._report("carcass_synced", h.verdict(carried and followed and boned and not pool.is_empty(), true), "worked-and-carried" if carried and followed and boned else ("no_skeleton" if not boned else "carry_refused" if not carried else "did_not_follow"))
		return
	var slice: Node = h._root._carcass
	# Every position seen per body (a new one when it moved 0.25 m), not only the first: under a lossy link
	# the first sighting can arrive mid-carry, and the walk then leaves it short of the bar from there.
	var seen_at := {}
	var note := func(id: String) -> void:
		var at: Vector3 = slice.get_carcass(id)["position"]
		var list: Array = seen_at.get(id, [])
		if (list.is_empty() or (list[-1] as Vector3).distance_to(at) > 0.25) and list.size() < 64:
			list.append(at)
		seen_at[id] = list
	var announced := {}
	var saw_worked: bool = await h._await_until(func():
		h._announce_ready("carcass", announced)   # until the worked body shows: the host plants it only after this
		for id in slice.ids():
			note.call(id)
			var left: Array = slice.get_carcass(id)["entries"]
			if not left.is_empty() and left.all(func(e): return e["tool"] != "knife"):
				return true
		return false, h._step_timeout())
	# The host planted the body 2 m beside this peer (+x), so a carry pulls it 2 m back onto the peer and the
	# host's 6 m walk leaves it 4 m past where it first appeared. Measured from any position this client saw it
	# at (`seen_at`), so a late first sighting still counts the whole walk; this client's own
	# position need not match the host's last report of it. The bar is the host's own (within 0.5 m of the
	# walk's end): finishing earlier disconnects this peer while the body is still on its way, and the host
	# then drops it short of where its check looks.
	var saw_bones: bool = saw_worked and await h._await_until(func(): return slice.ids().any(func(id): return slice.is_skeleton(id)), h._step_timeout())
	var saw_follow: bool = saw_bones and await h._await_until(func():
		for id in slice.ids():
			note.call(id)
			var c: Dictionary = slice.get_carcass(id)
			if str(c["carrier"]) == "":
				continue
			for at: Vector3 in seen_at.get(id, []):
				if (c["position"] as Vector3).distance_to(at) > 3.5:
					return true
		return false, h._step_timeout())
	h._report("carcass_synced", h.verdict(saw_worked and saw_follow, true), "worked-and-carried" if saw_worked and saw_follow else ("entries_not_synced" if not saw_worked else "skeleton_not_seen" if not saw_bones else "carry_not_followed"))
