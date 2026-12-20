extends RefCounted
## Phase 259 — the host's record of timed work in progress, one session per worker. The host records the start
## time and the duration it computed itself (`WorkTime.seconds`); a client never supplies either. A completion
## is accepted only once the duration has passed, on the same target, with the input still held and the target
## in reach. A cancel (release, retarget, leaving reach, a hit) is accepted at any time and costs nothing: no
## durability is spent until the completion runs the existing `mine_block` / `chop_tree`.

## `{ player_id: { target: String, action: String, started: float, duration: float } }`
var _sessions: Dictionary = {}

## Phase 357 — the work done on each target, kept past the job: `{ target: { frac: float, at: float } }` (the fraction of
## the full job done, and when it was last touched), oldest first. Keyed by the target, never by the worker, so a second
## player resumes the first's progress. Bounded by `MAX_KEPT`; a target untouched for `decay_seconds` is dropped (the
## fabric `WorkClips.keptDecaySeconds`), and so is one whose target is gone (`prune`) or whose job completed.
## Not saved: a restart starts every target from zero.
## #913 — each kept entry also holds the `stamp` of the block it was done on (`WorkHost.block_stamp`: its material and
## span top): a resume needs the same stamp, and any edit of the tile (`forget_tile`) drops what was kept
## there, so a block removed by other means and another placed at the same key starts from zero.
const MAX_KEPT := 256
var _kept: Dictionary = {}
var decay_seconds := 180.0

## Begins work for `player_id` on `target`. A session on another target is dropped (retarget cancels). A
## repeated start on the same target keeps the original start time, so re-sending a start never shortens it.
## `duration` <= 0 is refused (an unknown material has no time).
## Phase 300 — `plan` names the brush op the duration was timed for (`""` for a slab or a tree): a start on the
## same target with another plan (another normal or tool) restarts the timer, and a claim must name the same plan.
## #913 — `stamp` names the block itself (`""` for a tree, whose key is already its own id): a kept fraction is resumed
## only on a block with the same stamp, and a repeated start whose stamp changed (the block was swapped under the
## hold) restarts the timer.
func start(player_id: String, target: String, action: String, duration: float, now: float, plan: String = "",
		stamp: String = "") -> bool:
	if target == "" or duration <= 0.0:
		return false
	var cur: Dictionary = _sessions.get(player_id, {})
	if not cur.is_empty() and cur["target"] == target and cur["action"] == action and str(cur.get("plan", "")) == plan \
			and str(cur.get("stamp", "")) == stamp and not bool(cur.get("stale", false)):
		return true
	if not cur.is_empty():
		_bank(cur, now)   # a retarget keeps what was done on the target left
	# Phase 357 — a target worked before resumes: the clock starts as if the kept fraction had already run, at THIS
	# worker's duration (a better tool or skill finishes the rest faster). A brush plan times another job: no carry-over.
	var done := 0.0
	if plan == "" and _kept.has(target):
		var k: Dictionary = _kept[target]
		if now - float(k["at"]) <= decay_seconds and str(k.get("stamp", "")) == stamp:
			done = float(k["frac"])
		_kept.erase(target)
	_sessions[player_id] = { "target": target, "action": action, "started": now - done * duration, "duration": duration,
		"plan": plan, "resumed": done, "stamp": stamp }
	return true

## The fraction (0..1) of its job a session had already done when it began (a resume), 0 when none or fresh.
func resumed(player_id: String) -> float:
	return float((_sessions.get(player_id, {}) as Dictionary).get("resumed", 0.0))

## Phase 357 — keep the work a session had done on its target when it ends unfinished.
## #913: a session whose block was edited under it (`forget_tile`) keeps nothing.
func _bank(s: Dictionary, now: float) -> void:
	if str(s.get("plan", "")) != "" or bool(s.get("stale", false)):
		return
	var frac := clampf((now - float(s["started"])) / float(s["duration"]), 0.0, 1.0)
	var target: String = s["target"]
	if frac <= 0.0 or frac >= 1.0:
		_kept.erase(target)
		return
	_kept.erase(target)   # re-inserted last: the oldest entry is the one dropped when full
	while _kept.size() >= MAX_KEPT:
		_kept.erase(_kept.keys()[0])
	_kept[target] = { "frac": frac, "at": now, "stamp": str(s.get("stamp", "")) }

## The kept fraction of `target` (0 when none or decayed).
func kept_fraction(target: String, now: float) -> float:
	var k: Dictionary = _kept.get(target, {})
	if k.is_empty() or now - float(k["at"]) > decay_seconds:
		return 0.0
	return float(k["frac"])

func kept_count() -> int:
	return _kept.size()

## Drop the targets that decayed, and those `is_live` (a Callable taking the target key) says are gone: a felled tree,
## a block removed, a chunk that unloaded. Returns how many were dropped.
func prune(now: float, is_live: Callable = Callable()) -> int:
	var drop: Array = []
	for t in _kept:
		if now - float(_kept[t]["at"]) > decay_seconds or (is_live.is_valid() and not bool(is_live.call(t))):
			drop.append(t)
	for t in drop:
		_kept.erase(t)
	return drop.size()

## A target is gone for good (completed elsewhere, felled): nothing of it is kept.
func forget_target(target: String) -> void:
	_kept.erase(target)

## #913 — the span [`bottom`, `top`] of block tile `tile` was edited (a mine, a placement, a settle, a structure block
## worn away, a fill or a road): every kept `block:` entry on that tile whose block overlaps it is dropped, and a
## session working such a block banks nothing when it ends and cannot complete (`try_complete`). A block only touching
## the span (one placed on top, one mined from under it) keeps its work: its own span did not change, and a merge
## that did change it changes its stamp. The default span is the whole column. Returns how many kept entries were
## dropped.
func forget_tile(tile: Vector2i, bottom: float = -INF, top: float = INF) -> int:
	var drop: Array = []
	for t in _kept:
		if _overlaps(str(t), str((_kept[t] as Dictionary).get("stamp", "")), tile, bottom, top):
			drop.append(t)
	for t in drop:
		_kept.erase(t)
	for pid in _sessions:
		var s: Dictionary = _sessions[pid]
		if _overlaps(str(s["target"]), str(s.get("stamp", "")), tile, bottom, top):
			s["stale"] = true
	return drop.size()

## Overlap slack: spans meet on 0.25 m steps, so one sharing only an edge is not edited.
const SPAN_EPS := 0.001

## Whether the block of `key` (its bottom from the key, its top from `stamp`; a stamp without a readable top reaches
## the column's top) on `tile` overlaps [`bottom`, `top`].
static func _overlaps(key: String, stamp: String, tile: Vector2i, bottom: float, top: float) -> bool:
	if block_tile(key) != tile:
		return false
	var kb := float(key.get_slice(",", 2))
	var kt := INF
	var cut := stamp.rfind("|")
	if cut >= 0 and stamp.substr(cut + 1).is_valid_float():
		kt = stamp.substr(cut + 1).to_float()
	return bottom < kt - SPAN_EPS and top > kb + SPAN_EPS

## The tile of a `block:<tx>,<tz>,<bottom>` key, or NO_TILE for a tree or a malformed key.
const NO_TILE := Vector2i(-2147483648, -2147483648)
static func block_tile(key: String) -> Vector2i:
	if not key.begins_with("block:"):
		return NO_TILE
	var parts := key.substr(6).split(",")
	if parts.size() != 3 or not parts[0].is_valid_int() or not parts[1].is_valid_int():
		return NO_TILE
	return Vector2i(parts[0].to_int(), parts[1].to_int())

func has_session(player_id: String) -> bool:
	return _sessions.has(player_id)

func session(player_id: String) -> Dictionary:
	return (_sessions.get(player_id, {}) as Dictionary).duplicate()

## Progress 0..1 of a session (0 when none).
func progress(player_id: String, now: float) -> float:
	var s: Dictionary = _sessions.get(player_id, {})
	if s.is_empty():
		return 0.0
	return clampf((now - float(s["started"])) / float(s["duration"]), 0.0, 1.0)

## Cancels a session; always accepted. Returns whether one existed.
func cancel(player_id: String, now: float = -1.0) -> bool:
	var s: Dictionary = _sessions.get(player_id, {})
	if not s.is_empty() and now >= 0.0:
		_bank(s, now)
	return _sessions.erase(player_id)

## Asks to complete. True (and the session ends) only when the target matches, the duration has passed, the
## input is still held and the target is in reach; an early claim leaves the session running, a claim made
## while released or out of reach cancels it. A claim whose `plan` differs from the session's (a brush bigger than
## the one timed) is refused and leaves the session running.
## #913 review — so is a claim whose `stamp` differs from the session's, or on a session whose block was edited under
## it (`forget_tile`): the time ran for the old block, so the new one is not completed with it.
func try_complete(player_id: String, target: String, now: float, held: bool, in_reach: bool, plan: String = "",
		stamp: String = "") -> bool:
	var s: Dictionary = _sessions.get(player_id, {})
	if s.is_empty() or s["target"] != target or str(s.get("plan", "")) != plan:
		return false
	if held and in_reach and (str(s.get("stamp", "")) != stamp or bool(s.get("stale", false))):
		return false
	if not held or not in_reach:
		_bank(s, now)
		_sessions.erase(player_id)
		return false
	if now < float(s["started"]) + float(s["duration"]):
		return false
	_sessions.erase(player_id)
	_kept.erase(target)
	return true
