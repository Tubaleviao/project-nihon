## Net harness steps for signs (Phase 351), run either side of `spawn_near_friend`, which leaves the client and joins
## again as a new player with a new key: the first client places a sign and writes on it (`sign_written`); the second
## receives its text over the wire and its edit is refused (`sign_read_by_another`).
extends RefCounted

const WRITTEN := "sign_written"
const READ := "sign_read_by_another"
const TEXT := "Oakhold\nThis way"
const REFUSED := "sign.refused.not_owner"

func around_spawn_near_friend(h: Node) -> void:
	await _written(h)
	# The joining client may try its edit before the host reaches `_read`, so the refusal is listened for from here.
	var refused := [false]
	var cb := func(key: String, _args: Array, _target: String) -> void:
		if key == REFUSED:
			refused[0] = true
	GameBus.system_message.connect(cb)
	await h._step_spawn_near_friend()
	await _read(h, refused)
	GameBus.system_message.disconnect(cb)

func _sign_ids(h: Node) -> Array:
	return h._root._station.get_all_stations().filter(func(s: Dictionary) -> bool: return str(s.get("type", "")) == "sign") \
		.map(func(s: Dictionary) -> String: return str(s["id"]))

func _written(h: Node) -> void:
	var wiring: RefCounted = h._root._sign_wiring
	await h._await_settle(1.0 * h._time_scale)
	if h._role == "host":
		var pid: String = h._live_bound_id()
		var pack: Node = h._root._registry.get_inventory(pid) if pid != "" else null
		if pack == null:
			h._report(WRITTEN, "fail", "no_owner")
			return
		pack.add_item("Sign", 1)
		GameBus.inventory_synced.emit(pid, pack.get_contents(), pack.get_durability_data())
		var slice: Node = h._root._signs
		var written: bool = await h._await_until(func() -> bool:
			return slice.ids().any(func(id: String) -> bool: return slice.text_of(id) == TEXT and slice.is_owner(pid, id)),
			h._step_timeout() * 6.0)
		h._report(WRITTEN, h.verdict(written, true), "sign-written" if written else "signs%d" % slice.ids().size())
		return
	h._report_position()
	var held: bool = await h._await_until(func() -> bool: return int(h._root._inventory.get_item_count("Sign")) > 0, h._step_timeout() * 3.0)
	var id := ""
	# A few spots round the player: what earlier steps built may fill one.
	for offset: Vector3 in [Vector3(1.5, 0, 0), Vector3(0, 0, 1.5), Vector3(-1.5, 0, 0), Vector3(0, 0, -1.5)]:
		if not held or id != "":
			break
		h._report_position()
		await h._await_settle(0.7 * h._time_scale)   # past the host's placement gap
		GameBus.station_intent.emit("place", { "item": "Sign", "ox": offset.x, "oy": offset.y, "oz": offset.z, "rot": 0 }, "")
		if await h._await_until(func() -> bool: return not _sign_ids(h).is_empty(), h._step_timeout()):
			id = str(_sign_ids(h)[0])
	if id != "":
		GameBus.sign_intent.emit(id, TEXT, "")
	var mine: bool = id != "" and await h._await_until(func() -> bool:
		return str(wiring.view(id)["t"]) == TEXT and bool(wiring.view(id)["m"]), h._step_timeout() * 3.0)
	h._report(WRITTEN, h.verdict(mine, true), "sign-written" if mine else "held%d-placed%d" % [int(held), int(id != "")])

func _read(h: Node, refused_on_host: Array) -> void:
	var wiring: RefCounted = h._root._sign_wiring
	if h._role == "host":
		var slice: Node = h._root._signs
		# The joiner spawns within `friend_radius`, which is wider than the interest area, and the sign stands where
		# the first client was: bring the joiner to it, again until its edit is heard.
		var teleported := [0]
		var tried: bool = await h._await_until(func() -> bool:
			if not refused_on_host[0] and not slice.ids().is_empty() and Time.get_ticks_msec() - int(teleported[0]) >= 3000:
				teleported[0] = Time.get_ticks_msec()
				var at: Vector3 = slice.sign_pos.call(str(slice.ids()[0]))
				for peer: int in h._root.multiplayer.get_peers():
					h._root._networking.send_teleport(peer, h.WorldPos.from_world(at.x - 1.0, at.y, at.z))
			return refused_on_host[0], h._step_timeout() * 6.0)
		var kept: bool = slice.ids().size() == 1 and slice.text_of(str(slice.ids()[0])) == TEXT
		await h._await_link_drained()
		for id: String in _sign_ids(h):
			h._root._station.remove_station(id)
		h._report(READ, h.verdict(tried and kept, true), "read-and-refused" if tried and kept else "refused%d-kept%d" % [int(tried), int(kept)])
		return
	var said := [false]
	var cb := func(key: String, _args: Array, _target: String) -> void:
		if key == REFUSED:
			said[0] = true
	GameBus.system_message.connect(cb)
	h._report_actual = true   # the host teleports this body to the sign; it reports where it really is
	var id := ""
	var reported := [0]
	var got: bool = await h._await_until(func() -> bool:
		if Time.get_ticks_msec() - int(reported[0]) >= 250:
			reported[0] = Time.get_ticks_msec()
			h._report_position()
		var ids := _sign_ids(h)
		return ids.size() == 1 and str(wiring.view(str(ids[0]))["t"]) == TEXT and not bool(wiring.view(str(ids[0]))["m"]),
		h._step_timeout() * 4.0)
	if got:
		id = str(_sign_ids(h)[0])
		GameBus.sign_intent.emit(id, "mine now", "")
	var refused: bool = got and await h._await_until(func() -> bool: return said[0], h._step_timeout() * 3.0)
	GameBus.system_message.disconnect(cb)
	h._report_actual = false
	h._report_position()
	h._report(READ, h.verdict(refused and str(wiring.view(id)["t"]) == TEXT, true),
		"read-and-refused" if refused else "got%d-refused%d-signs%d-synced%s" % [int(got), int(refused),
			_sign_ids(h).size(), str(wiring.synced)])
