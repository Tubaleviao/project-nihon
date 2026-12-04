extends RefCounted
## Phase 244 — the playtest bot's `revisit` step: the flight loop flown twice over the same ground, with the
## memory chunk cache dropped between the passes. The first pass builds and writes the disk cache, the second
## decodes from it (after one unmeasured warm-up flight), so its worker ms per local chunk crossing is at most MAX_SHARE (0.75) of the first's.
## Report-only under the GDScript builder (CI's `--no-native` run builds too slowly for a timing gate).

const NativeBuilder := preload("res://src/terrain/native_builder.gd")
const TickProbe := preload("res://src/core/tick_probe.gd")
## CI runners spread worker time by about 15%: 0.5 failed a run at 4.4 ms against 8.1 (a ratio of 0.54), 0.65 one at 12.0 against 18.4 (0.652).
const MAX_SHARE := 0.75
## Pull requests pass this to the bot: verdicts that are a machine-speed number (this step's worker share, the
## flight step's coverage) are reported, not gated. perf.yml gates them on main, nightly and `perf` PRs.
const TIMING_REPORT_ONLY_ARG := "--playtest-timing-report-only"

static func timing_report_only() -> bool:
	return TIMING_REPORT_ONLY_ARG in OS.get_cmdline_user_args()

## `bot` is the PlaytestBot; returns the step's `[ok, note]`.
static func run(bot: Node) -> Array:
	var cm = bot._root._chunk_manager
	var disk = cm._m1.disk_cache
	if disk == null:
		return [true, "the disk cache is off in this boot (report only)"]
	var home: Dictionary = bot._root._player.get_world_pos()
	var home_chunk: Vector2i = home["chunk"]
	var home_local: Vector3 = home["local"]
	var was_flying: bool = bot._root._player.flying
	var speed: float = bot._root._player.admin_speed_factor
	bot._step_restore = bot._restore_flight.bind(speed, was_flying, TickProbe.enabled)
	GameBus.admin_moves_synced.emit(speed, true)
	disk.clear()   # the first pass must build (the bot's own cache folder, never the player's)
	cm.chunk_cache().clear()
	var first: Dictionary = await bot._fly_east(home_chunk, home_local)
	var settled: bool = await bot._return_home(home_chunk, home_local)
	disk.flush()
	# A pass builds each chunk at the levels of detail its timing happens to pass through, so a second flight
	# can ask for a level the first never built. This warm-up flight (not measured) fills those in.
	cm.chunk_cache().clear()
	await bot._fly_east(home_chunk, home_local)
	settled = await bot._return_home(home_chunk, home_local) and settled
	disk.flush()
	cm.chunk_cache().clear()   # a revisit from disk, not from the memory cache
	var disk0: int = cm._m1.disk_attaches
	var usec0: int = cm._m1.disk_usec
	var second: Dictionary = await bot._fly_east(home_chunk, home_local)
	bot._step_restore.call()
	settled = await bot._return_home(home_chunk, home_local) and settled
	var a := float(first["worker_ms_per_crossing"])
	var b := float(second["worker_ms_per_crossing"])
	var from_disk: int = cm._m1.disk_attaches - disk0
	var note := "worker %.1f ms per crossing the first pass (%d crossings, %d attached), %.1f ms the second (%d crossings, %d attached, %d from disk, %.0f ms decoding)" % [a, first["crossings"], first["attached"], b, second["crossings"], second["attached"], from_disk, float(cm._m1.disk_usec - usec0) / 1000.0]
	if not settled:
		return [false, note + "; the start chunk never rebuilt"]
	if NativeBuilder.mode() != NativeBuilder.MODE_NATIVE:
		return [true, note + " (report only: %s builder)" % NativeBuilder.mode()]
	if timing_report_only():
		# A pull request run: the disk cache must still have served the second pass; only the worker share is report-only.
		return [from_disk > 0, note + " (worker share report only: timing gates run in perf.yml)"]
	return [from_disk > 0 and b <= a * MAX_SHARE, note]
