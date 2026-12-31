extends "res://src/tests/test_support.gd"
## Phase 166 — the native chunk builder scaffold: the loader's native / GDScript-fallback decision.
## CI runs the suite twice: once with no binary (`--expect-fallback`) and once with the Linux
## binary built by the `native` job (`--expect-native`). Without either flag the real loader is
## only checked for consistency with what the engine can see.

const NativeBuilder := preload("res://src/terrain/native_builder.gd")
const VoxelRuns := preload("res://src/terrain/voxel_runs.gd")
const VoxelMesh := preload("res://src/terrain/voxel_mesh.gd")
const VoxelCoarse := preload("res://src/terrain/voxel_coarse.gd")

const EXPECT_NATIVE_ARG := "--expect-native"
const CHUNK_BUILDER := "NativeChunkBuilder"
const BootWiringScript := preload("res://src/core/boot_wiring.gd")
const WORLD_SHAPE := "NativeWorldShape"
const EXPECT_FALLBACK_ARG := "--expect-fallback"

func register() -> void:
	_run_test("native: the loader picks native only when the extension loaded and the class exists", _test_native_mode_decision)
	_run_test("native: no arm64 library ships without its parity job, and no build fuses multiply-adds (Phase 398)", _test_native_no_fused_math)
	_run_test("native: the real loader matches the build (native present or fallback)",             _test_native_real_loader)
	_run_test("native: only ported functions are routed natively",                                 _test_native_routes_only_ported)
	_run_test("native: the general loader routes per class and function",                           _test_native_loader_routing)
	_run_test("native: the shared hash and noise match WorldShape on 10,000 samples",              _test_native_world_shape_parity)
	_run_test("native: ed25519 and sha512 match the GDScript reference (Phase 299)",               _test_native_ed25519_parity)
	_run_test("native: heightmap_for matches the GDScript reference on the fixed chunk set",       _test_native_heightmap_parity)
	_run_test("native: heightmap_strip_for matches the GDScript reference on every side and depth (Phase 241 review)", _test_native_heightmap_strip_parity)
	_run_test("native: heights match for a seed past 2^31 at 100 km (Phase 388)", _test_native_height_parity_large_seed)
	_run_test("native: a pre-238 world builds beyond 1,000 km as the reference (Phase 388)", _test_native_runs_on_a_pre_238_world, true)
	_run_test("native: heightmap_for matches on the 2,000 km planet inside, at and past the continent edge (Phase 238)", _test_native_heightmap_parity_small_planet, true)
	_run_test("native: build_runs matches the GDScript reference on the fixed chunk set",          _test_native_build_runs_parity)
	_run_test("native: build_chunk_arrays matches the GDScript reference on the fixed chunk set",  _test_native_chunk_arrays_parity)
	_run_test("native: a rejected build_chunk_arrays falls back to the GDScript reference",        _test_native_chunk_arrays_rejection_falls_back)
	_run_test("native: build_coarse_arrays matches the GDScript reference on the fixed chunk set", _test_native_coarse_parity)
	_run_test("native: a rejected build_runs falls back to the GDScript reference",                _test_native_build_runs_rejection_falls_back)
	_run_test("native: a short or empty neighbour map reads as an unknown neighbour, never past its end", _test_native_short_neighbour_map)
	_run_test("native: workers building at once from the same shared neighbour maps all build alike (Phase 320)", _test_native_shared_maps_on_workers)
	_run_test("native: the build_runs cfg snapshot is filled once across threads",                 _test_native_runs_cfg_single_fill)
	_run_test("native: run edits resolve in a total order",                                     _test_native_run_ops_order)
	_run_test("native: the extension and its build files are in the tree",                         _test_native_files_present)
	_run_test("native: CI times the playtest stream step once per builder",                         _test_native_speed_gate_wired)
	_run_test("native: the build breakdown decides on the heightmap share",                         _test_native_build_breakdown)
	_run_test("native: the release workflow is tag-triggered and builds Linux and Windows",         _test_native_release_workflow)
	_run_test("native: CI flies the flight step on a release export",                              _test_native_release_flight_wired)
	_run_test("native: the gate-health script, its scheduled workflow and the flake rule exist",    _test_gate_health_wired)

## Phase 248 — a stand-in native class for the loader tests: any object with `version()` and `functions()`.
class FakeNative extends RefCounted:
	var v := 1
	var fns := PackedStringArray()
	func _init(p_v: int, p_fns: Array) -> void:
		v = p_v
		fns = PackedStringArray(p_fns)
	func version() -> int:
		return v
	func functions() -> PackedStringArray:
		return fns
	func probe(x: int) -> int:
		return x * 2

## Phase 248 — the general loader routes per class and function: a class below its required version,
## a missing class and a function not in `functions()` each fall back; a current one routes native.
func _test_native_loader_routing() -> void:
	NativeLoaderScript.reset_for_tests()
	NativeLoaderScript.install_for_tests("FakeCurrent", FakeNative.new(3, ["probe"]), 2)
	NativeLoaderScript.install_for_tests("FakeOld", FakeNative.new(1, ["probe"]), 2)
	NativeLoaderScript.install_for_tests("FakeMissing", null, 1)
	assert_true(NativeLoaderScript.use_native("FakeCurrent", "probe"), "a current class routes a listed function native")
	assert_eq(NativeLoaderScript.mode("FakeCurrent"), NativeLoaderScript.MODE_NATIVE, "a current class reports native")
	assert_eq(NativeLoaderScript.version("FakeCurrent"), 3, "a current class reports its version")
	assert_eq(int(NativeLoaderScript.instance("FakeCurrent").call("probe", 4)), 8, "the routed instance is the class's")
	assert_false(NativeLoaderScript.use_native("FakeCurrent", "unlisted"), "a function not in functions() falls back")
	assert_false(NativeLoaderScript.use_native("FakeOld", "probe"), "a class below its required version falls back")
	assert_eq(NativeLoaderScript.mode("FakeOld"), NativeLoaderScript.MODE_FALLBACK, "an old class reports the fallback")
	assert_eq(NativeLoaderScript.version("FakeOld"), -1, "no native version on the fallback")
	assert_true(NativeLoaderScript.instance("FakeOld") == null, "an old class hands out no instance")
	assert_false(NativeLoaderScript.use_native("FakeMissing", "probe"), "a missing class falls back")
	assert_false(NativeLoaderScript.use_native("NeverListed", "probe"), "a class the loader never heard of falls back")
	var old := NativeLoaderScript.resolve(FakeNative.new(1, []), 2)
	assert_true(NativeLoaderScript.log_line("thing", old, 2).contains("gdscript fallback (native version 1 is older than 2"), "an old class logs why it fell back")
	assert_true(NativeLoaderScript.log_line("thing", NativeLoaderScript.resolve(null, 1), 1).contains("gdscript fallback (no native extension)"), "a missing class logs the fallback")
	assert_eq(NativeLoaderScript.log_line("chunk builder", NativeLoaderScript.resolve(FakeNative.new(8, []), 8), 8), "[Native] chunk builder: native (version 8)", "the chunk builder keeps its log line")
	# The shared harness: a routed class is compared, a fallen-back one is skipped.
	assert_eq(assert_native_parity("FakeCurrent", "probe", [[1], [-7], [1 << 40]], func(x: int) -> int: return x * 2), 3, "the harness compares every case of a routed function")
	assert_eq(assert_native_parity("FakeOld", "probe", [[1]], func(x: int) -> int: return x * 2), -1, "the harness skips a function that is not routed")
	NativeLoaderScript.reset_for_tests()
	NativeLoaderScript.init()
	for cls: String in NativeLoaderScript.CLASSES:
		assert_false(NativeLoaderScript.use_native(cls, "probe"), "%s does not route a function it does not list" % cls)

## Phase 248 — the shared seeded hash and noise (`native/src/base/world_hash.h`) are bit-exact with
## `WorldShape._mix` and `WorldShape._noise` on 10,000 seeded samples each, with 64-bit seeds that
## overflow the multiplies and coordinates on both sides of the origin and the wrap.
func _test_native_world_shape_parity() -> void:
	if EXPECT_NATIVE_ARG in OS.get_cmdline_user_args():
		assert_true(NativeLoaderScript.is_native(WORLD_SHAPE), "NativeWorldShape is registered and current in the native run")
	var rng := RandomNumberGenerator.new()
	rng.seed = 248
	var w := float(TerrainSlice.circumference_chunks()) * 32.0
	var cells := [WorldShape.EROSION_CELLS, WorldShape.RIDGE_CELLS, WorldShape.MASSIF_CELLS, 16, 44, 128, 3, 1]
	var mix_cases: Array = []
	var noise_cases: Array = []
	for i in range(10000):
		var seed_v := (rng.randi() << 32) | rng.randi()   # full 64-bit, negative half the time
		mix_cases.append([seed_v, rng.randi_range(-2000000000, 2000000000), (rng.randi() << 32) | rng.randi(), rng.randi_range(0, 100)])
		noise_cases.append([seed_v, rng.randf_range(-1.5 * w, 1.5 * w), rng.randf_range(-0.5 * w, 0.5 * w), w, cells[i % cells.size()], rng.randi_range(0, 100)])
	assert_native_parity(WORLD_SHAPE, "mix", mix_cases, WorldShape._mix)
	assert_native_parity(WORLD_SHAPE, "noise", noise_cases, WorldShape._noise)

## Phase 299 — `NativeEd25519` against `Ed25519.*_gd`: the RFC 8032 vectors, a long message, edge seeds,
## malformed signatures (a flipped bit, S = L, wrong sizes) and every SHA-512 padding boundary.
func _test_native_ed25519_parity() -> void:
	var Ed25519Script := preload("res://src/networking/ed25519_signature.gd")
	var ed := "NativeEd25519"
	if EXPECT_NATIVE_ARG in OS.get_cmdline_user_args():
		assert_true(NativeLoaderScript.is_native(ed), "NativeEd25519 is registered and current in the native run")
	var seed1 := "9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60".hex_decode()
	var seed2 := "4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb".hex_decode()
	var long_msg := PackedByteArray()
	for i in 300:
		long_msg.append((i * 7 + 3) & 0xff)
	var ff_seed := PackedByteArray()
	ff_seed.resize(32)
	ff_seed.fill(0xff)
	var short_seed := ff_seed.slice(0, 31)
	var empty := PackedByteArray()
	var m72 := PackedByteArray([0x72])
	assert_native_parity(ed, "public_key", [[seed1], [seed2], [ff_seed], [short_seed], [empty]], Ed25519Script.public_key_gd)
	var sign_cases := [[seed1, empty], [seed2, m72], [ff_seed, long_msg], [short_seed, m72]]
	assert_native_parity(ed, "sign", sign_cases, Ed25519Script.sign_gd)
	# RFC 8032 test 1 and 2 signatures, so the native side is checked against the standard too.
	var native: Object = NativeLoaderScript.instance(ed) if NativeLoaderScript.use_native(ed, "sign") else null
	if native != null:
		assert_eq((native.call("sign", seed1, empty) as PackedByteArray).hex_encode().left(16), "e5564300c360ac72", "RFC 8032 test 1 signature")
		assert_eq((native.call("sign", seed2, m72) as PackedByteArray).hex_encode().left(16), "92a009a9f0d4cab8", "RFC 8032 test 2 signature")
	var pk1 := Ed25519Script.public_key_gd(seed1)
	var sig1 := Ed25519Script.sign_gd(seed1, empty)
	var pk3 := Ed25519Script.public_key_gd(ff_seed)
	var sig3 := Ed25519Script.sign_gd(ff_seed, long_msg)
	var flipped := sig1.duplicate()
	flipped[5] ^= 0x04
	var big_l := sig1.slice(0, 32)
	big_l.append_array("edd3f55c1a631258d69cf7a2def9de1400000000000000000000000000000010".hex_decode())
	var bad_point := PackedByteArray()
	bad_point.resize(32)
	bad_point.fill(0xff)
	bad_point[0] = 0x02
	var verify_cases := [
		[pk1, empty, sig1], [pk3, long_msg, sig3], [pk1, m72, sig1], [pk1, empty, flipped],
		[pk1, empty, big_l], [pk1.slice(0, 31), empty, sig1], [pk1, empty, sig1.slice(0, 63)],
		[bad_point, empty, sig1],
	]
	verify_cases.append_array(preload("res://src/tests/suites/registry_signing_tests.gd").weak_point_cases())   # Phase 394
	assert_native_parity(ed, "verify", verify_cases, Ed25519Script.verify_gd)
	var sha_cases: Array = []
	for n in [0, 3, 111, 112, 127, 128, 129, 300]:
		var m := PackedByteArray()
		for i in n:
			m.append((i * 31 + 5) & 0xff)
		sha_cases.append([m])
	assert_native_parity(ed, "sha512", sha_cases, Ed25519Script.sha512_gd)

func _test_native_mode_decision() -> void:
	assert_eq(NativeBuilder.mode_for(true, true), NativeBuilder.MODE_NATIVE, "loaded and registered: native")
	assert_eq(NativeBuilder.mode_for(false, false), NativeBuilder.MODE_FALLBACK, "no extension: GDScript fallback")
	assert_eq(NativeBuilder.mode_for(true, false), NativeBuilder.MODE_FALLBACK, "loaded but the class is missing: fallback")
	assert_eq(NativeBuilder.mode_for(false, true), NativeBuilder.MODE_FALLBACK, "a failed load never reports native")

func _test_native_real_loader() -> void:
	NativeBuilder.reset_for_tests()
	var args := OS.get_cmdline_user_args()
	var mode := NativeBuilder.init()
	assert_eq(NativeBuilder.init(), mode, "the decision is cached")
	if EXPECT_NATIVE_ARG in args:
		assert_eq(mode, NativeBuilder.MODE_NATIVE, "the binary is present: the loader reports native")
		assert_true(ClassDB.class_exists(NativeBuilder.CLASS_NAME), "NativeChunkBuilder is registered")
		assert_eq(NativeBuilder.version(), NativeBuilder.REQUIRED_VERSION, "the native class reports its version")
		var b: RefCounted = ClassDB.instantiate(NativeBuilder.CLASS_NAME)
		assert_eq(b.call("functions") as PackedStringArray, PackedStringArray(["heightmap_for", "build_runs", "build_chunk_arrays", "build_coarse_arrays", "build_smooth_arrays", "heightmap_strip_for", "terrain_weights"]), "Phases 167-169, 190, 240, 241 and 242 port heightmap_for, build_runs, build_chunk_arrays, build_coarse_arrays, build_smooth_arrays, heightmap_strip_for and terrain_weights")
	if EXPECT_FALLBACK_ARG in args:
		assert_eq(mode, NativeBuilder.MODE_FALLBACK, "no binary: the loader reports the GDScript fallback")
		assert_eq(NativeBuilder.version(), -1, "no native version on the fallback")
	var current := not NativeBuilder.forced_fallback() and ClassDB.class_exists(NativeBuilder.CLASS_NAME) \
		and int(ClassDB.instantiate(NativeBuilder.CLASS_NAME).call("version")) >= NativeBuilder.REQUIRED_VERSION
	assert_eq(mode == NativeBuilder.MODE_NATIVE, current, "native exactly when a current class is registered")
	assert_eq(NativeBuilder.use_native("heightmap_for"), mode == NativeBuilder.MODE_NATIVE, "heightmap_for is native exactly when the extension loaded")

func _test_native_routes_only_ported() -> void:
	NativeBuilder.init()
	assert_eq(NativeBuilder.use_native("build_runs"), NativeBuilder.is_native(), "build_runs is native exactly when the extension loaded")
	assert_eq(NativeBuilder.use_native("build_chunk_arrays"), NativeBuilder.is_native(), "build_chunk_arrays is native exactly when the extension loaded")
	assert_false(NativeBuilder.use_native("not_a_function"), "an unknown function is never native")

## The chunk set the native port is held to: equator, ice shelf, pole snow field, both sides of the
## antimeridian blend band, a far-from-origin chunk, and chunks whose cells carry records.
func _native_parity_chunks() -> Array:
	var c := TerrainSlice.circumference_chunks()
	var pole := TerrainSlice.pole_chunks()
	var ice := int(float(pole) * (TerrainSlice.ICE_SHELF_LAT + 1.0) / 90.0)
	return [
		Vector2i(300, 7),                    # equator, away from the spawn plain
		Vector2i(-1234, -90),                # temperate, far
		Vector2i(40, ice),                   # ice shelf
		Vector2i(-40, -ice),                 # ice shelf, south
		Vector2i(7, pole - 3),               # pole snow field
		Vector2i(c / 2 - 1, 11),             # east of the antimeridian: blend band
		Vector2i(-c / 2, 11),                # west of it
		Vector2i(c / 2 - 5, pole - 2),       # blend band at the pole
		Vector2i(0, 0),                      # spawn plain
		Vector2i(2047, -2047),               # far detail-noise cell
	]

func _test_native_heightmap_parity_small_planet() -> void:
	var seed_v := 238
	var noise := FastNoiseLite.new()
	TerrainSlice.configure_noise(noise, seed_v)
	var cases: Array = []
	for pos in [Vector2i(0, 0), Vector2i(2000, 500), Vector2i(-4000, 2500), Vector2i(3000, 4000), Vector2i(8000, 0), Vector2i(9000, 0), Vector2i(10500, 0), Vector2i(31249, 0), Vector2i(-31250, 2000)]:
		cases.append([pos, seed_v, noise])
	ChunkRecordsScript.clear()
	assert_native_parity(CHUNK_BUILDER, "heightmap_for", cases, TerrainSlice.heightmap_for_gd, TerrainSlice.heightmap_for, "heightmap_for, masked small planet")

## Phase 388 — the noise keeps 32 bits of the seed, so a seed at or past 2^31 reads another one than the raw 64-bit number:
## both paths must take the noise's. 100 km out is past the first detail-noise cell, where the seed offsets the noise.
func _test_native_height_parity_large_seed() -> void:
	ChunkRecordsScript.clear()
	for seed_v: int in [1 << 31, 4294967295, 3405691582]:
		var noise := FastNoiseLite.new()
		TerrainSlice.configure_noise(noise, seed_v)
		assert_true(int(noise.seed) != seed_v, "seed %d does not fit the noise's 32 bits" % seed_v)
		var cases: Array = []
		var strips: Array = []
		for pos: Vector2i in [Vector2i(3125, 0), Vector2i(-3125, 40), Vector2i(20, 3125), Vector2i(3125, -3125), Vector2i(3, 5)]:
			cases.append([pos, seed_v, noise])
			strips.append([pos, Vector2i(1, 0), seed_v, noise, 1])
		if assert_native_parity(CHUNK_BUILDER, "heightmap_for", cases, TerrainSlice.heightmap_for_gd, TerrainSlice.heightmap_for, "heightmap_for, seed %d at 100 km" % seed_v) < 0:
			return
		assert_native_parity(CHUNK_BUILDER, "heightmap_strip_for", strips, TerrainSlice.heightmap_strip_for_gd, TerrainSlice.heightmap_strip_for, "heightmap_strip_for, seed %d at 100 km" % seed_v)

## Phase 388 — a world saved before Phase 238 is 40,000 km round, and a process that booted on the fabric's 2,000 km planet
## builds it too: the native config is read per planet size, so ground beyond 1,000 km builds as the reference does.
func _test_native_runs_on_a_pre_238_world() -> void:
	ChunkRecordsScript.clear()
	var booted := VoxelSlice.native_runs_cfg()
	var small := TerrainSlice.circumference_chunks()
	TerrainSlice.adopt_record_circumference({"seed": 777001})
	var big := TerrainSlice.circumference_chunks()
	assert_true(big > small, "a record without a circumference is the older, larger planet")
	assert_eq(int(VoxelSlice.native_runs_cfg()["circumference_chunks"]), big, "the native config follows the loaded world")
	var seed_v := 777001
	var noise := FastNoiseLite.new()
	TerrainSlice.configure_noise(noise, seed_v)
	@warning_ignore("integer_division")
	for chunk: Vector2i in [Vector2i(small / 2 + 500, 7), Vector2i(-small / 2 - 500, -40), Vector2i(small + 3, 12)]:
		var hm := TerrainSlice.heightmap_for(chunk, seed_v, noise)
		assert_true(hm == TerrainSlice.heightmap_for_gd(chunk, seed_v, noise), "%s: the heights match the reference" % chunk)
		var input := _native_runs_input(chunk, seed_v, noise, {}, {}, false)
		var got := VoxelSlice.build_runs(chunk, hm, input)
		assert_true(got.has("runs") and not (got["runs"] as Dictionary).is_empty(), "%s: the chunk builds" % chunk)
		assert_true(got["runs"] == VoxelSlice.build_runs_gd(chunk, hm, input)["runs"], "%s: and its runs match the reference" % chunk)
	TerrainSlice.set_world_circumference(TerrainSlice.fabric_circumference_km(), true)
	assert_eq(TerrainSlice.circumference_chunks(), small, "back on the fabric's planet")
	assert_true(is_same(VoxelSlice.native_runs_cfg(), booted), "which keeps its own config")

func _test_native_heightmap_strip_parity() -> void:
	var seed_v := 777001
	var noise := FastNoiseLite.new()
	TerrainSlice.configure_noise(noise, seed_v)
	var cases: Array = []
	for pos: Vector2i in _native_parity_chunks().slice(0, 4):
		for sz in [-1, 0, 1]:
			for sx in [-1, 0, 1]:
				if sx == 0 and sz == 0:
					continue
				for depth in [1, 2]:
					cases.append([pos, Vector2i(sx, sz), seed_v, noise, depth])
	ChunkRecordsScript.clear()
	assert_native_parity(CHUNK_BUILDER, "heightmap_strip_for", cases, TerrainSlice.heightmap_strip_for_gd, TerrainSlice.heightmap_strip_for, "heightmap_strip_for")

func _test_native_heightmap_parity() -> void:
	var seed_v := 777001
	var noise := FastNoiseLite.new()
	TerrainSlice.configure_noise(noise, seed_v)
	var chunks := _native_parity_chunks()
	var cases: Array = []
	for pos: Vector2i in chunks:
		cases.append([pos, seed_v, noise])
	ChunkRecordsScript.clear()
	if assert_native_parity(CHUNK_BUILDER, "heightmap_for", cases, TerrainSlice.heightmap_for_gd, TerrainSlice.heightmap_for, "heightmap_for, no records") < 0:
		return
	# An edited chunk: records keep their own corner heights, here lifted off the generator's.
	for pos: Vector2i in [chunks[0], chunks[5], chunks[6]]:
		ChunkRecordsScript.set_record(pos, {"b": "TemperateForest", "h": [3.25, 4.5, -2.0, 9.125], "v": TerrainSlice.WORLDGEN_VERSION})
	assert_native_parity(CHUNK_BUILDER, "heightmap_for", cases, TerrainSlice.heightmap_for_gd, TerrainSlice.heightmap_for, "heightmap_for, with records")
	ChunkRecordsScript.clear()
	# Worldgen 9: a highland seed's spawn plain is not 2 m; the native side takes it from the GDScript one.
	var high := 2045165241
	var high_noise := FastNoiseLite.new()
	TerrainSlice.configure_noise(high_noise, high)
	var high_cases: Array = []
	for pos: Vector2i in [Vector2i(0, 0), Vector2i(60, -20), Vector2i(-100, 40)]:   # on the plain, in the ease
		high_cases.append([pos, high, high_noise])
	assert_native_parity(CHUNK_BUILDER, "heightmap_for", high_cases, TerrainSlice.heightmap_for_gd, TerrainSlice.heightmap_for, "heightmap_for, highland spawn plain")

## One build input for `chunk`: the 3x3 ring's heightmaps (the +x column left unknown for the odd
## chunks, so unknown-neighbour reads are covered), their biomes, the seed, edits and a depletion
## record naming real veins found by the first pass.
func _native_runs_input(chunk: Vector2i, seed_v: int, noise: FastNoiseLite, edits: Dictionary, depleted: Dictionary, skip_east: bool) -> Dictionary:
	var neighbours := {}
	var biomes := {}
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var c := Vector2i(chunk.x + dx, chunk.y + dz)
			var key := VoxelSlice._chunk_key(c)
			biomes[key] = TerrainSlice.biome_for_chunk(c, seed_v)
			if (dx != 0 or dz != 0) and not (skip_east and dx == 1):
				neighbours[key] = TerrainSlice.heightmap_for(c, seed_v, noise)
	return {"edits": edits, "neighbour_heightmaps": neighbours, "biomes": biomes, "seed": seed_v, "depleted": depleted}

## The Perf playtest's worker segfault: the native builders index a neighbour map as a whole chunk, and
## `Array::operator[]` past the end hands back a null pointer (no error). A short, empty or non-array neighbour
## must build exactly as if that neighbour were unknown, in `build_runs` and `build_coarse_arrays` alike.
func _test_native_short_neighbour_map() -> void:
	if not NativeLoaderScript.use_native(CHUNK_BUILDER, "build_runs"):
		print("[Native] short neighbour map test skipped: not routed native in this run")
		return
	var seed_v := 777001
	var noise := FastNoiseLite.new()
	TerrainSlice.configure_noise(noise, seed_v)
	ChunkRecordsScript.clear()
	var chunk: Vector2i = _native_parity_chunks()[0]
	var hm := TerrainSlice.heightmap_for(chunk, seed_v, noise)
	var cfg: Dictionary = VoxelSlice.native_runs_cfg()
	var unknown := _native_runs_input(chunk, seed_v, noise, {}, {}, true)
	unknown["pad"] = 2
	var east := VoxelSlice._chunk_key(Vector2i(chunk.x + 1, chunk.y))
	var want: Dictionary = NativeBuilder.builder().call("build_runs", chunk, hm, unknown, cfg)
	var want_coarse: Dictionary = NativeBuilder.builder().call("build_coarse_arrays", chunk, hm, unknown, 2, true, cfg)
	assert_false(want.is_empty(), "the reference build (east neighbour unknown) is not rejected")
	for bad: Variant in [[], [1.0, 2.0, 3.0], "not a map", 7]:
		var input := unknown.duplicate(true)
		(input["neighbour_heightmaps"] as Dictionary)[east] = bad
		var got: Dictionary = NativeBuilder.builder().call("build_runs", chunk, hm, input, cfg)
		assert_true(got == want, "build_runs: an east neighbour of %s builds as an unknown one" % type_string(typeof(bad)) + ("" if not (bad is Array) else " (%d tiles)" % (bad as Array).size()))
		var got_coarse: Dictionary = NativeBuilder.builder().call("build_coarse_arrays", chunk, hm, input, 2, true, cfg)
		assert_true(got_coarse.get("vertices") == want_coarse.get("vertices"), "build_coarse_arrays: and the coarse build too")

## Phase 320 — the Perf playtest's second worker segfault: the native builders read the neighbour maps through
## `Array`'s non-const `operator[]`, which is the engine's WRITE access. On an Array whose storage is shared (a
## `assign` from an Array of the same type shares it until either side writes) each such read copies on write, and workers reading
## the same map raced the copy, freed the buffer under each other and read a null element. The shared config
## Dictionaries (colors, host, styles, bands) raced the same way and gave a run the wrong material. Many workers
## now build one chunk at once from the same maps and config, each map sharing its storage with a copy held here.
func _test_native_shared_maps_on_workers() -> void:
	if not NativeLoaderScript.use_native(CHUNK_BUILDER, "build_runs"):
		print("[Native] shared maps on workers test skipped: not routed native in this run")
		return
	var seed_v := 777002
	var noise := FastNoiseLite.new()
	TerrainSlice.configure_noise(noise, seed_v)
	ChunkRecordsScript.clear()
	var chunk: Vector2i = _native_parity_chunks()[0]
	var hm := TerrainSlice.heightmap_for(chunk, seed_v, noise)
	var cfg: Dictionary = VoxelSlice.native_runs_cfg()
	var input := _native_runs_input(chunk, seed_v, noise, {}, {}, true)
	input["pad"] = 2
	var maps: Dictionary = {}
	var held: Array = []   # the other side of each map's shared storage
	for dz in [-1, 0, 1]:
		for dx in [-1, 0, 1]:
			if dx == 0 and dz == 0:
				continue
			var c := Vector2i(chunk.x + dx, chunk.y + dz)
			var m := TerrainSlice.heightmap_for(c, seed_v, noise)
			held.append(m)
			var shared: Array = []
			shared.assign(m)   # same element type: `assign` shares the storage, `duplicate` copies it
			maps[VoxelSlice._chunk_key(c)] = shared
	input["neighbour_heightmaps"] = maps
	OreField.warm()   # main thread, before any worker, as `VoxelSlice._ready` does in a session
	var want: Dictionary = NativeBuilder.builder().call("build_runs", chunk, hm, input, cfg)
	var want_coarse: Dictionary = NativeBuilder.builder().call("build_coarse_arrays", chunk, hm, input, 2, true, cfg)
	var jobs := 48
	var same: Array = []
	same.resize(jobs)
	var task := WorkerThreadPool.add_group_task(func(i: int) -> void:
		var ok := true
		for _round in 6:
			var got: Dictionary = NativeBuilder.builder().call("build_runs", chunk, hm, input, cfg)
			var got_coarse: Dictionary = NativeBuilder.builder().call("build_coarse_arrays", chunk, hm, input, 2, true, cfg)
			ok = ok and got == want and got_coarse.get("vertices") == want_coarse.get("vertices")
		same[i] = ok, jobs)
	WorkerThreadPool.wait_for_group_task_completion(task)
	assert_false(want.is_empty(), "the reference build is not rejected")
	assert_eq(same.count(true), jobs, "every worker build from the shared maps matches the single-threaded one")
	assert_eq(held.size(), 8, "the held copies stay alive through the builds")

func _native_runs_edits(chunk: Vector2i) -> Dictionary:
	var gx := chunk.x * 64
	var gz := chunk.y * 64
	var edits := {}
	var top := 40.0
	# A carved tunnel, a stacked placed block, a corner tile on the ring, and an unknown op kind.
	edits[VoxelSlice._tile_key(Vector2i(gx + 5, gz + 5))] = [{"op": "remove", "bottom": -3.0, "top": -2.0}]
	edits[VoxelSlice._tile_key(Vector2i(gx + 6, gz + 5))] = [{"op": "add", "bottom": top, "top": top + 0.25, "material": "Ferrite"}, {"op": "remove", "bottom": -90.0, "top": -80.0}]
	edits[VoxelSlice._tile_key(Vector2i(gx - 1, gz - 1))] = [{"op": "remove", "bottom": -10.0, "top": 30.0}, {"op": "bogus", "bottom": 0.0, "top": 1.0}]
	edits[VoxelSlice._tile_key(Vector2i(gx + 64, gz + 10))] = [{"op": "add", "bottom": -96.0, "top": 5.0, "material": "Voidite"}]
	return edits

func _test_native_build_runs_parity() -> void:
	if not NativeLoaderScript.use_native(CHUNK_BUILDER, "build_runs"):
		print("[Native] %s.build_runs parity skipped: not routed native in this run" % CHUNK_BUILDER)
		return
	var seed_v := 777001
	var noise := FastNoiseLite.new()
	TerrainSlice.configure_noise(noise, seed_v)
	ChunkRecordsScript.clear()
	var cases: Array = []
	for chunk: Vector2i in _native_parity_chunks():
		var hm := TerrainSlice.heightmap_for(chunk, seed_v, noise)
		for variant in range(3):
			# 0 plain, 1 edited + one live vein mined out, 2 edited with an unknown east ring
			var edits := {} if variant == 0 else _native_runs_edits(chunk)
			var depleted := {}
			if variant == 1:
				# Mine out every other vein cell the chunk's ring touches, at the top two depth cells.
				var c0 := int(floor(float(chunk.x * 64 - 1 + OreField.CELL_OFFSET_TILES) / OreField.CELL_TILES))
				var z0 := int(floor(float(chunk.y * 64 - 1 + OreField.CELL_OFFSET_TILES) / OreField.CELL_TILES))
				for cx in range(c0, c0 + 6):
					for cz in range(z0, z0 + 6):
						if (cx + cz) % 2 == 0:
							for cy in range(0, 3):
								depleted["%d,%d,%d" % [cx, cy, cz]] = 99
			var input := _native_runs_input(chunk, seed_v, noise, edits, depleted, variant == 2)
			if variant == 1:
				input["pad"] = 2   # Phase 240: the smooth mesher's two-tile ring
			cases.append([chunk, hm, input])
	# Compared as [tile keys in order, result]: a Dictionary's == ignores its order, the build's does not.
	var seen := {"deposits": 0, "topsoil": 0}
	var reference := func(chunk: Vector2i, hm: Array, input: Dictionary) -> Array:
		var want := VoxelSlice.build_runs_gd(chunk, hm, input)
		seen["deposits"] += (want["deposits"] as Array).size()
		for key in (want["runs"] as Dictionary):
			for entry: Dictionary in want["runs"][key]:
				if entry.has("top_color"):
					seen["topsoil"] += 1
		return [(want["runs"] as Dictionary).keys(), want]
	var routed := func(chunk: Vector2i, hm: Array, input: Dictionary) -> Array:
		var got := VoxelSlice.build_runs(chunk, hm, input)
		return [(got["runs"] as Dictionary).keys(), got]
	assert_native_parity(CHUNK_BUILDER, "build_runs", cases, reference, routed, "build_runs, tiles in order, runs and deposits")
	assert_true(int(seen["deposits"]) > 0, "the fixed chunk set holds vein deposits, so the ore path is compared (%d)" % int(seen["deposits"]))
	assert_true(int(seen["topsoil"]) > 0, "the fixed chunk set holds topsoiled runs, so the topsoil path is compared (%d)" % int(seen["topsoil"]))

## Phase 169 — the native greedy mesher gives the same arrays, in the same order, as the reference:
## resolved runs (plain, edited, unknown east ring), a bare natural-column build, absolute and
## chunk-local vertices.
func _test_native_chunk_arrays_parity() -> void:
	if not NativeLoaderScript.use_native(CHUNK_BUILDER, "build_chunk_arrays"):
		print("[Native] %s.build_chunk_arrays parity skipped: not routed native in this run" % CHUNK_BUILDER)
		return
	var seed_v := 777001
	var noise := FastNoiseLite.new()
	TerrainSlice.configure_noise(noise, seed_v)
	ChunkRecordsScript.clear()
	var cases: Array = []
	for chunk: Vector2i in _native_parity_chunks():
		var hm := TerrainSlice.heightmap_for(chunk, seed_v, noise)
		for variant in range(3):
			var edits := {} if variant == 0 else _native_runs_edits(chunk)
			var input := _native_runs_input(chunk, seed_v, noise, edits, {}, variant == 2)
			var resolved := VoxelSlice.build_runs_gd(chunk, hm, input)
			for local in [false, true]:
				cases.append([chunk, hm, resolved, local])
		cases.append([chunk, hm, {"runs": {}}, false])   # a bare build: every column natural off the heightmap
	var seen := {"quads": 0, "deposits": 0}
	var reference := func(chunk: Vector2i, hm: Array, resolved: Dictionary, local: bool) -> Dictionary:
		var want := VoxelMesh.build_chunk_arrays_gd(chunk, hm, resolved, local)
		if not local:
			seen["quads"] += int(want["quad_count"])
			seen["deposits"] += (want["deposit_vertices"] as PackedVector3Array).size()
		return want
	assert_native_parity(CHUNK_BUILDER, "build_chunk_arrays", cases, reference, VoxelSlice.build_chunk_arrays, "build_chunk_arrays")
	assert_true(int(seen["quads"]) > 0, "the fixed chunk set meshes quads (%d)" % int(seen["quads"]))
	assert_true(int(seen["deposits"]) > 0, "the fixed chunk set meshes vein deposit boxes (%d)" % int(seen["deposits"]))

## Phase 190 — the native coarse build gives the same arrays, in the same order, as the reference: both
## coarse levels, absolute and chunk-local vertices, a full biome and map ring and one missing its east column.
func _test_native_coarse_parity() -> void:
	if not NativeLoaderScript.use_native(CHUNK_BUILDER, "build_coarse_arrays"):
		print("[Native] %s.build_coarse_arrays parity skipped: not routed native in this run" % CHUNK_BUILDER)
		return
	var seed_v := 777001
	var noise := FastNoiseLite.new()
	TerrainSlice.configure_noise(noise, seed_v)
	ChunkRecordsScript.clear()
	var cases: Array = []
	var topsoil := 0
	for chunk: Vector2i in _native_parity_chunks():
		var hm := TerrainSlice.heightmap_for(chunk, seed_v, noise)
		for variant in range(2):
			var input := _native_runs_input(chunk, seed_v, noise, {}, {}, false)
			if variant == 1:
				for dz in range(-1, 2):   # a ring chunk with no biome or map: the blend reads its own, no edge cap
					(input["biomes"] as Dictionary).erase(VoxelSlice._chunk_key(chunk + Vector2i(1, dz)))
					(input["neighbour_heightmaps"] as Dictionary).erase(VoxelSlice._chunk_key(chunk + Vector2i(1, dz)))
			for step: int in VoxelCoarse.STEPS:
				var cols := VoxelCoarse.coarse_columns(chunk, hm, input, step)
				for i in (cols["tops"] as PackedFloat64Array).size():
					if cols["top_colors"][i] != cols["colors"][i]:
						topsoil += 1
				for local in [false, true]:
					cases.append([chunk, hm, input, step, local])
	var seen := {"quads": 0}
	var reference := func(chunk: Vector2i, hm: Array, input: Dictionary, step: int, local: bool) -> Dictionary:
		var want := VoxelCoarse.build_coarse_arrays_gd(chunk, hm, input, step, local)
		seen["quads"] += int(want["quad_count"])
		return want
	assert_native_parity(CHUNK_BUILDER, "build_coarse_arrays", cases, reference, VoxelCoarse.build_coarse_arrays, "build_coarse_arrays")
	assert_true(int(seen["quads"]) > 0, "the fixed chunk set meshes coarse quads (%d)" % int(seen["quads"]))
	assert_true(topsoil > 0, "the fixed chunk set holds topsoiled cells, so the topsoil path is compared (%d)" % topsoil)
	var bad := NativeBuilder.builder().call("build_coarse_arrays", Vector2i(1, 1), [1.0, 2.0], {}, 2, true, VoxelSlice.native_runs_cfg()) as Dictionary
	assert_true(bad.is_empty(), "a malformed heightmap is rejected by the native coarse build")

## A malformed resolve table is rejected by the native mesher (empty result); `VoxelMesh` then runs
## the GDScript reference rather than hand back a result without arrays.
func _test_native_chunk_arrays_rejection_falls_back() -> void:
	NativeBuilder.init()
	if not NativeBuilder.is_native():
		print("[Native] build_chunk_arrays fallback skipped: no native extension in this run")
		return
	var chunk := Vector2i(300, 7)
	var hm: Array = []
	hm.resize(4096)
	hm.fill(3.0)
	# A string "bottom" is unreadable to the native port but still a number to the reference (float("0")).
	var col := [{"bottom": "-96.0", "top": 3.0, "color": Color.RED}]
	var bad := {"runs": {VoxelSlice._tile_key(Vector2i(300 * 64, 7 * 64)): col}}
	var direct := NativeBuilder.builder().call("build_chunk_arrays", chunk, hm, bad, false, VoxelMesh.native_arrays_cfg()) as Dictionary
	assert_true(direct.is_empty(), "the native mesher rejects the malformed table")
	var got := VoxelSlice.build_chunk_arrays(chunk, hm, bad)
	assert_true(got.has("vertices"), "a rejected native build still returns arrays")
	assert_true(got == VoxelMesh.build_chunk_arrays_gd(chunk, hm, bad), "the fallback produced the reference result")

## #452 — a native `build_runs` that rejects its input returns an empty Dictionary; `VoxelSlice.build_runs`
## falls back to the GDScript reference instead of handing the caller a result without `runs`.
func _test_native_build_runs_rejection_falls_back() -> void:
	NativeBuilder.init()
	if not NativeBuilder.is_native():
		print("[Native] build_runs fallback skipped: no native extension in this run")
		return
	var seed_v := 777001
	var noise := FastNoiseLite.new()
	TerrainSlice.configure_noise(noise, seed_v)
	ChunkRecordsScript.clear()
	var chunk := Vector2i(300, 7)
	var hm := TerrainSlice.heightmap_for(chunk, seed_v, noise)
	var input := _native_runs_input(chunk, seed_v, noise, {}, {}, false)
	var good := VoxelSlice.native_runs_cfg()
	var bad := good.duplicate()
	bad["vein_cell"] = Callable()   # the native side fails its vein-callable check
	var memo_key := "build_runs:%d" % TerrainSlice.circumference_chunks()
	NativeLoaderScript._memo[memo_key] = bad
	var got := VoxelSlice.build_runs(chunk, hm, input)
	NativeLoaderScript._memo[memo_key] = good
	var want := VoxelSlice.build_runs_gd(chunk, hm, input)
	assert_true(got.has("runs"), "a rejected native build still returns runs")
	assert_true(got["runs"] == want["runs"], "the fallback runs are the GDScript reference")

## #452 — the cfg snapshot is filled under a lock: workers that reach it before `_ready` warmed it all
## get the one snapshot instead of racing to build their own.
func _test_native_runs_cfg_single_fill() -> void:
	var saved := VoxelSlice.native_runs_cfg()
	NativeBuilder.forget_memo("build_runs")
	var threads: Array[Thread] = []
	for i in range(4):
		var t := Thread.new()
		t.start(VoxelSlice.native_runs_cfg)
		threads.append(t)
	var results: Array = []
	for t in threads:
		results.append(t.wait_to_finish())
	for cfg in results:
		assert_true(is_same(cfg, results[0]), "every worker gets the same cfg snapshot")
	assert_false((results[0] as Dictionary).is_empty(), "the snapshot is filled")
	assert_true(results[0] == saved, "a refill equals the warmed snapshot")
	assert_true(is_same(VoxelSlice.native_runs_cfg(), results[0]), "later calls get that same snapshot")

## `add_span` merges runs sorted by bottom; with the sort on `bottom` alone a tie fell to the
## (unstable) sort's whim. Two runs that share a bottom now resolve the same whatever their order.
func _test_native_run_ops_order() -> void:
	var a := VoxelRuns.apply_run_ops([], [{"op": "add", "bottom": 1.0, "top": 2.0, "material": "Ferrite"}, {"op": "add", "bottom": 1.0, "top": 1.5, "material": "Soil"}])
	var b := VoxelRuns.apply_run_ops([], [{"op": "add", "bottom": 1.0, "top": 1.5, "material": "Soil"}, {"op": "add", "bottom": 1.0, "top": 2.0, "material": "Ferrite"}])
	assert_true(a == b, "equal-bottom runs resolve to the same list in either insertion order")

func _test_native_files_present() -> void:
	assert_true(FileAccess.file_exists(NativeBuilder.EXTENSION_PATH), "the .gdextension file is committed")
	var cfg := ConfigFile.new()
	assert_eq(cfg.load(NativeBuilder.EXTENSION_PATH), OK, "the .gdextension parses")
	assert_eq(cfg.get_value("configuration", "entry_symbol", ""), "nihon_native_init", "entry symbol")
	# `macos.release` is only declared: no CI job or release builds it since PR #977.
	for key in ["linux.release.x86_64", "windows.release.x86_64", "macos.release"]:
		assert_true(cfg.has_section_key("libraries", key), "a %s library is declared" % key)

func _test_native_speed_gate_wired() -> void:
	assert_eq(NativeBuilder.NO_NATIVE_ARG, "--no-native", "the fallback switch the speed gate passes")
	assert_true(FileAccess.file_exists("res://tools/check_stream_rate.py") or not FileAccess.file_exists("res://.github/workflows/perf.yml"), "the stream-rate gate script is in the tree")
	var live := _workflow_live("perf.yml")
	if live.is_empty():
		return   # an export does not carry .github
	# The rate comparison is a timing gate: perf.yml (main, nightly, `perf` PRs), not the PR path.
	assert_true(live.contains("--playtest-bot --no-native"), "the perf workflow runs the playtest bot on the GDScript fallback")
	assert_true(live.contains("check_stream_rate.py playtest/report.json playtest/report-gdscript.json"), "the perf workflow checks the native rate against the fallback's")
	assert_true(live.contains("fallback_status"), "the perf workflow reads the fallback run's exit status")
	var ci := _workflow_live("ci.yml")
	assert_true(ci.contains("--no-native"), "CI still plays the fallback on every PR")
	assert_true(ci.contains("fallback_status"), "CI reads the fallback run's exit status")
	assert_true(ci.contains("--playtest-timing-report-only"), "CI's playtest reports the timing verdicts instead of gating them")
	assert_true(live.contains("check_playtest_budget.py /tmp/pt-extra"), "the perf workflow gates the 3-run budget median")
	assert_false(ci.contains("check_playtest_budget.py /tmp"), "the 3-run budget median is perf.yml's, not the PR path's")

## A workflow file with its comment lines dropped; empty when the tree has no .github (an export).
func _workflow_live(file_name: String) -> String:
	var f := FileAccess.open("res://.github/workflows/" + file_name, FileAccess.READ)
	if f == null:
		return ""
	var live := ""
	for line in f.get_as_text().split("\n"):
		if not line.strip_edges().begins_with("#"):
			live += line + "\n"
	return live

func _test_native_build_breakdown() -> void:
	var PB := preload("res://src/tests/playtest_bot.gd")
	var low := PB.build_breakdown({ "heightmap": 2000, "seam": 1000, "runs": 3000, "arrays": 4000 }, 2, 5)
	assert_eq(int(low["window_radius"]), 5, "window radius recorded")
	assert_true(absf(float(low["total_ms"]) - 5.0) < 0.0001, "10 ms over 2 chunks is 5 ms per chunk")
	assert_true(absf(float(low["heightmap_share"]) - 0.2) < 0.0001, "heightmap is 20%")
	assert_eq(low["decision"], "no_shader", "under half: no shader")
	var high := PB.build_breakdown({ "heightmap": 7000, "seam": 1000, "runs": 1000, "arrays": 1000 }, 1, 5)
	assert_eq(high["decision"], "compute_shader", "over half: a shader is justified")
	var empty := PB.build_breakdown({ "heightmap": 0 }, 0, 0)
	assert_eq(empty["decision"], "no_shader", "no time measured: no shader")

func _test_native_release_workflow() -> void:
	var f := FileAccess.open("res://.github/workflows/release.yml", FileAccess.READ)
	if f == null:
		return   # an export does not carry .github; the suite runs from the project tree
	var text := f.get_as_text()
	assert_true(text.contains('tags: ["v*"]'), "the release workflow triggers on v* tags")
	for p in ["linux", "windows"]:
		assert_true(text.contains("name: " + p), "the release builds the %s binary" % p)
	assert_true(text.contains("gh release create"), "the release workflow creates the GitHub Release")
	# Phase 255 — a dry run (manual, or a PR touching the workflow) that never publishes, and the bot on the export.
	assert_true(text.contains("workflow_dispatch:") and text.contains("pull_request:"), "the release workflow has a dry run")
	# Only the publish job writes, and only on a pushed v* tag; pull requests run with a read-only token.
	var top := text.substr(0, text.find("\njobs:"))
	assert_true(top.contains("permissions:\n  contents: read"), "the workflow's token is read-only by default")
	var pub_at := text.find("\n  publish:")
	assert_true(pub_at >= 0, "a separate publish job creates the release")
	var pub := text.substr(pub_at)
	assert_true(pub.contains("if: github.event_name == 'push' && startsWith(github.ref, 'refs/tags/v')"), "only a pushed v* tag publishes")
	assert_true(pub.contains("contents: write") and pub.contains("gh release create"), "the publish job alone has write access")
	assert_eq(text.count("contents: write"), 1, "no other job asks for write access")
	assert_true(pub.contains("tools/check_changelog.sh --notes"), "the notes use the changelog check's heading rule")
	# A wrong tag fails in the version job, before the native matrix.
	assert_true(text.contains("needs: version") and text.contains("tools/check_changelog.sh --print-version"), "the tag check runs first, through the changelog script")
	# The dry run runs on PRs touching what a release depends on.
	for path in ["project.godot", "CHANGELOG.md", "tools/check_changelog.sh", "tools/run_export_playtest.sh", "src/tests/playtest_bot.gd", "native/**"]:
		assert_true(text.contains("      - " + path + "\n"), "a PR touching %s runs the dry run" % path)
	assert_true(text.contains("--export-release \"Linux Playtest\""), "the dry run exports the Linux preset with the playtest tag")
	assert_true(text.contains("tools/run_export_playtest.sh build/playtest/nihon.x86_64 create,walk,mine"), "and plays create, walk and mine on it")

## Phase 253 — the gate-health script and its scheduled workflow exist, and the flake rule is written down.
func _test_gate_health_wired() -> void:
	var wf := FileAccess.open("res://.github/workflows/gate-health.yml", FileAccess.READ)
	if wf == null:
		return   # an export does not carry .github
	var text := wf.get_as_text()
	assert_true(text.contains("schedule:") and text.contains("tools/check_gate_health.sh"), "a scheduled workflow runs the gate-health script")
	assert_true(FileAccess.file_exists("res://tools/check_gate_health.sh"), "tools/check_gate_health.sh exists")
	# Phase 393 — CI proves the gates' own scripts, a lost runner cancels no release build, and main always plays the clan loop.
	var ci := _workflow_live("ci.yml")
	for check in ["check_gate_health.sh --self-test", "check_followups.sh --self-test", "check_playtest_budget.py --self-test", "check_budget_history.js"]:
		assert_true(ci.contains("tools/" + check), "CI runs tools/%s" % check)
	assert_false(_workflow_live("release.yml").contains("fail-fast: true"), "no release matrix cancels its other legs")
	var perf := _workflow_live("perf.yml")
	assert_true(perf.contains("!cancelled() && needs.scope.outputs.clan != 'false'") and perf.contains("- \"docs/perf/**\""), "the clan loop runs by scope, the budgets run their gates")
	var dev := FileAccess.get_file_as_string("res://docs/DEVELOPMENT.md")
	assert_true(dev.contains("fails three times on `main`"), "docs/DEVELOPMENT.md states the flake rule")

## Phase 248 — a CI job exports a release build with the release library and plays the `flight` step on it,
## report only, and the baseline doc carries a release column.
func _test_native_release_flight_wired() -> void:
	var live := _workflow_live("perf.yml")
	if live.is_empty():
		return   # an export does not carry .github; the suite runs from the project tree
	var at := live.find("  release-flight:")
	assert_true(at >= 0, "the perf workflow has the release-flight job")
	var job := live.substr(at)
	assert_true(job.contains("--export-release \"Linux Playtest\""), "the job exports the Linux Playtest preset as a release build")
	assert_true(job.contains("libnihon_native.linux.template_release.x86_64.so"), "the export carries the release library")
	assert_true(job.contains("tools/run_export_playtest.sh --report-only build/release/nihon.x86_64 flight"), "the job plays only the flight step, report only")
	var runner := FileAccess.get_file_as_string("res://tools/run_export_playtest.sh")
	assert_true(runner.contains("--playtest-bot --playtest-no-budget --playtest-only"), "the shared runner plays the bot with no frame budget")
	assert_true(runner.contains("chunk builder: native"), "the shared runner checks the release library loaded")
	assert_true(job.contains("tools/flight_report.py build/release/playtest/report.json"), "the job writes the flight numbers to the summary")
	assert_true(FileAccess.file_exists("res://tools/flight_report.py"), "the flight report script is in the tree")
	var presets := ConfigFile.new()
	assert_eq(presets.load("res://export_presets.cfg"), OK, "export_presets.cfg parses")
	var tagged: Array = []
	for section in presets.get_sections():
		if presets.has_section_key(section, "name") and str(presets.get_value(section, "custom_features", "")).split(",").has("playtest"):
			tagged.append(str(presets.get_value(section, "name")))
	assert_eq(tagged, ["Linux Playtest"], "only the Linux Playtest preset carries the playtest feature")
	assert_true(BootWiringScript.playtest_allowed(true, false), "a debug build runs the bot")
	assert_true(BootWiringScript.playtest_allowed(false, true), "a playtest-tagged release build runs the bot")
	assert_false(BootWiringScript.playtest_allowed(false, false), "a shipped release build ignores --playtest-bot")
	var md := FileAccess.get_file_as_string("res://docs/perf/playtest-baseline.md")
	assert_true(md.contains("Release export (template_release)"), "playtest-baseline.md has a release column")

## Phase 398 — the recorded reason there is no arm64 parity job (native/README.md) holds while no arm64 library is listed.
func _test_native_no_fused_math() -> void:
	var build := FileAccess.get_file_as_string("res://native/SConstruct")
	assert_true(build.contains("-ffp-contract=off"), "multiply-adds are not fused, so the last bit matches GDScript")
	var cfg := ConfigFile.new()
	assert_eq(cfg.load("res://native/nihon_native.gdextension"), OK, "the extension file reads")
	var ci := FileAccess.get_file_as_string("res://.github/workflows/ci.yml")
	var mac_runner := RegEx.create_from_string("(?m)^[^#\\n]*\\bmacos-")
	var release := FileAccess.get_file_as_string("res://.github/workflows/release.yml")
	for key in cfg.get_section_keys("libraries"):
		# A key that names no x86 covers arm64 too. The one exception: the macOS keys, while no workflow builds macOS.
		if key.contains("x86") or (key.begins_with("macos") and mac_runner.search(ci) == null and mac_runner.search(release) == null):
			continue
		assert_true(has_parity_job(ci, key.get_slice(".", 0)), "%s has a parity job" % key)
	assert_true(has_parity_job(ci.replace("ubuntu-latest", "ubuntu-24.04-arm"), "linux"), "the x86 parity job, moved to an arm runner, is what the guard looks for")
	var job := "jobs:\n  parity:\n    runs-on: %s\n    steps:\n      - run: |\n          godot --headless -- --run-tests%s\n  other:\n    runs-on: ubuntu-latest\n"
	assert_true(has_parity_job(job % ["ubuntu-24.04-arm", " --expect-native"], "linux"), "the whole suite with the native builder is parity")
	assert_true(has_parity_job(job % ["ubuntu-24.04-arm", " --expect-native --test-filter=native:"], "linux"), "and so are its native tests alone")
	assert_true(has_parity_job(job % ["windows-11-arm", " --expect-native"], "windows"), "on the library's own platform")
	assert_true(has_parity_job(job % ["macos-15", " --expect-native"], "macos"), "macOS runners are arm")
	assert_false(has_parity_job(job % ["ubuntu-24.04-arm", " --expect-native"], "windows"), "a Linux job proves nothing of the Windows library")
	assert_false(has_parity_job(job % ["ubuntu-24.04-arm", " --expect-native --test-filter=worldgen"], "linux"), "other tests are not parity")
	assert_false(has_parity_job(job % ["ubuntu-24.04-arm", ""], "linux"), "without --expect-native the run may use the GDScript builder")
	assert_false(has_parity_job(job % ["ubuntu-latest   # ubuntu-24.04-arm", " --expect-native"], "linux"), "a comment names no runner")
	assert_false(has_parity_job(job.replace("runs-on: ubuntu-latest", "runs-on: ubuntu-24.04-arm") % ["ubuntu-latest", " --expect-native"], "linux"),
		"the runner and the tests have to be the same job's")

## True when a job of the workflow text `yaml` runs on an arm64 runner of `platform` (`runs-on` or a matrix value) and
## there runs the suite's `native:` tests, or the whole suite, with the native builder required.
static func has_parity_job(yaml: String, platform: String) -> bool:
	var runner: String = { "linux": "\\bubuntu-[0-9.]+-arm\\b", "windows": "\\bwindows-[0-9]+-arm\\b", "macos": "\\bmacos-" }.get(platform, "")
	if runner == "":
		return false
	var code := RegEx.create_from_string("(?m)(^|[ \\t])#.*$").sub(yaml, "", true)
	var starts := RegEx.create_from_string("(?m)^  [A-Za-z0-9_-]+:[ \\t]*$").search_all(code)
	for i in starts.size():
		var end: int = starts[i + 1].get_start() if i + 1 < starts.size() else code.length()
		var body := code.substr(starts[i].get_start(), end - starts[i].get_start())
		if RegEx.create_from_string(runner).search(body) == null:
			continue
		for line in body.replace("\\\n", " ").split("\n"):
			if line.contains("--run-tests") and line.contains("--expect-native") \
					and (not line.contains("--test-filter") or RegEx.create_from_string("--test-filter=.?native:").search(line) != null):
				return true
	return false
