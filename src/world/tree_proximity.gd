extends RefCounted
## Phase 318 — whether a tree lies near a point, read from a tree slice's records (kept out of `tree_slice.gd`, which is
## at its line cap).

## True when a tree of `trees` (id -> record with `position`), indexed by chunk in `by_chunk`, lies within `radius` metres
## of `xz` (world XZ); `chunk_m` is the chunk edge in metres.
static func within(trees: Dictionary, by_chunk: Dictionary, chunk_m: float, xz: Vector2, radius: float) -> bool:
	var c0 := Vector2i(floori((xz.x - radius) / chunk_m), floori((xz.y - radius) / chunk_m))
	var c1 := Vector2i(floori((xz.x + radius) / chunk_m), floori((xz.y + radius) / chunk_m))
	for cx in range(c0.x, c1.x + 1):
		for cz in range(c0.y, c1.y + 1):
			for tid in by_chunk.get(Vector2i(cx, cz), []):
				var tree: Variant = trees.get(tid, null)
				if tree == null:
					continue
				var p: Vector3 = (tree as Dictionary)["position"]
				if Vector2(p.x, p.z).distance_to(xz) <= radius:
					return true
	return false
