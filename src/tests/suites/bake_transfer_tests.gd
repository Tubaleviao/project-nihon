extends "res://src/tests/test_support.gd"
## Phase 302 — the host's copy of the planet bake: chunking and reassembly, the hash refusal, the size bounds a
## client holds a host to, and the host's per-peer limits. The wire itself is the `planet_bake_fetch` harness step.

const Bake := preload("res://src/terrain/planet_bake.gd")
const BT := preload("res://src/networking/bake_transfer.gd")
const W := 48
const H := 24

func register() -> void:
	_run_test("bake transfer: pieces cover the bake exactly and reassemble to the host's bytes", _test_roundtrip)
	_run_test("bake transfer: a corrupted piece or a changed byte is refused by the hash", _test_corrupt_refused)
	_run_test("bake transfer: an offer that is not this client's hash, size or chunking allocates nothing", _test_offer_bounds)
	_run_test("bake transfer: pieces are refused out of range, repeated, over long or the wrong length", _test_piece_bounds)
	_run_test("bake transfer: the host rate-limits offers and pieces per peer and caps what it serves", _test_host_limits)
	_run_test("bake transfer: the host without a bake offers and serves nothing", _test_no_bake)
	_run_test("bake transfer: a fetched bake is stored under the world's own plan and never swapped into a running world", _test_store_fetched)
	_run_test("bake transfer: the plan version follows the world's recorded worldgen version (Phase 232 review)", _test_plan_version_by_world)
	_run_test("bake transfer: the world waits for a fetch only when the host's bake is one this client lacks", _test_needs_fetch)
	_run_test("bake transfer: the snapshot serial is bumped at the top of every snapshot call (#841)", _test_serial_top)
	_run_test("bake transfer: the host answers joined peers only and never keeps an empty answer", _test_host_gate)
	_run_test("bake transfer: a fetch keeps four pieces in flight and ends with the host's bytes", _test_window)
	_run_test("bake transfer #844: a fetch that ends for another hash leaves the held snapshot waiting", _test_fetch_other_hash_844)

func _bake_bytes() -> PackedByteArray:
	var b: Dictionary = Bake.bake_planet(7, W, H, 800000.0, 12)
	return Bake.to_bytes(b)

func _offer(bytes: PackedByteArray) -> Dictionary:
	return { "hash": Bake.hash_hex(bytes), "size": bytes.size(), "chunk": BT.CHUNK_BYTES, "count": BT.chunk_count(bytes.size()) }

func _test_roundtrip() -> void:
	var bytes := _bake_bytes()
	assert_true(BT.size_fits(bytes.size(), W, H), "a baked planet's size is one of its two layouts")
	var total := 0
	for i in BT.chunk_count(bytes.size()):
		total += BT.chunk_at(bytes, i).size()
		assert_eq(BT.chunk_at(bytes, i).size(), BT.chunk_len(bytes.size(), i), "piece %d length" % i)
	assert_eq(total, bytes.size(), "the pieces add up to the bake")
	assert_eq(BT.chunk_len(bytes.size(), BT.chunk_count(bytes.size())), 0, "past the last piece has no length")
	var srv := BT.Server.new()
	srv.set_bake(bytes)
	var f := BT.Fetch.new(srv.hash, W, H)
	assert_true(f.begin(srv.offer(2, 0.0)), "the offer is taken")
	var now := 0.0
	while f.next_needed() >= 0:
		now += 100.0   # 10 pieces a second: inside the refill
		var want := f.next_needed()
		var piece := srv.chunk(2, want, now)
		assert_true(not piece.is_empty() and f.accept(int(piece.index), piece.data), "piece %d stored" % want)
	assert_true(f.complete(), "all pieces held")
	assert_eq(f.verified_bytes(), bytes, "the client ends with the host's bytes")
	assert_true(not Bake.from_bytes(f.verified_bytes(), srv.hash).is_empty(), "and they parse as a bake")

func _test_corrupt_refused() -> void:
	var bytes := _bake_bytes()
	var bad := bytes.duplicate()
	bad[bad.size() / 2] ^= 0x55
	var f := BT.Fetch.new(Bake.hash_hex(bytes), W, H)
	assert_true(f.begin(_offer(bytes)), "the honest offer is taken")
	for i in BT.chunk_count(bytes.size()):
		assert_true(f.accept(i, Marshalls.raw_to_base64(BT.chunk_at(bad, i))), "a corrupt piece has the right shape, so it is stored")
	assert_true(f.complete(), "the download finishes")
	assert_true(f.verified_bytes().is_empty(), "but the hash refuses it")
	var half := BT.Fetch.new(Bake.hash_hex(bytes), W, H)
	half.begin(_offer(bytes))
	half.accept(0, Marshalls.raw_to_base64(BT.chunk_at(bytes, 0)))
	assert_true(not half.complete() and half.verified_bytes().is_empty(), "an unfinished download yields nothing")

func _test_offer_bounds() -> void:
	var bytes := _bake_bytes()
	var good := _offer(bytes)
	var cases := {
		"wrong hash": { "hash": "00" + str(good.hash).substr(2) },
		"huge size": { "size": 1 << 40, "count": BT.chunk_count(1 << 40) },
		"size of another grid": { "size": bytes.size() + 1, "count": BT.chunk_count(bytes.size() + 1) },
		"zero size": { "size": 0, "count": 1 },
		"negative size": { "size": -5, "count": 1 },
		"other chunking": { "chunk": 1 },
		"wrong count": { "count": 3 },
		"text size": { "size": "999" },
	}
	for k in cases:
		var o: Dictionary = good.duplicate()
		o.merge(cases[k], true)
		var f := BT.Fetch.new(str(good.hash), W, H)
		assert_true(not f.begin(o) and not f.started(), "offer refused: %s" % k)
		assert_true(not f.accept(0, "AAAA"), "nothing is stored after a refused offer: %s" % k)
	assert_true(BT.valid_sizes(0, 5).is_empty() and BT.valid_sizes(2000, 2000).is_empty(), "a grid over the cell cap has no valid size")
	assert_true(BT.MAX_BAKE_BYTES <= 13 * 1000 * 1000 + 12, "the most a client can ever allocate is bounded by the cell cap")
	assert_true(not BT.Fetch.new("", W, H).begin(good), "no expected hash, no download")

func _test_piece_bounds() -> void:
	var bytes := _bake_bytes()
	var f := BT.Fetch.new(Bake.hash_hex(bytes), W, H)
	f.begin(_offer(bytes))
	var p0 := Marshalls.raw_to_base64(BT.chunk_at(bytes, 0))
	assert_true(not f.accept(-1, p0) and not f.accept(BT.chunk_count(bytes.size()), p0), "out of range refused")
	assert_true(not f.accept(0, 5) and not f.accept(0, null), "not text refused")
	assert_true(not f.accept(0, "A".repeat(BT.MAX_CHUNK_TEXT + 4)), "over-long text refused before it is decoded")
	assert_true(not f.accept(0, Marshalls.raw_to_base64(BT.chunk_at(bytes, 0).slice(0, 100))), "short piece refused")
	assert_true(f.accept(0, p0), "the right piece at its place is stored")
	assert_true(not f.accept(0, p0), "a repeated piece is refused")
	var last := BT.chunk_count(bytes.size()) - 1
	assert_true(last == 0 or not f.accept(last, p0), "a full piece in the short last place is refused")

func _test_host_limits() -> void:
	var bytes := _bake_bytes()
	var srv := BT.Server.new()
	srv.set_bake(bytes)
	assert_true(not srv.offer(2, 0.0).is_empty(), "the first offer is given")
	assert_true(srv.offer(2, 100.0).is_empty(), "a second offer at once is refused")
	assert_true(not srv.offer(3, 100.0).is_empty(), "another peer is not affected")
	assert_true(not srv.offer(2, BT.OFFER_INTERVAL_MS + 1.0).is_empty(), "an offer after the interval is given")
	var given := 0
	for i in 100:
		if not srv.chunk(4, 0, 0.0).is_empty():
			given += 1
	assert_eq(given, mini(int(BT.CHUNK_BURST), BT.SERVE_LIMIT_FACTOR * BT.chunk_count(bytes.size())), "a burst of requests at one instant gets only the bucket (or the cap)")
	assert_true(srv.chunk(5, -1, 0.0).is_empty() and srv.chunk(5, BT.chunk_count(bytes.size()), 0.0).is_empty(), "out of range index is not served")
	var total := 0
	var t := 10000.0
	for round_i in 100:
		t += 1000.0
		for i in 100:
			if not srv.chunk(6, 0, t).is_empty():
				total += 1
	assert_eq(total, BT.SERVE_LIMIT_FACTOR * BT.chunk_count(bytes.size()), "a peer is served at most the cap over a connection")
	srv.forget(6)
	assert_true(not srv.chunk(6, 0, t + 1.0).is_empty(), "a reconnect starts again")
	assert_true(srv.peer_count() >= 1, "peers are tracked")

func _test_no_bake() -> void:
	var srv := BT.Server.new()
	assert_true(srv.offer(2, 0.0).is_empty() and srv.chunk(2, 0, 0.0).is_empty(), "nothing to serve")

const SnapshotWiring := preload("res://src/persistence/snapshot_wiring.gd")

## A stand-in for the networking slice: what `BakeNet` reads (role, joined ids) and writes (packets).
class StubSlice extends Node:
	enum Role { NONE, HOST, CLIENT }
	var _role := Role.HOST
	var sent: Array = []
	var ids := {}
	func get_player_id(peer: int) -> String:
		return str(ids.get(peer, ""))
	func _deliver(peer: int, payload: Dictionary) -> bool:
		sent.append([peer, payload])
		return true

func _test_store_fetched() -> void:
	TerrainSlice.set_world_circumference(96.0, false)   # 48 x 24 cells
	var t := TerrainSlice.new()
	var seed_v := 987654321
	var circ := float(t.circumference_chunks()) * TerrainSlice.CHUNK_METERS
	var macro: Dictionary = t.plan_for_world(seed_v, true)
	var noise: Dictionary = t.plan_for_world(seed_v, false)
	assert_true(not macro.is_empty() and int(macro.w) == W and int(macro.h) == H, "the plan is the world's grid")
	assert_true(int(noise.version) == Bake.BAKE_VERSION_245 and int(macro.version) == Bake.BAKE_VERSION and noise.path != macro.path,
		"a world without the baked macro keeps the Phase 245 bake and file")
	var bytes: PackedByteArray = Bake.to_bytes(Bake.bake_planet(seed_v, W, H, circ, Bake.RIVER_FLOW, Callable(), int(noise.version)))
	var hash := Bake.hash_hex(bytes)
	assert_eq(t.local_bake_hash(noise), "", "no file yet")
	assert_true(not t.store_fetched_bake(noise, bytes, "00" + hash.substr(2)), "bytes that are not the announced hash are refused")
	assert_true(not t.store_fetched_bake(noise, Bake.to_bytes(Bake.bake_planet(seed_v, 24, 12, 48000.0, Bake.RIVER_FLOW)), Bake.hash_hex(Bake.to_bytes(Bake.bake_planet(seed_v, 24, 12, 48000.0, Bake.RIVER_FLOW)))),
		"a bake of another grid is refused even when its own hash is right")
	assert_true(not t.store_fetched_bake({}, bytes, hash), "no plan, no store")
	assert_eq(t.local_bake_hash(noise), "", "nothing was written by a refusal")
	assert_true(t.store_fetched_bake(noise, bytes, hash), "the host's bake is stored")
	assert_eq(t.local_bake_hash(noise), hash, "at the plan's own path, with its hash")
	assert_eq(t.local_bake_hash(macro), "", "and not under the other bake version")
	assert_true(not t.has_planet_bake() and t.planet_bake_file_bytes().is_empty(), "storing never swaps a bake into the running world")
	for f in [str(noise.path), str(noise.path) + ".sha256"]:
		DirAccess.remove_absolute(f)
	t.free()
	TerrainSlice.set_world_circumference(TerrainSlice.DEFAULT_CIRCUMFERENCE_KM, false)

func _test_plan_version_by_world() -> void:
	TerrainSlice.set_world_circumference(96.0, false)
	var t := TerrainSlice.new()
	for v in [15, 16, 17]:
		assert_eq(int(t.plan_for_world(7, true, v).version), Bake.BAKE_VERSION_WRAP - 1, "a world recorded at %d plans the non-wrapped bake" % v)
	assert_eq(int(t.plan_for_world(7, true, 18).version), 18, "a world recorded at 18 plans the wrapped bake")
	assert_eq(int(t.plan_for_world(7, true).version), Bake.BAKE_VERSION, "a new world plans the newest")
	assert_eq(int(t.plan_for_world(7, false, 14).version), Bake.BAKE_VERSION_245, "a world without the baked macro keeps its bake")
	assert_eq(TerrainSlice.sanitize_world_version(16), 16, "a known version passes")
	for bad in [-5, 0, 14, TerrainSlice.WORLDGEN_VERSION + 1, 99999, "17", 17.0, null, [17]]:
		assert_eq(TerrainSlice.sanitize_world_version(bad), -1, "an unknown or mistyped version from the host is ignored: %s" % str(bad))
	t.free()
	TerrainSlice.set_world_circumference(TerrainSlice.DEFAULT_CIRCUMFERENCE_KM, false)

func _test_needs_fetch() -> void:
	assert_true(SnapshotWiring.needs_bake_fetch(true, "abc", ""), "a host bake this client lacks is fetched before the world starts")
	assert_true(SnapshotWiring.needs_bake_fetch(true, "abc", "def"), "so is one whose hash differs")
	assert_true(not SnapshotWiring.needs_bake_fetch(true, "abc", "abc"), "the same bake: the join is unchanged")
	assert_true(not SnapshotWiring.needs_bake_fetch(false, "abc", ""), "a host without baked rivers needs none")
	assert_true(not SnapshotWiring.needs_bake_fetch(true, "", ""), "a host that announced no hash needs none")

func _test_host_gate() -> void:
	var bytes := _bake_bytes()
	var sl := StubSlice.new()
	var bn := preload("res://src/networking/bake_net.gd").new(sl)
	var offered := { "n": 0 }
	bn.bytes_provider = func() -> PackedByteArray:
		offered["n"] += 1
		return bytes if int(offered["n"]) > 1 else PackedByteArray()
	bn.on_request(5, { "op": "offer" })
	assert_true(sl.sent.is_empty() and int(offered["n"]) == 0, "an unjoined peer gets nothing and costs no work")
	sl.ids[5] = "player_5"
	bn.on_request(5, { "op": "offer" })
	assert_true(sl.sent.is_empty() and not bn.serve.has_bake(), "a host that has no bake yet answers nothing...")
	bn.on_request(5, { "op": "offer" })
	assert_true(sl.sent.is_empty() and int(offered["n"]) == 1, "a peer asking again at once costs no second read")
	bn.provider_next_ms = 0.0   # the interval has passed
	bn.on_request(5, { "op": "offer" })
	assert_true(sl.sent.size() == 1 and str(sl.sent[0][1].get("type")) == "bake_offer", "...and does not keep the empty answer: the next request is served")
	sl.free()

func _test_window() -> void:
	var circ := 192000.0
	var bytes: PackedByteArray = Bake.to_bytes(Bake.bake_planet(7, 96, 48, circ, Bake.RIVER_FLOW))
	var count := BT.chunk_count(bytes.size())
	assert_true(count > 4, "the test bake has more pieces than the window")
	var sl := StubSlice.new()
	sl._role = StubSlice.Role.CLIENT
	var bn := preload("res://src/networking/bake_net.gd").new(sl)
	var results: Array = []
	var on_done := func(ok: bool, got: PackedByteArray, _h: String) -> void: results.append([ok, got])
	GameBus.planet_bake_fetched.connect(on_done)
	var hash := Bake.hash_hex(bytes)
	bn.start_fetch(hash, 96, 48)
	assert_eq(sl.sent.size(), 1, "the offer is asked for first")
	bn.on_offer({ "hash": hash, "size": bytes.size(), "chunk": BT.CHUNK_BYTES, "count": count })
	assert_eq(sl.sent.size(), 1 + 4, "four pieces are asked for at once")
	var asked: Array = []
	var answered := 0
	var cursor := 1
	while results.is_empty() and answered < count + 2:
		while cursor < sl.sent.size():
			asked.append(int(sl.sent[cursor][1].get("index", -1)))
			cursor += 1
		var i: int = asked[answered]
		bn.on_chunk({ "index": i, "data": Marshalls.raw_to_base64(BT.chunk_at(bytes, i)) })
		answered += 1
		assert_true(bn._inflight <= 4, "never more than four in flight")
	GameBus.planet_bake_fetched.disconnect(on_done)
	assert_eq(sl.sent.size() - 1, count, "every piece asked for exactly once")
	assert_true(results.size() == 1 and bool(results[0][0]) and results[0][1] == bytes, "the fetch ends with the host's bytes")
	sl.free()


func _test_fetch_other_hash_844() -> void:
	var gr: Node = (load("res://src/core/game_root.gd") as GDScript).new()
	var w = (load("res://src/persistence/snapshot_wiring.gd") as GDScript).new()
	w.root = gr
	gr._is_client = true
	w._held_snapshot = { "seed": 5 }
	w._held_hash = "bbbb"
	w._on_planet_bake_fetched(true, PackedByteArray([1, 2]), "aaaa")
	assert_eq(w._held_snapshot, { "seed": 5 }, "another snapshot's fetch does not take the held one")
	assert_eq(w._held_hash, "bbbb", "the held snapshot still waits for its own hash")
	w._on_planet_bake_fetched(false, PackedByteArray(), "bbbb")
	assert_true(w._held_snapshot.is_empty(), "its own fetch's end releases it")
	gr.free()

## #841 - a seedless or held snapshot arriving during a bake wait still supersedes the older waiter.
func _test_serial_top() -> void:
	var w := SnapshotWiring.new()
	var r := preload("res://src/core/game_root.gd").new()
	w.root = r
	assert_eq(w._snapshot_serial, 0, "no snapshot yet")
	w.on_world_snapshot_received({})
	assert_eq(w._snapshot_serial, 1, "a snapshot without a seed bumps the serial")
	w.on_world_snapshot_received({ "players": [] })
	assert_eq(w._snapshot_serial, 2, "so does every other call, before anything else runs")
	w.root = null
	r.free()
