extends Node
## Persistence slice — JSON save/load via FileAccess.
##
## Two save shapes live here (Phase 33):
##
##   • **Server records** — the authoritative save lifecycle. `server_save_dir`
##     holds ONE world record (chunk manifests, stations, creature state, the
##     local player id) plus ONE record per player (position, HP, inventory with
##     per-instance durability, technology). Records are keyed by the
##     server-issued `player_id`, never by `peer_id`. Writes go through a temp
##     file + rename so a kill during a save cannot leave a truncated record.
##   • **Legacy slot files** — `user://saves/slot_NN.json`, the single-file path
##     the boot sample, the client-side sample, and the older tests use. Kept
##     working unchanged.
##
## **Durability limit of the atomic write (see `_write_json`):** temp-file +
## rename is atomic against the PROCESS dying (a kill or SIGTERM mid-save leaves
## either the old record or the new one, never a truncated file), but it is NOT
## atomic against the MACHINE losing power — the file is never `fsync`ed, so the
## rename (or the data behind it) can still be missing after a hard power loss.
## Godot exposes no fsync (`FileAccess.flush()` is a userspace buffer flush), so
## that half is a documented limit, not a guarantee.
##
## Every path and interval comes from the fabric `PersistenceSystem`
## (GameData.WORLD_SYSTEMS) rather than a bare GDScript literal; the values below
## are only the fallbacks used when the fabric has no entry.
##
## Plug contract (GameBus signals consumed / emitted):
##   IN  : save_requested(slot, data)
##         load_requested(slot)
##   OUT : save_completed(slot)
##         load_completed(slot, data)
##         load_failed(slot, reason)
##         world_saved()                  — authoritative world record written
##         world_save_failed(reason)
##         player_saved(player_id)
##
## Public API:
##   save(slot: int, data: Dictionary) -> Error
##   load_slot(slot: int)              -> Dictionary  (empty dict on failure)
##   save_world(data: Dictionary, incremental := false) -> Error
##   load_world_record()               -> Dictionary  (global record, no chunks — Phase 52)
##   load_world()                      -> Dictionary  (record + every region's chunks; eager)
##   load_region_chunks(regions)       -> Dictionary  (the streaming read)
##   has_world()                       -> bool
##   save_player(player_id, data)      -> Error
##   load_player(player_id)            -> Dictionary
##   list_player_records()             -> Array       (player ids on disk)
##   write_job(job)                    -> int         (thread-safe batch write)
##   world_path() / player_path(id) / slot_path(slot) -> String
##   sanitize_player_id(player_id)     -> String      (pure, path-safe)
##   autosave_due(elapsed, interval)   -> bool  (static, pure)
##   resolved_autosave_interval(value) -> float (static, pure)
##   poll_due(elapsed, interval)       -> bool  (static, pure, general cadence)
##   resolved_shutdown_poll_interval(v)-> float (static, pure)
##   merge_creature_states(base, inc)  -> Array (static, pure)
const Diag := preload("res://src/core/diag.gd")
const RegionStore := preload("res://src/persistence/region_store.gd")
const SaveTxn := preload("res://src/persistence/save_txn.gd")

const SAVE_DIR  := "user://saves/"
const SAVE_EXT  := ".json"

## Fabric-derived save layout (see _load_config). The defaults mirror
## `fabric/gameplay/persistence.js`.
const DEFAULT_SERVER_SAVE_DIR := "user://saves/server/"
const DEFAULT_WORLD_FILE      := "world.json"
const DEFAULT_PLAYER_PREFIX   := "player_"
const DEFAULT_AUTOSAVE_SECS   := 300.0
## Cadence of the shutdown-request poll. It is deliberately INDEPENDENT of (and
## far shorter than) the autosave interval: the poll is how a restart request is
## noticed, so tying it to a 300 s autosave meant a restart was answered up to
## five minutes late, and an orchestrator that sigkills after a short grace
## period killed the server before it saved.
const DEFAULT_SHUTDOWN_POLL_SECS := 5.0
const DEFAULT_SHUTDOWN_PATH   := "user://shutdown_requested"

## The world record's format version. Phase 41 bumped it to 2: a chunk manifest's
## edits changed from a bare absolute quantised height per tile to typed run edits
## (see VoxelSlice's class docstring), and the record now carries the world `seed`
## that the terrain is regenerated from. The version is a MARKER, not a gate: the
## load path is tolerant of both shapes (VoxelSlice.apply_edits migrates a legacy
## scalar against the tile's natural run), so a version-1 record loads with every
## edit intact and is re-saved as version 2. Phase 204 bumped it to 3: the record carries
## `clans`, and a record without them (version 2 or older) has its settlements migrated to
## clans on load (`ClanSlice.migrate_settlements`), then is re-saved as version 3. Phase 205 bumped it to 4:
## the record carries `structures` (the structure index; a record without it has none, so every block placed
## before it is unowned), and a saved settlement's hearth station is removed on load and owed back to its
## founder as a Hearth item. Phase 208 bumped it to 5: the record carries `chests` (chests and doors), and a
## record without them has each migrated settlement's stockpile turned into a clan chest at its hearth. Phase 226
## bumped it to 6: the record carries `roster` (each account's characters) and `local_character`, and a record
## without them has every player id adopted as an account whose first character is itself. Phase 364 bumped it to 7:
## each roster account may carry `profiles` (client profile id → character id) and the record a `world_id` (the id a
## listen host signs its progress deltas with); a record without them maps profiles on first use and mints the id.
const WORLD_FORMAT_VERSION := 7
## Where the region files live, relative to `server_save_dir`.
const REGIONS_SUBDIR := "regions/"
## The version a record written before Phase 41 has: identifiable by the absence
## of a `version` key.
const LEGACY_WORLD_FORMAT_VERSION := 1

## Phase 71 — the generator version a world record was written against. Phase 117: a record from
## before the stamp existed has none (-1), not version 0 — it is not a mismatch to report.
static func worldgen_version_of(record: Dictionary) -> int:
	return int(record.get("worldgenVersion", -1))

## The stamp a save of `loaded` (the record read at boot, empty for a new world) must write:
## a new world or a pre-stamp record takes the running version; a stamped one keeps its ORIGINAL
## stamp so the mismatch stays visible until a new world is created.
static func worldgen_stamp_for_save(loaded: Dictionary, running: int) -> int:
	var recorded := worldgen_version_of(loaded)
	return running if loaded.is_empty() or recorded < 0 else recorded

## One warning when `record` was written by another generator than `running`. Returns whether
## it mismatched (the caller surfaces it). An empty record is a new world and a pre-stamp record
## has no version to compare: neither mismatches.
static func check_worldgen_version(record: Dictionary, running: int) -> bool:
	var recorded := worldgen_version_of(record)
	if record.is_empty() or recorded < 0 or recorded == running:
		return false
	Diag.warn("PersistenceSlice: world record was generated by worldgen version %d, running version %d — its saved edits may not match the terrain" % [recorded, running])
	return true

## Phase 106 — the fabric-parameter fingerprint a world record was written against; a record from
## before it existed has none (-1).
static func worldgen_fingerprint_of(record: Dictionary) -> int:
	return int(record.get("worldgenFingerprint", -1))

## The fingerprint a save of `loaded` must write: a new world or an unstamped older record takes
## the running one (stamped, not reported); a stamped record keeps its original. The caller (Phase 138)
## refreshes the stamp to the running value once the mismatch notice was given.
static func fingerprint_stamp_for_save(loaded: Dictionary, running: int) -> int:
	var recorded := worldgen_fingerprint_of(loaded)
	return running if loaded.is_empty() or recorded < 0 else recorded

## Most fingerprints a world record remembers.
const MAX_FINGERPRINT_HISTORY := 16

## The fingerprint history a save of `loaded` writes, oldest first: the loaded history (malformed entries
## dropped), then the loaded stamp and `stamp` when each differs from the last entry, keeping the newest
## MAX_FINGERPRINT_HISTORY. Refreshing the stamp after a notice no longer forgets what the world was
## generated with, so a later revert or change can be traced.
static func fingerprint_history(loaded: Dictionary, stamp: int) -> Array:
	var out: Array = []
	var raw: Variant = loaded.get("worldgenFingerprintHistory", [])
	if raw is Array:
		for v in raw:
			if (v is int or v is float) and int(v) >= 0 and (out.is_empty() or int(out.back()) != int(v)):
				out.append(int(v))
	for fp in [worldgen_fingerprint_of(loaded), stamp]:
		if fp >= 0 and (out.is_empty() or int(out.back()) != fp):
			out.append(fp)
	return out.slice(maxi(0, out.size() - MAX_FINGERPRINT_HISTORY))

## One warning when `record` carries a fingerprint other than `running`. An empty record or one
## without a fingerprint never mismatches. Returns whether it did.
static func check_worldgen_fingerprint(record: Dictionary, running: int) -> bool:
	var recorded := worldgen_fingerprint_of(record)
	if record.is_empty() or recorded < 0 or recorded == running:
		return false
	Diag.warn("PersistenceSlice: world record was generated with worldgen fingerprint %d, running %d — the fabric's world or biome parameters changed since it was saved" % [recorded, running])
	return true

var server_save_dir: String = DEFAULT_SERVER_SAVE_DIR:
	set(value):
		server_save_dir = value
		_sync_region_store()
var world_file: String = DEFAULT_WORLD_FILE
var player_prefix: String = DEFAULT_PLAYER_PREFIX
var autosave_interval: float = DEFAULT_AUTOSAVE_SECS
var shutdown_poll_interval: float = DEFAULT_SHUTDOWN_POLL_SECS
var shutdown_request_path: String = DEFAULT_SHUTDOWN_PATH
var atomic_writes: bool = true:
	set(value):
		atomic_writes = value
		_sync_region_store()
## Phase 52 — the voxel edits live in region files beside the world record
## (`<server_save_dir>regions/r.<rx>.<rz>.json`); `world.json` carries no chunks. Updated in place by
## the `server_save_dir` / `atomic_writes` setters (never replaced), so every holder follows them.
var region_store: RegionStore = RegionStore.new(DEFAULT_SERVER_SAVE_DIR + REGIONS_SUBDIR)

func _ready() -> void:
	_load_config()
	DirAccess.make_dir_recursive_absolute(SAVE_DIR)
	DirAccess.make_dir_recursive_absolute(server_save_dir)
	GameBus.save_requested.connect(_on_save_requested)
	GameBus.load_requested.connect(_on_load_requested)

## Read the save lifecycle configuration from the fabric. Missing entries fall
## back to the constants above so a slice built before GameData loads (or a
## headless test) still works.
func _load_config() -> void:
	var res: Resource = GameData.WORLD_SYSTEMS.get("PersistenceSystem", null)
	if res == null:
		return
	server_save_dir     = str(res.get("serverSaveDir"))
	world_file          = str(res.get("worldFileName"))
	player_prefix       = str(res.get("playerFilePrefix"))
	autosave_interval   = float(res.get("autosaveIntervalSeconds"))
	shutdown_poll_interval = float(res.get("shutdownPollSeconds"))
	shutdown_request_path = str(res.get("shutdownRequestPath"))
	atomic_writes       = bool(res.get("atomicWrites"))
	if server_save_dir.is_empty():
		server_save_dir = DEFAULT_SERVER_SAVE_DIR
	if world_file.is_empty():
		world_file = DEFAULT_WORLD_FILE
	if player_prefix.is_empty():
		player_prefix = DEFAULT_PLAYER_PREFIX
	# An interval of 0 (or a negative) does NOT mean "never autosave": a headless
	# server has no other save hook (Godot 4.7 delivers nothing for SIGTERM), so
	# honouring it would silently drop the only bound on how much world state a
	# hard kill can lose. Fall back like the string fields above instead.
	autosave_interval = resolved_autosave_interval(autosave_interval)
	# Same treatment for the shutdown poll: 0 (or a negative) would silently mean
	# "never notice a shutdown request", which is the same class of bug as the
	# autosave one above, so it falls back to the default cadence.
	shutdown_poll_interval = resolved_shutdown_poll_interval(shutdown_poll_interval)
	_sync_region_store()

## Point the (single) region store at the current directory and write mode. Updated in place, never
## replaced, so the `RegionStreamer` and every other holder keep a store that follows the setters.
func _sync_region_store() -> void:
	region_store.set_dir(server_save_dir + REGIONS_SUBDIR)
	region_store.atomic_writes = atomic_writes
	region_store.outer_journal = journal_path()
	_recover_mutex.lock()
	_recovered_dir = ""
	_recover_mutex.unlock()

## Phase 121 — undo an interrupted save and delete stray `.tmp` / `.bak` files, once per save directory
## (the first read of a world). The journal and the world record live in `server_save_dir`.
var _recovered_dir: String = ""
## Held for the whole recovery, flag included: a save worker and a main-thread load both call it, and
## the second must wait for the first to finish, not race it and delete the staged files of a save.
var _recover_mutex := Mutex.new()

func recover_interrupted_save() -> int:
	_recover_mutex.lock()
	if _recovered_dir == server_save_dir:
		_recover_mutex.unlock()
		return 0
	_recovered_dir = server_save_dir
	# The region store commits through its own journal (chunk-record writes); undo that one first.
	var touched := SaveTxn.recover(region_store.journal_path(), [], [journal_path()])
	touched += SaveTxn.recover(players_journal_path(), [], [journal_path(), region_store.journal_path()])   # Phase 336
	touched += SaveTxn.recover(journal_path(), [server_save_dir, region_store.dir], [region_store.journal_path(), players_journal_path()])
	_recover_mutex.unlock()
	return touched

func journal_path() -> String:
	return server_save_dir + "save.journal"

## Phase 336 — the journal of a write that must land on several player records together (a friendship's two sides).
func players_journal_path() -> String:
	return server_save_dir + "players.journal"

## Phase 383 — true once `world.json` was found on disk but could not be read. The boot refuses such a world, and until
## a read succeeds no world save, and no save job, writes anything: the bytes on disk may be all that is left of it.
var world_unreadable := false

## Read the world record for `load_world_record` and the save's own check: {} when there is no file, and
## `world_unreadable` set when there is one that is not a non-empty JSON object (a real record is never empty).
func _read_world() -> Dictionary:
	world_unreadable = false
	if not FileAccess.file_exists(world_path()):
		return {}
	var world := _read_json(world_path())
	world_unreadable = world.is_empty()
	if world_unreadable:
		Diag.error("PersistenceSlice: %s exists but cannot be read — it is left as it is and nothing is saved over it" % world_path())
	return world

## Phase 121 — test hook, see `SaveTxn`; also handed to the region store. Unset in production.
var fault: Callable = Callable():
	set(value):
		fault = value
		region_store.fault = value

# ---------------------------------------------------------------------------
# Legacy slot path
# ---------------------------------------------------------------------------

## Serialize data to the slot file.
func save(slot: int, data: Dictionary) -> Error:
	var path := slot_path(slot)
	var err := _write_json(path, data)
	if err == OK:
		GameBus.save_completed.emit(slot)
	return err

## Deserialize and return the slot data, or an empty dict on failure.
## Emits load_completed on success and load_failed on any failure.
func load_slot(slot: int) -> Dictionary:
	var path := slot_path(slot)
	if not FileAccess.file_exists(path):
		var reason := "slot %d not found at %s" % [slot, path]
		Diag.warn("PersistenceSlice: " + reason)
		GameBus.load_failed.emit(slot, reason)
		return {}
	var data := _read_json(path)
	if data.is_empty():
		var reason := "slot %d contains invalid JSON" % slot
		Diag.error("PersistenceSlice: " + reason)
		GameBus.load_failed.emit(slot, reason)
		return {}
	GameBus.load_completed.emit(slot, data)
	return data

# ---------------------------------------------------------------------------
# Authoritative server records (Phase 33)
# ---------------------------------------------------------------------------

## Write the authoritative world record. When `incremental` is set, the record on
## disk is read first and only the chunk manifests carried in `data` are merged
## in (`_merge_world`), so an autosave re-serializes the dirty chunks instead of
## every loaded chunk. The first save of a fresh world is always full.
func save_world(data: Dictionary, incremental: bool = false) -> Error:
	var err := _write_world_payload(data, incremental)
	if err == OK:
		GameBus.world_saved.emit()
	else:
		GameBus.world_save_failed.emit(error_string(err))
	return err

## Serialize and write one pre-collected save job, on the CALLER's thread. The job
## is plain data — { "world": Dictionary, "incremental": bool, "players":
## { player_id: Dictionary } } — collected on the main thread because that is the
## half which reads slice state. Everything here is JSON encode + FileAccess, with
## no bus signals and no node access, so it is safe to run on a worker thread (see
## game_root's save thread, which is the whole point: serializing a full record
## inline stalls the frame that triggered the autosave). Returns OK, or the first
## Error encountered — the caller reports it, because a worker cannot emit.
func write_job(job: Dictionary) -> int:
	var first_error: int = OK
	region_store.last_failed_chunk_keys = []
	var players: Dictionary = job["players"] if job.get("players", null) is Dictionary else {}
	var gen: int = int(job["gen"]) if job.has("gen") else next_player_gen()
	var landed: Dictionary = {}
	var world: Variant = job.get("world", {})
	if world is Dictionary and not (world as Dictionary).is_empty():
		# Phase 61 — a failed world write does not stop the player records from being saved.
		# Phase 386 — the players go in the world's own transaction, so an item that moved between a pack and a chest
		# (or two packs) is on one side only, whenever the process dies.
		first_error = _write_world_payload(world, bool(job.get("incremental", false)), players, gen, landed)
		if world_unreadable:
			return first_error   # Phase 383: nor may players from a world that never loaded overwrite the real ones
	for player_id in players:
		var data: Variant = players[player_id]
		if not (data is Dictionary) or landed.has(player_id):
			continue
		var err := _write_player(str(player_id), data, gen)
		if err != OK:
			region_store.last_failed_chunk_keys = []
			if first_error == OK:
				first_error = err
	return first_error

## Phase 386 — the order of player writes. A save job is collected on the main thread and written later by a worker,
## while a disconnect writes its player at once: each takes a generation when its data is READ, and a write older than
## the one on disk is dropped, so the job's older copy never lands over the disconnect's. The lock is held over check
## and write (and over a transaction that moves player files, whose rename gap would read as "no record").
var _player_lock := Mutex.new()
var _player_gen := 0
var _player_written: Dictionary = {}   # player_id -> generation of the write that landed last

func next_player_gen() -> int:
	_player_lock.lock()
	_player_gen += 1
	var gen := _player_gen
	_player_lock.unlock()
	return gen

## No save job is in flight, so no older write can arrive: drop the table (one entry per player ever seen otherwise).
func forget_player_gens() -> void:
	_player_lock.lock()
	_player_written.clear()
	_player_lock.unlock()

## #1020 — the records of players who left just after a hand-over, while the whole save that puts both sides on disk is
## still owed (`PersistenceWiring.save_departing`): player id -> { data, gen }. Writing one alone would keep the goods on
## one side of a crash, so it waits here, on the main thread only: `load_player` answers from it, and the next save job
## carries it. Any newer write of the same player replaces it.
var _held: Dictionary = {}

## False when `player_id` is not canonical (nothing is held, as `save_player` writes nothing).
func hold_player(player_id: String, data: Dictionary) -> bool:
	if player_id.is_empty() or sanitize_player_id(player_id) != player_id:
		return false
	_held[player_id] = { "data": data, "gen": next_player_gen() }
	return true

## The waiting records, for a save job's `players`: player id -> record.
func held_players() -> Dictionary:
	var out := {}
	for pid: String in _held:
		out[pid] = _held[pid]["data"]
	return out

## The save job collected at generation `gen` landed: what was held before it is on disk.
func settle_held(gen: int) -> void:
	for pid: String in _held.keys():
		if int(_held[pid]["gen"]) < gen:
			_held.erase(pid)

## The save the records waited for failed: each is written alone, as a departure without a hand-over is. Better a copy of
## the leaving player than none.
func write_held() -> void:
	var waiting := held_players()
	for pid: String in waiting:
		save_player(pid, waiting[pid])

## Whether `player_id` has a record, on disk or waiting for it.
func has_player_record(player_id: String) -> bool:
	return _held.has(player_id) or FileAccess.file_exists(player_path(player_id))

## Write one record unless a newer one is on disk already (OK then: the newer one is the saved state).
func _write_player(player_id: String, data: Dictionary, gen: int) -> Error:
	_player_lock.lock()
	var err := OK
	if int(_player_written.get(player_id, 0)) <= gen:
		err = _write_json(player_path(player_id), data)
		if err == OK:
			_player_written[player_id] = gen
	_player_lock.unlock()
	return err

## Stage every record of a save job into its transaction's `ops` (call with `_player_lock` held). A record that cannot
## be staged is left out, for the caller to write, and report, alone; one with a newer copy on disk is settled already.
func _stage_players(players: Dictionary, gen: int, ops: Array, landed: Dictionary) -> void:
	for pid in players:
		if not (players[pid] is Dictionary):
			continue
		if int(_player_written.get(str(pid), 0)) > gen:
			landed[pid] = true
			continue
		var path := player_path(str(pid))
		DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		if SaveTxn.write_tmp(path + SaveTxn.TMP_EXT, JSON.stringify(players[pid], "\t"), fault) == OK:
			ops.append({ "path": path, "tmp": path + SaveTxn.TMP_EXT, "kind": "player" })
			landed[pid] = true

## The chunk keys of the regions the last world write could not save (empty when every region
## landed, or when the failure was in the global record or a player file). Read it only after
## the write has finished; the save worker is joined first. Also empty when a region failure
## was joined by a record/player failure: the record is stale against every chunk, so all stay.
func failed_chunk_keys() -> Array:
	return region_store.last_failed_chunk_keys.duplicate()

## The world-record half of a save, without the bus signals: read the existing
## record and merge an incremental payload into it, then write. Split out of
## save_world() so write_job() can run it on a worker.
## `players` (a save job's, read at generation `gen`) are staged into the same transaction; `landed` returns those that
## need no further write.
func _write_world_payload(data: Dictionary, incremental: bool, players: Dictionary = {}, gen: int = 0, landed: Dictionary = {}) -> Error:
	# Phase 121 — a save is one transaction. Every region file and `world.json` is staged as a
	# `.tmp` sibling; the regions are made live first and `world.json` last, and only when every
	# region staged and renamed. A failed region leaves the PREVIOUS `world.json` (its chunks stay
	# dirty and are retried), and a failed rename rolls the whole save back, so a crash or an error
	# at any step leaves the old world or the new one (`SaveTxn`).
	var payload := data.duplicate()
	var chunks: Variant = payload.get("chunks", null)
	payload.erase("chunks")
	var has_chunks: bool = chunks is Dictionary and not (chunks as Dictionary).is_empty()
	if not atomic_writes:
		return _write_world_payload_in_place(payload, chunks if has_chunks else {}, incremental)
	recover_interrupted_save()
	# Phase 383 — before any region is staged: an unreadable record is never replaced, by a merge or by a full save.
	var existing := load_world_record() if incremental else _read_world()
	if world_unreadable:
		region_store.last_failed_chunk_keys = []   # nothing was written: every chunk stays dirty
		return ERR_FILE_CORRUPT
	# Phase 61 — one unwritable region does not stop the rest of the regions from being staged;
	# the first error is returned once everything that could be saved has been.
	var staged := { "err": OK, "ops": [] }
	if has_chunks:
		staged = region_store.stage_chunks(chunks, true, true)
	else:
		region_store.end_all_failure_streaks()
	var region_err: Error = staged["err"]
	var ops: Array = staged["ops"]
	var escalated: bool = region_err != OK and region_store.has_exhausted_region()
	if escalated:
		# A region that keeps failing must not freeze the world record forever: write it with the regions
		# that did stage; the failed chunks stay dirty and the error is still reported.
		Diag.error("PersistenceSlice: a region failed %d saves in a row — saving the world record without it" % RegionStore.MAX_REGION_FAILURES)
	elif region_err != OK:
		# World record untouched: commit the regions that staged, report the failure.
		if not ops.is_empty():
			var partial := SaveTxn.commit(ops, journal_path(), fault, [region_store.journal_path(), players_journal_path()])
			if partial != OK:
				region_store.last_failed_chunk_keys = []
		return region_err
	if incremental and not existing.is_empty():
		payload = _merge_world(existing, payload)
	var world_tmp := world_path() + SaveTxn.TMP_EXT
	var stage_err := _stage_json(world_tmp, payload, "world_tmp")
	if stage_err != OK:
		SaveTxn.discard(ops)
		region_store.last_failed_chunk_keys = []
		return stage_err
	_player_lock.lock()
	_stage_players(players, gen, ops, landed)
	ops.append({ "path": world_path(), "tmp": world_tmp, "kind": "world" })
	var commit_err := SaveTxn.commit(ops, journal_path(), fault, [region_store.journal_path(), players_journal_path()]) as Error
	if commit_err == OK:
		for pid in landed:
			_player_written[str(pid)] = maxi(gen, int(_player_written.get(str(pid), 0)))
	_player_lock.unlock()
	if commit_err != OK:
		landed.clear()   # rolled back: the caller writes the players alone
		region_store.last_failed_chunk_keys = []   # rolled back: every chunk of this save stays dirty
		return commit_err
	return region_err if escalated else OK

## The `atomic_writes = false` path: regions first, the world record second, each written in place.
func _write_world_payload_in_place(payload: Dictionary, chunks: Variant, incremental: bool) -> Error:
	recover_interrupted_save()
	var existing := load_world_record() if incremental else _read_world()
	if world_unreadable:
		region_store.last_failed_chunk_keys = []
		return ERR_FILE_CORRUPT
	var first_error: Error = OK
	if chunks is Dictionary and not (chunks as Dictionary).is_empty():
		first_error = region_store.write_chunks(chunks)
	if first_error != OK:
		return first_error
	if incremental and not existing.is_empty():
		payload = _merge_world(existing, payload)
	var world_err := _write_json(world_path(), payload)
	if world_err != OK:
		region_store.last_failed_chunk_keys = []
	return world_err

## Write `data` to `path` (a staging `.tmp`) without renaming. `step` names the fault-injection point.
func _stage_json(path: String, data: Dictionary, step: String) -> Error:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if fault.is_valid() and bool(fault.call(step)):
		return ERR_CANT_CREATE
	return SaveTxn.write_tmp(path, JSON.stringify(data, "\t"), fault) as Error

## The GLOBAL world record on disk (seed, stations, creatures, local player id), or an
## empty dict when there is none / it is unreadable (`world_unreadable` tells the two apart,
## Phase 383). A missing record is NOT an error — the server boots a fresh world. It carries NO chunks: a Phase 51 monolithic record is
## split into region files here, on first read (`_migrate_monolith`), so the record a
## caller sees is always the Phase 52 shape. Voxel edits come from `load_region_chunks`.
func load_world_record() -> Dictionary:
	recover_interrupted_save()
	return _migrate_monolith(_read_world())

## The whole world: the global record with every region's chunks folded back into its
## `chunks` key. EAGER — it reads every region file — so the running server never calls
## it (it streams regions instead); it is the compatibility read for tools and tests.
func load_world() -> Dictionary:
	var world := load_world_record()
	if world.is_empty() and region_store.list_regions().is_empty():
		return {}
	var chunks := {}
	for region in region_store.list_regions():
		chunks.merge(region_store.load_region(region))
	world["chunks"] = chunks
	return world

## The chunk entries of the regions in `regions` (Vector2i coordinates), merged into one
## manifest. Missing regions contribute nothing. This is the streaming read.
func load_region_chunks(regions: Array) -> Dictionary:
	var out := {}
	for region in regions:
		out.merge(region_store.load_region(region))
	return out

## Phase 52 — split a monolithic Phase 51 record's `chunks` into region files and rewrite
## the record without them. Regions are written before the record is rewritten, and a
## second run folds over what the first left, so a crash mid-migration is resumable. A
## record with no (or empty) `chunks` is returned unchanged.
func _migrate_monolith(world: Dictionary) -> Dictionary:
	if not world.has("chunks"):
		return world
	var chunks: Variant = world["chunks"]
	var slim := world.duplicate()
	slim.erase("chunks")
	if chunks is Dictionary and not (chunks as Dictionary).is_empty():
		var err := region_store.migrate_manifest(chunks)
		if err != OK:
			Diag.error("PersistenceSlice: migrating the monolithic world record into regions failed — %s" % error_string(err))
			return world
		Diag.warn("PersistenceSlice: migrated %d chunk(s) from the monolithic world record into region files" % (chunks as Dictionary).size())
	_write_json(world_path(), slim)   # a failed rewrite is retried by the next read; migrate_manifest never overwrites a chunk a region already holds
	return slim

func has_world() -> bool:
	return FileAccess.file_exists(world_path())

## Write one player record, keyed by the server-issued player_id. The id is a
## trusted server-minted value; a NON-canonical one (anything sanitize_player_id
## would change) is refused rather than written to a path derived from it.
func save_player(player_id: String, data: Dictionary) -> Error:
	if player_id.is_empty() or sanitize_player_id(player_id) != player_id:
		Diag.error("PersistenceSlice: refusing to save a player record with a non-canonical id '%s'" % player_id)
		return ERR_INVALID_PARAMETER
	var err := _write_player(player_id, data, next_player_gen())
	if err == OK:
		_held.erase(player_id)
		GameBus.player_saved.emit(player_id)
	return err

## Phase 336 — write several player records as one transaction (`SaveTxn`): every file lands, or none changes. A
## friendship is written on both characters this way, so a failed second write (or a crash between the two) never
## leaves one character listing a friend who does not list them back. `fault` steps: "journal", "backup",
## "player_rename". Returns OK or the first error, with every record as it was.
func save_players_together(records: Dictionary) -> Error:
	_player_lock.lock()
	var err := _save_players_together(records)
	if err == OK:
		var gen := next_player_gen()
		for pid in records:
			_player_written[str(pid)] = gen
	_player_lock.unlock()
	if err == OK:
		for pid in records:
			_held.erase(str(pid))
			GameBus.player_saved.emit(str(pid))
	return err

func _save_players_together(records: Dictionary) -> Error:
	# A journal left by an earlier write whose rollback did not finish: settle it first, so its `.bak` (the only old
	# copy) is restored rather than overwritten by this commit's backup step.
	if SaveTxn.in_flight(players_journal_path()):
		SaveTxn.recover(players_journal_path(), [], [journal_path(), region_store.journal_path()])
		if SaveTxn.in_flight(players_journal_path()):
			return ERR_BUSY
	var ops: Array = []
	for pid in records:
		var player_id := str(pid)
		var data: Variant = records[pid]
		if player_id.is_empty() or sanitize_player_id(player_id) != player_id or not (data is Dictionary):
			SaveTxn.discard(ops)
			return ERR_INVALID_PARAMETER
		var path := player_path(player_id)
		DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		var tmp := path + SaveTxn.TMP_EXT
		var werr := SaveTxn.write_tmp(tmp, JSON.stringify(data, "\t"), fault) as Error
		if werr != OK:
			SaveTxn.discard(ops)
			return werr
		ops.append({ "path": path, "tmp": tmp, "kind": "player" })
	var err := SaveTxn.commit(ops, players_journal_path(), fault, [journal_path(), region_store.journal_path()])
	if err != OK:
		SaveTxn.discard(ops)   # nothing retries a friend write: a deferred commit's staged files go now
	return err as Error

## One player record from disk (or the newer one still waiting for it), or an empty dict when absent. A non-canonical id
## is refused: `player_path` sanitizes, so reading with one would silently read a
## DIFFERENT record (the sanitized id's) rather than the one asked for.
func load_player(player_id: String) -> Dictionary:
	if player_id.is_empty() or sanitize_player_id(player_id) != player_id:
		Diag.warn("PersistenceSlice: refusing to load a non-canonical player id '%s'" % player_id)
		return {}
	if _held.has(player_id):
		return (_held[player_id]["data"] as Dictionary).duplicate(true)
	var path := player_path(player_id)
	_player_lock.lock()   # Phase 386: a save worker's commit moves the file aside for a moment
	var data := _read_json(path) if FileAccess.file_exists(path) else {}
	_player_lock.unlock()
	return data

## Phase 226 — remove a deleted character's record from disk. A non-canonical id is refused, as for a save.
func delete_player(player_id: String) -> Error:
	if player_id.is_empty() or sanitize_player_id(player_id) != player_id:
		return ERR_INVALID_PARAMETER
	_held.erase(player_id)
	var path := player_path(player_id)
	_player_lock.lock()
	_player_written[player_id] = next_player_gen()   # Phase 386: a save job collected before this must not bring it back
	var err := DirAccess.remove_absolute(ProjectSettings.globalize_path(path)) if FileAccess.file_exists(path) else OK
	_player_lock.unlock()
	return err

## Every player id with a record on disk. Derived from the file names, so a
## record written by a previous process is found on the next boot.
func list_player_records() -> Array:
	var out: Array = []
	var dir := DirAccess.open(server_save_dir)
	if dir == null:
		return out
	for file_name in dir.get_files():
		if not file_name.begins_with(player_prefix) or not file_name.ends_with(SAVE_EXT):
			continue
		var pid := file_name.substr(player_prefix.length())
		pid = pid.substr(0, pid.length() - SAVE_EXT.length())
		if not pid.is_empty():
			out.append(pid)
	for held: String in _held:
		if not held in out:
			out.append(held)
	out.sort()
	return out

# ---------------------------------------------------------------------------
# Paths
# ---------------------------------------------------------------------------

func slot_path(slot: int) -> String:
	return SAVE_DIR + "slot_%02d" % slot + SAVE_EXT

func world_path() -> String:
	return server_save_dir + world_file

## The record path for a player id. The id is SANITIZED first (see
## sanitize_player_id): `player_path()` is the one place an id reaches the
## filesystem, and `player_id` is a wire-supplied bearer token, so interpolating it
## raw let an id like `../../world` (or one with a `/`, a NUL, or a Windows
## separator) name a file outside `server_save_dir`.
func player_path(player_id: String) -> String:
	return server_save_dir + player_prefix + sanitize_player_id(player_id) + SAVE_EXT

## A filesystem-safe form of a player id: every character outside [A-Za-z0-9_-] is
## dropped. A server-minted id is already canonical, so this is the identity for
## every legitimate id and neutralises anything else; `save_player`/`load_player`
## refuse a non-canonical id outright, so the sanitizer never silently renames a
## writable record. Pure.
static func sanitize_player_id(player_id: String) -> String:
	var out := ""
	for i in player_id.length():
		var c := player_id[i]
		var allowed := (c >= "a" and c <= "z") or (c >= "A" and c <= "Z") \
			or (c >= "0" and c <= "9") or c == "_" or c == "-"
		if allowed:
			out += c
	return out

## True when an autosave is due: `elapsed` seconds have accumulated since the
## last save and `interval` is a positive cadence. Pure.
static func autosave_due(elapsed: float, interval: float) -> bool:
	return poll_due(elapsed, interval)

## True when a cadence with `interval` seconds has elapsed. The shared rule for
## every periodic poll on the authoritative save lifecycle (the autosave itself
## and the shutdown-request poll), so both answer the same way to a 0 or negative
## interval and there is one place to change the semantics. Pure.
static func poll_due(elapsed: float, interval: float) -> bool:
	return interval > 0.0 and elapsed >= interval

## The autosave cadence to actually use: a non-positive configured value falls back
## to DEFAULT_AUTOSAVE_SECS rather than disabling the autosave. Pure, so the rule is
## testable without mutating the fabric (the runtime path and the tests share it).
static func resolved_autosave_interval(configured: float) -> float:
	if configured <= 0.0:
		return DEFAULT_AUTOSAVE_SECS
	return configured

## The shutdown-poll cadence to actually use. A non-positive configured value must
## not mean "never notice a restart request", so it falls back to
## DEFAULT_SHUTDOWN_POLL_SECS exactly as the autosave interval does. Pure.
static func resolved_shutdown_poll_interval(configured: float) -> float:
	if configured <= 0.0:
		return DEFAULT_SHUTDOWN_POLL_SECS
	return configured

## The chunk manifests an INCREMENTAL save should carry: only the dirty keys, so
## an autosave re-serializes the chunks that changed instead of all ~49 loaded
## ones. Pure, so the runtime path and the tests share one implementation.
##
## A dirty key with NO manifest entry is carried as an EMPTY edit set, not skipped.
## A chunk's entry disappears the moment its last edit does — `_append_edit` ERASES
## a tile's op list when it compacts back to the column's natural self (the player
## mined a block and put it back), and the chunk goes with it — while dirty tracking
## is per CHUNK and is reset only by the save that consumed it. So "this chunk has no
## edits at all any more" is a STATE an incremental save must be able to express:
## `_merge_world` folds the payload over the record on disk, so a chunk the payload
## merely omits keeps the edits the earlier (full) save wrote, and a reload
## resurrects terrain the player has already put back. The empty entry is that
## statement; `_merge_world` reads it as a deletion.
static func dirty_chunk_subset(manifest: Dictionary, dirty_keys: Array) -> Dictionary:
	var out := {}
	for key in dirty_keys:
		var k := str(key)
		out[k] = manifest[k] if manifest.has(k) else { "edits": {} }
	return out

## Whether a host world snapshot may carry the PEER'S OWN record — inventory,
## technology, position, HP. True only on the join/reconnect snapshot and only
## once the host has resolved the peer's identity.
##
## The record is a durability artifact, not a live feed: `record_position()` is
## only called for the local player and for a remote peer's last-known position,
## and `record_hp()` for the local player alone (a remote peer's HP is
## client-declared and is not persisted — see PlayerRegistry.record_hp), so a
## remote peer's recorded state is whatever was on disk. Snapshot
## contents are applied by the client as authoritative, so carrying the record on
## every AOI re-scope (which a moving client triggers repeatedly) would teleport
## the client back to its last-saved position and roll its inventory and
## technology back to that instant. Pure, so the rule is testable on its own.
static func snapshot_carries_own_record(is_handshake_snapshot: bool, player_id: String) -> bool:
	return is_handshake_snapshot and not player_id.is_empty()

## True when a chunk manifest entry states that the chunk has NO edits at all — the
## deletion marker an incremental payload carries for a chunk whose edits compacted
## away (see `dirty_chunk_subset`). The `edits` key must be PRESENT and an empty
## Dictionary: an entry of a shape this version does not understand is folded in
## rather than read as a deletion, the same "never default an unknown shape" policy
## `_normalise_ops` applies to an op it cannot read.
static func is_empty_edit_set(entry: Variant) -> bool:
	return RegionStore.is_empty_edit_set(entry)

# ---------------------------------------------------------------------------
# Private
# ---------------------------------------------------------------------------

## Merge an incremental world payload into the record already on disk: the
## chunk manifests in `inc` are folded over `base`'s, the creature list is folded
## per instance_id (see merge_creature_states), and every other field (stations,
## the local player id, the timestamp) is replaced by the newer payload, since
## those are already small and fully re-serialized every save.
##
## An incoming chunk entry that is an EMPTY edit set DELETES the chunk's key rather
## than folding in — the payload's way of saying the chunk has no edits at all any
## more, which the record on disk cannot otherwise be told (see
## `dirty_chunk_subset`).
func _merge_world(base: Dictionary, inc: Dictionary) -> Dictionary:
	var merged := base.duplicate(true)
	for key in inc:
		if key == "chunks":
			var chunks: Dictionary = merged.get("chunks", {})
			var fresh: Variant = inc["chunks"]
			if fresh is Dictionary:
				for ckey in fresh:
					var entry: Variant = fresh[ckey]
					if is_empty_edit_set(entry):
						chunks.erase(ckey)
						continue
					chunks[ckey] = entry
			merged["chunks"] = chunks
			continue
		if key == "creatures":
			merged["creatures"] = merge_creature_states(merged.get("creatures", []), inc["creatures"])
			continue
		merged[key] = inc[key]
	return merged

## Fold an incremental creature list over the recorded one, keyed on instance_id.
## Pure.
##
## Replacing the list wholesale is wrong for an incremental save: that payload
## carries only the population the process currently holds (the streamed chunks),
## so overwriting would DROP the death state of every creature in a chunk that is
## not in the view window — walk away from a corpse, save, walk back and the
## creature respawns alive, with the recorded death gone. Entries the payload
## carries win; entries it does not are retained, in the base's order.
static func merge_creature_states(base: Variant, inc: Variant) -> Array:
	var by_id: Dictionary = {}
	var order: Array = []
	for source in [base, inc]:
		if not (source is Array):
			continue
		for entry in source:
			if not (entry is Dictionary):
				continue
			var iid := str((entry as Dictionary).get("instance_id", ""))
			if not by_id.has(iid):
				order.append(iid)
			by_id[iid] = entry
	var out: Array = []
	for iid in order:
		out.append(by_id[iid])
	return out

## Serialize `data` to `path`. When atomic_writes is set the payload is written
## to `<path>.tmp` and renamed over the target, so a SIGTERM mid-write leaves
## either the old record or the new one — never a truncated file.
##
## The limit of that guarantee: there is no fsync. The rename is atomic with
## respect to a dying PROCESS (kill -TERM, a crash, a power-cut of the process),
## but neither the temp file's contents nor the rename itself are flushed to the
## platter, so a MACHINE power loss can still leave the previous record — or, on a
## filesystem that reorders metadata, a record whose data blocks were never
## written. Godot 4.7 exposes no fsync (`FileAccess.flush()` only flushes the
## userspace buffer; there is no `fsync`/`fdatasync` binding), so this is a
## documented limit rather than something to fix here: the atomic write bounds
## loss to "the last save", not to "a torn file".
func _write_json(path: String, data: Dictionary) -> Error:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var text := JSON.stringify(data, "\t")
	# Phase 383 — the rename happens only once every byte is in the temporary file.
	return (SaveTxn.replace_text(path, text, fault) if atomic_writes else SaveTxn.write_bytes(path, text.to_utf8_buffer(), fault)) as Error

func _read_json(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		Diag.error("PersistenceSlice: cannot open %s for read — %s" % [path, error_string(FileAccess.get_open_error())])
		return {}
	var text := file.get_as_text()
	file.close()
	var data = JSON.parse_string(text)
	if data == null or not data is Dictionary:
		Diag.error("PersistenceSlice: %s contains invalid JSON" % path)
		return {}
	return data

func _on_save_requested(slot: int, data: Dictionary) -> void:
	save(slot, data)

func _on_load_requested(slot: int) -> void:
	load_slot(slot)
