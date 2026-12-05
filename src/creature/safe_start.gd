extends RefCounted
## Phase 308 — the first spawn points of new characters (world X/Z), host side. Round each one no hostile creature
## spawns, the density is reduced, and a hostile wanderer turns back at the edge. A respawn at a bed is not noted.

const NewcomerGrounds := preload("res://src/world/newcomer_grounds.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")

## At most this many first spawn points are kept; when full, the older point of the closest pair is dropped. Every hostile spawn and step scans them.
const MAX_STARTS := 128
## A point within this share of the safe radius of one already noted adds almost no cover and is not kept.
const MERGE_RADIUS_SHARE := 0.05

var starts: Array = []

## Note a new character's first spawn point (a repeat, or a point within MERGE_RADIUS_SHARE of the safe radius
## of one already noted, is ignored; past MAX_STARTS the older of the closest pair is dropped).
func note(xz: Vector2) -> void:
	var merge_r := float(NewcomerGrounds.rule().get("newcomerSafeRadius", 0.0)) * MERGE_RADIUS_SHARE
	for i in starts.size():
		var p: Vector2 = starts[i]
		if p.distance_squared_to(xz) < 1.0 or NewcomerGrounds.wrapped_distance(p, xz) <= merge_r:
			starts.remove_at(i)
			starts.append(p)   # still in use: kept as the newest
			return
	starts.append(xz)
	while starts.size() > MAX_STARTS:
		starts.remove_at(_most_redundant())

## #808 — the index to evict when the list is full: the older point of the closest pair, so the cover lost is the least (a plain oldest-first drop could lift the protection off a player's spawn that other starts do not reach). Ties pick the lowest index.
func _most_redundant() -> int:
	var best := 0
	var best_d := INF
	for i in starts.size():
		for j in range(i + 1, starts.size()):
			var d := NewcomerGrounds.wrapped_distance(starts[i] as Vector2, starts[j] as Vector2)
			if d < best_d:
				best_d = d
				best = i
	return best

func to_data() -> Array:
	var out: Array = []
	for p in starts:
		out.append([(p as Vector2).x, (p as Vector2).y])
	return out

func from_data(data: Variant) -> void:
	starts.clear()
	if data is Array:
		for e in data:
			if e is Array and (e as Array).size() >= 2 and (e[0] is float or e[0] is int) and (e[1] is float or e[1] is int):
				starts.append(Vector2(float(e[0]), float(e[1])))
	while starts.size() > MAX_STARTS:
		starts.remove_at(_most_redundant())

## Whether world X/Z `xz` is inside the safe radius of a noted first spawn point.
func contains(xz: Vector2) -> bool:
	if starts.is_empty():
		return false
	var r := float(NewcomerGrounds.rule().get("newcomerSafeRadius", 0.0))
	for p in starts:
		if NewcomerGrounds.wrapped_distance(p as Vector2, xz) <= r:
			return true
	return false

## Whether a chunk-local spot (`local` metres from `chunk`'s corner) is inside a safe radius.
func contains_local(chunk: Vector2i, local: Vector2) -> bool:
	if starts.is_empty():
		return false
	var m := WorldPos.CHUNK_METERS
	return contains(Vector2(float(chunk.x) * m + local.x, float(chunk.y) * m + local.y))

## The share of the usual pack kept in a safe radius (1 when there is none).
func density() -> float:
	return float(NewcomerGrounds.rule().get("newcomerSafeDensity", 1.0))

## Whether `res` is a creature a newcomer ground does not tolerate.
static func is_hostile(res: Resource) -> bool:
	return res != null and not NewcomerGrounds.aggression_allowed(NewcomerGrounds.LEVELS[clampi(int(res.get("aggressionLevel")), 0, 3)])

## A hostile creature `res` may not spawn at the chunk-local spot.
func blocks(res: Resource, chunk: Vector2i, local: Vector2) -> bool:
	return not starts.is_empty() and is_hostile(res) and contains_local(chunk, local)

## A hostile creature `res` at `cur` ({chunk, local}) is turned back by a step of `delta` from outside the radius to inside it.
func turns_back(res: Resource, cur: Dictionary, delta: Vector3) -> bool:
	if starts.is_empty() or not is_hostile(res):
		return false
	var m := WorldPos.CHUNK_METERS
	var lc: Vector3 = cur["local"]
	var f := Vector2(float((cur["chunk"] as Vector2i).x) * m + lc.x, float((cur["chunk"] as Vector2i).y) * m + lc.z)
	return not contains(f) and contains(f + Vector2(delta.x, delta.z))
