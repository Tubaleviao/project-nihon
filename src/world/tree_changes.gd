extends RefCounted

## #836 — which chunks had their trees change since the last `take()` (TreeSlice keeps one). Past MAX chunks the
## record is dropped and `take()` reports null, meaning "every chunk may have changed" (also after a fold or reset).

const MAX := 4096

var version := 0

var _chunks: Dictionary = {}
var _all := false

func touch(chunk: Vector2i) -> void:
	version += 1
	if _all:
		return
	_chunks[chunk] = true
	if _chunks.size() > MAX:
		touch_all()

func touch_all() -> void:
	version += 1
	_all = true
	_chunks.clear()

## The changed chunks (an Array), or null for every chunk. Clears the record.
func take() -> Variant:
	var out: Variant = null if _all else _chunks.keys()
	_chunks.clear()
	_all = false
	return out
