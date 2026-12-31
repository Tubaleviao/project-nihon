extends RefCounted
## Phase 263 — a client's own dig or placement, predicted. The work timer (Phase 259) completes on the client
## when the host's does; the host's answer then takes a round trip, and the ground used to wait for it. Now the
## client applies the edit to its own copy of the voxel data at once (the same `_apply_edit` the host's
## `block_changed` runs, so both derive the same tile and span), remeshes it ahead of streaming (`EditRemesh`)
## and keeps it PENDING under a number the intent carries to the host.
##
## PR #648 review — the predictions sit on top of the host's state, never in place of it. The op log of every tile
## a pending prediction wrote is also kept as the host has it (`_auth`), and each prediction keeps what it needs
## to be made again (its aim). Whenever the host's state moves under them, the voxel data is REBUILT: the tracked
## tiles go back to the host's logs (and each touched vein's depletion is read back off its anchor's log, so a
## vein mined anywhere else keeps its depletion), the host's change goes on, and the predictions still pending
## are applied again, oldest first. Only the tiles whose logs really changed are remeshed. That covers:
##
## * a `block_changed` from the host (another player's edit, here or anywhere; `on_host_edit`): applied to the
##   host's state, under the predictions;
## * the host's `block_changed` for a prediction (`block_edit_acked(seq, true, span)` just before it): that edit
##   becomes host state and leaves the pending set. The host's own span rides the answer: when it differs from
##   the span this client derives on the host's state (the two copies disagree), the host's span is applied as
##   is (`resyncs`); when the prediction's own span differed (the host ordered another edit first), the tile is
##   remeshed from the host's state (`mismatches`);
## * a refusal (`block_edit_acked(seq, false)`), or no answer within `TIMEOUT_MSEC` (a packet the host's rate
##   limit dropped is never answered): that prediction alone is taken out, and the player is told (a keyed
##   system line). The later ones stay pending, made again on the host's state, because the host answers each
##   intent on its own; a confirmed later one is host state already and stays.
##
## A re-scope snapshot or `/regen world` replaces the edit log wholesale: every prediction is dropped (`clear`),
## and an answer that still arrives is applied as an ordinary host edit.
##
## A mine of a placed block is never predicted: the host decides whether a hit on it removes it (the owner
## taking it apart) or only damages it (someone else's), and the client cannot tell. Inventory and durability
## are never touched here: the item appears when the host says so.

const EditRemesh := preload("res://src/terrain/edit_remesh.gd")
const GroundShaping := preload("res://src/terrain/ground_shaping.gd")
const BuildPlacement := preload("res://src/terrain/build_placement.gd")
const BuildPieces := preload("res://src/terrain/build_pieces.gd")

const TIMEOUT_MSEC := 5000
## Phase 325 — the reasons a rollback names (`edit.rolled_back.<reason>`): the host's generic refusal, no answer in
## time, and the completion checks' own two (the target changed under the hold; the land was claimed meanwhile).
## Anything else a host sends is shown as `refused`.
const ROLLBACK_REASONS := ["refused", "timeout", "changed", "claimed"]
const MAX_PENDING := 64
const MAX_SAMPLES := 64

var s: Node   # the VoxelSlice
## `{ seq, action, accepted, network_ms }` per answered prediction (the round trip to the host's answer), oldest first.
var samples: Array = []
## Confirmations whose predicted span was not the host's (remeshed from the host's state), and those whose host
## span this client could not derive on its own copy of the host's state (the host's span applied as is).
var mismatches := 0
var resyncs := 0
## Clocks; a test may stub them.
var clock_msec: Callable = func() -> int: return Time.get_ticks_msec()
var clock_usec: Callable = func() -> int: return Time.get_ticks_usec()

var _next_seq := 0
## seq -> { action, position, normal, material, tile, keys, vein, partial, span, sent_usec, deadline }
var _pending: Dictionary = {}
## tile key -> that tile's op log as the host has it, for every tile a pending prediction wrote.
var _auth: Dictionary = {}
## The confirmation whose `block_changed` comes next: `{ seq, span }`.
var _confirming: Dictionary = {}

func _init(slice: Node) -> void:
	s = slice

func pending_count() -> int:
	return _pending.size()

func is_pending(seq: int) -> bool:
	return _pending.has(seq)

## #649 — slabs of `material` placed by predictions the host has not answered yet: the pack is debited only on the
## host's confirmation, so they still count in it.
func pending_places(material: String) -> int:
	var n := 0
	for e in _pending.values():
		if str(e["action"]) == "place" and str(e["material"]) == material:
			n += 1
		elif e.has("piece") and str(e.get("placed", "")) == material:   # Phase 402
			n += int(e.get("slabs", 0))
	return n

## Apply `action` ("mine" or "place") at the aimed point to this client's voxel data and return its number, or 0
## when there is nothing to predict (no span to mine, a placed block, a full cell, no material): the intent still
## goes to the host.
## `exact` is the intent's own exact aim (Phase 300: the brush is planned from it, as the host does).
func predict(action: String, position: Vector3, normal: Vector3, material: String, exact: Dictionary = {}) -> int:
	if s.is_authoritative or _pending.size() >= MAX_PENDING:
		return 0
	if action == "place" and (material == "" or not GameData.MATERIALS.has(material)):
		return 0
	if action != "mine" and action != "place" and action != BuildPlacement.ACTION and not GroundShaping.OPS.has(action):
		return 0
	var e := {
		"action": action, "position": position, "normal": normal, "material": material,
		"sent_usec": int(clock_usec.call()), "deadline": int(clock_msec.call()) + TIMEOUT_MSEC,
	}
	if action == "mine" and s._edit.brush_enabled:
		# Phase 300 — this client's own plan of the brush (its own tool and skill); the host's answer decides, and a
		# different brush there is a mismatch like any other.
		var brush: Dictionary = s._edit._dig.plan(position, normal, "", exact)
		if not brush.is_empty():
			e["dig"] = brush
	if GroundShaping.OPS.has(action):
		# Phase 301 — this client's own plan of the op and, for a fill, what its own pack would pay it with.
		var shape: Dictionary = s._edit._shape.plan(action, position, normal, "", exact) if s._edit.brush_enabled else {}
		if shape.is_empty():
			return 0
		e["shape"] = shape
	if action == BuildPlacement.ACTION:
		# Phase 402 — a piece ("<piece>|<rotation>") this client's own rules would refuse is not shown; the host is still asked.
		var asked := BuildPlacement.parse_intent(material)
		if asked.is_empty():
			return 0
		e["piece"] = { "id": asked[0], "rotation": asked[1], "material": s._edit._place.material_of(""),
			"tile": s._resolve_edit_tile(action, position, normal, exact)["tile"], "k": BuildPieces.steps_of(position.y) }
	if not _apply(e, EditRemesh.PRIMARY) and not (e.has("dig") and _as_slab(e)):
		_untrack_unused()
		return 0
	_next_seq += 1
	_pending[_next_seq] = e
	return _next_seq

## The host's answer to prediction `seq` (`block_edit_acked`): kept, or taken out as refused. A kept one is
## settled by the `block_changed` that follows (`on_host_edit`), with the host's `span` (`{ tile, bottom, top }`).
func on_acked(seq: int, accepted: bool, span: Dictionary = {}) -> void:
	if not _pending.has(seq):
		return
	if not accepted:
		var why := str(span.get("reason", "refused"))
		rollback(seq, why if ROLLBACK_REASONS.has(why) else "refused")
		return
	_note(seq, _pending[seq], true)
	_confirming = { "seq": seq, "span": span }

## A `block_changed` from the host while predictions are pending: applied to the host's state under them, the
## pending ones made again on top (see the header). False (nothing done) when nothing is pending: the caller
## applies it as usual.
func on_host_edit(action: String, position: Vector3, normal: Vector3, material: String) -> bool:
	var conf := _confirming
	_confirming = {}
	if _pending.is_empty():
		return false
	var own: Dictionary = _pending.get(int(conf.get("seq", 0)), {})
	var host_span: Dictionary = conf.get("span", {})
	var tile: Vector2i = s._resolve_edit_tile(action, position, normal)["tile"]
	var watch: Array = _auth.keys()
	for k in [s._tile_key(tile)] + ([s._tile_key(host_span["tile"])] if not host_span.is_empty() else []):
		if not watch.has(k):
			watch.append(k)
	var brushed := action == "dig" or action == "shape" or action == BuildPlacement.ACTION
	if brushed:   # Phase 300/301/402: every tile the host's op can write (and vein anchors)
		for k in _wire(action).wire_watch(material):
			if not watch.has(k):
				watch.append(k)
	var before := _logs(watch)
	var veins_before: Dictionary = s._vein_taken.duplicate()
	s._build.sink = {}
	_rewind()
	if not own.is_empty():
		_pending.erase(int(conf["seq"]))
	# The host's edit, on the host's state.
	var derived: Dictionary = _wire(action).wire_span(material) if brushed else _span_at(action, tile, position, normal)
	if brushed and not derived.is_empty():
		tile = derived["tile"]
	if action == "shape" and not own.is_empty() and own.has("shape") and str(own["action"]) == "flatten":
		var w: Dictionary = s._edit._shape.decode(material)
		if not w.is_empty():
			s._edit._shape.note_plane("", w["op"])   # the host's plane is the one this player's next holds keep
	if not brushed and not host_span.is_empty() and not _same_span(derived, host_span, tile):
		resyncs += 1
		_apply_host_span(action, host_span, derived, material)
	else:
		s._apply_edit(action, position, normal, material)
	if not own.is_empty() and own.has("piece"):
		GameBus.piece_placed.emit.call_deferred(str(own["piece"]["id"]), "")   # Phase 402: this player's own, confirmed
	if not own.is_empty() and not _same_span(own.get("span", {}), derived if host_span.is_empty() else host_span, tile):
		mismatches += 1
	var host_chunks: Dictionary = s._build.sink
	for k in _auth.keys():
		_auth[k] = _log(k)
	s._build.sink = {}
	_replay()
	s._build.sink = null
	_untrack_unused()
	_rebuild_flipped_veins(veins_before)
	var changed := _changed(before, _logs(watch))
	if not own.is_empty() and changed.is_empty() and s._vein_taken == veins_before:
		return true   # the host's edit is the prediction it confirmed: the ground already shows it
	var level := EditRemesh.PRIMARY if not own.is_empty() else EditRemesh.NEIGHBOUR
	var done: Dictionary = {}
	for k in changed:
		for c in s._touched_chunks(s._key_to_tile(k)):
			done[c] = true
		s._rebuild_chunk_at_tile(s._key_to_tile(k), level)
	for c in host_chunks:
		if not done.has(c):
			s._rebuild_chunk(c, mini(int(host_chunks[c]), EditRemesh.NEIGHBOUR))
	return true

## Per frame on a client: a prediction the host has not answered in `TIMEOUT_MSEC` is taken out.
func tick() -> void:
	if _pending.is_empty():
		return
	var now := int(clock_msec.call())
	var seqs: Array = _pending.keys()
	seqs.sort()
	for seq in seqs:
		if now >= int(_pending[seq]["deadline"]):
			rollback(int(seq), "timeout")
			return

## Phase 325 review — a brush that cuts nothing is the single slab on the host (`VoxelEdit.mine_block`): the
## prediction makes the same fallback.
func _as_slab(e: Dictionary) -> bool:
	e.erase("dig")
	return _apply(e, EditRemesh.PRIMARY)

## Take prediction `seq` out (the voxel data rebuilt from the host's state and the other pending ones) and tell
## the player (`reason`: refused | timeout).
func rollback(seq: int, reason: String) -> void:
	if not _pending.has(seq):
		return
	var action := str(_pending[seq]["action"])
	_note(seq, _pending[seq], false)
	var watch: Array = _auth.keys()
	var before := _logs(watch)
	var veins_before: Dictionary = s._vein_taken.duplicate()
	s._build.sink = {}
	_rewind()
	_pending.erase(seq)
	_replay()
	s._build.sink = null
	_untrack_unused()
	_rebuild_flipped_veins(veins_before)
	for k in _changed(before, _logs(watch)):
		s._rebuild_chunk_at_tile(s._key_to_tile(k), EditRemesh.PRIMARY)
	GameBus.block_edit_rolled_back.emit(action, reason)
	GameBus.system_message.emit("edit.rolled_back.%s" % reason, [], "")

## Drop every prediction (the edit log was replaced: a re-scope snapshot, `/regen world`).
func clear() -> void:
	_pending.clear()
	_auth.clear()
	_confirming = {}

# --- the voxel data -----------------------------------------------------------

## Make prediction `e` on the voxel data as it is now (rebuilds at `level`, or into the sink while one is set).
## Its tiles are tracked first, so their host logs are known. False when there was nothing to apply.
func _apply(e: Dictionary, level: int) -> bool:
	if e.has("dig"):
		return _apply_dig(e, level)
	if e.has("shape"):
		return _apply_shape(e, level)
	if e.has("piece"):
		return _apply_piece(e, level)
	var action := str(e["action"])
	var tile: Vector2i = s._resolve_edit_tile(action, e["position"], e["normal"])["tile"]
	var keys: Array = s._edit._edit_keys(action, tile, e["position"], e["normal"])
	e["tile"] = tile
	e["keys"] = keys
	e["span"] = {}
	e["vein"] = ""
	e["partial"] = []
	if keys.is_empty():
		return false
	for k in keys:
		if not _auth.has(k):
			_auth[k] = _log(k)
	var span := _span_at(action, tile, e["position"], e["normal"])
	if action == "mine" and str(span.get("material", "x")) == "":
		var vein: Dictionary = s.natural_yield(tile, span)["vein"]
		e["vein"] = str(vein.get("id", "")) if not vein.is_empty() else ""
	var marks: Dictionary = s._partial_chunks.duplicate()
	if not bool(s._apply_edit(action, e["position"], e["normal"], str(e["material"]), level).get("applied", false)):
		return false
	e["span"] = span
	e["partial"] = s._partial_chunks.keys().filter(func(c) -> bool: return not marks.has(c))
	return true

## Phase 300 — a brush prediction: the whole op at once, every tile it writes tracked first. The vein depletion is
## the estimate a peer without the host's yield can make; the host's own `deplete` replaces it on confirmation.
func _apply_dig(e: Dictionary, level: int) -> bool:
	var dg: RefCounted = s._edit._dig
	var op: Dictionary = e["dig"]["op"]
	var result: Dictionary = dg.preview(op, str(e["dig"]["tool"]))
	e["keys"] = []
	e["span"] = {}
	e["vein"] = ""
	e["veins"] = []
	e["partial"] = []
	if (result["tiles"] as Array).is_empty():
		return false
	var keys: Array = dg.keys_of(op, result)
	e["keys"] = keys
	e["veins"] = (result["veins"] as Dictionary).keys()
	for k in keys:
		if not _auth.has(k):
			_auth[k] = _log(k)
	var span: Dictionary = dg.span_of(op, result)
	e["tile"] = span["tile"]
	var marks: Dictionary = s._partial_chunks.duplicate()
	dg._apply(op, result, dg.estimate_deplete(result), level)
	e["span"] = span
	e["partial"] = s._partial_chunks.keys().filter(func(c) -> bool: return not marks.has(c))
	return true

## Phase 301 — a fill, flatten or smooth prediction, the whole op at once like a brush dig. A fill or flatten adds
## the first fill material this client's pack shows enough of (none: a fill is not predicted; a flatten fills as
## far as the pack shows, as the host does); the host's own choice replaces it on confirmation. The flatten plane
## is noted only when the host confirms (`on_host_edit`), so a refused flatten leaves no plane behind.
func _apply_shape(e: Dictionary, level: int) -> bool:
	var sh: RefCounted = s._edit._shape
	var kind: String = e["shape"]["kind"]
	var op: Dictionary = e["shape"]["op"]
	var result: Dictionary = sh.preview(kind, op, str(e["shape"]["tool"]), "?")
	e["keys"] = []
	e["span"] = {}
	e["vein"] = ""
	e["veins"] = []
	e["partial"] = []
	if kind != "smooth":
		var fill := ""
		var cells := -1
		if int(result["added"]) > 0:
			var rem: Dictionary = {}   # Phase 370: the slabs left of broken items pay first, as on the host
			var credit: Dictionary = s.loose_credit()
			for m in credit:
				rem[m] = float(credit[m]) / s._edit._dig.unit_cells(str(m))
			var sp: Dictionary = sh.spend_plan(s.inventory_slice, rem, int(result["added"]), kind == "flatten")
			fill = str(sp.get("material", ""))
			if fill == "" and kind == "fill":
				return false
			if not sp.is_empty() and int(sp["cells"]) < int(result["added"]):
				cells = int(sp["cells"])
		result = sh._named(result, fill, cells)
	if sh.is_empty_result(result):
		return false
	var keys: Array = sh.keys_of(result)
	e["keys"] = keys
	e["veins"] = (result["veins"] as Dictionary).keys()
	for k in keys:
		if not _auth.has(k):
			_auth[k] = _log(k)
	var span: Dictionary = sh.span_of(op, result)
	e["tile"] = span["tile"]
	var marks: Dictionary = s._partial_chunks.duplicate()
	sh._apply(op, result, s._edit._dig.estimate_deplete(result), level)
	e["span"] = span
	e["partial"] = s._partial_chunks.keys().filter(func(c) -> bool: return not marks.has(c))
	return true

## Phase 402 — a piece prediction: the cells this client's own ground and rules give it, whole. A piece they refuse is
## not made, and one an earlier edit now blocks is left out of the replay until the host answers.
func _apply_piece(e: Dictionary, level: int) -> bool:
	var pl: RefCounted = s._edit._place
	var p: Dictionary = e["piece"]
	e["keys"] = []
	e["span"] = {}
	e["vein"] = ""
	e["partial"] = []
	e["placed"] = ""   # its own slabs do not count against it
	var ans: Dictionary = pl.piece_answer(p["id"], p["tile"], p["k"], p["rotation"], p["material"], "")
	if str(ans["reason"]) != "":
		return false
	e["keys"] = pl.keys_of(ans["cells"])
	for k in e["keys"]:
		if not _auth.has(k):
			_auth[k] = _log(k)
	e["placed"] = p["material"]
	e["slabs"] = BuildPieces.count(ans["cells"])
	e["span"] = BuildPlacement.span_of(ans["cells"])
	e["tile"] = e["span"]["tile"]
	var marks: Dictionary = s._partial_chunks.duplicate()
	pl._add(p["material"], ans["cells"], level, false)
	e["partial"] = s._partial_chunks.keys().filter(func(c) -> bool: return not marks.has(c))
	return true

## The peer half of a host brush op: the dig's, the ground shaping's, or (Phase 402) a piece's.
func _wire(action: String) -> RefCounted:
	if action == BuildPlacement.ACTION:
		return s._edit._place
	return s._edit._shape if action == "shape" else s._edit._dig

## Every tracked tile back to the host's log; the depletion of each vein a pending prediction mined read back off
## its anchor's log; the partial marks the predictions added dropped.
func _rewind() -> void:
	for k in _auth:
		s._set_edit_ops(k, (_auth[k] as Array).duplicate(true))
	for e in _pending.values():
		for c in e.get("partial", []):
			s._partial_chunks.erase(c)
		var ids: Array = (e.get("veins", []) as Array).duplicate()
		if str(e.get("vein", "")) != "":
			ids.append(str(e["vein"]))
		for id in ids:
			var taken := 0
			for k in e["keys"]:
				for op in s._edits.get(k, []):
					if str(op.get("op", "")) == "deplete" and str(op.get("vein", "")) == str(id):
						taken = int(op.get("taken", 0))
			if taken > 0:
				s._vein_taken[str(id)] = taken
			else:
				s._vein_taken.erase(str(id))

## The pending predictions again, oldest first, on the voxel data as it is now.
func _replay() -> void:
	var seqs: Array = _pending.keys()
	seqs.sort()
	for q in seqs:
		_apply(_pending[q], EditRemesh.PRIMARY)

## #649 — the rewind and replay rebuild into a discarded sink, and the tiles whose log changed are rebuilt after; a
## vein that was exhausted or made live again by them tints chunks beyond those tiles, so each vein whose state
## flipped against `taken_before` (the depletion before the rewind) has its whole blob rebuilt.
func _rebuild_flipped_veins(taken_before: Dictionary) -> void:
	var ids: Dictionary = {}
	for id in taken_before:
		if int(taken_before[id]) != int(s._vein_taken.get(id, 0)):
			ids[id] = true
	for id in s._vein_taken:
		if not taken_before.has(id):
			ids[id] = true
	for id in ids:
		var vein: Dictionary = s._edit._vein_from_id(str(id))
		if not vein.is_empty() and s.OreField.is_live(vein, taken_before) != s.OreField.is_live(vein, s._vein_taken):
			s._edit._rebuild_vein_chunks(vein)

## Forget the host logs no pending prediction needs.
func _untrack_unused() -> void:
	if _pending.is_empty():
		_auth.clear()
		return
	var used: Dictionary = {}
	for e in _pending.values():
		for k in e.get("keys", []):
			used[k] = true
	for k in _auth.keys():
		if not used.has(k):
			_auth.erase(k)

## The host's span applied as it is: the client's copy could not derive it (`derived` is what it did derive).
func _apply_host_span(action: String, hs: Dictionary, derived: Dictionary, material: String) -> void:
	var tile: Vector2i = hs["tile"]
	var span := { "bottom": float(hs["bottom"]), "top": float(hs["top"]), "material": str(derived.get("material", "")) }
	if action == "mine":
		var yielded: Dictionary = s.natural_yield(tile, span) if str(span["material"]) == "" else {}
		s._append_edit(tile, { "op": "remove", "bottom": span["bottom"], "top": span["top"] })
		if not yielded.is_empty() and not (yielded["vein"] as Dictionary).is_empty():
			s._record_depletion(yielded["vein"], int(yielded["quantity"]))
	else:
		s._append_edit(tile, { "op": "add", "bottom": span["bottom"], "top": span["top"], "material": material })
	s._rebuild_chunk_at_tile(tile, EditRemesh.NEIGHBOUR)

func _span_at(action: String, tile: Vector2i, position: Vector3, normal: Vector3) -> Dictionary:
	var runs: Array = s.get_runs_at_tile(tile)
	return s._mine_span(runs, position, normal) if action == "mine" else s._place_span(runs, position, normal)

static func _same_span(a: Dictionary, b: Dictionary, tile: Vector2i) -> bool:
	if a.is_empty() or b.is_empty():
		return a.is_empty() and b.is_empty()
	if b.has("tile") and b["tile"] != tile:
		return false
	return is_equal_approx(float(a["bottom"]), float(b["bottom"])) and is_equal_approx(float(a["top"]), float(b["top"]))

func _log(k: String) -> Array:
	return (s._edits[k] as Array).duplicate(true) if s._edits.has(k) else []

func _logs(keys: Array) -> Dictionary:
	var out: Dictionary = {}
	for k in keys:
		out[k] = _log(k)
	return out

static func _changed(before: Dictionary, after: Dictionary) -> Array:
	return before.keys().filter(func(k) -> bool: return before[k] != after[k])

func _note(seq: int, entry: Dictionary, accepted: bool) -> void:
	samples.append({ "seq": seq, "action": str(entry["action"]), "accepted": accepted,
		"network_ms": float(int(clock_usec.call()) - int(entry["sent_usec"])) / 1000.0 })
	if samples.size() > MAX_SAMPLES:
		samples.pop_front()
