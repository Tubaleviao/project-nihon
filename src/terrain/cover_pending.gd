extends RefCounted
## #841 — chunks built past the ground-cover fade (`GroundCoverRules.ring_in_range`) carry no cover plan and draw no
## cover. This holds them ("cx,cz" -> chunk); a window move that brings one into range rebuilds it so the worker plans
## its cover (kept out of `chunk_manager.gd`, which is at its line cap).

const GroundCoverRules := preload("res://src/terrain/ground_cover_rules.gd")

var pending: Dictionary = {}

## A chunk was attached: remember it when it lies past the fade, forget it when it is within.
func note(key: String, chunk: Vector2i, near: Object, has_cover_arrays: bool) -> void:
	var fade := GroundCoverRules.fade_metres()
	if not has_cover_arrays or fade <= 0.0:
		return
	if GroundCoverRules.ring_in_range(near.ring_from_player(chunk), fade):
		pending.erase(key)
	else:
		pending[key] = chunk

## The pending chunks now within the fade (removed from `pending`); chunks no longer in `loaded` are dropped.
func ready(loaded: Dictionary, near: Object) -> Array:
	var out: Array = []
	if pending.is_empty():
		return out
	var fade := GroundCoverRules.fade_metres()
	for key in pending.keys():
		if not loaded.has(key):
			pending.erase(key)
		elif fade > 0.0 and GroundCoverRules.ring_in_range(near.ring_from_player(pending[key]), fade):
			out.append(pending[key])
			pending.erase(key)
	return out
