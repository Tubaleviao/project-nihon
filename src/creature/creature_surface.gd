extends RefCounted
## The ground creatures walk on: a tile's column top from the voxel slice, NAN while its chunk is not built. Owned by
## `CreatureSlice` (`surface_at_tile`), split out of it with the per-tick memo.
##
## Within one AI tick (`begin` .. `end`, from `CreatureAI._process`) a tile is read once: a walking creature asked for
## its own tile three times a frame (its walk, the step's ground snap, a shove), each a chunk-key string and a column
## read. Nothing in the tick changes the ground; a block change clears the memo all the same.

var _s: Node
var _memo: Dictionary = {}
var _on := false

func _init(slice: Node) -> void:
	_s = slice
	GameBus.block_changed.connect(_on_block_changed)

func begin() -> void:
	_memo.clear()
	_on = true

func end() -> void:
	_on = false
	_memo.clear()

func at(tile: Vector2i) -> float:
	if _s.voxel_slice == null:
		return NAN
	if not _on:
		return _read(tile)
	var hit: Variant = _memo.get(tile)
	if hit != null:
		return hit
	var v := _read(tile)
	_memo[tile] = v
	return v

func _on_block_changed(_action: String, _position: Vector3, _normal: Vector3, _material: String) -> void:
	_memo.clear()

func _read(tile: Vector2i) -> float:
	if _s.chunk_built.is_valid():
		var cs: int = _s._chunk_size()
		var chunk := Vector2i(floori(float(tile.x) / float(cs)), floori(float(tile.y) / float(cs)))
		if not bool(_s.chunk_built.call(chunk)):
			return NAN
	var ts: float = _s._tile_size()
	return float(_s.voxel_slice.get_voxel_height_at(Vector2((float(tile.x) + 0.5) * ts, (float(tile.y) + 0.5) * ts)))
