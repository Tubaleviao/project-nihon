extends RefCounted
## Phase 308 — the host spawns the contents of the chunks round a joining peer BEFORE its snapshot is built, so the
## creatures in range ride that snapshot and are there on the first frame. Each chunk is recorded first (the same
## `_record_generation` the build does), so the creatures stand on the ground the record describes; a chunk whose record
## is deferred is left for `_record_deferred`, and a chunk already spawned is skipped (the later build spawns nothing
## twice). Only a host (the creature slice authoritative) spawns anything. `cm` is the ChunkManager.
##
## Cost: up to (2*radius+1)^2 = 49 chunks are recorded and spawned synchronously on the host main thread per join.
## This is deliberate and not spread over frames: the contents must exist before the join snapshot is built in the
## same call (deferring them brings back the pop-in). Chunks already spawned are skipped, so a join into an area
## another peer already loaded is cheap. The cost is measured by the perf workflow (perf.yml playtest/join budget),
## not capped here (issue #796).

const ChunkRecords := preload("res://src/terrain/chunk_records.gd")
const TerrainSliceScript := preload("res://src/terrain/terrain_slice.gd")

## Returns how many chunks it spawned.
static func run(cm: Node, center: Vector2i, radius: int) -> int:
	if cm.creature_slice == null or not bool(cm.creature_slice.get("is_authoritative")):
		return 0
	var n := 0
	for c in cm._desired_chunks(center, radius):
		var canon: Vector2i = TerrainSliceScript.wrap_chunk(c)
		if TerrainSliceScript.chunk_in_closed_site(canon):
			continue
		var key: String = cm._chunk_key(canon)
		if cm._contents_spawned.has(key):
			continue
		if cm.record_store != null and not ChunkRecords.has_record(canon):
			cm._record_generation(canon)
		if cm._deferred_records.has(key) or (cm.record_store != null and not ChunkRecords.has_record(canon)):
			continue   # a record still deferred (or not makeable): the build spawns the contents once it lands
		cm._contents_spawned[key] = true
		cm._spawn_chunk_contents(canon)
		n += 1
	return n
