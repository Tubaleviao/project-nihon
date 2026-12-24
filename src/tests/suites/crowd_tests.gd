extends "res://src/tests/test_support.gd"
## Phase 163 — crowd performance: each fix the Phase 162 report asked for, with the cost it removed
## pinned on a fixed input (relays per tick, AOI cells probed per query, window refreshes per frame).
const VoxelMesh := preload("res://src/terrain/voxel_mesh.gd")

const RelayBatch := preload("res://src/networking/relay_batch.gd")
const StressRules := preload("res://src/tests/stress_rules.gd")
const RegionStreamer := preload("res://src/persistence/region_streamer.gd")

func register() -> void:
	_run_test("crowd: the relay rule — near every report, far and unchanged thinned", _test_crowd_relay_due_rule)
	_run_test("crowd: one relay packet per peer per tick, never echoed to the mover", _test_crowd_relay_one_packet_per_peer)
	_run_test("crowd: the frame loop flushes relays at most every FLUSH_MS", _test_crowd_relay_paced_flush)
	_run_test("crowd: a relay batch decodes to the per-subject positions", _test_crowd_relay_batch_decodes)
	_run_test("crowd: a malformed relay batch is refused whole", _test_crowd_relay_batch_malformed)
	_run_test("crowd: a distant peer in the AOI still hears once a second", _test_crowd_relay_distant_once_per_second)
	_run_test("crowd: a big batch splits at the packet cap", _test_crowd_relay_batch_split)
	_run_test("crowd: a departed peer leaves no relay state", _test_crowd_relay_forget)
	_run_test("crowd: a pair out of the AOI is forgotten after PAIR_TTL_MS, a live one is kept", _test_crowd_relay_prunes_stale_pairs)
	_run_test("crowd: an AOI query probes a 3x3 block of cells", _test_crowd_aoi_query_cells)
	_run_test("crowd: n crossings in one frame cost one window refresh", _test_crowd_rescopes_one_refresh)
	_run_test("crowd: a re-scope sends only the records the peer does not hold", _test_crowd_rescope_record_delta)
	_run_test("crowd: a dropped snapshot leaves records_sent unchanged and the next delta carries its records", _test_crowd_rescope_dropped_send)
	_run_test("crowd: send_snapshot stops at the first dropped chunk", _test_crowd_snapshot_stops_at_first_drop)
	_run_test("crowd: the peer set is rebuilt only when the peer list changes", _test_crowd_peer_set_reused)
	_run_test("crowd: a held relay re-queries its recipients, so a peer entering during the hold gets the final report (#531)", _test_crowd_relay_held_reuses_recipients)
	_run_test("crowd: a dropped re-scope snapshot is retried on the next state packet (#531)", _test_crowd_rescope_dropped_retry)
	_run_test("crowd: the stress report fails a series below the baseline", _test_crowd_baseline_gate)
	_run_test("crowd: a budget miss at or below the baseline gets one rerun", _test_crowd_baseline_retry)
	_run_test("crowd: the faster region lookup names the same regions", _test_crowd_regions_for_chunks_same)
	_run_test("crowd: a move in a crowd that wears nothing evaluates no equipment pair", _test_crowd_equipment_pairs_skipped)
	_run_test("crowd: a dedicated server chunk keeps its data and attaches collision, no render mesh", _test_crowd_server_chunk_no_geometry)
	_run_test("crowd: the split mode refuses a bots role with no server address", _test_crowd_split_config)
	_run_test("crowd: the split mode's control messages round-trip", _test_crowd_control_messages)
	_run_test("crowd: the report lists each machine", _test_crowd_report_machines)
	_run_test("crowd: a dedicated server's chunk worker builds only the heightmap", _test_crowd_server_worker_skips_arrays)
	_run_test("crowd: a headless host's worker builds collision and no render arrays", _test_crowd_headless_worker_builds_collision_only)
	_run_test("crowd: worker-built collision faces equal the main-thread ones", _test_crowd_worker_collision_equals_main_thread)

func _test_crowd_relay_due_rule() -> void:
	var near := RelayBatch.NEAR_RADIUS - 1.0
	var far := RelayBatch.NEAR_RADIUS + 30.0
	assert_true(RelayBatch.due(far, true, INF), "a pair's first relay always goes out")
	assert_true(RelayBatch.due(near, true, 1.0), "a near neighbour gets every report")
	assert_false(RelayBatch.due(far, true, 500.0), "a far neighbour skips a report 0.5 s after the last")
	assert_true(RelayBatch.due(far, true, RelayBatch.FAR_GAP_MS), "and gets the next")
	assert_false(RelayBatch.due(near, false, 500.0), "an unchanged position is not resent")
	assert_true(RelayBatch.due(far, false, RelayBatch.KEEPALIVE_MS), "until the keepalive")

func _host(peers: Array) -> NetworkingSlice:
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.HOST
	n.set_transport(MemoryTransport.new(peers))
	for p in peers:
		_key_peer(n, int(p))   # Phase 228: only a keyed peer's reports are read
		n.set_player_id(int(p), "player_%d_1_cafe" % int(p))
	n.memory_transport().outbox.clear()   # the handshake's answers are not relays
	return n

func _report(n: NetworkingSlice, peer: int, pos: Vector3) -> void:
	n.remember_player_state(peer, pos)
	n._route_c2h(peer, { "type": "player_moved", "pk": WorldPos.pos_to_packet_text(WorldPos.from_world(pos.x, pos.y, pos.z)) })

func _test_crowd_relay_one_packet_per_peer() -> void:
	var peers := [2, 3, 4, 5, 6, 7, 8, 9]
	var n := _host(peers)
	for i in peers.size():
		_report(n, int(peers[i]), Vector3(float(i), 0.0, 0.0))
	assert_true(n.memory_transport().outbox.is_empty(), "a report is queued, not sent on arrival")
	var sent := n.flush_relays()
	# Before Phase 163: one packet per (recipient, subject) pair, the mover included: 8 x 8 = 64.
	assert_eq(sent, peers.size(), "one packet per peer for the whole tick (8, not 64)")
	assert_eq(n._relays.relays, peers.size() * (peers.size() - 1), "each peer hears every other peer once")
	for o in n.memory_transport().outbox:
		assert_eq(str(o["payload"]["type"]), RelayBatch.PACKET_TYPE, "every packet is a batch")
		for e in RelayBatch.decode(o["payload"]):
			assert_true(int(e[0]) != int(o["peer_id"]), "no peer is sent its own position")
	assert_eq(n.flush_relays(), 0, "a tick with no reports sends nothing")
	n.free()

func _test_crowd_relay_paced_flush() -> void:
	var n := _host([2, 3])
	n.remember_player_state(3, Vector3(2.0, 0.0, 0.0))
	_report(n, 2, Vector3(1.0, 0.0, 0.0))
	assert_eq(n.flush_relays(true), 1, "the first paced flush sends")
	_report(n, 3, Vector3(2.0, 0.0, 0.0))
	assert_eq(n.flush_relays(true), 0, "a paced flush inside FLUSH_MS of the last waits")
	assert_true(n._relays.has_pending(), "and keeps the report for the next one")
	n._relays.flushed_ms -= RelayBatch.FLUSH_MS
	assert_eq(n.flush_relays(true), 1, "once FLUSH_MS has passed it sends")
	assert_true(RelayBatch.FLUSH_MS <= 100.0, "a report waits at most 100 ms (the relay lag budget is 250 ms)")
	n.free()

func _test_crowd_relay_batch_decodes() -> void:
	var n := _host([2, 3, 4])
	var spots := { 3: { "chunk": Vector2i(600000, 3), "local": Vector3(31.9, 2.5, 0.1) },
		4: { "chunk": Vector2i(600000, 3), "local": Vector3(12.0, 1.0, 4.0) } }
	n.remember_player_state(2, WorldPos.to_scene(spots[3], Vector2i.ZERO))
	for p in spots:
		n.remember_player_state(int(p), WorldPos.to_scene(spots[p], Vector2i.ZERO))
		n._route_c2h(int(p), { "type": "player_moved", "pk": WorldPos.pos_to_packet_text(spots[p]) })
	for p in spots:
		var relayed := _relays_of_peer(n, int(p)).filter(func(o): return int(o["peer_id"]) == 2)
		assert_eq(relayed.size(), 1, "peer 2 hears subject %d once" % int(p))
		_assert_relay_exact(relayed, spots[p]["chunk"], spots[p]["local"], "subject %d" % int(p))
	# The client applies a batch through the same path as a single relay.
	var seen := []
	var cb := func(pid: int, pos: Vector3) -> void: seen.append([pid, pos])
	GameBus.remote_player_state.connect(cb)
	var client := NetworkingSlice.new()
	add_child(client)
	client._role = NetworkingSlice.Role.CLIENT
	for o in n.memory_transport().outbox:
		if int(o["peer_id"]) == 2:
			client._route_h2c(o["payload"])
	GameBus.remote_player_state.disconnect(cb)
	assert_eq(seen.size(), 2, "both subjects reach the bus")
	for s in seen:
		var want: Vector3 = WorldPos.to_scene(spots[int(s[0])], Vector2i.ZERO)
		assert_true((s[1] as Vector3).distance_to(want) < 1e-3, "subject %d lands where the single relay put it" % int(s[0]))
	client.free()
	n.free()

func _test_crowd_relay_batch_malformed() -> void:
	var pk := WorldPos.pos_to_packet_text(WorldPos.from_world(1.0, 2.0, 3.0))
	assert_eq(RelayBatch.decode({ "s": [3, pk] }).size(), 1, "a good entry decodes")
	assert_eq(RelayBatch.decode({ "s": [3.0, pk] }).size(), 1, "a JSON number id decodes")
	for bad in [null, "x", [3], [3, pk, 4], [3.5, pk], [-1, pk], [0, pk], ["3", pk], [3, 7], [3, "a".repeat(RelayBatch.PK_MAX + 1)]]:
		assert_true(RelayBatch.decode({ "s": bad }).is_empty(), "refused: %s" % str(bad).left(40))
	var long := []
	for i in RelayBatch.BATCH_MAX + 1:
		long.append_array([i + 1, pk])
	assert_true(RelayBatch.decode({ "s": long }).is_empty(), "more subjects than the cap are refused")
	var seen := [0]
	var cb := func(_pid: int, _pos: Vector3) -> void: seen[0] += 1
	GameBus.remote_player_state.connect(cb)
	var client := NetworkingSlice.new()
	add_child(client)
	client._role = NetworkingSlice.Role.CLIENT
	client._route_h2c({ "type": RelayBatch.PACKET_TYPE, "s": [3, pk, -4, pk] })
	GameBus.remote_player_state.disconnect(cb)
	assert_eq(seen[0], 0, "one bad entry drops the whole batch on the client")
	client.free()

func _test_crowd_relay_distant_once_per_second() -> void:
	var b := RelayBatch.new()
	var connected := { 2: true }
	var subject_at := [Vector3(80.0, 0.0, 0.0)]
	var recipients := func(_pos: Vector3) -> Array: return [2]
	var center := func(_peer: int) -> Vector3: return Vector3.ZERO
	var sent_at: Array = []
	# A moving subject 80 m away (inside the 96 m AOI), reporting every 0.5 s for 10 s.
	for k in 21:
		var now := float(k) * 500.0
		subject_at[0] += Vector3(0.0, 0.0, 2.25)
		b.offer(3, "pk%d" % k, subject_at[0])
		if not (b.build(now, connected, recipients, center) as Dictionary).is_empty():
			sent_at.append(now)
	var max_gap := 0.0
	for i in range(1, sent_at.size()):
		max_gap = maxf(max_gap, float(sent_at[i]) - float(sent_at[i - 1]))
	assert_true(max_gap <= 1000.0, "never more than a second between relays (max gap %.0f ms)" % max_gap)
	assert_eq(sent_at.size(), 11, "half the reports reach the far peer (11 of 21)")
	# The same subject standing still: only the keepalive goes out.
	var idle := RelayBatch.new()
	var idle_sent := 0
	for k in 21:
		idle.offer(3, "same", subject_at[0])
		if not (idle.build(float(k) * 500.0, connected, recipients, center) as Dictionary).is_empty():
			idle_sent += 1
	assert_eq(idle_sent, 11, "an idle subject is refreshed once a second, not every report")
	# A last move held back by the far gap (a death push: the body stops reporting) still goes out.
	var last := RelayBatch.new()
	last.offer(3, "before", subject_at[0])
	last.build(0.0, connected, recipients, center)
	last.offer(3, "pushed", subject_at[0])
	assert_true((last.build(200.0, connected, recipients, center) as Dictionary).is_empty(), "inside FAR_GAP_MS the move waits")
	assert_true(last.has_pending(), "and stays queued")
	var late: Dictionary = last.build(RelayBatch.FAR_GAP_MS, connected, recipients, center)
	assert_eq(late.get(2, []), [3, "pushed"], "it goes out once due, with no new report")
	assert_false(last.has_pending(), "and is then cleared")

func _test_crowd_relay_batch_split() -> void:
	var flat := []
	for i in RelayBatch.BATCH_MAX + 3:
		flat.append_array([i + 1, "p"])
	var packets := RelayBatch.packets(flat)
	assert_eq(packets.size(), 2, "one subject past the cap starts a second packet")
	assert_eq((packets[0]["s"] as Array).size(), RelayBatch.BATCH_MAX * 2, "the first packet is full")
	assert_eq(RelayBatch.decode(packets[0]).size() + RelayBatch.decode(packets[1]).size(), RelayBatch.BATCH_MAX + 3,
		"and both decode, nothing lost")

func _test_crowd_relay_forget() -> void:
	var n := _host([2, 3, 4])
	for p in [2, 3, 4]:
		_report(n, p, Vector3(float(p), 0.0, 0.0))
	n.flush_relays()
	assert_eq(n._relays.pair_count(), 6, "three peers remember six pairs")
	_report(n, 3, Vector3(9.0, 0.0, 0.0))
	n._on_peer_disconnected(3)
	assert_eq(n._relays.pair_count(), 2, "a departed peer is forgotten as recipient and as subject")
	assert_false(n._relays.has_pending(), "and its queued report is dropped, so no avatar of it is sent")
	n._on_peer_disconnected(2)
	n._on_peer_disconnected(4)
	assert_eq(n._relays.pair_count(), 0, "nothing is left once everyone left")
	n.free()

func _test_crowd_aoi_query_cells() -> void:
	var n := _host([2])
	assert_eq(n._peer_spatial.cell_size, NetworkingSlice.AOI_RADIUS, "peer cells are one AOI radius wide")
	n.remember_player_state(2, Vector3(10.0, 0.0, 10.0))
	var before: int = n._peer_spatial.probes
	n.aoi_recipients(Vector3(50.0, 0.0, 50.0), [2])
	var probed: int = n._peer_spatial.probes - before
	assert_true(probed <= 9, "one AOI query probes at most 3x3 cells (%d)" % probed)
	var old := SpatialHash.new()   # the 8 m cells the hash had before Phase 163
	old.insert(2, Vector3(10.0, 0.0, 10.0))
	old.query_radius(Vector3(50.0, 0.0, 50.0), NetworkingSlice.AOI_RADIUS)
	assert_true(old.probes >= 600, "the old 8 m cells probed %d cells for the same query" % old.probes)
	assert_eq(n.aoi_recipients(Vector3(50.0, 0.0, 50.0), [2]), [2], "and the answer is the same")
	n.free()

func _test_crowd_rescopes_one_refresh() -> void:
	var src := GDScript.new()
	src.source_code = "extends \"res://src/persistence/snapshot_wiring.gd\"\nvar built := 0\nfunc build_snapshot(_p, _o = true, _c = null, _f = null) -> Dictionary:\n\tbuilt += 1\n\treturn { \"stub\": true }\n"
	src.reload()
	var gr: Node = (load("res://src/core/game_root.gd") as GDScript).new()
	var stub = src.new()
	stub.root = gr
	gr._snapshot_wiring = stub
	var peers := [2, 3, 4, 5, 6, 7, 8, 9]
	var n := _host(peers)
	var reg := PlayerRegistry.new()
	_own(reg)
	var cm := ChunkManager.new()
	var t := [0]
	cm.now_msec = func(): return t[0]
	for p in peers:
		reg.resolve_identity(p)
		cm.set_peer_center(p, Vector2i(0, 0), true)
	gr._networking = n
	gr._registry = reg
	gr._chunk_manager = cm
	gr._is_client = false
	t[0] = 10000
	# Eight peers cross into the next AOI cell in the same frame.
	for p in peers:
		gr._peer_wiring.on_remote_player_state(p, Vector3(100.0, 0.0, 10.0 + float(p)))
	assert_eq(gr._peer_wiring.rescope_refreshes, 0, "nothing is refreshed while the frame's reports arrive")
	assert_eq(gr._peer_wiring.flush_rescopes(), peers.size(), "every crossing gets its snapshot")
	# Before Phase 163 each crossing refreshed the windows itself: eight refreshes for this frame.
	assert_eq(gr._peer_wiring.rescope_refreshes, 1, "one window refresh for eight crossings")
	assert_eq(stub.built, peers.size(), "one snapshot per crossing")
	for p in peers:
		assert_eq(cm.peer_center(p), Vector2i(3, 0), "peer %d's window moved before its snapshot" % p)
	assert_eq(gr._peer_wiring.flush_rescopes(), 0, "a frame with no crossings does nothing")
	gr._chunk_manager = null
	cm.free()
	gr.free()
	n.free()

func _test_crowd_rescope_record_delta() -> void:
	ChunkRecordsScript.clear()
	for x in 4:
		ChunkRecordsScript.set_record(Vector2i(x, 0), _sync_record(Vector2i(x, 0)))
	var gr: Node = load("res://src/core/game_root.gd").new()
	var cm := ChunkManager.new()
	gr._chunk_manager = cm
	var sw = gr._snapshot_wiring
	var join := {}
	sw.add_generation_records(join, 9, Vector3.ZERO)
	assert_eq((join.get("gen_records", {}) as Dictionary).size(), 4, "a join carries every record in the window")
	assert_false(sw.records_sent.has(9), "building alone does not count as sent (Phase 195)")
	sw.commit_staged_records(9)   # what a whole send does
	var again := {}
	sw.add_generation_records(again, 9, Vector3.ZERO, true)
	sw.commit_staged_records(9)
	# Before Phase 163 every re-scope carried all four again.
	assert_false(again.has("gen_records"), "a re-scope over the same window carries none of them")
	assert_true(again.has("gen_scope"), "but still names its scope")
	ChunkRecordsScript.set_record(Vector2i(2, 0), _sync_record(Vector2i(2, 0), "TemperateForest"))
	ChunkRecordsScript.set_record(Vector2i(-1, 0), _sync_record(Vector2i(-1, 0)))
	var changed := {}
	sw.add_generation_records(changed, 9, Vector3.ZERO, true)
	sw.commit_staged_records(9)
	assert_eq((changed.get("gen_records", {}) as Dictionary).keys().size(), 2, "a changed record and a new one go out")
	assert_true((changed["gen_records"] as Dictionary).has(ChunkRecordsScript.key_of(Vector2i(2, 0))), "the changed one")
	assert_true((changed["gen_records"] as Dictionary).has(ChunkRecordsScript.key_of(Vector2i(-1, 0))), "the new one")
	var other := {}
	sw.add_generation_records(other, 10, Vector3.ZERO, true)
	assert_eq((other.get("gen_records", {}) as Dictionary).size(), 5, "another peer has its own table")
	var rejoin := {}
	sw.add_generation_records(rejoin, 9, Vector3.ZERO)
	assert_eq((rejoin.get("gen_records", {}) as Dictionary).size(), 5, "a join starts afresh")
	sw.forget_records(9)
	sw.forget_records(10)
	cm.free()
	gr.free()
	ChunkRecordsScript.clear()

## #444 / #493, Phase 195: only a snapshot that went out whole advances `records_sent`. A dropped one leaves
## the table as it was, so the next delta carries the records the dropped one held, and nothing more.
func _test_crowd_rescope_dropped_send() -> void:
	ChunkRecordsScript.clear()
	for x in 4:
		ChunkRecordsScript.set_record(Vector2i(x, 0), _sync_record(Vector2i(x, 0)))
	var gr: Node = load("res://src/core/game_root.gd").new()
	var cm := ChunkManager.new()
	gr._chunk_manager = cm
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.HOST
	n.set_transport(_StampingTransport.new([9]))
	n._rng.seed = 444
	gr._networking = n
	var sw = gr._snapshot_wiring
	var join := {}
	sw.add_generation_records(join, 9, Vector3.ZERO)
	assert_true(sw.send_snapshot(9, join), "a lossless send goes out whole")
	assert_eq((sw.records_sent.get(9, {}) as Dictionary).size(), 4, "and the host remembers the four records the peer holds")
	var held: Dictionary = (sw.records_sent[9] as Dictionary).duplicate()
	# A changed record: the next re-scope owes the peer that one.
	ChunkRecordsScript.set_record(Vector2i(2, 0), _sync_record(Vector2i(2, 0), "TemperateForest"))
	n.emulate_network = true
	n.emulator_loss_rate = NetworkingSlice.MAX_LOSS_RATE
	var dropped := false
	for i in 200:
		var again := {}
		sw.add_generation_records(again, 9, Vector3.ZERO, true)
		assert_eq((again.get("gen_records", {}) as Dictionary).size(), 1, "every try carries the one owed record")
		if not sw.send_snapshot(9, again):
			dropped = true
			break
		# Delivered: the peer holds it now; owe it again for the next try.
		held = (sw.records_sent[9] as Dictionary).duplicate()
		ChunkRecordsScript.set_record(Vector2i(2, 0), _sync_record(Vector2i(2, 0), "Desert" if i % 2 == 0 else "TemperateForest"))
	assert_true(dropped, "the emulator dropped one re-scope")
	assert_eq(sw.records_sent.get(9, {}), held, "a dropped snapshot leaves records_sent unchanged")
	n.emulator_loss_rate = 0.0
	var next := {}
	sw.add_generation_records(next, 9, Vector3.ZERO, true)
	assert_eq((next.get("gen_records", {}) as Dictionary).keys(), [ChunkRecordsScript.key_of(Vector2i(2, 0))],
		"so the next delta carries the record the dropped one held, and only it")
	sw.forget_records(9)
	n.free()
	cm.free()
	gr.free()
	ChunkRecordsScript.clear()

## Phase 195 (#493) — `send_snapshot` stops at the first chunk the link drops: the packets queued are the
## leading run 0..k-1, never one after the gap (the client could not reassemble it anyway).
func _test_crowd_snapshot_stops_at_first_drop() -> void:
	var n := NetworkingSlice.new()
	add_child(n)
	n._role = NetworkingSlice.Role.HOST
	n.set_transport(_StampingTransport.new([9]))
	n._rng.seed = 493
	n.emulate_network = true
	n.emulator_loss_rate = NetworkingSlice.MAX_LOSS_RATE
	var big := { "blob": "x".repeat(NetworkingSlice.SNAPSHOT_CHUNK_SIZE * 12) }
	var failed := false
	for _i in 50:
		n._pending.clear()
		if n.send_snapshot(9, big):
			continue
		failed = true
		var indices: Array = []
		for p in n._pending:
			var packet: Variant = JSON.parse_string(str(p["payload"]))
			if packet is Dictionary and str(packet.get("type", "")) == "snapshot_chunk":
				indices.append(int(packet["index"]))
		var leading: Array = []
		for k in indices.size():
			leading.append(k)
		assert_eq(indices, leading, "only the chunks before the first drop were queued")
		assert_true(indices.size() < 13, "and the send ended there")
		break
	assert_true(failed, "a send was dropped")
	n._pending.clear()
	n.free()

## Phase 195 (#444) — the AOI fan-out reuses one peer set until the transport's peer list changes.
func _test_crowd_peer_set_reused() -> void:
	var t := _CountingTransport.new([2, 3])
	var a: Dictionary = t.peer_set()
	assert_eq(a, {2: true, 3: true}, "the set holds every peer")
	for _i in 5:
		t.peer_set()
	assert_eq(t.builds, 1, "an unchanged list is not rebuilt")
	t.connected.append(4)   # edited in place, as a test transport does
	assert_true(t.peer_set().has(4), "a list edited in place is seen")
	assert_eq(t.builds, 2, "and rebuilt once")
	assert_true(t.peer_set().is_read_only(), "the shared set is read-only")

## #531 — a report held back from a far recipient re-queries its recipients on every flush, so a peer that enters
## the subject's AOI during the hold still gets the final report when the subject has stopped reporting.
func _test_crowd_relay_held_reuses_recipients() -> void:
	var b := RelayBatch.new()
	var connected := { 2: true, 4: true }
	var audience := [[2]]
	var recipients := func(_pos: Vector3) -> Array: return audience[0]
	var center := func(_peer: int) -> Vector3: return Vector3.ZERO
	var far := Vector3(80.0, 0.0, 0.0)
	b.offer(3, "a", far)
	b.build(0.0, connected, recipients, center)
	b.offer(3, "b", far)
	b.build(10.0, connected, recipients, center)   # held for peer 2 (inside FAR_GAP_MS)
	audience[0] = [2, 4]   # peer 4 walks into the AOI during the hold; the subject reports no more
	var at4: Dictionary = b.build(110.0, connected, recipients, center)
	assert_eq(at4.get(4, []), [3, "b"], "the newcomer gets the held report at once (first relay)")
	assert_false(at4.has(2), "while peer 2 still waits out FAR_GAP_MS")
	var late: Dictionary = b.build(RelayBatch.FAR_GAP_MS + 1.0, connected, recipients, center)
	assert_eq(late.get(2, []), [3, "b"], "the held report still goes out once due")

func _test_crowd_baseline_gate() -> void:
	var at := func(n: int) -> Dictionary: return { "largest_passing": n }
	var ok := { "lan/cluster": at.call(32), "lan/cross": at.call(16), "lan/spread": at.call(0), "lan/pole": at.call(32), "lan/churn": at.call(0) }
	assert_true(StressRules.baseline_regressions(ok, 64).is_empty(), "meeting or beating every baseline size passes")
	var worse := ok.duplicate()
	worse["lan/cluster"] = at.call(8)
	var regs := StressRules.baseline_regressions(worse, 64)
	assert_eq(regs.size(), 1, "one series below its baseline is one regression")
	assert_true(str(regs[0]).begins_with("lan/cluster"), "and it is named")
	assert_true(StressRules.baseline_regressions(worse, 8).is_empty(), "a baseline above the run's ceiling is not judged")
	assert_true(StressRules.baseline_regressions({ "wan_br/pole": at.call(0) }, 64).is_empty(), "a series without a baseline is not judged")
	var md := StressRules.report_markdown(StressRules.build_report([], { "max": "64" }))
	assert_true(md.contains("## Baseline"), "the report has a baseline section")
	assert_eq(StressRules.BASELINE_LARGEST.size(), StressRules.PATTERNS.size(), "every pattern has a lan baseline")

func _test_crowd_baseline_retry() -> void:
	var pass_all := { "host_tick_p95_ms": true, "down_kbps_per_peer": true, "watch_frame_p95_ms": true, "relay_lag_ms": true }
	var miss := pass_all.duplicate()
	miss["host_tick_p95_ms"] = false
	var row := func(size: int, met: Dictionary, hard: Array = []) -> Dictionary:
		return { "size": size, "budgets_met": met, "hard_failures": hard }
	assert_true(StressRules.needs_retry(row.call(16, miss), "lan/cluster"), "a miss at the baseline size is rerun")
	assert_false(StressRules.needs_retry(row.call(16, pass_all), "lan/cluster"), "a pass is not rerun")
	assert_false(StressRules.needs_retry(row.call(32, miss), "lan/cluster"), "a miss above the baseline size is only a report")
	assert_false(StressRules.needs_retry(row.call(16, miss, ["host: a frame took 2500 ms"]), "lan/cluster"), "a hard failure is not rerun")
	assert_false(StressRules.needs_retry(row.call(16, miss), "lan/churn"), "a series whose baseline is 0 is never rerun")
	assert_false(StressRules.needs_retry(row.call(16, miss), "wan_br/spread"), "a series without a baseline is never rerun")

## The Phase 121 rule, written out per chunk and per neighbour as it was before Phase 163 keyed the
## regions once each: every region of a chunk and, near an edge, of the corners of its margin square.
func _regions_reference(chunks: Array, margin: int, recorded_margin: int) -> Dictionary:
	var out := {}
	for c in chunks:
		var chunk: Vector2i = c
		out[RegionStoreScript.region_key(RegionStoreScript.region_of_chunk(chunk))] = true
		var reach := recorded_margin if ChunkRecordsScript.has_record(TerrainSlice.wrap_chunk(chunk)) else margin
		if not RegionStreamer._near_region_edge(chunk, reach):
			continue
		for dx in [-reach, 0, reach]:
			for dz in [-reach, 0, reach]:
				var n := TerrainSlice.wrap_chunk(chunk + Vector2i(dx, dz))
				out[RegionStoreScript.region_key(RegionStoreScript.region_of_chunk(n))] = true
	return out

func _test_crowd_regions_for_chunks_same() -> void:
	ChunkRecordsScript.clear()
	@warning_ignore("integer_division")
	var half := TerrainSlice.circumference_chunks() / 2
	var centers := [Vector2i(0, 0), Vector2i(30, 31), Vector2i(-33, -1), Vector2i(half - 2, 5), Vector2i(-half + 1, 64)]
	for x in range(-2, 3):
		ChunkRecordsScript.set_record(Vector2i(30 + x, 31), _sync_record(Vector2i(30 + x, 31)))
	for center in centers:
		var chunks: Array = []
		for dx in range(-5, 6):
			for dz in range(-5, 6):
				chunks.append(center + Vector2i(dx, dz))
		var got := RegionStreamer.regions_for_chunks(chunks, 4, 1)
		var want := _regions_reference(chunks, 4, 1)
		var gk := got.keys()
		var wk := want.keys()
		gk.sort()
		wk.sort()
		assert_eq(gk, wk, "the window around %s touches the same regions" % str(center))
	ChunkRecordsScript.clear()

func _test_crowd_equipment_pairs_skipped() -> void:
	var reg := PlayerRegistry.new()
	add_child(reg)
	reg.set_local_player("player_host_1")
	var peers := [2, 3, 4, 5, 6, 7, 8, 9]
	var n := _host(peers)
	n.player_registry = reg
	for pid in peers:
		reg.resolve_identity(pid)
		n.remember_player_state(pid, Vector3(float(pid), 0.0, 0.0))
	n.equipment_pair_evaluations = 0
	n._equipment_eval_positions.clear()
	n._refresh_equipment_pairs(2)
	assert_eq(n.equipment_pair_evaluations, 0, "nobody wears anything: a move evaluates no pair (was 2 per other peer: 16)")
	reg.record_equipment(str(reg.get_player_id(5)), { "Chest": "VeilsteelChestplate" })
	n._equipment_eval_positions.clear()
	n._refresh_equipment_pairs(2)
	assert_eq(n.equipment_pair_evaluations, 1, "one wearer: only the pair that shows its gear is evaluated")
	assert_true(n._equipment_sent.has("2:5"), "and the mover is told what it wears")
	n.free()
	reg.free()

func _chunk_children(v: VoxelSlice) -> Array:
	var root: Node = v._chunks[VoxelSlice._chunk_key(Vector2i(0, 0))]
	return root.get_children().filter(func(c): return c is MeshInstance3D or c is StaticBody3D)

func _test_crowd_server_chunk_no_geometry() -> void:
	var flat: Array = []
	flat.resize(64 * 64)
	flat.fill(2.0)
	var client := VoxelSlice.new()
	add_child(client)
	client.build_chunk(Vector2i(0, 0), flat)
	assert_false(_chunk_children(client).is_empty(), "a drawing peer attaches a mesh and a collision body")
	client.free()
	var server := VoxelSlice.new()
	add_child(server)
	server.attach_geometry = false
	server.build_chunk(Vector2i(0, 0), flat)
	var kinds: Array = _chunk_children(server).map(func(c): return c.get_class())
	assert_eq(kinds, ["StaticBody3D"], "a dedicated server attaches collision and no render mesh (Phase 172)")
	server.free()
	var neither := VoxelSlice.new()
	add_child(neither)
	neither.attach_geometry = false
	neither.attach_collision = false
	neither.build_chunk(Vector2i(0, 0), flat)
	assert_eq(_chunk_children(neither), [], "a rig that wants neither attaches nothing")
	neither.free()
	server = VoxelSlice.new()
	add_child(server)
	server.attach_geometry = false
	server.build_chunk(Vector2i(0, 0), flat)
	assert_eq(server.get_voxel_height_at(Vector2(16.0, 16.0)), 2.0, "the chunk's height data is still there")
	server.free()

func _test_crowd_headless_worker_builds_collision_only() -> void:
	var rig := _make_chunk_build_rig()
	var cm: ChunkManager = rig["cm"]
	var voxel: VoxelSlice = rig["voxel"]
	voxel.attach_geometry = false
	assert_false(cm.skips_geometry(), "collision still needs the worker build")
	assert_false(cm.keeps_render(), "but no render arrays")
	cm.load_chunk(Vector2i(2, 3))
	var results: Array = []
	for entry in cm._builds.values():
		results.append(entry["result"])
	_wait_for_builds(cm)
	var built: Dictionary = results[0][0]
	assert_false(built.has("vertices"), "the worker dropped the mesh arrays")
	var shapes: Array = built.get("shape_parts", [built.get("shape")])
	assert_true(not shapes.is_empty() and shapes.all(func(sh): return sh is ConcavePolygonShape3D), "the worker made the shape(s)")
	var root: Node = voxel._chunks["2,3"]
	assert_eq(root.get_children().filter(func(c): return c is MeshInstance3D), [], "no render mesh on the host")
	var bodies: Array = root.get_children().filter(func(c): return c is StaticBody3D)
	assert_eq(bodies.size(), 1, "one collision body")
	# Phase 253 — a host staggers too: one quadrant on the build, the rest a pump step each from the near ring.
	var held: Array = bodies[0].get_children().map(func(c): return c.shape)
	assert_eq(held, shapes.slice(0, 1), "the build attaches the first of the worker's shapes only")
	assert_eq(voxel.has_parked_collision(Vector2i(2, 3)), shapes.size() > 1, "the rest are parked")
	var clock := [0]
	cm.pump_budget_msec = ChunkManager.DEFAULT_PUMP_BUDGET_MSEC
	cm.pump_clock_usec = func() -> int:
		clock[0] += 5000   # every step overruns the budget
		return clock[0]
	cm.begin_pump()
	cm._near.tick()
	held = bodies[0].get_children().map(func(c): return c.shape)
	assert_eq(held, shapes.slice(0, mini(2, shapes.size())), "a frame over budget still attaches one more, and only one")
	for i in shapes.size():
		cm.begin_pump()
		cm._near.tick()
	cm._pump_open = false
	held = bodies[0].get_children().map(func(c): return c.shape)
	assert_eq(held, shapes, "the near ring attaches the rest, in order, all of them")
	assert_false(voxel.has_parked_collision(Vector2i(2, 3)), "nothing stays parked")
	cm.free()
	voxel.free()
	rig["terrain"].free()
	rig["player"].free()

func _test_crowd_worker_collision_equals_main_thread() -> void:
	var flat: Array = []
	flat.resize(64 * 64)
	for i in flat.size():
		flat[i] = 2.0 + float((i * 7) % 5) * 0.5
	for chunk in [Vector2i(0, 0), Vector2i(3, -2)]:
		var main := VoxelSlice.new()
		add_child(main)
		var resolved: Dictionary = main.collect_build_runs(chunk, flat)
		var worker: Dictionary = VoxelMesh.build_worker_arrays(chunk, flat, resolved, false)
		var reference: Dictionary = VoxelMesh.build_terrain_arrays(chunk, flat, resolved, true)   # Phase 240: what the worker builds
		assert_true(worker["collision"] == reference["collision"], "worker collision faces equal the main-thread ones at %s" % chunk)
		var shapes: Array = worker.get("shape_parts", [worker.get("shape")])
		var faces := PackedVector3Array()
		for sh in shapes:
			faces.append_array((sh as ConcavePolygonShape3D).get_faces())
			assert_true((sh as ConcavePolygonShape3D).backface_collision, "both sides collide")
		assert_eq(_triangle_keys(faces), _triangle_keys(reference["collision"]),
			"the prepared shape(s) hold exactly those faces at %s (%d part(s))" % [chunk, shapes.size()])
		main.free()

func _test_crowd_server_worker_skips_arrays() -> void:
	var rig := _make_chunk_build_rig()
	var cm: ChunkManager = rig["cm"]
	var voxel: VoxelSlice = rig["voxel"]
	var terrain: TerrainSlice = rig["terrain"]
	voxel.attach_geometry = false
	voxel.attach_collision = false
	assert_true(cm.skips_geometry(), "the manager sees a voxel slice that wants no geometry")
	cm.load_chunk(Vector2i(2, 3))
	var results: Array = []
	for entry in cm._builds.values():
		results.append(entry["result"])
	assert_eq(results.size(), 1, "one build in flight")
	_wait_for_builds(cm)
	assert_eq(results[0][0], VoxelSlice.no_geometry_arrays(), "the worker handed back no mesh, collision or deposit arrays")
	assert_true(cm.is_chunk_built(Vector2i(2, 3)), "the chunk still counts as built")
	assert_true(voxel._heightmaps.get("2,3", []) == terrain.generate_heightmap(Vector2i(2, 3)),
		"and the slice stores the generated map")
	var root: Node = voxel._chunks["2,3"]
	assert_eq(root.get_children().filter(func(c): return c is MeshInstance3D or c is StaticBody3D), [],
		"nothing is attached")
	cm.free()
	voxel.free()
	terrain.free()
	rig["player"].free()

func _test_crowd_relay_prunes_stale_pairs() -> void:
	var b := RelayBatch.new()
	var connected := { 2: true, 4: true }
	var in_view := [true]
	var recipients := func(pos: Vector3) -> Array: return [2, 4] if pos.x < 0.0 or in_view[0] else [4]
	var center := func(_peer: int) -> Vector3: return Vector3.ZERO
	# Subject 3 is seen by peers 2 and 4; subject 5 (x < 0) stays in both AOIs the whole time.
	b.offer(3, "a", Vector3(10.0, 0.0, 0.0))
	b.offer(5, "b", Vector3(-10.0, 0.0, 0.0))
	b.build(0.0, connected, recipients, center)
	assert_eq(b.pair_count(), 4, "four pairs relayed")
	in_view[0] = false   # 3 leaves 2's AOI
	var now := 0.0
	while now <= RelayBatch.PAIR_TTL_MS * 2.0:
		now += 500.0
		b.offer(3, "a%d" % int(now), Vector3(10.0, 0.0, 0.0))
		b.offer(5, "b", Vector3(-10.0, 0.0, 0.0))
		b.build(now, connected, recipients, center)
	assert_eq(b.pair_count(), 3, "the pair that left the AOI is forgotten; the live ones stay")
	assert_false((b._last.get(2, {}) as Dictionary).has(3), "and it is the 2 <- 3 pair")
	in_view[0] = true
	b.offer(3, "back", Vector3(10.0, 0.0, 0.0))
	var back: Dictionary = b.build(now + 100.0, connected, recipients, center)
	assert_true((back.get(2, []) as Array).has(3), "a forgotten pair is relayed at once on return")

## The triangles of a face soup as sorted strings: the same set whatever order the quadrant split put them in.
static func _triangle_keys(faces: PackedVector3Array) -> Array:
	var out: Array = []
	for i in range(0, faces.size() - faces.size() % 3, 3):
		out.append("%s|%s|%s" % [faces[i], faces[i + 1], faces[i + 2]])
	out.sort()
	return out

## #531 — a re-scope the emulator dropped is forgotten, so the next state packet re-serves the crossing.
func _test_crowd_rescope_dropped_retry() -> void:
	var src := GDScript.new()
	src.source_code = "extends \"res://src/persistence/snapshot_wiring.gd\"\nvar ok := false\nfunc build_snapshot(_p, _o = true, _c = null, _f = null) -> Dictionary:\n\treturn { \"stub\": true }\nfunc send_snapshot(_p, _s) -> bool:\n\treturn ok\n"
	src.reload()
	var gr: Node = (load("res://src/core/game_root.gd") as GDScript).new()
	var stub = src.new()
	stub.root = gr
	gr._snapshot_wiring = stub
	var n := _host([2])
	var reg := PlayerRegistry.new()
	_own(reg)
	var cm := ChunkManager.new()
	var t := [0]
	cm.now_msec = func(): return t[0]
	reg.resolve_identity(2)
	cm.set_peer_center(2, Vector2i(0, 0), true)
	gr._networking = n
	gr._registry = reg
	gr._chunk_manager = cm
	gr._is_client = false
	t[0] = 10000
	var there := Vector3(100.0, 0.0, 12.0)
	gr._peer_wiring.on_remote_player_state(2, there)
	assert_eq(gr._peer_wiring.flush_rescopes(), 1, "the crossing is served")
	assert_false(gr._peer_aoi_regions.has(2), "a drop forgets the crossing")
	assert_false(gr._peer_records_msec.has(2), "and the served stamp, so no interval delays the retry")
	stub.ok = true
	gr._peer_wiring.on_remote_player_state(2, there)
	assert_eq(gr._peer_wiring.flush_rescopes(), 1, "the next state packet retries it")
	assert_true(gr._peer_aoi_regions.has(2), "and a delivered re-scope stays recorded")
	gr._chunk_manager = null
	cm.free()
	gr.free()
	n.free()

## A transport whose set rebuilds are counted by the hook, so the production base keeps no test state.
class _CountingTransport extends _StampingTransport:
	var builds := 0
	func _set_rebuilt() -> void:
		builds += 1

func _test_crowd_split_config() -> void:
	assert_false(StressRules.split_config("bots", "")["ok"], "a bots role with no server address is refused")
	assert_false(StressRules.split_config("bots", "  ")["ok"], "a blank address is no address")
	assert_true(StressRules.split_config("bots", "192.168.0.7")["ok"], "a bots role with an address runs")
	assert_true(StressRules.split_config("server", "")["ok"], "the server role needs no address")
	assert_false(StressRules.split_config("server", "10.0.0.1")["ok"], "the server role takes no address")
	assert_true(StressRules.split_config("", "")["ok"], "no role is the single-machine run")
	assert_false(StressRules.split_config("watcher", "")["ok"], "an unknown role is refused")
	# tools/stress.sh checks the same three rules in shell before Godot starts; its messages must stay
	# word for word the ones split_config returns, so the two cannot drift apart unnoticed.
	var sh := FileAccess.get_file_as_string("res://tools/stress.sh")
	for case in [["watcher", ""], ["bots", ""], ["server", "10.0.0.1"]]:
		var msg: String = StressRules.split_config(case[0], case[1])["error"]
		assert_true(sh.contains(msg.replace("'watcher'", "'$ROLE'")) or sh.contains(msg), "stress.sh carries the rule: " + msg)

func _test_crowd_control_messages() -> void:
	var run := StressRules.control_encode("run", ["wan_br", "cluster", 64])
	assert_eq(run, "run wan_br cluster 64", "a run request is one line")
	var back := StressRules.control_decode(run)
	assert_eq(back["verb"], "run", "it decodes to its verb")
	assert_eq(back["args"], ["wan_br", "cluster", 64], "and its arguments, the size as a number")
	for verb in ["ready", "steady", "stop"]:
		assert_eq(StressRules.control_decode(StressRules.control_encode(verb))["verb"], verb, "%s round-trips" % verb)
	var machine := StressRules.control_encode("machine", ['{"cores": 8, "os": "Linux 6"}'])
	assert_eq(StressRules.control_decode(machine)["args"], ['{"cores": 8, "os": "Linux 6"}'], "a machine line keeps its JSON whole")
	assert_eq(StressRules.control_encode("explode"), "", "an unknown verb is not encoded")
	assert_true(StressRules.control_decode("explode").is_empty(), "nor decoded")
	assert_true(StressRules.control_decode("run lan cluster").is_empty(), "a run with no size is refused")
	assert_true(StressRules.control_decode("run dialup cluster 16").is_empty(), "a run with an unknown profile is refused")
	assert_true(StressRules.control_decode("run lan walk 16").is_empty(), "a run with an unknown pattern is refused")
	assert_true(StressRules.control_decode("run lan cluster -4").is_empty(), "a run with a size below one is refused")
	assert_true(StressRules.control_decode("steady now").is_empty(), "a bare verb takes no arguments")
	assert_true(StressRules.control_decode("").is_empty(), "a blank line is nothing")

func _test_crowd_report_machines() -> void:
	var machines := { "server": { "cpu": "Test CPU", "cores": 8, "ram_mb": 16000, "os": "Linux", "godot": "4.7", "native": true, "build": "release" } }
	var report := StressRules.build_report([], { "machines": machines })
	var md := StressRules.report_markdown(report)
	assert_true(md.contains("## Machines"), "the report has a machines section")
	assert_true(md.contains("Test CPU") and md.contains("release"), "with each machine's fields")
