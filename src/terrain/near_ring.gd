extends RefCounted
## Phase 189 — pay the main thread only for the ground a body reaches.
##
## After Phase 187 the build threads keep up at 90 m/s, but each attached chunk cost the main thread
## about 17–30 ms, and most of it went on ground no one touches: the collision body of a chunk four rings
## out (~9 ms) and the creatures and trees of a chunk the player is gone from a second later (4.5–12 ms).
##
## * Collision: a landing build attaches its collision only near a body (`bodies`): within Chebyshev
##   `COLLISION_RADIUS` of the local body (only its own chunk while it flies fast) and `NEAR_RADIUS` of each
##   peer window's centre. The others keep their worker-made shape parked on the voxel slice, and `tick`
##   attaches it when the chunk enters a ring: the chunk under the local body at once, the rest under the
##   pump budget. A process that draws nothing (the dedicated server) attaches everywhere, as before.
## * Contents: while the local player is moving fast (`ChunkManager.is_moving_fast`), a built chunk beyond
##   its near ring and outside every peer's window keeps its creatures and trees unspawned. They spawn
##   when it enters the ring or the player slows, nearest first under the pump budget. Spawning is a pure
##   function of (seed, chunk), so the same ids land at the same places, later.
## * Level of detail (Phase 190): a chunk a body reaches (`detail_bodies`: Chebyshev `REACH_RADIUS` of the
##   walking local body, `NEAR_RADIUS` of a peer) is built at full detail; the rest of the window is built
##   coarse (`VoxelCoarse`): 32×32 cells within `COARSE_RADIUS` of the local body, 16×16 beyond. A coarse
##   chunk is upgraded (a full build dispatched) when it enters the detail ring, and a full chunk is never
##   downgraded in place: it is built coarse again only after it streams out and back. A fast flyer reaches
##   no detail ring: it stands on its chunk's conservative coarse collision (attached by the collision ring
##   above), and the ground it reaches is upgraded once it slows. A chunk with an edit is always full, and
##   a process that draws nothing builds full everywhere.
##
## `cm` is the owning ChunkManager (it holds this as `_near`).
const TerrainSlice := preload("res://src/terrain/terrain_slice.gd")
const SeamWrap := preload("res://src/terrain/seam_wrap.gd")
const VoxelCoarse := preload("res://src/terrain/voxel_coarse.gd")

## A body reaches the chunk it stands in and the eight around it.
const NEAR_RADIUS := 1
## A walking local body keeps full detail two rings out (at least 64 m, past the 60 m aim, build and chop
## reach).
const REACH_RADIUS := 2
## Phase 193 — and collision one ring out: the chunk it stands in and the eight around it, at least 32 m past
## its own chunk's edge, so a walk never leaves collided ground before the next ring lands (the chunk it steps
## into attaches at once). The aim ray reads the voxel columns (`VoxelRay`), so nothing needs the ring two
## out, which cost a walk ~3 ms a frame for Jolt to take 16 more chunks' trimeshes after the spawn.
const COLLISION_RADIUS := 1
## Phase 190 — coarse chunks within this Chebyshev distance of the local body use the finer coarse level.
const COARSE_RADIUS := 2

var cm: Node
## False: collision and contents on every attach, as in Phase 187 (`ChunkManager.set_near_ring_enabled`).
var enabled := true
## Built chunks whose contents wait for a body: "cx,cz" -> chunk.
var _waiting: Dictionary = {}
## Phase 194 (#504) — what the last collision scan read ([bodies, `parked_rev`]) when it left
## nothing due: the same inputs find nothing again, so the scan is skipped.
var _idle_scan: Array = []
## Phase 190 — false builds every chunk at full detail (`ChunkManager.set_lod_enabled`).
var lod_enabled := true
## Phase 190 — built chunks at a coarse level: "cx,cz" -> step. A full chunk is absent.
var _coarse: Dictionary = {}
## Phase 190 — keys an upgrade was dispatched for: their next build is full whenever it is dispatched (a cap-deferred
## upgrade drains from `_rebuild_queue` later). Cleared when a build attaches or the chunk streams out.
var _want_full: Dictionary = {}

func _init(manager: Node) -> void:
	cm = manager

## Phase 194 (#504) — switching the ring off spawns every waiting chunk's contents at once, at the toggle:
## left to `_release_contents` they came out in one burst inside the record flight's measured window.
func set_enabled(on: bool) -> void:
	enabled = on
	if on:
		return
	for key in _waiting.keys():
		cm._spawn_contents_once(key, _waiting[key])
	_waiting.clear()

## Chebyshev distance between two chunks, X measured the short way round the seam. Pure.
static func ring_distance(a: Vector2i, b: Vector2i) -> int:
	return maxi(absi(SeamWrap.delta(b.x, a.x, TerrainSlice.circumference_chunks())), absi(b.y - a.y))

## Phase 319 — `chunk`'s ring distance from the local body (the window's centre as of the last refresh).
func ring_from_player(chunk: Vector2i) -> int:
	return ring_distance(cm._last_centers[0] if not cm._last_centers.is_empty() else cm.player_chunk(), chunk)

## The bodies collision is kept near, as [chunk, radius]: the local player first (radius 0 while it flies
## fast, else `COLLISION_RADIUS`), then each peer window's centre at `NEAR_RADIUS`.
func bodies() -> Array:
	var local: Vector2i = cm.player_chunk()
	var flying: bool = cm.player_slice != null and cm.player_slice.get("flying") == true
	var out: Array = [[local, 0 if flying and cm.is_moving_fast() else COLLISION_RADIUS]]
	for peer_id in cm._peer_centers:
		out.append([cm._peer_centers[peer_id], NEAR_RADIUS])
	return out

## Phase 183 — true when a build of `chunk` landing now may take its collision a quadrant at a time: it is
## off the local body's own chunk and off every peer's ring (`NEAR_RADIUS`). A neighbour of the local body
## takes the rest in the same near-ring tick while the pump budget lasts (`_attach_near_collision`): all four
## at once overran the frame by ~6 ms on every walk across a chunk line.
## Phase 253 — a headless host staggers every chunk: it has no body to keep collision near, and a smooth
## chunk's four quadrants in one frame cost ~17-20 ms of Jolt mesh building, which set the stress run's
## host tick p95. `_attach_server_collision` drains the parked quadrants.
func staggers_collision(chunk: Vector2i) -> bool:
	if not enabled:
		return false
	if not cm.keeps_render():
		return true
	var near: Array = [[cm.player_chunk(), 0]]
	for peer_id in cm._peer_centers:
		near.append([cm._peer_centers[peer_id], NEAR_RADIUS])
	return not _within(near, chunk)

## True when a build of `chunk` landing now attaches its collision.
func wants_collision(chunk: Vector2i) -> bool:
	if not enabled or not cm.keeps_render():
		return true   # the dedicated server keeps collision everywhere (unchanged)
	return _within(bodies(), chunk)

static func _within(near: Array, chunk: Vector2i) -> bool:
	for b in near:
		if ring_distance(b[0], chunk) <= int(b[1]):
			return true
	return false

## True when a chunk built now keeps its contents for later: the local player is moving fast and the
## chunk is beyond its near ring and outside every peer's window.
func defers_contents(chunk: Vector2i) -> bool:
	return cm.is_moving_fast() and _defers(cm.player_chunk(), chunk)

func _defers(local: Vector2i, chunk: Vector2i) -> bool:
	return enabled and ring_distance(local, chunk) > NEAR_RADIUS and not _in_peer_window(chunk)

## True when `chunk` lies in a peer's streamed window: its contents are that peer's, whatever this host draws.
func _in_peer_window(chunk: Vector2i) -> bool:
	var radius: int = cm.stream_radius()
	for peer_id in cm._peer_centers:
		if ring_distance(cm._peer_centers[peer_id], chunk) <= radius:
			return true
	return false

## Phase 194 (#509) — true while `key` stands coarse: its creatures and trees would stand at true heights under a
## cell top raised to the cell's highest tile, buried until the upgrade, so they wait for it. A peer's window
## is exempt (the host's coarse mesh is its own view only; the peer's creatures must exist).
func _waits_for_detail(key: String, chunk: Vector2i) -> bool:
	return lod_of(key) > VoxelCoarse.FULL and not _in_peer_window(chunk)

## Spawn a just-built chunk's contents now, or keep them until a body reaches it (and, Phase 194, until a
## coarse chunk is upgraded).
func spawn_or_wait(key: String, chunk: Vector2i) -> void:
	if cm._contents_spawned.has(key):
		_waiting.erase(key)
	elif defers_contents(chunk) or _waits_for_detail(key, chunk):
		_waiting[key] = chunk
	else:
		_waiting.erase(key)
		cm._spawn_contents_once(key, chunk)

## True while `chunk` is built with its contents kept for later.
func is_waiting(chunk: Vector2i) -> bool:
	return _waiting.has(cm._chunk_key(chunk))

func waiting_count() -> int:
	return _waiting.size()

## The chunk left the streamed set: nothing waits for it any more.
func forget(key: String) -> void:
	_waiting.erase(key)
	_coarse.erase(key)
	_want_full.erase(key)

## Phase 190 — the bodies full detail is kept near, as [chunk, radius]: the local player at `REACH_RADIUS`
## unless it flies fast (then none), and each peer window's centre at `NEAR_RADIUS`. `local` is the local
## body's chunk (read when null).
func detail_bodies(local: Variant = null) -> Array:
	var out: Array = []
	var flying: bool = cm.player_slice != null and cm.player_slice.get("flying") == true
	if not (flying and cm.is_moving_fast()):
		out.append([cm.player_chunk() if local == null else local, REACH_RADIUS])
	for peer_id in cm._peer_centers:
		out.append([cm._peer_centers[peer_id], NEAR_RADIUS])
	return out

## Phase 190 — true when `chunk` is ground a body reaches and is kept at full detail.
func wants_detail(chunk: Vector2i, local: Variant = null) -> bool:
	return _within(detail_bodies(local), chunk)

## Phase 190 — the level a build of `chunk` dispatched now is made at: `VoxelCoarse.FULL`, or a coarse step.
## The local body is the window's centre as of the last refresh (as `build_high_priority` reads it), so a
## drain dispatching a whole ring reads the player once; an upgrade (`_upgrade_detail`, `_want_full`) is full regardless.
func lod_for(chunk: Vector2i) -> int:
	if _want_full.has(cm._chunk_key(chunk)) or not enabled or not lod_enabled or not cm.keeps_render():
		return VoxelCoarse.FULL
	var local: Vector2i = cm._last_centers[0] if not cm._last_centers.is_empty() else cm.player_chunk()
	if wants_detail(chunk, local):
		return VoxelCoarse.FULL
	var voxel: Node = cm.voxel_slice
	if voxel != null and voxel.has_method("has_edits_near_chunk") and voxel.has_edits_near_chunk(chunk, 0):
		return VoxelCoarse.FULL   # a placed block or a dug hole never vanishes at a distance
	return VoxelCoarse.STEPS[0] if ring_distance(local, chunk) <= COARSE_RADIUS else VoxelCoarse.STEPS[1]

## Phase 190 — a build of `key` attached at `lod`.
func note_built(key: String, lod: int) -> void:
	_want_full.erase(key)
	if lod > VoxelCoarse.FULL:
		_coarse[key] = lod
	else:
		_coarse.erase(key)

## Phase 190 — the level the built chunk `key` stands at (`VoxelCoarse.FULL` unless it is coarse).
func lod_of(key: String) -> int:
	return int(_coarse.get(key, VoxelCoarse.FULL))

func coarse_count() -> int:
	return _coarse.size()

## Once a frame, after the builds attach: give the chunks the bodies reached their collision and their
## contents. The chunk under the local body is never held by the pump budget; the rest are.
func tick() -> void:
	_attach_near_collision()
	_release_contents()
	_upgrade_detail()

## Phase 190 — dispatch a full build for each coarse chunk a body now reaches, nearest the local body first;
## the chunk under it is never held by the pump budget. The coarse mesh stays until the full one lands.
func _upgrade_detail() -> void:
	if _coarse.is_empty():
		return
	var local: Vector2i = cm.player_chunk()
	var near := detail_bodies(local)
	if near.is_empty():
		return
	var due: Array = []
	for key in _coarse:
		var chunk: Vector2i = cm._key_to_chunk(key)
		if not _within(near, chunk) or cm._has_in_flight(key) or cm._failed.has(key):   # a failed build is re-armed by the self-heal, not retried every frame
			continue
		var d := ring_distance(local, chunk)
		if not cm._rebuild_pending.has(key) or (d == 0 and (cm._rebuild_queue.is_empty() or cm._chunk_key(cm._rebuild_queue[0]) != key)):
			due.append([d, chunk])   # a queued upgrade waits its turn, but the one under the body moves to the front
	due.sort_custom(func(a, b): return a[0] < b[0])
	for d in due:
		if d[0] > 0 and cm._pump_exhausted():
			return
		_want_full[cm._chunk_key(d[1])] = true
		# Phase 194 (#509) — after a fast-flight landing the pool is full of the lane's builds: the chunk under the
		# body stands on coarse conservative collision until its upgrade, so that one goes first in the queue.
		if d[0] == 0 and cm._m1.worker_builds() >= cm.build_cap():
			cm._queue_rebuild(d[1], true)
		else:
			cm._dispatch_build(d[1])
		cm._pump_steps += 1

func _attach_near_collision() -> void:
	var voxel: Node = cm.voxel_slice
	if voxel == null or not voxel.has_method("attach_parked_collision"):
		return
	if voxel._parked_shapes.is_empty():
		return
	if not cm.keeps_render():
		_attach_server_collision(voxel)
		return
	var near := bodies()
	var scan := [near, voxel._build.parked_rev]
	if scan == _idle_scan:
		return   # nothing was due, and no body moved and nothing was parked since
	var local: Vector2i = near[0][0]
	var due: Array = []
	for c in voxel._build.parked_chunks():
		if _within(near, c):
			due.append([ring_distance(local, c), c])
	_idle_scan = scan if due.is_empty() else []
	due.sort_custom(func(a, b): return a[0] < b[0])
	for d in due:
		# the chunk under the local body is never held by the pump budget and takes every quadrant at once
		if d[0] == 0:
			voxel.attach_parked_collision(d[1])
			cm._pump_steps += 1
			continue
		# Phase 183 — the rest are held by it, nearest first, one quadrant a step: the body's ring keeps
		# taking its quadrants while the budget lasts, a chunk beyond it one, the rest next frames.
		while not cm._pump_exhausted():
			if not voxel.attach_parked_collision(d[1], false):
				break
			cm._pump_steps += 1
			if d[0] > NEAR_RADIUS:
				break
		if cm._pump_exhausted():
			return

## Phase 253 — a headless host's parked quadrants (`staggers_collision`), oldest chunk first, one a pump
## step until the budget is spent: one always goes, so the backlog drains a quadrant a frame at least.
func _attach_server_collision(voxel: Node) -> void:
	for c in voxel._build.parked_chunks():
		while not cm._pump_exhausted():
			if not voxel.attach_parked_collision(c, false):
				break
			cm._pump_steps += 1
		if cm._pump_exhausted():
			return

func _release_contents() -> void:
	if _waiting.is_empty():
		return
	var local: Vector2i = cm.player_chunk()
	var fast: bool = cm.is_moving_fast()
	var due: Array = []
	for key in _waiting.keys():
		var chunk: Vector2i = _waiting[key]
		if _waits_for_detail(key, chunk):
			continue   # its full build releases it (`spawn_or_wait`)
		if not fast or not _defers(local, chunk):
			due.append([ring_distance(local, chunk), key, chunk])
	due.sort_custom(func(a, b): return a[0] < b[0])
	for d in due:
		if cm._pump_exhausted():
			return   # the rest spawn on a later frame
		_waiting.erase(d[1])
		cm._spawn_contents_once(d[1], d[2])
		cm._pump_steps += 1
