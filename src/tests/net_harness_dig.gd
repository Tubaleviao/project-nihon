## Net harness step for Phase 325 (a refused dig is refused before the dig), split out of `net_harness.gd` for its
## line cap. It takes the running harness `h` and uses its role, root, waits and report exactly as a step there does.
## It runs right after `pick_mines_rock`, whose stone pick the client still holds.
##
## The owner's report: a full five-second hold on ferrite, then "the host refused that edit". The host lays a ferrite
## boulder; the client aims at it from above its top (the drawn smooth ground lies over the columns, which is what put
## the crosshair's point over the slab), holds for the whole time the host gave, and completes. The host applies the
## dig and refuses nothing; the client's prediction is confirmed, never rolled back, and its ground is lower.
extends RefCounted

const TAG := "dig_ferrite_full"
const DETAIL := "ferrite-dug-full-hold-kept"
const ROCK_XZ := Vector2(10.25, 13.25)   # beside pick_mines_rock's boulder, within reach of RENDEZVOUS (16, 16)
const AIM_OVER_M := 0.6   # the aim above the column top: the 2026-12-12 case
const PICK_ITEM := "StonePick"
## Boulders are laid on each side from the same plan (a chunk's own boulders come from the world seed, never the
## wire), so the client lays this one too.
const ROCK := [{ "xz": ROCK_XZ, "radius": 1.0, "height": 0.6, "material": "Ferrite" }]

func dig_ferrite_full(h: Node) -> void:
	var voxel: Node = h._root._voxel
	var net: Node = h._root._networking
	if h._role == "host":
		var bound: String = h._live_bound_id()
		if bound == "":
			h._report(TAG, "fail", "no_bound_peer")
			return
		var base: float = voxel.get_voxel_height_at(ROCK_XZ)
		voxel._edit.lay_boulders(ROCK)
		var top: float = voxel.get_voxel_height_at(ROCK_XZ)
		var digs := [0]
		var on_changed := func(action: String, _p: Vector3, _n: Vector3, _m: String) -> void:
			if action == "mine" or action == "dig":
				digs[0] += 1
		GameBus.block_changed.connect(on_changed)
		var refused0: int = int(net._m2.edit_refusals_sent)
		var dug: bool = await h._await_until(func() -> bool: return digs[0] >= 1, h._step_timeout() * 6.0)
		await h._await_settle(1.5 * h._time_scale)   # a late refusal would still be counted
		GameBus.block_changed.disconnect(on_changed)
		var refusals: int = int(net._m2.edit_refusals_sent) - refused0
		var lower: bool = voxel.get_voxel_height_at(ROCK_XZ) < top
		var ok: bool = top > base and dug and digs[0] == 1 and refusals == 0 and lower
		h._report(TAG, h.verdict(ok, true), DETAIL if ok
			else "laid%d-dug%d-digs%d-refusals%d-lower%d" % [int(top > base), int(dug), digs[0], refusals, int(lower)])
		return
	var inv: Node = h._root._inventory
	var pred: RefCounted = voxel._predict
	voxel._edit.lay_boulders(ROCK)
	var hand: bool = await h._await_until(func() -> bool: return str(inv.held_for_work("mine")) == PICK_ITEM, h._step_timeout() * 2.0)
	var laid: bool = await h._await_until(func() -> bool:
		return str(voxel.work_target(Vector3(ROCK_XZ.x, voxel.get_voxel_height_at(ROCK_XZ) + AIM_OVER_M, ROCK_XZ.y), Vector3.UP, {}).get("material", "")) == "Ferrite",
		h._step_timeout() * 3.0)
	var started := [0.0]
	var answered := [false]
	var refused := [""]
	var on_started := func(_key: String, dur: float, action: String, material: String) -> void:
		answered[0] = true
		if action == "mine" and material == "Ferrite":
			started[0] = dur
	var on_refused := func(reason: String, _at: Dictionary) -> void:
		answered[0] = true
		refused[0] = "refused:" + reason
	var acks: Array = []
	var on_ack := func(seq: int, accepted: bool, _span: Dictionary) -> void: acks.append([seq, accepted])
	var rolled: Array = []
	var on_rolled := func(_action: String, reason: String) -> void: rolled.append(reason)
	GameBus.work_started.connect(on_started)
	GameBus.work_refused.connect(on_refused)
	GameBus.block_edit_acked.connect(on_ack)
	GameBus.block_edit_rolled_back.connect(on_rolled)
	var top: float = voxel.get_voxel_height_at(ROCK_XZ)
	var aim := Vector3(ROCK_XZ.x, top + AIM_OVER_M, ROCK_XZ.y)
	var seq := 0
	var kept := false
	if hand and laid:
		# The host lays its boulder when its own side of the step begins, which can be after this side's: until it
		# answers a ferrite mine the hold is let go and asked again.
		var deadline := Time.get_ticks_msec() + int(h._step_timeout() * 3.0 * 1000.0)
		while float(started[0]) <= 0.0 and str(refused[0]) == "" and Time.get_ticks_msec() < deadline:
			answered[0] = false
			GameBus.work_start_requested.emit("block", "", aim, Vector3.UP, {}, "")
			await h._await_until(func() -> bool: return bool(answered[0]), h._step_timeout())
			if str(refused[0]) == "refused:nothing":
				refused[0] = ""   # the host's ground has no boulder there yet
			if float(started[0]) <= 0.0 and str(refused[0]) == "":
				GameBus.work_cancel_requested.emit("")
				await h._await_settle(0.5 * h._time_scale)
		if float(started[0]) > 0.0:
			# The whole hold the host gave, as the work bar runs it from the answer, then the completion it sends.
			await h._await_settle(float(started[0]) + 0.25)
			GameBus.block_mine_requested.emit(aim, Vector3.UP, "", {})
			seq = int(pred._next_seq)
			kept = await h._await_until(func() -> bool: return acks.any(func(a: Array) -> bool: return a[0] == seq and a[1]), h._step_timeout() * 2.0)
	await h._await_settle(1.0 * h._time_scale)   # a late rollback would still be counted
	GameBus.work_started.disconnect(on_started)
	GameBus.work_refused.disconnect(on_refused)
	GameBus.block_edit_acked.disconnect(on_ack)
	GameBus.block_edit_rolled_back.disconnect(on_rolled)
	var lower: bool = voxel.get_voxel_height_at(ROCK_XZ) < top
	var ok: bool = hand and laid and float(started[0]) > 0.0 and seq > 0 and kept and rolled.is_empty() and lower and pred.pending_count() == 0
	h._report(TAG, h.verdict(ok, true), DETAIL if ok
		else "hand%d-laid%d-started%.1f-%s-seq%d-kept%d-rolled%s-lower%d" % [int(hand), int(laid), float(started[0]), str(refused[0]), seq,
			int(kept), ",".join(rolled), int(lower)])
