## Net harness steps for the late phases (208 onwards), split out of `net_harness.gd` for its line cap. Each
## takes the running harness `h` and uses its role, root, waits and report exactly as a step there does.
extends RefCounted

const WorldPos := preload("res://src/terrain/world_pos.gd")
const TitleRules := preload("res://src/character/title_rules.gd")
const PlayerSlice := preload("res://src/player/player_slice.gd")
const RemoteMotionRules := preload("res://src/networking/remote_motion_rules.gd")
const VoxelDig := preload("res://src/terrain/voxel_dig.gd")
const DigBrush := preload("res://src/terrain/dig_brush.gd")
const GearTiers := preload("res://src/character/gear_tiers.gd")
const VoxelShape := preload("res://src/terrain/voxel_shape.gd")
const VoxelRunsRef := preload("res://src/terrain/voxel_runs.gd")
const RoadMap := preload("res://src/roads/road_map.gd")
const RoadRules := preload("res://src/roads/road_rules.gd")

## Phase 320 — the host's deadline (ticks ms) for an admin teleport's landing: from when the teleport leaves the link,
## one step timeout for the client to build the destination chunk, a 2.5 s settle (scaled), and one more step timeout
## plus 3 s for the landing report to come back. Never from the step's start: on wan_bad the teleport itself can arrive late.
static func admin_teleport_deadline_ms(sent_ms: int, step_timeout_s: float, time_scale: float) -> int:
	return sent_ms + int((2.0 * step_timeout_s + 2.5 * time_scale + 3.0) * 1000.0)

## Phase 208 — the host stands a chest of its own clan (the client is not in it) at the client's feet, holding five
## Thornwood. The client uses it and asks to take one: both are refused, the chest still holds five, the
## client's pack gains nothing and it was never sent a view of the chest.
const CHEST_ITEM := "Thornwood"
func chest_take_refused(h: Node) -> void:
	await h._await_settle(1.0 * h._time_scale)
	if h._role == "host":
		var seen: Array = []
		var on_resolved := func(pid: String, action: String, ok: bool, _reason: String) -> void: seen.append([pid, action, ok])
		GameBus.chest_resolved.connect(on_resolved)
		var peer: int = h._peer_id()
		var bound: String = h._live_bound_id()
		var pack_before: int = h._root._registry.get_inventory(bound).get_item_count(CHEST_ITEM)
		var got_pos: bool = await h._await_until(func(): return not h._root._networking.get_last_known_exact(peer).is_empty(), h._step_timeout())
		var at: Variant = h._root._chest_wiring.player_pos(bound) if got_pos else null
		# A clan with members: a memberless clan's chest is abandoned and open to anyone (`ChestSlice._abandoned`).
		var local: String = h._root._registry.local_player_id
		if h._root._clans.clan_of(local) == "":
			h._root._clans.found(local, "Chestkeepers")
		var clan: String = h._root._clans.clan_of(local)
		var id := ""
		if at is Vector3 and clan != "" and h._root._clans.clan_of(bound) != clan:
			h._root._chest_wiring._migrating = true   # a station the host stands up itself, given straight to the clan
			id = h._root._station.place_station("chest", h._root._station.snap_to_grid(at))
			h._root._chest_wiring._migrating = false
			h._root._chests.register_clan_chest(id, "chest", h._root._station.snap_to_grid(at), clan, { CHEST_ITEM: 5 })
		var took: bool = await h._await_until(func():
			return seen.any(func(e: Array) -> bool: return str(e[0]) == bound and str(e[1]) == "take"), h._step_timeout() * 2.0)
		await h._await_settle(0.5)
		var refused: bool = took and not seen.any(func(e: Array) -> bool: return str(e[0]) == bound and bool(e[2]))
		var unchanged: bool = id != "" and h._root._chests.items_of(id) == { CHEST_ITEM: 5 }
		var pack_same: bool = h._root._registry.get_inventory(bound).get_item_count(CHEST_ITEM) == pack_before
		GameBus.chest_resolved.disconnect(on_resolved)
		if id != "":
			h._root._station.remove_station(id)
		var ok: bool = refused and unchanged and pack_same
		h._report("chest_take_refused", h.verdict(ok, true), "take-refused-chest-unchanged" if ok else "placed%d-took%d-refused%d-unchanged%d-pack%d" % [int(id != ""), int(took), int(refused), int(unchanged), int(pack_same)])
		return
	var before: int = h._root._inventory.get_item_count(CHEST_ITEM)
	await h._await_settle(2.0 * h._time_scale)
	GameBus.chest_intent.emit("use", {}, "")
	await h._await_settle(0.6)
	GameBus.chest_intent.emit("take", { "item": CHEST_ITEM, "qty": 1 }, "")
	await h._await_settle(2.5 * h._time_scale)
	var pack_same: bool = h._root._inventory.get_item_count(CHEST_ITEM) == before
	var no_view: bool = h._root._chest_wiring.view().is_empty()
	var ok: bool = pack_same and no_view
	h._report("chest_take_refused", h.verdict(ok, true), "take-refused-chest-unchanged" if ok else "pack%d-view%d" % [int(pack_same), int(no_view)])

## Phase 221 — the Character window's create button follows the host's record. Before `create_character` the client
## skips: the host records "skipped" and the client's sheet offers the button. After it, the host records a character
## and the client's sheet hides it. A listen host's own sheet is judged the same way; a dedicated one has none.
const CreationRules := preload("res://src/character/creation_rules.gd")
func _button_matches(h: Node, state: Dictionary) -> bool:
	var ui: Node = h._root._ui
	if ui == null:
		return false
	ui.refresh_character()
	var want: bool = not CreationRules.is_created(state)
	var button_ok: bool = ui._sheet_create_button == null or ui._sheet_create_button.visible == want
	return ui._creation_known and ui.creation_button_shown() == want and button_ok

func _ui_state(h: Node) -> String:
	var ui: Node = h._root._ui
	if ui == null:
		return "no_ui"
	return "known%d-shown%d-button%s-ui_%s-own_%s" % [int(ui._creation_known), int(ui.creation_button_shown()),
		"none" if ui._sheet_create_button == null else str(int(ui._sheet_create_button.visible)),
		str(ui._creation_state.get("state", "")), str(h._root._creation_wiring.own_state().get("state", ""))]

func creation_skip_button(h: Node) -> void:
	const DETAIL := "skipped-button-offered"
	if h._role == "host":
		var bound: String = h._live_bound_id()
		var skipped: bool = await h._await_until(func():
			return str(h._root._registry.creation_of(bound).get("state", "")) == CreationRules.STATE_SKIPPED, h._step_timeout())
		# A dedicated host has no sheet of its own: only its record of the client is judged there.
		var own_ok: bool = h._root._is_server or await h._await_until(func(): return _button_matches(h, h._root._creation_wiring.own_state()), h._step_timeout())
		var ok: bool = skipped and own_ok
		h._report("creation_skip_button", h.verdict(ok, true), DETAIL if ok else "skipped%d-own%d-%s" % [int(skipped), int(own_ok), _ui_state(h)])
		return
	h._creations_seen.clear()
	GameBus.character_creation_intent.emit("skip", {}, "")
	var answered: bool = await h._await_until(func(): return not h._creations_seen.is_empty(), h._step_timeout())
	var skipped: bool = answered and str(h._creations_seen[0][1]) == ""
	var state: Dictionary = h._root._creation_wiring.own_state()
	var button_ok: bool = str(state.get("state", "")) == CreationRules.STATE_SKIPPED and _button_matches(h, state)
	await h._await_settle(1.0)   # past the host's per-player creation rate limit, before `create_character`
	var ok: bool = skipped and button_ok
	h._report("creation_skip_button", h.verdict(ok, true), DETAIL if ok else "skipped%d-button%d-%s" % [int(skipped), int(button_ok), str(h._creations_seen)])

func creation_button_synced(h: Node) -> void:
	const DETAIL := "created-button-hidden"
	var created := func() -> bool:
		var state: Dictionary = h._root._creation_wiring.own_state()
		return CreationRules.is_created(state) and (h._root._is_server or _button_matches(h, state))
	var ok: bool = await h._await_until(created, h._step_timeout())
	if h._role == "host":
		var peer_created: bool = CreationRules.is_created(h._root._registry.creation_of(h._live_bound_id()))
		h._report("creation_button_synced", h.verdict(ok and peer_created, true), DETAIL if ok and peer_created else "own%d-peer%d-%s" % [int(ok), int(peer_created), _ui_state(h)])
		return
	h._report("creation_button_synced", h.verdict(ok, true), DETAIL if ok else "button_shown-%s" % str(h._root._creation_wiring.own_state().get("state", "")))

## Phase 209 — the host hands the client's player a book about a technology neither of them knows. The client
## reads it: the client's player learns it (host record and client mirror), and the host's own player does not.
const BOOK_ITEM := "BookTechBasicSmithing"
const BOOK_TECH := "TechBasicSmithing"
func book_teaches_client(h: Node) -> void:
	await h._await_settle(1.0 * h._time_scale)
	if h._role == "host":
		var bound: String = h._live_bound_id()
		var local: String = h._root._registry.local_player_id
		var host_before: bool = h._root._technology.is_unlocked(BOOK_TECH, local)
		var fresh: bool = bound != "" and not h._root._technology.is_unlocked(BOOK_TECH, bound)
		if fresh:
			h._root._registry.get_inventory(bound).add_item(BOOK_ITEM, 1)
			h._root._chest_wiring._push_inventory(bound)
		var learnt: bool = fresh and await h._await_until(func(): return h._root._technology.is_unlocked(BOOK_TECH, bound), h._step_timeout() * 2.0)
		var kept: bool = bound != "" and h._root._registry.get_inventory(bound).get_item_count(BOOK_ITEM) == 1
		var host_same: bool = h._root._technology.is_unlocked(BOOK_TECH, local) == host_before and not host_before
		var ok: bool = learnt and kept and host_same
		h._report("book_teaches_client", h.verdict(ok, true), "client-learnt-host-unchanged" if ok else "fresh%d-learnt%d-kept%d-host%d" % [int(fresh), int(learnt), int(kept), int(host_same)])
		return
	var got: bool = await h._await_until(func(): return h._root._inventory.get_item_count(BOOK_ITEM) >= 1, h._step_timeout() * 2.0)
	if got:
		GameBus.writing_intent.emit("read", BOOK_ITEM, "")
	var learnt: bool = got and await h._await_until(func(): return h._root._technology.is_unlocked(BOOK_TECH), h._step_timeout() * 2.0)
	var kept: bool = h._root._inventory.get_item_count(BOOK_ITEM) >= 1
	var ok: bool = learnt and kept
	h._report("book_teaches_client", h.verdict(ok, true), "client-learnt-host-unchanged" if ok else "got%d-learnt%d-kept%d" % [int(got), int(learnt), int(kept)])

## Phase 216 — the host gives the client's player a tamed wolf beside them. The client asks to mount: the host
## records the rider, the client is told and sees the broadcast; the client asks to get off and the host records it.
## The wolf is a fixed instance id both sides know, so the client can name it; the host keeps it beside the client.
const MOUNT_CREATURE := "GraywolfPack"
const MOUNT_CHUNK := Vector2i(0, 0)
const MOUNT_INDEX := 99
func mount_dismount(h: Node) -> void:
	var iid: String = h._root._creature._instance_id(MOUNT_CHUNK, MOUNT_CREATURE, MOUNT_INDEX)
	await h._await_settle(1.0 * h._time_scale)
	if h._role == "host":
		var peer: int = h._peer_id()
		var bound: String = h._live_bound_id()
		var made: String = h._root._creature._spawn(MOUNT_CREATURE, MOUNT_CHUNK, MOUNT_INDEX)
		var tamed: bool = made == iid and bound != "" and h._root._creature.mark_tamed(iid, bound)
		var slice: Node = h._root._mount_wiring.slice
		var mounted := false
		var deadline := Time.get_ticks_msec() + int(h._step_timeout() * 2.0 * 1000.0)
		while tamed and not mounted and Time.get_ticks_msec() < deadline:
			var at: Variant = h._root._networking.get_last_known_state(peer) if h._root._networking.has_last_known_state(peer) else null
			if at is Vector3:
				h._root._creature.set_instance_position(iid, at)   # keep the wolf at its tamer's feet
			mounted = slice.mounted_instance(bound) == iid
			await h._await_settle(0.2)
		var off: bool = mounted and await h._await_until(func(): return not slice.is_mounted(bound), h._step_timeout() * 2.0)
		var ok: bool = tamed and mounted and off
		h._report("mount_dismount", h.verdict(ok, true), "mounted-then-dismounted" if ok else "tamed%d-mounted%d-off%d" % [int(tamed), int(mounted), int(off)])
		return
	var told := { "mount": false, "off": false, "seen": false, "last": "" }
	var on_resolved := func(_pid: String, action: String, ok: bool, reason: String) -> void:
		told["last"] = reason
		if ok:
			told["mount" if action == "mount" else "off"] = true
	var on_changed := func(_player: String, instance: String) -> void:
		if instance == iid:
			told["seen"] = true
	GameBus.mount_resolved.connect(on_resolved)
	GameBus.mount_changed.connect(on_changed)
	var deadline := Time.get_ticks_msec() + int(h._step_timeout() * 2.0 * 1000.0)
	while not told["mount"] and Time.get_ticks_msec() < deadline:
		GameBus.mount_intent.emit(iid, "")   # refused until the host has stood the wolf beside us: try again
		await h._await_settle(1.0)
	var seen: bool = told["mount"] and await h._await_until(func(): return told["seen"], h._step_timeout())
	deadline = Time.get_ticks_msec() + int(h._step_timeout() * 2.0 * 1000.0)
	while told["mount"] and not told["off"] and Time.get_ticks_msec() < deadline:
		GameBus.dismount_intent.emit("")
		await h._await_settle(1.0)
	GameBus.mount_resolved.disconnect(on_resolved)
	GameBus.mount_changed.disconnect(on_changed)
	var ok: bool = told["mount"] and seen and told["off"]
	h._report("mount_dismount", h.verdict(ok, true), "mounted-then-dismounted" if ok else "mount%d-seen%d-off%d-last-%s" % [int(told["mount"]), int(seen), int(told["off"]), str(told["last"]).replace(" ", "_")])

## Phase 195 — host half of `creature_far_delta`: how many of `points` went out to `peer` as exactly one packet naming
## `iid`, counted below the AOI path. A packet is sent at once (a spy on the raw sender) or, under a link emulator
## (`wan_bad`), queued in `_pending` and sent by `_drain_emulator` later, so both are counted.
func far_delta_sent(h: Node, peer_id: int, iid: String, points: Array) -> int:
	var net = h._root._networking
	var peer := int(peer_id)
	var transport = net._ensure_transport()
	var real_send: Callable = transport._send_raw
	var counting := [false, 0]
	transport._send_raw = func(to: int, bytes: PackedByteArray) -> void:
		if counting[0] and to == peer and bytes.get_string_from_utf8().contains(iid):
			counting[1] += 1
		real_send.call(to, bytes)
	var sent := 0
	for p in points:
		var queued_before := _queued_for(net, peer, iid)
		counting[0] = true
		counting[1] = 0
		net._peer_spatial.update(peer, WorldPos.to_scene(p, Vector2i.ZERO))
		GameBus.creature_state_changed.emit(iid, "ForestBoar", "idle", p)
		net._peer_spatial.update(peer, net.get_aoi_center(peer))
		counting[0] = false
		if int(counting[1]) + _queued_for(net, peer, iid) - queued_before == 1:
			sent += 1
		await h._await_settle(0.5)
	transport._send_raw = real_send
	return sent

func _queued_for(net: Object, peer: int, needle: String) -> int:
	var n := 0
	for e: Dictionary in net._pending:
		if int(e.get("peer_id", -1)) == peer and str(e.get("payload", "")).contains(needle):
			n += 1
	return n

## Phase 297 — LAN discovery finds the harness host: the client sends the status query the Join screen sends, aimed at
## the loopback address it joined (`ServerProbe.discover` with that one target), and must get the host's answer with
## its game port and this build's protocol. The host must have answered it on its status port.
const ServerProbe := preload("res://src/networking/server_probe.gd")
const ServerStatus := preload("res://src/networking/server_status.gd")
const NetAddress := preload("res://src/networking/net_address.gd")
## Phase 297 — join the host the driver named (`--client <addr>`: a host, `host:port`, `[v6]:port` or bare IPv6).
static func join_host(h: Node) -> Error:
	var a := NetAddress.parse(str(h._root._host_address))
	if not bool(a["ok"]):
		return ERR_INVALID_PARAMETER
	return h._root._networking.join(str(a["host"]), int(a["port"]))

## Phase 308 — a client that joined sees at least one creature within a second of the snapshot: the host spawned
## the contents round the spawn before the snapshot was built, so the creatures rode it.
func join_creatures(h: Node) -> void:
	var ok: bool = await h._await_until(func() -> bool: return h._root._creature.get_all_instances().size() > 0, 1.0)
	h._report("join_creatures", h.verdict(ok, true), "creatures_on_join" if ok else "no_creature_within_1s")

func lan_discovery(h: Node) -> void:
	if h._role == "host":
		var answered: bool = await h._await_until(func() -> bool:
			var st: Node = h._root._networking._m3.status_server
			return st != null and int(st.answered) > 0, h._step_timeout() * 2.0)
		h._report("lan_discovery", h.verdict(answered, true), "status-answered" if answered else "no_query_answered")
		return
	var a := NetAddress.parse(str(h._root._host_address))
	var probe := ServerProbe.new()
	var found := {}
	if bool(a["ok"]) and probe.open() == OK:
		var status_port := ServerStatus.default_status_port(int(a["port"]))
		var sent := { "at": -100000 }
		await h._await_until(func() -> bool:
			var now := Time.get_ticks_msec()
			if now - int(sent["at"]) >= 1000:
				sent["at"] = now
				probe.discover(status_port, "lan", [str(a["host"])], now)
			for ans in probe.poll(now):
				var st: Dictionary = ans["status"]
				if int(st["game_port"]) == int(a["port"]) and int(st["protocol"]) == ServerStatus.PROTOCOL_VERSION:
					found["ip"] = str(ans["ip"])   # a lambda's locals are copies: mutate, do not reassign
			return not found.is_empty(), h._step_timeout() * 2.0)
	probe.close()
	h._report("lan_discovery", h.verdict(not found.is_empty(), true),
		"status-answered" if not found.is_empty() else "no_answer_from_%s" % str(a.get("host", "?")))

## Phase 223 — the main menu's join path connects; since Phase 224 (#599) through a real main menu. The harness
## client drops its connection and boots a third process with no role (`--menu-join <host>`): the main menu opens,
## the Join form's choice (`MainMenu.join_choice`) goes through `MenuWiring.start` and `GameRoot._build_and_boot`,
## the world snapshot arrives and that process reports its position, then exits 0. The host sees a new peer
## connect, bind an identity and report (so it does not quit under a client whose snapshot is still crossing).
const MenuWiring := preload("res://src/menu/menu_wiring.gd")
func menu_join(h: Node) -> void:
	await h._await_settle(1.0 * h._time_scale)
	if h._role == "host":
		var fresh: Array = []
		var on_connected := func(id: int) -> void: fresh.append(id)
		h._root.multiplayer.peer_connected.connect(on_connected)
		var bound: bool = await h._await_until(func():
			return fresh.any(func(p: int) -> bool:
				return str(h._root._networking.get_player_id(p)) != "" and h._root._networking.has_last_known_state(p)), h._step_timeout() * 3.0)
		h._root.multiplayer.peer_connected.disconnect(on_connected)
		await h._await_link_drained()
		await h._await_settle(2.0 * h._time_scale)
		h._report("menu_join", h.verdict(bound, true), "joined-from-menu" if bound else "connected%d-bound0" % fresh.size())
		return
	# Phase 224 (#599) — the joining side is a THIRD process booted with no role at all: it opens the real main
	# menu and joins through `MenuWiring.start` (`--menu-join`, see menu_wiring.gd). This process steps aside
	# first, so the host's fresh peer is that one.
	h._root._networking.disconnect_all()
	await h._await_settle(h.RECONNECT_WAIT_SECS * h._time_scale)
	var args := PackedStringArray(["--headless", "--path", ProjectSettings.globalize_path("res://"), "--",
		MenuWiring.MENU_JOIN_ARG, h._root._host_address])
	var pid := OS.create_process(OS.get_executable_path(), args)
	var exited: bool = pid > 0 and await h._await_until(func(): return not OS.is_process_running(pid),
		h._step_timeout() * 3.0 + MenuWiring.MENU_JOIN_SETTLE)
	var code := OS.get_process_exit_code(pid) if exited else -1
	if pid > 0 and not exited:
		OS.kill(pid)
	h._report("menu_join", h.verdict(exited and code == 0, true),
		"joined-from-menu" if exited and code == 0 else "spawned%d-exit%d" % [int(pid > 0), code])

## #706 — a client of another build is refused before any sync. The harness client (already off the host since
## `menu_join`) boots a third process that joins through the main menu like `menu_join`, but claims a forged build
## (`--harness-game-version`). The host must see that peer connect and leave without ever binding an identity (so
## no snapshot, chunk or entity sync was sent to it); the third process must exit with
## `MenuWiring.MENU_JOIN_BUILD_REFUSED`, which it only does when the join ended on a build refusal key.
const FORGED_VERSION := "0.0.0-forged"
func version_refused(h: Node) -> void:
	if h._role == "host":
		var fresh: Array = []
		var gone: Array = []
		var joined: Array = []
		var on_connected := func(id: int) -> void: fresh.append(id)
		var on_gone := func(id: int) -> void: gone.append(id)
		var on_joined := func(id: int, _player: String, _re: bool) -> void: joined.append(id)
		h._root.multiplayer.peer_connected.connect(on_connected)
		h._root.multiplayer.peer_disconnected.connect(on_gone)
		GameBus.player_joined.connect(on_joined)
		var left: bool = await h._await_until(func():
			return fresh.any(func(p: int) -> bool: return gone.has(p)), h._step_timeout() * 3.0)
		h._root.multiplayer.peer_connected.disconnect(on_connected)
		h._root.multiplayer.peer_disconnected.disconnect(on_gone)
		GameBus.player_joined.disconnect(on_joined)
		var bound := fresh.any(func(p: int) -> bool: return joined.has(p))
		var ok := left and not bound
		h._report("version_refused", h.verdict(ok, true), "forged-build-refused" if ok else
			"connected%d-left%d-bound%d-refused%d" % [fresh.size(), int(left), int(bound), int(h._root._networking._m2.refused_total)])
		return
	await h._await_settle(1.0 * h._time_scale)
	var args := PackedStringArray(["--headless", "--path", ProjectSettings.globalize_path("res://"), "--",
		MenuWiring.MENU_JOIN_ARG, h._root._host_address, ServerStatus.FORGE_VERSION_ARG, FORGED_VERSION])
	var pid := OS.create_process(OS.get_executable_path(), args)
	var exited: bool = pid > 0 and await h._await_until(func(): return not OS.is_process_running(pid),
		h._step_timeout() * 3.0)
	var code := OS.get_process_exit_code(pid) if exited else -1
	if pid > 0 and not exited:
		OS.kill(pid)
	var ok := exited and code == MenuWiring.MENU_JOIN_BUILD_REFUSED
	h._report("version_refused", h.verdict(ok, true), "forged-build-refused" if ok else "spawned%d-exit%d" % [int(pid > 0), code])

## Phase 261 — a client picks up a loose item and the host (and so every peer) sees it gone. Both sides name the same
## item (placement is a pure function of the seed and the tile); the client (which stands near the rendezvous, within the host's edit reach of it) asks to pick it up.
## The host must see it taken, the client must hold it, and an immediate second pick of it is refused.
func loose_pick_synced(h: Node) -> void:
	var loose: Node = h._root._loose
	var from := Vector2(h.RENDEZVOUS.x, h.RENDEZVOUS.z)
	var items: Array = loose.items_near(from, 40.0)
	if items.is_empty():
		h._report("loose_pick_synced", "fail", "no_item")
		return
	# The nearest one (both peers compute the same items, so they agree on it).
	var it: Dictionary = items[0]
	for c in items:
		if (c["xz"] as Vector2).distance_to(from) < (it["xz"] as Vector2).distance_to(from):
			it = c
	var id: String = str(it["id"])
	if h._role == "host":
		var taken: bool = await h._await_until(func(): return loose.is_taken(id), h._step_timeout() * 3.0)
		h._report("loose_pick_synced", h.verdict(taken, true), id if taken else "never_taken")
		return
	# The host checks a remote pick against the fabric's pick reach from the peer's reported position, and this
	# client reports RENDEZVOUS unless told otherwise: it walks its body from RENDEZVOUS to the item under the
	# host's speed cap (1 m per 0.3 s) and reports where the body really is on each leg.
	var target: Vector2 = it["xz"]
	var start := from
	var legs := maxi(1, ceili(start.distance_to(target)))
	h._report_actual = true
	for i in range(0, legs + 1):
		var p := start.lerp(target, float(i) / float(legs))
		var ground: float = float(loose.height_fn.call(p)) if loose.height_fn.is_valid() else float(h.RENDEZVOUS.y)
		h._root._player.place_at_world_pos(WorldPos.from_world(p.x, ground + 1.0, p.y))
		h._report_position()
		await h._await_settle(0.3)
	h._report_position()
	await h._await_settle(1.0 * h._time_scale)
	var before: int = h._root._inventory.get_item_count(str(it["kind"]))
	GameBus.loose_pick_requested.emit(id, "")
	var gone: bool = await h._await_until(func(): return loose.is_taken(id) and h._root._inventory.get_item_count(str(it["kind"])) > before, h._step_timeout() * 3.0)
	# Walk back to RENDEZVOUS the same way, so the reports that follow are not a jump the speed cap pulls back.
	for i in range(legs, -1, -1):
		var p := start.lerp(target, float(i) / float(legs))
		var ground: float = float(loose.height_fn.call(p)) if loose.height_fn.is_valid() else float(h.RENDEZVOUS.y)
		h._root._player.place_at_world_pos(WorldPos.from_world(p.x, ground + 1.0, p.y))
		h._report_position()
		await h._await_settle(0.3)
	h._report_actual = false
	h._report_position()
	h._report("loose_pick_synced", h.verdict(gone, true), id if gone else "never_taken")

## Phase 268 — a station is crafted, selected in the hotbar and placed over the socket. The host grants the client
## what the carpentry bench is made of; the client crafts it, selects it in the hotbar and clicks: the request
## reaches the host, which places the bench (owned by the client, the item consumed) and the client's own station
## list gains it. Then the client asks again with no bench left: the host refuses and stands nothing up. Phase 376: the
## client is told the bench is its own (its map marks it) and is not told of a bench the host's player owns; the
## host's own player is not shown the client's.
func station_from_hotbar(h: Node) -> void:
	await h._await_settle(1.0 * h._time_scale)
	if h._role == "host":
		var bound: String = h._live_bound_id()
		var pack: Node = h._root._registry.get_inventory(bound) if bound != "" else null
		if pack == null:
			h._report("station_from_hotbar", "fail", "no_owner")
			return
		var seen: Array = []
		var on_resolved := func(pid: String, action: String, ok: bool, reason: String) -> void: seen.append([pid, action, ok, reason])
		GameBus.station_resolved.connect(on_resolved)
		pack.add_item("Branch", 4)
		pack.add_item("LooseStone", 2)
		h._root._technology.note_obtained(bound, "Branch")
		h._root._technology.note_obtained(bound, "LooseStone")
		GameBus.inventory_synced.emit(bound, pack.get_contents(), pack.get_durability_data())
		var owned := func() -> bool:
			return h._root._station.get_all_stations().any(func(st: Dictionary) -> bool: return str(st.get("owner", "")) == bound)
		var host_bench: String = h._root._station.place_station("carpentry bench", (h._root._player.get_position() as Vector3) + Vector3(300.0, 0.0, 300.0), str(h._root._registry.local_player_id))
		var placed: bool = await h._await_until(owned, h._step_timeout() * 2.0)
		var refused: bool = await h._await_until(func() -> bool:
			return seen.any(func(e: Array) -> bool: return str(e[0]) == bound and str(e[1]) == "place" and not bool(e[2]) and str(e[3]) == "no_item"), h._step_timeout() * 2.0)
		var count_ok: bool = h._root._station.get_all_stations().filter(func(st: Dictionary) -> bool: return str(st.get("owner", "")) == bound).size() == 1
		var consumed: bool = int(pack.get_item_count("CarpentryBench")) == 0
		var mine: Array = h._root._station_wiring.own_stations().filter(func(e: Dictionary) -> bool: return str(e["type"]) == "carpentry bench")
		var apart: bool = mine.size() == 1
		h._root._station.remove_station(host_bench)
		GameBus.station_resolved.disconnect(on_resolved)
		for st: Dictionary in h._root._station.get_all_stations():
			if str(st.get("owner", "")) == bound:
				h._root._station.remove_station(str(st["id"]))
		var ok: bool = placed and refused and count_ok and consumed and apart
		h._report("station_from_hotbar", h.verdict(ok, true), "placed-from-hotbar-refused-without-item" if ok
			else "placed%d-refused%d-one%d-consumed%d-hostown%d" % [int(placed), int(refused), int(count_ok), int(consumed), mine.size()])
		return
	var inv: Node = h._root._inventory
	if not await h._await_until(func() -> bool: return inv.get_item_count("Branch") >= 4 and inv.get_item_count("LooseStone") >= 2, h._step_timeout()):
		h._report("station_from_hotbar", "fail", "no_inputs")
		return
	var tries := 0
	while inv.get_item_count("CarpentryBench") < 1 and tries < 5:
		GameBus.craft_requested.emit("RecipeCarpentryBench")
		tries += 1
		await h._await_until(func() -> bool: return inv.get_item_count("CarpentryBench") >= 1, 2.0)
	if inv.get_item_count("CarpentryBench") < 1:
		h._report("station_from_hotbar", "fail", "craft_failed")
		return
	var before: int = h._root._station.get_all_stations().size()
	GameBus.hotbar_station_selected.emit("CarpentryBench")
	var player: Node = h._root._player
	var body: Vector3 = player.get_position()
	var sent: bool = player._station_placer.request(inv, body + Vector3(2.0, -0.9, 0.0), body)
	var seen_here: bool = await h._await_until(func() -> bool: return h._root._station.get_all_stations().size() > before, h._step_timeout() * 2.0)
	var gone: bool = await h._await_until(func() -> bool: return inv.get_item_count("CarpentryBench") == 0, h._step_timeout())
	var own_list := func() -> Array: return h._root._station_wiring.own_stations().filter(func(e: Dictionary) -> bool: return str(e["type"]) == "carpentry bench")
	var told: bool = await h._await_until(func() -> bool: return (own_list.call() as Array).size() >= 1, h._step_timeout())
	var told_n: int = (own_list.call() as Array).size()   # now: the host takes the bench down once it has seen the refusal
	# Again with no bench in the pack: the placer is no longer armed, so ask the host directly as a modified
	# client would; the host must refuse it.
	GameBus.station_intent.emit("place", { "item": "CarpentryBench", "ox": -2.0, "oy": -0.9, "oz": 0.0, "rot": 0 }, "")
	await h._await_settle(1.5 * h._time_scale)
	var one_more: bool = h._root._station.get_all_stations().size() <= before + 1
	var only_mine: bool = told and told_n == 1
	GameBus.hotbar_station_selected.emit("")
	var ok: bool = sent and seen_here and gone and one_more and only_mine
	h._report("station_from_hotbar", h.verdict(ok, true), "placed-from-hotbar-refused-without-item" if ok
		else "sent%d-seen%d-consumed%d-one%d-own%d" % [int(sent), int(seen_here), int(gone), int(one_more), told_n])

## Phase 269 — crafting at the station. The host gives the client's player four Thornwood and the carpentry
## technology, waits for the client to report where its body really stands, and stands a carpentry bench 1.5 m
## from it. The client uses the bench (the interact input's own rule), its window lists the planks, and Craft
## makes three planks. The host then moves the bench 40 m away: the client's window closes, and the same request
## sent anyway is refused by the host (`station_required`), the client's pack unchanged.
## The step tests crafting, not combat: the regenerated world spawns creatures round RENDEZVOUS, and a boar's hits
## knock the client's body about half a metre each (a host teleport) until it dies and respawns at RENDEZVOUS, on the
## waystone `waystone_travel` left there, which the interact rule then prefers to the bench. So for the whole step the
## host keeps creatures off the client the way the playtest bot and the clan probe do (`STATION_CLEAR_M`).
const STATION_RECIPE := "RecipeThornwoodPlank"
const STATION_TYPE := "carpentry bench"
const STATION_TECH := "TechBasicCarpentry"
const STATION_CLEAR_M := 40.0
const CraftCatalog := preload("res://src/crafting/craft_catalog.gd")
func station_craft(h: Node) -> void:
	await h._await_settle(1.0 * h._time_scale)
	const DETAIL := "crafted-at-station-refused-away"
	if h._role == "host":
		var bound: String = h._live_bound_id()
		var pack: Node = h._root._registry.get_inventory(bound) if bound != "" else null
		if pack == null:
			h._report("station_craft", "fail", "no_owner")
			return
		var keep_clear := func() -> void: _clear_creatures_near(h, bound)
		keep_clear.call()
		h.get_tree().process_frame.connect(keep_clear)
		var seen: Array = []
		var on_craft := func(r: Dictionary) -> void:
			if str(r.get("player_id", "")) == bound and str(r.get("recipe_id", "")) == STATION_RECIPE:
				seen.append([bool(r.get("success", false)), str(r.get("reason", ""))])
		GameBus.craft_resolved.connect(on_craft)
		pack.add_item("Thornwood", 4)
		h._root._technology.learn("technology", STATION_TECH, bound)
		h._root._chest_wiring._push_inventory(bound)
		var came: bool = await h._await_client_ready("station_craft", bound)
		await h._await_settle(1.0 * h._time_scale)
		var at: Variant = h._root._chest_wiring.player_pos(bound)
		var near := ""
		if came and at is Vector3:
			# A bench left by an earlier step (the hotbar one lands late on a slow runner) nearer the body would win the pick.
			for st: Dictionary in h._root._station.get_all_stations():
				var sp: Variant = st.get("position", null)
				if sp is Vector3 and (sp as Vector3).distance_to(at as Vector3) <= CraftCatalog.INTERACT_REACH + 1.0:
					h._root._station.remove_station(str(st["id"]))
			near = h._root._station.place_station(STATION_TYPE, (at as Vector3) + Vector3(1.5, 0.0, 0.0))
		# The bench must be what the interact input picks where the body stands (no nearer chest, bed or waystone).
		var picked: bool = near != "" and CraftCatalog.interact_station(h._root._station.get_all_stations(), at as Vector3) == near
		var crafted: bool = near != "" and await h._await_until(func() -> bool:
			return seen.any(func(e: Array) -> bool: return bool(e[0])), h._step_timeout() * 3.0)
		var far := ""
		if near != "":
			h._root._station.remove_station(near)
			far = h._root._station.place_station(STATION_TYPE, (at as Vector3) + Vector3(40.0, 0.0, 0.0))
		var refused: bool = crafted and await h._await_until(func() -> bool:
			return seen.any(func(e: Array) -> bool: return not bool(e[0]) and str(e[1]) == "station_required:" + STATION_TYPE), h._step_timeout() * 3.0)
		var planks: int = int(pack.get_item_count("ThornwoodPlank"))
		var wood: int = int(pack.get_item_count("Thornwood"))
		GameBus.craft_resolved.disconnect(on_craft)
		h.get_tree().process_frame.disconnect(keep_clear)
		if far != "":
			h._root._station.remove_station(far)
		var ok: bool = picked and crafted and refused and planks == 3 and wood == 2
		h._report("station_craft", h.verdict(ok, true), DETAIL if ok
			else "came%d-placed%d-picked%d-crafted%d-refused%d-planks%d-wood%d" % [int(came), int(near != ""), int(picked), int(crafted), int(refused), planks, wood])
		return
	var inv: Node = h._root._inventory
	var ui: Node = h._root._ui
	var player: Node = h._root._player
	if not await h._await_until(func() -> bool: return inv.get_item_count("Thornwood") >= 4 and h._root._technology.is_unlocked(STATION_TECH), h._step_timeout() * 2.0):
		h._report("station_craft", "fail", "no_inputs")
		return
	# Report where the body really is, so the host stands the bench beside it and judges the craft from there.
	h._report_actual = true
	h._report_position()
	await h._await_settle(2.0 * h._time_scale)
	var announced := {}
	var found: bool = await h._await_until(func() -> bool:
		h._announce_ready("station_craft", announced)
		return player.interact_station() != "", h._step_timeout() * 4.0)
	var sid: String = player.interact_station() if found else ""
	if sid != "":
		GameBus.station_window_requested.emit(sid)   # what the interact input sends at a crafting station
	var opened: bool = sid != "" and ui.is_window_open("station")
	var card: Dictionary = {}
	if opened:
		for c: Dictionary in ui.station_window.cards():
			if str(c["id"]) == STATION_RECIPE:
				card = c
	var sent := 0
	if not card.is_empty():
		ui.station_window.select(STATION_RECIPE)
		sent = ui.station_window.craft_selected()
	var made: bool = sent == 1 and await h._await_until(func() -> bool: return inv.get_item_count("ThornwoodPlank") >= 3, h._step_timeout() * 3.0)
	# The host moves the bench away: this window closes, and a bench is listed far from the body.
	var closed: bool = made and await h._await_until(func() -> bool:
		var benches: Array = h._root._station.get_all_stations().filter(func(st: Dictionary) -> bool: return str(st.get("type", "")) == STATION_TYPE)
		return not ui.is_window_open("station") and not benches.is_empty() and player.interact_station() == "", h._step_timeout() * 3.0)
	if closed:
		GameBus.craft_requested.emit(STATION_RECIPE)   # asked anyway, as a modified client would
		await h._await_settle(2.0 * h._time_scale)
	var kept: bool = inv.get_item_count("ThornwoodPlank") == 3 and inv.get_item_count("Thornwood") == 2
	h._report_actual = false
	h._report_position()
	var ok: bool = opened and not card.is_empty() and made and closed and kept
	h._report("station_craft", h.verdict(ok, true), DETAIL if ok
		else "found%d-opened%d-listed%d-sent%d-made%d-closed%d-kept%d" % [int(found), int(opened), int(not card.is_empty()), sent, int(made), int(closed), int(kept)])

## Host: despawn every creature within `STATION_CLEAR_M` (on the x/z plane) of where the host judges `player_id`.
static func _clear_creatures_near(h: Node, player_id: String) -> void:
	var at: Variant = h._root._chest_wiring.player_pos(player_id)
	if not at is Vector3:
		return
	for inst: Dictionary in h._root._creature.get_all_instances():
		var c: Vector3 = inst["position"]
		if Vector2(c.x - (at as Vector3).x, c.z - (at as Vector3).z).length() <= STATION_CLEAR_M:
			h._root._creature.despawn_instance(str(inst["instance_id"]))
## Phase 263 — a client's predicted edit. The client digs a block beside its body: the dig is predicted (its voxel
## data changes at once, its chunk remeshed ahead of streaming) and the host confirms it; with the native mesher on
## a delayed link (lan, wan_br) the edited mesh is on screen BEFORE the confirmation arrives. Then it digs one out of
## the host's reach: the host refuses it and the client's column is rolled back to exactly what it was. The host
## sees one dig applied and one refused. The client prints its timings (network round trip, edit to visible).
const NativeBuilderScript := preload("res://src/terrain/native_builder.gd")
const NetProfilesScript := preload("res://src/networking/net_profiles.gd")
const PREDICT_OFFSET_M := 1.5
const PREDICT_FAR_M := 70.0   # past NetworkingSlice.MAX_EDIT_REACH (60 m), inside the client's loaded window
func predicted_edit(h: Node) -> void:
	await h._await_settle(1.0 * h._time_scale)
	var net: Node = h._root._networking
	if h._role == "host":
		var mines := [0]
		var on_changed := func(action: String, _p: Vector3, _n: Vector3, _m: String) -> void:
			if action == "mine" or action == "dig":   # Phase 300: a bare-hands dig at minRadius or more is a brush op
				mines[0] += 1
		GameBus.block_changed.connect(on_changed)
		var refused0: int = int(net._m2.edit_refusals_sent)
		var seen: bool = await h._await_until(func() -> bool: return mines[0] >= 1 and int(net._m2.edit_refusals_sent) > refused0, h._step_timeout() * 3.0)
		await h._await_settle(1.0 * h._time_scale)
		GameBus.block_changed.disconnect(on_changed)
		var ok: bool = seen and mines[0] == 1 and int(net._m2.edit_refusals_sent) == refused0 + 1
		h._report("predicted_edit", h.verdict(ok, true), "predicted-confirmed-refused-rolled-back" if ok
			else "mines%d-refusals%d" % [mines[0], int(net._m2.edit_refusals_sent) - refused0])
		return
	var voxel: Node = h._root._voxel
	var pred: RefCounted = voxel._predict
	var remesh: RefCounted = h._root._chunk_manager._m1.remesh
	var acks: Array = []
	var on_ack := func(seq: int, accepted: bool, _span: Dictionary) -> void: acks.append([seq, accepted, Time.get_ticks_usec()])
	var rolled: Array = []
	var on_rolled := func(_action: String, reason: String) -> void: rolled.append(reason)
	GameBus.block_edit_acked.connect(on_ack)
	GameBus.block_edit_rolled_back.connect(on_rolled)
	var body: Vector3 = h._root._player.get_position()
	# The kept dig.
	var xz := Vector2(body.x + PREDICT_OFFSET_M, body.z)
	var top: float = voxel.get_voxel_height_at(xz)
	# The player's work on it built the dug chunk ahead (PR #648 review), as `work_start_requested` does.
	voxel._edit.prebuild_edit("mine", Vector3(xz.x, top - 0.05, xz.y), Vector3.UP, "")
	await h._await_settle(0.5 * h._time_scale)
	# A slow runner can still be building after the fixed settle, and the dig would then not lead the answer
	# (main CI: lead0 under wan_br). Wait for the held build to finish, bounded.
	var pre: RefCounted = remesh.prebuild
	var pre_done: bool = await h._await_until(func() -> bool:
		return pre._spec.is_empty() or WorkerThreadPool.is_task_completed(int(pre._spec.get("task", -1))), h._step_timeout() * 2.0)
	if not pre_done:
		print("[Harness] predicted_edit: prebuild still running after the wait")
	var n0: int = remesh.samples.size()
	var t0 := Time.get_ticks_usec()
	GameBus.block_mine_requested.emit(Vector3(xz.x, top - 0.05, xz.y), Vector3.UP, "", {})
	var seq: int = int(pred._next_seq)
	var predicted: bool = pred.is_pending(seq) and voxel.get_voxel_height_at(xz) < top
	var confirmed: bool = await h._await_until(func() -> bool: return acks.any(func(a: Array) -> bool: return a[0] == seq and a[1]), h._step_timeout() * 2.0)
	var ack_usec: int = 0
	for a: Array in acks:
		if a[0] == seq:
			ack_usec = int(a[2])
	var own: Array = remesh.samples.slice(n0).filter(func(s: Dictionary) -> bool: return bool(s["primary"]))
	if own.is_empty():
		# A slow runner can still be building on a worker when the answer lands: give it a bounded wait to attach.
		await h._await_until(func() -> bool: return remesh.samples.slice(n0).any(func(s: Dictionary) -> bool: return bool(s["primary"])), h._step_timeout() * 2.0)
		own = remesh.samples.slice(n0).filter(func(s: Dictionary) -> bool: return bool(s["primary"]))
	var visible_usec: int = int(own[0]["at_usec"]) if not own.is_empty() else 0
	var visible_first: bool = visible_usec > 0 and ack_usec > 0 and visible_usec <= ack_usec
	# On loopback the answer can beat any build; without the native mesher the build waits for a worker.
	var profile := str(net.net_profile)
	# Only a main-thread (synchronous or prebuilt) rebuild must lead the answer: a worker build races the round trip
	# against a shared runner's scheduler (main CI: lead0 under wan_br), so it is reported and must still attach.
	var must_lead: bool = NativeBuilderScript.is_native() and NetProfilesScript.rtt_ms(profile) > 0.0 \
		and not own.is_empty() and bool(own[0]["sync"])
	var kept: bool = confirmed and not pred.is_pending(seq) and voxel.get_voxel_height_at(xz) < top
	print("[Harness] predicted_edit profile=%s network %.1f ms, visible %.1f ms after the completion (%s frames, %s), %s the confirmation" % [
		profile if profile != "" else "loopback", float(ack_usec - t0) / 1000.0, float(visible_usec - t0) / 1000.0 if visible_usec > 0 else -1.0,
		str(own[0]["frames"]) if not own.is_empty() else "-",
		("main thread, prebuilt" if bool(own[0].get("prebuilt", false)) else "main thread") if not own.is_empty() and bool(own[0]["sync"]) else "worker",
		"before" if visible_first else "after"])
	# The refused dig: out of the host's reach.
	var far := Vector2(body.x + PREDICT_FAR_M, body.z)
	var tile: Vector2i = voxel._resolve_edit_tile("mine", Vector3(far.x, 0.0, far.y), Vector3.UP)["tile"]
	var before := var_to_bytes([voxel._edits.get(voxel._tile_key(tile), null), voxel.get_runs_at_tile(tile)])
	var far_top: float = voxel.get_voxel_height_at(far)
	GameBus.block_mine_requested.emit(Vector3(far.x, far_top - 0.05, far.y), Vector3.UP, "", {})
	var seq2: int = int(pred._next_seq)
	var predicted2: bool = seq2 > seq and pred.is_pending(seq2) and voxel.get_voxel_height_at(far) < far_top
	var back: bool = await h._await_until(func() -> bool: return rolled.has("refused"), h._step_timeout() * 2.0)
	var restored: bool = var_to_bytes([voxel._edits.get(voxel._tile_key(tile), null), voxel.get_runs_at_tile(tile)]) == before
	GameBus.block_edit_acked.disconnect(on_ack)
	GameBus.block_edit_rolled_back.disconnect(on_rolled)
	await h._await_settle(1.0 * h._time_scale)
	var ok: bool = predicted and kept and not own.is_empty() and (visible_first or not must_lead) and predicted2 and back and restored and pred.pending_count() == 0
	h._report("predicted_edit", h.verdict(ok, true), "predicted-confirmed-refused-rolled-back" if ok
		else "predicted%d-kept%d-lead%d-predicted2_%d-back%d-restored%d" % [int(predicted), int(kept), int(visible_first or not must_lead),
			int(predicted2), int(back), int(restored)])

## Phase 273 — titles over the socket. The host unlocks and wears a title on its own player, and the client's
## view of that player's nameplate shows it (in the client's locale); the host unlocks one for the client, which
## chooses it (accepted) and then asks for a locked one (refused, the choice unchanged).
func title_choice(h: Node) -> void:
	const DETAIL := "nameplate-title-chosen-locked-refused"
	var host_id: int = h._root._networking.HOST_PEER_ID
	if h._role == "host":
		var peers: PackedInt32Array = h._root.multiplayer.get_peers()
		var pid: String = h._root._networking.get_player_id(peers[0]) if peers.size() > 0 else ""
		if pid == "":
			h._report("title_choice", "fail", "no_connected_peer")
			return
		var me: String = h._root._registry.local_player_id
		h._root._title_wiring.unlock(me, "MasterMining")
		var wore: bool = h._root._title_wiring.choose("", "MasterMining") == ""
		h._root._title_wiring.unlock(pid, "MasterSmithing")
		# The client draws this player only while the host relays its body, so keep reporting it while the client works.
		var chose := false
		for i in 60:
			var here: Vector3 = h._root._player.get_position()
			GameBus.player_state_sync_requested.emit({ "position": here, "world_pos": WorldPos.from_world(here.x, here.y, here.z),
				"hp": float(PlayerSlice.MAX_HP), "max_hp": float(PlayerSlice.MAX_HP) })
			await h._await_settle(0.25)
			chose = chose or TitleRules.chosen_of(h._root._title_wiring.titles_of(pid)) == "MasterSmithing"
			if i >= 40 and chose:
				break   # past the client's locked request
		var held: bool = TitleRules.chosen_of(h._root._title_wiring.titles_of(pid)) == "MasterSmithing" \
			and not (h._root._title_wiring.titles_of(pid)["unlocked"] as Dictionary).has("MasterArchery")
		var ok := wore and chose and held
		h._report("title_choice", h.verdict(ok, true), DETAIL if ok else ("host_not_worn" if not wore else ("not_chosen" if not chose else "locked_changed_it")))
		return
	var want: String = TitleRules.nameplate(h.HOST_NAME, "MasterMining")
	var have: bool = await h._await_until(func(): return (h._root._title_wiring.own_record()["unlocked"] as Dictionary).has("MasterSmithing"), h._step_timeout())
	GameBus.title_choose_intent.emit("MasterSmithing", "")
	var chosen: bool = have and await h._await_until(func(): return TitleRules.chosen_of(h._root._title_wiring.own_record()) == "MasterSmithing", h._step_timeout())
	h._root._title_wiring.last_refusal = ""
	GameBus.title_choose_intent.emit("MasterArchery", "")
	var refused: bool = await h._await_until(func(): return h._root._title_wiring.last_refusal == "title_locked", h._step_timeout())
	var kept: bool = TitleRules.chosen_of(h._root._title_wiring.own_record()) == "MasterSmithing"
	var seen: bool = await h._await_until(func(): return h._root._character.get_nameplate(h._root._character.get_peer_character(host_id)) == want, h._step_timeout() * 2.0)
	var ok := seen and have and chosen and refused and kept
	h._report("title_choice", h.verdict(ok, true), DETAIL if ok else ("nameplate_not_seen-%s" % h._root._character.get_nameplate(h._root._character.get_peer_character(host_id)).replace("\n", "/").replace(" ", "_") if not seen \
		else ("not_unlocked" if not have else ("not_chosen" if not chosen else ("locked_not_refused" if not refused else "choice_changed")))))

## Phase 281 — the host's own body works, and the client's copy of it plays `chop`, then `build`: the host sends a
## `work_anim` packet to peers in range and the client plays the table's clip. #714 — the host waits for the client
## to say it reached the step (so the first packet is not sent before it listens), and plays `build` as a
## `work_anim_changed` of its own instead of placing a real block at the origin to trigger it.
const WORK_AXE := "StoneAxe"

func work_anim_synced(h: Node) -> void:
	if h._role == "host":
		var pid: String = h._root._networking.get_player_id(h._peer_id())
		if pid == "" or not await h._await_client_ready("work_anim", pid):
			h._report("work_anim_synced", "fail", "client_never_ready")
			return
		# Phase 356 — the host holds an axe while it chops: the client sees the axe in the copy's hand and the swing.
		h._root._inventory.add_item(WORK_AXE, 1)
		GameBus.held_item_intent.emit(WORK_AXE, "")
		await h._await_settle(1.5)
		GameBus.work_anim_changed.emit(1, "chop")
		await h._await_settle(1.5)
		GameBus.work_anim_changed.emit(1, "")
		GameBus.work_anim_changed.emit(1, "build")
		await h._await_settle(1.5)
		h._report("work_anim_synced", h.verdict(true, true), "synced")
		return
	var w = h._root._work_anim_wiring
	var ready_state := {}
	var chopped: bool = await h._await_until(func():
		h._announce_ready("work_anim", ready_state)
		return "chop" in w.clip_history.get(1, []), h._step_timeout() * 4.0)
	var built: bool = await h._await_until(func(): return w.clip_history.get(1, []).slice(maxi(w.clip_history.get(1, []).rfind("chop"), 0)).has("build"), h._step_timeout())
	# Phase 356 — the axe in the host copy's hand (the real model once that body is drawn; a headless client has none).
	var axe: bool = await h._await_until(func(): return h._root._held_item_wiring._pending.get(1, "") == WORK_AXE, h._step_timeout())
	var avatar: String = h._root._character.get_peer_character(1)
	if axe and avatar != "":
		axe = await h._await_until(func():
			var n: Node3D = h._root._character.held_node_of(avatar)
			return h._root._character.held_item_of(avatar) == WORK_AXE and n is MeshInstance3D and not (n as MeshInstance3D).mesh is BoxMesh, h._step_timeout())
	h._report("work_anim_synced", h.verdict(chopped and built and axe, true), "synced" if chopped and built and axe else ("no_chop" if not chopped else ("no_build" if not built else "no_axe")))

## A client's own swing reaches the host. The host stands a probe creature beside the peer's reported body; the
## client swings with the player's real input path (`PlayerSlice._try_attack`), which on a client forwards an
## `attack_intent`. The host must resolve a round with the peer's player id as the attacker, and the client must
## see that swing come back as the synced hit. Before the fix, a client resolved its swings on its own copy of
## the creature and the host never heard of them.
const ATTACK_PROBE_ID := "creature_harness_attack_probe"
const AIM_PROBE_ID := "creature_harness_aim_probe"
## The client's position report interval while it swings (the host's bucket refills 40 packets a second).
const REPORT_INTERVAL_MS := 200
## Phase 321 — a client aims at a creature without attacking: the host answers that peer with the creature's HP share.
## The host pins a probe beside the peer until the peer's aim reaches it (a `aim_target_intent` bound to the peer);
## the client reports `ok` when the share for that creature arrives (a full bar: nobody hit it).
func client_aim_share(h: Node) -> void:
	if h._role == "host":
		var peer: int = h._peer_id()
		var pid: String = h._root._networking.get_player_id(peer)
		if pid == "" or not await h._await_until(func(): return h._root._networking.has_last_known_state(peer), h._step_timeout()):
			h._report("client_aim_share", "fail", "no_peer_position")
			return
		if not await h._await_client_ready("client_aim", pid):
			h._report("client_aim_share", "fail", "client_never_ready")
			return
		var aimed := { "n": 0 }
		var on_aim := func(iid: String, who: String) -> void:
			if who == pid and iid == AIM_PROBE_ID:
				aimed["n"] = int(aimed["n"]) + 1
		GameBus.aim_target_intent.connect(on_aim)
		var deadline: int = Time.get_ticks_msec() + int(h._step_timeout() * 3.0 * 1000.0)
		while Time.get_ticks_msec() < deadline and int(aimed["n"]) == 0:
			var at: Dictionary = h._root._peer_wiring.peer_exact_pos(peer)
			at = { "chunk": at["chunk"], "local": (at["local"] as Vector3) + Vector3(0.75, 0.0, 0.0) }
			if not h._root._creature._instances.has(AIM_PROBE_ID):
				h._root._creature.apply_creature_state(AIM_PROBE_ID, "ForestBoar", "idle", WorldPos.to_scene(at, Vector2i.ZERO))
			h._root._creature.set_instance_pos(AIM_PROBE_ID, at, false)
			await h.get_tree().process_frame
		GameBus.aim_target_intent.disconnect(on_aim)
		await h._await_settle(2.0 * h._time_scale)   # the answer reaches the client before the probe goes
		h._root._creature.despawn_instance(AIM_PROBE_ID)
		var ok := int(aimed["n"]) > 0
		h._report("client_aim_share", h.verdict(ok, true), "aim_answered" if ok else "aim_never_reached_host")
		return
	var seen := { "share": -1.0 }
	var on_share := func(key: String, share: float) -> void:
		if key == "c:" + AIM_PROBE_ID:
			seen["share"] = share
	GameBus.aim_share_synced.connect(on_share)
	var folds: Array = h._root._creature._fold_log
	h._root._creature._fold_log = []
	h._report_actual = true
	var announced := {}
	var state := {}
	var got: bool = await h._await_until(func() -> bool:
		if float(seen["share"]) >= 0.0:
			return true
		h._announce_ready("client_aim", announced)
		if Time.get_ticks_msec() - int(state.get("reported", 0)) >= REPORT_INTERVAL_MS:
			state["reported"] = Time.get_ticks_msec()
			h._report_position()
		if Time.get_ticks_msec() - int(state.get("aimed", 0)) >= 400 and h._root._player._alive:
			state["aimed"] = Time.get_ticks_msec()
			h._root._combat_wiring._aim_iid = ""   # ask again: the first intent may have come before the host laid the probe
			h._root._combat_wiring.set_local_aim(h._root._creature.nearest_creature(h._root._player.get_world_pos(), PlayerSlice.ATTACK_RANGE))
		return false, h._step_timeout() * 3.0)
	GameBus.aim_share_synced.disconnect(on_share)
	h._root._creature._fold_log = folds
	h._report_actual = false
	h._report_position()
	var full: bool = float(seen["share"]) == 1.0
	h._report("client_aim_share", h.verdict(got and full, true), "aim_answered" if got and full else (
		"no_share_received" if not got else "share_not_full-%s" % str(seen["share"])))

func client_attack_lands(h: Node) -> void:
	if h._role == "host":
		var peer: int = h._peer_id()
		var pid: String = h._root._networking.get_player_id(peer)
		if pid == "" or not await h._await_until(func(): return h._root._networking.has_last_known_state(peer), h._step_timeout()):
			h._report("client_attack_lands", "fail", "no_peer_position")
			return
		# Steps have no barrier: a probe laid before the client sets its fold log aside reaches it replayed into
		# the folded frame, metres off, and a pinned probe sends no later delta to correct it.
		if not await h._await_client_ready("client_attack", pid):
			h._report("client_attack_lands", "fail", "client_never_ready")
			return
		var rounds := { "n": 0 }
		# A miss lands no damage, so it does not end the step (the client waits for a hit that hurts the probe).
		var on_hit := func(attacker: String, _defender: String, outcome: String, _dmg: float) -> void:
			if attacker == pid and outcome != "miss":
				rounds["n"] = int(rounds["n"]) + 1
		GameBus.combat_hit_resolved.connect(on_hit)
		# What arrived, for a failure's detail: the swings the peer forwarded and the last target it named.
		var intents := { "n": 0, "last": "none" }
		var on_intent := func(iid: String, who: String) -> void:
			if who == pid:
				intents["n"] = int(intents["n"]) + 1
				intents["last"] = "probe" if iid == ATTACK_PROBE_ID else "other"
		GameBus.attack_intent.connect(on_intent)
		# Keep the probe pinned beside wherever the peer reports itself until a swing lands.
		var landed := false
		var deadline: int = Time.get_ticks_msec() + int(h._step_timeout() * 3.0 * 1000.0)
		while Time.get_ticks_msec() < deadline and not landed:
			# Exact `{chunk, local}`: earlier steps leave the peer far from the origin, where metres are float32-coarse.
			var at: Dictionary = h._root._peer_wiring.peer_exact_pos(peer)
			at = { "chunk": at["chunk"], "local": (at["local"] as Vector3) + Vector3(0.75, 0.0, 0.0) }
			if not h._root._creature._instances.has(ATTACK_PROBE_ID):
				h._root._creature.apply_creature_state(ATTACK_PROBE_ID, "ForestBoar", "idle", WorldPos.to_scene(at, Vector2i.ZERO))
			# Re-pinned every frame, not once per lap: the host's AI reacts to a player this close (a flee runs
			# 4.5 m/s), so a probe pinned twice a second spent most of the lap out of the client's 3 m reach.
			# #727 — pinned at the peer's reported height, not snapped to the host's ground: a client standing or
			# hanging where the host's surface differs (an unbuilt chunk, a predicted block) saw the probe more than
			# the 3 m reach below or above it and never swung at it. The position is re-read each frame too, so a
			# report that lands mid-lap moves the probe at once.
			var lap_end: int = Time.get_ticks_msec() + 500
			while Time.get_ticks_msec() < lap_end and int(rounds["n"]) == 0:
				at = h._root._peer_wiring.peer_exact_pos(peer)
				at = { "chunk": at["chunk"], "local": (at["local"] as Vector3) + Vector3(0.75, 0.0, 0.0) }
				h._root._creature.set_instance_pos(ATTACK_PROBE_ID, at, false)
				await h.get_tree().process_frame
			landed = int(rounds["n"]) > 0
		GameBus.combat_hit_resolved.disconnect(on_hit)
		GameBus.attack_intent.disconnect(on_intent)
		# The peer's kill notice (its tutorial's only word of a kill): sent the way the host's `creature_died`
		# handler sends it, without killing the probe, so no carcass or loot outlives the step.
		var told: int = h._root._combat_wiring.on_creature_died(ATTACK_PROBE_ID, Vector3.ZERO, pid, Vector3.ZERO) if landed else 0
		# Let the client see the synced swing and the notice before the probe goes.
		await h._await_settle(2.0 * h._time_scale)
		h._root._creature.despawn_instance(ATTACK_PROBE_ID)
		h._report("client_attack_lands", h.verdict(landed and told == peer, true),
			"host_resolved" if landed and told == peer else ("swing_never_reached_host-intents%d-%s" % [int(intents["n"]),
			intents["last"]] if not landed else "kill_not_sent"))
		return
	var own_key := "p:%d" % h._root.multiplayer.get_unique_id()
	var seen := { "hit": false }
	var on_synced := func(attacker_key: String, _defender_key: String, outcome: String) -> void:
		if attacker_key == own_key and outcome != "swing" and outcome != "miss":   # Phase 287: "swing" is the click's announcement; the hit lands later; a miss leaves the creature's HP whole
			seen["hit"] = true
	GameBus.combat_hit_synced.connect(on_synced)
	# Phase 312: the host's HP share for the creature rides on the hit; it must show the creature's health fell.
	var on_detail := func(attacker_key: String, _d: String, outcome: String, _dmg: float, share: float) -> void:
		if attacker_key == own_key and outcome != "swing" and share >= 0.0:
			seen["share"] = minf(float(seen.get("share", 1.0)), share)
	GameBus.combat_hit_detail_synced.connect(on_detail)
	var on_tut := func(kind: String, params: Dictionary) -> void:
		if kind == "creature_killed" and str(params.get("creature", "")) == "ForestBoar":
			seen["killed"] = true
	GameBus.tutorial_event.connect(on_tut)
	# The fold step left this client in a folded frame that would replay onto the host's creature positions (see
	# `_step_creature_far_delta`): set it aside for the probe and put it back.
	var folds: Array = h._root._creature._fold_log
	h._root._creature._fold_log = []
	h._report_actual = true
	var swung := { "n": 0 }
	var announced := {}
	var got: bool = await h._await_until(func() -> bool:
		if bool(seen["hit"]):
			return true
		h._announce_ready("client_attack", announced)   # the host lays the probe only after this
		# Paced like the other steps' reports: one per poll frame outruns the host's client packet bucket on a
		# slow link (retransmits bunch packets up), and the host then drops this peer's reports and swings alike.
		if Time.get_ticks_msec() - int(swung.get("reported", 0)) >= REPORT_INTERVAL_MS:
			swung["reported"] = Time.get_ticks_msec()
			h._report_position()
		if Time.get_ticks_msec() - int(swung.get("at", 0)) >= 400 and h._root._player._alive:
			swung["at"] = Time.get_ticks_msec()
			swung["n"] = int(swung["n"]) + 1
			var target: String = h._root._creature.nearest_creature(h._root._player.get_world_pos(), PlayerSlice.ATTACK_RANGE)
			swung["target"] = "probe" if target == ATTACK_PROBE_ID else ("none" if target == "" else "other")
			swung["gap"] = probe_gap(h)
			h._root._player._try_attack()
		return false, h._step_timeout() * 3.0)
	GameBus.combat_hit_synced.disconnect(on_synced)
	GameBus.combat_hit_detail_synced.disconnect(on_detail)
	h._root._creature._fold_log = folds
	h._report_actual = false
	h._report_position()
	# The host's kill notice follows the landed swing; it reaches the tutorial as a species kill.
	var killed := false
	if got:
		killed = await h._await_until(func() -> bool: return bool(seen.get("killed", false)), h._step_timeout())
	GameBus.tutorial_event.disconnect(on_tut)
	var fell: bool = float(seen.get("share", 1.0)) < 1.0
	h._report("client_attack_lands", h.verdict(got and killed and fell, true), "host_resolved" if got and killed and fell else (
		"no_synced_swing-after-%d-target_%s-probe%d-carrying%d-gap_%s" % [int(swung["n"]), str(swung.get("target", "none")),
		int(h._root._creature._instances.has(ATTACK_PROBE_ID)), int(h._root._player.carrying), str(swung.get("gap", "none"))]
		if not got else ("kill_notice_missing" if not killed else "hp_share_did_not_fall")))

## #727 — the client's offset from its own body to its copy of the attack probe, as "<horizontal>h<vertical>v" in
## whole decimetres ("none" while it has no copy), so a failed step says whether the probe was out of reach and how.
static func probe_gap(h: Node) -> String:
	var creature: Node = h._root._creature
	if not creature._instances.has(ATTACK_PROBE_ID):
		return "none"
	var off: Vector3 = WorldPos.offset_between(h._root._player.get_world_pos(), creature._instances[ATTACK_PROBE_ID]["pos"])
	return "%dh%dv" % [roundi(Vector2(off.x, off.z).length() * 10.0), roundi(off.y * 10.0)]

## Ground loot across the wire. The host lays a pickup beside the peer; the client must see it, take it through
## the player's pickup request (the host checks reach and the bag, the pickup leaves both sides and the client's
## bag gains it), then drop one through the UI's drop request: the host takes it off the peer's bag and lays it
## at the peer's feet, and the client sees that pickup too. Before this, pickups lived only on the host.
const LOOT_ITEM := "Duskfiber"   # no other step moves it
func client_loot_synced(h: Node) -> void:
	var loot: Node = h._root._loot
	if h._role == "host":
		var peer: int = h._peer_id()
		var pid: String = h._root._networking.get_player_id(peer)
		if pid == "" or not await h._await_until(func(): return h._root._networking.has_last_known_state(peer), h._step_timeout()):
			h._report("client_loot_synced", "fail", "no_peer_position")
			return
		var bag: Node = h._root._registry.get_inventory(pid)
		var before: int = bag.get_item_count(LOOT_ITEM)
		var laid: String = loot.spawn_pickup(LOOT_ITEM, 2, h._root._networking.get_last_known_state(peer) + Vector3(2.0, 0.0, 0.0))
		var taken: bool = await h._await_until(func(): return loot.get_pickup(laid).is_empty() and bag.get_item_count(LOOT_ITEM) == before + 2, h._step_timeout() * 3.0)
		var dropped: bool = taken and await h._await_until(func():
			if bag.get_item_count(LOOT_ITEM) != before + 1:
				return false
			for id in loot.ids():
				if str(loot.get_pickup(str(id))["item_id"]) == LOOT_ITEM:
					return true
			return false, h._step_timeout() * 3.0)
		# Let the client see the dropped pickup before the step moves on.
		await h._await_settle(2.0 * h._time_scale)
		for id in loot.ids():
			loot.consume_pickup(str(id))
		h._report("client_loot_synced", h.verdict(taken and dropped, true), "taken-and-dropped" if taken and dropped else ("not_taken" if not taken else "not_dropped"))
		return
	var inv: Node = h._root._inventory
	var seen := { "id": "" }
	var got: bool = await h._await_until(func() -> bool:
		for id in loot.ids():
			if str(loot.get_pickup(str(id))["item_id"]) == LOOT_ITEM:
				seen["id"] = str(id)
				return true
		return false, h._step_timeout() * 3.0)
	if not got:
		h._report("client_loot_synced", "fail", "pickup_never_seen")
		return
	var before: int = inv.get_item_count(LOOT_ITEM)
	GameBus.pickup_requested.emit(str(seen["id"]))
	var taken: bool = await h._await_until(func(): return inv.get_item_count(LOOT_ITEM) == before + 2 and loot.get_pickup(str(seen["id"])).is_empty(), h._step_timeout() * 3.0)
	if not taken:
		h._report("client_loot_synced", "fail", "not_taken-bag%d-view%s" % [inv.get_item_count(LOOT_ITEM) - before, str(not loot.get_pickup(str(seen["id"])).is_empty())])
		return
	GameBus.item_drop_requested.emit(LOOT_ITEM, 1, Vector3.ZERO)
	var dropped: bool = await h._await_until(func() -> bool:
		if inv.get_item_count(LOOT_ITEM) != before + 1:
			return false
		for id in loot.ids():
			if str(id) != str(seen["id"]) and str(loot.get_pickup(str(id))["item_id"]) == LOOT_ITEM:
				return true
		return false, h._step_timeout() * 3.0)
	h._report("client_loot_synced", h.verdict(dropped, true), "taken-and-dropped" if dropped else "drop_not_seen-bag%d" % (inv.get_item_count(LOOT_ITEM) - before))

## Phase 280 — the held item is synced to peers in range: the host selects one hotbar item, then another, and the
## client's view of the host's avatar holds each (the host's pack is checked by the host's own wiring).
const HELD_FIRST := "StonePick"
const HELD_SECOND := "Thornwood"

func held_item_synced(h: Node) -> void:
	if h._role == "host":
		var peers: PackedInt32Array = h._root.multiplayer.get_peers()
		var pid: String = h._root._networking.get_player_id(peers[0]) if peers.size() > 0 else ""
		if pid == "":
			h._report("held_item_synced", "fail", "no_connected_peer")
			return
		if not await h._await_client_ready("held", pid):
			h._report("held_item_synced", "fail", "client_never_arrived")
			return
		h._root._inventory.add_item(HELD_FIRST, 1)
		h._root._inventory.add_item(HELD_SECOND, 1)
		GameBus.held_item_intent.emit(HELD_FIRST, "")
		var first: bool = h._root._held_item_wiring._held.get(h._root._held_item_wiring._local_id(), "") == HELD_FIRST
		await h._await_settle(2.0)
		GameBus.held_item_intent.emit(HELD_SECOND, "")
		var second: bool = h._root._held_item_wiring._held.get(h._root._held_item_wiring._local_id(), "") == HELD_SECOND
		await h._await_settle(6.0)   # the client reads both before this process (the last step) exits
		h._report("held_item_synced", h.verdict(first and second, true), "held" if first and second else "host_refused")
		return
	var announced := {}
	var seen: bool = await h._await_until(func():
		h._announce_ready("held", announced)
		return h._root._held_item_wiring._pending.get(1, "") == HELD_SECOND, h._step_timeout() * 4.0)
	# The avatar of the host may not be drawn yet this early (a headless client); when it is, it holds the item.
	var avatar: String = h._root._character.get_peer_character(1) if seen else ""
	if avatar != "":
		await h._await_until(func(): return h._root._character.held_item_of(avatar) == HELD_SECOND, h._step_timeout())
	var ok: bool = seen and (avatar == "" or h._root._character.held_item_of(avatar) == HELD_SECOND)
	h._report("held_item_synced", h.verdict(ok, true), "seen" if ok else ("never_synced" if not seen else "not_on_avatar"))


## Phase 292 — the market names the seller. The host gives the peer two Thornwood; the client lists one and the
## host lists one of its own. The client's market window text then names the host's listing by character name
## (`HOST_NAME`, created by the `create_character` step), its own listing reads "(you)", and no line prints a
## public handle. The harness host is a dedicated server with no UI, so it checks the market copy it sends a
## client instead: both listings carry their seller's name (`CLIENT_NAME`, `HOST_NAME`), and their rendered lines
## print neither a handle nor a player id.
const MARKET_ITEM := "Thornwood"
const PartyLabel := preload("res://src/ui/party_label.gd")
const I18n := preload("res://src/core/i18n.gd")
func market_names_seller(h: Node) -> void:
	const DETAIL := "names-seen-no-handle"
	var market: Node = h._root._market
	if h._role == "host":
		var pid: String = h._live_bound_id()
		if pid == "":
			h._report("market_names_seller", "fail", "no_connected_peer")
			return
		h._root._registry.get_inventory(pid).add_item(MARKET_ITEM, 2)
		h._root._chest_wiring._push_inventory(pid)   # the client lists from its own copy of the bag
		h._root._inventory.add_item(MARKET_ITEM, 1)
		var theirs: bool = await h._await_until(func() -> bool:
			return market.get_listings().any(func(l: Dictionary) -> bool: return str(l["seller"]) == pid), h._step_timeout() * 3.0)
		var mine: String = market.list_item(PartyLabel.SELF, MARKET_ITEM, 1, 5.0)
		# The harness host is a dedicated server: it builds no market window, so it checks the copy it SENDS.
		var verdict_detail := _sent_market_verdict(h) if theirs and mine != "" else ("client_never_listed" if not theirs else "host_list_refused")
		await h._await_settle(3.0 * h._time_scale)   # the client reads the host's listing before the step moves on
		h._report("market_names_seller", h.verdict(verdict_detail == DETAIL, true), verdict_detail)
		return
	var inv: Node = h._root._inventory
	var stocked: bool = await h._await_until(func(): return inv.get_item_count(MARKET_ITEM) >= 1, h._step_timeout() * 3.0)
	if not stocked:
		h._report("market_names_seller", "fail", "never_stocked")
		return
	market.list_item(PartyLabel.SELF, MARKET_ITEM, 1, 5.0)
	var both: bool = await h._await_until(func() -> bool:
		var sellers: Array = market.get_listings().map(func(l: Dictionary) -> String: return str(l["seller"]))
		return sellers.has(PartyLabel.SELF) and sellers.any(func(s: String) -> bool: return s.begins_with("p_")), h._step_timeout() * 3.0)
	var detail := _market_text_verdict(h, h.HOST_NAME) if both else "listings_not_synced"
	h._report("market_names_seller", h.verdict(detail == "names-seen-no-handle", true), detail)

## Phase 331 — a trade is a request: the host asks the client; the client keeps moving while it is pending, is held
## once it accepts, and is free again after the trade is cancelled.
func trade_request_moves(h: Node) -> void:
	await _trade_request_moves(h)
	await preload("res://src/tests/net_harness_trade.gd").new().trade_tampered_refused(h)   # Phase 382: `net_harness.gd` is at its line cap

func _trade_request_moves(h: Node) -> void:
	var trade: Node = h._root._trade
	if h._role == "host":
		var pid: String = h._live_bound_id()
		if pid == "":
			h._report("trade_request_moves", "fail", "no_connected_peer")
			return
		trade.position_of = Callable()   # the dedicated host has no body: the range rule is the suite's
		var made: Dictionary = trade.request_trade("player", pid)
		if not bool(made.get("success", false)):
			h._report("trade_request_moves", "fail", "request_refused:" + str(made.get("reason", "")))
			return
		var id := str(made["trade_id"])
		var opened: bool = await h._await_until(func() -> bool: return str(trade.get_trade(id).get("state", "")) == "pending", h._step_timeout() * 3.0)
		if opened:
			await h._await_settle(2.0 * h._time_scale)
			trade.reject(id, "player")
			await h._await_settle(2.0 * h._time_scale)
		h._report("trade_request_moves", h.verdict(opened, true), "pending-free-held-freed" if opened else "never_accepted")   # same detail on both sides
		return
	var player: Node = h._root._player
	var seen: bool = await h._await_until(func() -> bool: return not trade.request_for("player").is_empty(), h._step_timeout() * 3.0)
	if not seen:
		h._report("trade_request_moves", "fail", "request_not_synced")
		return
	var free_while_pending: bool = player.world_input_allowed() and not player.trade_hold
	var id := str(trade.request_for("player")["id"])
	trade.accept(id, "player")
	var held: bool = await h._await_until(func() -> bool: return player.trade_hold, h._step_timeout() * 3.0)
	var freed: bool = held and await h._await_until(func() -> bool: return not player.trade_hold, h._step_timeout() * 3.0)
	var detail := "pending-free-held-freed" if (free_while_pending and held and freed) else "free=%s held=%s freed=%s" % [free_while_pending, held, freed]
	h._report("trade_request_moves", h.verdict(detail == "pending-free-held-freed", true), detail)

## Phase 330 — a friend request from the player menu, then (Phase 336) the friends list step, which starts from the
## friendship the request made. Both are dispatched from here because `net_harness.gd` is at its line cap.
func friend_request_received(h: Node) -> void:
	await _friend_request(h)
	await friends_list_offline(h)

## Phase 330 — the host asks the client, the client's card shows it, the client accepts, and the host records both
## characters.
func _friend_request(h: Node) -> void:
	var friend: Node = h._root._trade.friends
	if h._role == "host":
		var pid: String = h._live_bound_id()
		if pid == "":
			h._report("friend_request_received", "fail", "no_connected_peer")
			return
		friend.position_of = Callable()   # the dedicated host has no body: the range rule is the suite's
		var made: Dictionary = friend.request("player", pid)
		if not bool(made.get("success", false)):
			h._report("friend_request_received", "fail", "request_refused:" + str(made.get("reason", "")))
			return
		var done: bool = await h._await_until(func() -> bool: return friend.are_friends("player", pid), h._step_timeout() * 3.0)
		h._report("friend_request_received", h.verdict(done, true), "request-seen-accepted-recorded" if done else "never_accepted")
		return
	var menu: RefCounted = h._root._ui.player_menu
	var seen: bool = await h._await_until(func() -> bool: return menu.card_visible(), h._step_timeout() * 3.0)
	if not seen:
		h._report("friend_request_received", "fail", "request_not_received")
		return
	menu.answer(true)
	await h._await_settle(2.0 * h._time_scale)
	h._report("friend_request_received", h.verdict(true, true), "request-seen-accepted-recorded")

## Phase 336 — see `net_harness_friends.gd`.
func friends_list_offline(h: Node) -> void:
	await preload("res://src/tests/net_harness_friends.gd").new().friends_list_offline(h)

## The text of the market window's rows as `UISlice.refresh_market` draws them (rows queued for deletion skipped).
static func market_window_text(ui: Node) -> String:
	ui.refresh_market()
	var lines: Array = []
	for row: Node in (ui._market_box.get_children() if ui._market_box != null else []):
		if row.is_queued_for_deletion():
			continue
		for c: Node in row.get_children():
			if c is Label:
				lines.append((c as Label).text)
	return "\n".join(lines)

## The market window's text on this side (every row as `UISlice.refresh_market` renders it): DETAIL when it names
## `other` and reads "(you)" on this side's own listing, with no public handle anywhere.
func _market_text_verdict(h: Node, other: String) -> String:
	var text := market_window_text(h._root._ui)
	var you := I18n.t("party.you", [""]).strip_edges()
	if RegEx.create_from_string("p_[0-9a-f]{16}").search(text) != null:
		return "handle_shown"
	if not text.contains(other):
		return "other_not_named"
	return "names-seen-no-handle" if text.contains(you) else "own_not_marked"

## Host side: the market blob a client is sent (`NetSession.redact_blob`), each listing rendered as a client would
## (`PartyLabel.listing_line`): DETAIL when both sellers are named and no handle or player id is printed.
func _sent_market_verdict(h: Node) -> String:
	var sent: Variant = h._root._networking._m3.redact_blob("market", h._root._market.get_market_data())
	if not (sent is Dictionary):
		return "nothing_sent"
	var lines: Array = []
	for id in sent:
		var l: Dictionary = sent[id]
		lines.append(PartyLabel.listing_line({ "id": str(id), "item_id": str(l["item_id"]), "quantity": int(l["quantity"]),
			"price": float(l["price"]), "seller": str(l["seller"]), "seller_name": str(l.get("seller_name", "")) }))
	var text := "\n".join(lines)
	if RegEx.create_from_string("p_[0-9a-f]{16}|player_[0-9]").search(text) != null:
		return "handle_shown"
	if not text.contains(h.CLIENT_NAME) or not text.contains(h.HOST_NAME):
		return "other_not_named"
	return "names-seen-no-handle"

## Phase 293 — after `create_character` both players have a created look. The client drops its copy of the host
## (avatar and look) and the host forgets having sent it its body, so the host's next state is a first meeting: the host must
## push its look in that flush, and the client builds the host as a player body (the feminine body rig the host's
## look picks, the host's hair) without asking for the look. The host also holds the client's chosen look. The
## harness has one client, so "each sees the other" is the client drawing the host and the host knowing the client.
func remote_player_body(h: Node) -> void:
	const STEP := "remote_player_body"
	if h._role == "host":
		var peers: PackedInt32Array = h._root.multiplayer.get_peers()
		var pid: String = h._root._networking.get_player_id(peers[0]) if peers.size() > 0 else ""
		if pid == "":
			h._report(STEP, "fail", "no_connected_peer")
			return
		var ready: bool = await h._await_client_ready("body", pid)
		var pushed_before: int = h._root._networking._m1.looks_pushed
		h._root._networking._m1._host_seen.erase(peers[0])   # the client meets this host's body anew
		# Relay the host's body (a dedicated host's own body does not broadcast on its own).
		for i in 16:
			var here: Vector3 = h._root._player.get_position()
			GameBus.player_state_sync_requested.emit({ "position": here, "world_pos": WorldPos.from_world(here.x, here.y, here.z),
				"hp": float(PlayerSlice.MAX_HP), "max_hp": float(PlayerSlice.MAX_HP) })
			await h._await_settle(0.25)
		var theirs: Dictionary = h._root._registry.look_of(pid)
		var knows: bool = str(theirs.get("hair", "")) == "hair_m_spiky" and str(theirs.get("gender", "")) == "masculine"
		var pushed: bool = h._root._networking._m1.looks_pushed > pushed_before
		var ok := ready and knows and pushed
		h._report(STEP, h.verdict(ok, true), "player_rig_in_look" if ok else ("client_never_arrived" if not ready else ("client_look_unknown" if not knows else "no_look_pushed")))
		return
	var host_id: int = h._root._networking.HOST_PEER_ID
	h._root._peer_wiring._remove_remote_avatar(host_id)
	h._root._character._peer_looks.erase(host_id)   # the look only: the worn set stays as the host sent it
	var asked_before: int = h._root._peer_wiring.look_requests
	var announced := {}
	var dressed := func() -> bool:
		h._announce_ready("body", announced)
		var iid: String = h._root._character.get_peer_character(host_id)
		if iid == "" or not h._root._character._instances.has(iid):
			return false
		var inst: Dictionary = h._root._character._instances[iid]
		return inst.get("rig_node", null) != null and str(inst.get("rig_key", "")) == "models/characters/bodies/chibi_body_f.glb.raw" \
			and str(h._root._character.get_appearance(iid).get("hair", "")) == str(h.HOST_LOOK["hair"])
	var ok: bool = await h._await_until(dressed, h._step_timeout() * 4.0)
	var asked: int = h._root._peer_wiring.look_requests - asked_before
	var iid: String = h._root._character.get_peer_character(host_id)
	h._report(STEP, h.verdict(ok and asked == 0, true), "player_rig_in_look" if ok and asked == 0 else ("asked_for_look-%d" % asked if ok else ("no_avatar" if iid == "" else "body_%s_hair_%s" % [
		str(h._root._character._instances.get(iid, {}).get("rig_key", "none")), str(h._root._character.get_appearance(iid).get("hair", ""))])))

## Phase 294 — "two clients; one walks a straight line, the other's recorded positions of it have no step above the
## per-frame bound". The harness has one client, so the host is the walker: it reports its body walking +X at
## `WALK_MPS` every `RemoteMotion.players.sendIntervalMs` for `WALK_STATES` states, then steps back. The client
## records its avatar of the host every rendered frame and checks no frame moved it more than `MAX_STEP_M` per
## 16 ms of frame time (a slow frame may cover more ground, never faster than that), none moved it back along the
## line, and that it walked the line. The host's own body is broadcast straight to its AOI, so the relay's thinning
## (`RelayBatch`) is covered by the suite's track tests (keepalives, sparse and late states), not here.
const WALK_STATES := 30
const WALK_MPS := 4.5
const WALK_MAX_STEP_M := 0.25
const WALK_PROFILE_MAX_STEP_M := 0.75
const WALK_WINDOW_MS := 100.0
## How near the start a frame must be, after most of the line, to read as the host's step back (not a retreat).
const WALK_RETURN_M := 1.0
func remote_walk_smooth(h: Node) -> void:
	const STEP := "remote_walk_smooth"
	var interval: float = RemoteMotionRules.player_send_interval_s()
	if h._role == "host":
		var peers: PackedInt32Array = h._root.multiplayer.get_peers()
		var pid: String = h._root._networking.get_player_id(peers[0]) if peers.size() > 0 else ""
		if pid == "":
			h._report(STEP, "fail", "no_connected_peer")
			return
		var ready: bool = await h._await_client_ready("walk", pid)
		var here: Vector3 = h._root._player.get_position()
		for i in WALK_STATES + 1:
			var at := here + Vector3(WALK_MPS * interval * float(i), 0.0, 0.0)
			GameBus.player_state_sync_requested.emit({ "position": at, "world_pos": WorldPos.from_world(at.x, at.y, at.z),
				"hp": float(PlayerSlice.MAX_HP), "max_hp": float(PlayerSlice.MAX_HP) })
			await h._await_settle(interval)
		await h._await_settle(3.0)
		# Back where the body stands, so later steps see the host where it is.
		GameBus.player_state_sync_requested.emit({ "position": here, "world_pos": WorldPos.from_world(here.x, here.y, here.z),
			"hp": float(PlayerSlice.MAX_HP), "max_hp": float(PlayerSlice.MAX_HP) })
		h._report(STEP, h.verdict(ready, true), "walked_smooth" if ready else "client_never_arrived")
		return
	var host_id: int = h._root._networking.HOST_PEER_ID
	var announced := {}
	var rec := { "start": null, "prev": null, "us": 0, "worst": 0.0, "frames": 0, "far": 0.0, "still_us": 0, "back": 0, "hist": [] }
	var walked := func() -> bool:
		h._announce_ready("walk", announced)
		var iid: String = h._root._character.get_peer_character(host_id)
		var at: Variant = h._root._character.get_character_position(iid) if iid != "" else null
		if not (at is Vector3):
			return false
		var now := Time.get_ticks_usec()
		if rec["start"] == null:
			rec["start"] = at
		# The host's own step back to where its body stands, after the line: the walk is over, not a retreat. On a lossy
		# link with slow frames (wan_bad, wan_br on a 2-core runner) the avatar can still be short of the end, or not yet
		# still, when it comes (Phase 320: a 12 m "retreat" in 2 of 3 Perf runs). Only that snap is excused: back within
		# WALK_RETURN_M of the start after most of the line; a step back anywhere along it is still a fault.
		if rec["prev"] != null and float(rec["far"]) >= WALK_MPS * interval * float(WALK_STATES) * 0.8 \
				and Vector2((at as Vector3).x - (rec["start"] as Vector3).x, (at as Vector3).z - (rec["start"] as Vector3).z).length() <= WALK_RETURN_M:
			rec["returned"] = true
			return true
		if rec["prev"] != null:
			# This node's poll and the avatar's tick run in one frame in either order, so one frame's step can be
			# the previous frame's travel: a long frame then a short one reads as a burst. The pace is measured
			# over at least WALK_WINDOW_MS instead, which a real burst (a backlog played in a frame) still exceeds.
			var hist: Array = rec["hist"]
			hist.append([now, at])
			while hist.size() > 2 and float(now - int((hist[1] as Array)[0])) / 1000.0 >= WALK_WINDOW_MS:
				hist.pop_front()
			var span_ms := float(now - int((hist[0] as Array)[0])) / 1000.0
			if span_ms >= WALK_WINDOW_MS:
				var moved_m: float = ((at as Vector3) - ((hist[0] as Array)[1] as Vector3)).length()
				var win_step: float = moved_m * 16.0 / span_ms
				if win_step > float(rec["worst"]):
					rec["worst_at"] = "frame%d_%.0fms_%.2fm_from_%.1f" % [int(rec["frames"]), span_ms, moved_m, (rec["prev"] as Vector3).x - (rec["start"] as Vector3).x]
				rec["worst"] = maxf(float(rec["worst"]), win_step)
			var step: float = (at as Vector3).distance_to(rec["prev"])
			rec["frames"] = int(rec["frames"]) + 1
			# The walk is along +X: a frame back along it is a fault, until the last metre, where the body carried
			# past the final state (at most one send interval) eases back to it once the host stops.
			if (at as Vector3).x < (rec["prev"] as Vector3).x - 0.001 and float(rec["far"]) < WALK_MPS * interval * float(WALK_STATES) - 1.0:
				rec["back"] = int(rec["back"]) + 1
				rec["run_m"] = float(rec.get("run_m", 0.0)) + (rec["prev"] as Vector3).x - (at as Vector3).x
				rec["retreat"] = maxf(float(rec.get("retreat", 0.0)), float(rec["run_m"]))
			else:
				rec["run_m"] = 0.0
			rec["still_us"] = int(rec["still_us"]) + (now - int(rec["us"])) if step < 0.0001 else 0
		rec["prev"] = at
		rec["us"] = now
		rec["far"] = maxf(float(rec["far"]), (at as Vector3).distance_to(rec["start"]))
		# Done once the avatar walked most of the line and has stood still for half a second.
		return float(rec["far"]) >= WALK_MPS * interval * float(WALK_STATES) * 0.8 and int(rec["still_us"]) >= 500000
	var done: bool = await h._await_until(walked, h._step_timeout() * 4.0)
	# On a lossy link a stall longer than the buffer makes the track hold its carried distance and ease back to
	# the newest state (RemoteMotion, by design): a retreat of at most that carried distance is allowed there,
	# none on a clean link.
	var carried_m: float = WALK_MPS * float(RemoteMotionRules.rules()["players"]["extrapolateMaxMs"]) / 1000.0
	var back_ok: bool = int(rec["back"]) == 0 or (h._root._networking.net_profile != "" and float(rec.get("retreat", 0.0)) <= carried_m + 0.1)
	# A lossy link's stall is caught up by playing the backlog (RemoteMotion, by design), a burst the 100 ms window
	# still reads as a faster pace: a profiled link allows up to WALK_PROFILE_MAX_STEP_M, a clean one the strict bound.
	var max_step: float = WALK_PROFILE_MAX_STEP_M if h._root._networking.net_profile != "" else WALK_MAX_STEP_M
	var smooth: bool = float(rec["worst"]) <= max_step and back_ok
	h._report(STEP, h.verdict(done and smooth, true), "walked_smooth" if done and smooth else (
		"not_walked_%.1fm" % float(rec["far"]) if not done else "step_%.3fm_per_16ms_back_%d_in_%d_frames_%s_retreat_%.2fm" % [float(rec["worst"]), int(rec["back"]), int(rec["frames"]), str(rec.get("worst_at", "")), float(rec.get("retreat", 0.0))]))

## Phase 226 — several characters per player over the wire. The client leaves and comes back the way a menu join
## does: it asks for its character list before entering (`awaiting_character`), finds its one character, makes
## a second, enters with it (a fresh record on the host: empty pack, no skills, no clan), leaves, and enters with
## the first again, which the host binds to the original id. Both sides report the same token.
func character_roster(h: Node) -> void:
	const TOKEN := "listed-created-entered-reentered"
	if h._role == "host":
		# The client runs this on its own timeline, so the host reads what the visit left behind rather than
		# watching it: the account's second character was entered (stamped), saved fresh, and the first is back.
		var reg = h._root._registry
		# The client is whoever it last joined as (a step before this one rejoins as a fresh player), so the
		# account is found by its shape: two characters, both entered, the newer one offline, the older online.
		var pair := ["", ""]
		var done: bool = await h._await_until(func():
			for account: String in reg.roster.to_data():
				var chars: Array = reg.roster.characters_of(account)
				if chars.size() == 2 and reg.roster.played_at(chars[1]) > 0 and not reg.is_online(chars[1]) and reg.is_online(chars[0]):
					pair[0] = chars[0]
					pair[1] = chars[1]
					return true
			return false, h._step_timeout() * 3.0)
		var fresh := false
		if done:
			var data: Dictionary = reg.get_player_data(pair[1]) if reg.has_player(pair[1]) else h._root._persistence.load_player(pair[1])
			fresh = not data.is_empty() and (data.get("inventory", {}) as Dictionary).is_empty() \
				and (data.get("skills", {}) as Dictionary).is_empty() and (h._root._clans == null or h._root._clans.clan_of(pair[1]) == "")
		h._report("character_roster", h.verdict(done and fresh, true), TOKEN if done and fresh else "done%d-fresh%d" % [int(done), int(fresh)])
		return
	var net = h._root._networking
	var first: String = str(net.own_character_id)
	var lists: Array = []
	var on_list := func(peer: int, roster: Dictionary) -> void:
		if peer == 0:
			lists.append(roster)
	GameBus.character_roster_synced.connect(on_list)
	# Leave, and come back asking for the list first.
	net.disconnect_all()
	await h._await_settle(h.RECONNECT_WAIT_SECS * h._time_scale)
	net.awaiting_character = true
	var listed := false
	if join_host(h) == OK:
		listed = await h._await_until(func(): return not lists.is_empty(), h._step_timeout())
	var one: bool = listed and (lists[-1]["characters"] as Array).size() == 1 and str(lists[-1]["characters"][0]["id"]) == first
	await h._await_settle(0.5)
	net._m3.send_roster_intent("create")
	var made: bool = await h._await_until(func():
		return not lists.is_empty() and str(lists[-1]["result"]["op"]) == "create", h._step_timeout())
	var second: String = str(lists[-1]["result"]["id"]) if made and str(lists[-1]["result"]["reason"]) == "" else ""
	# Enter with the new one.
	h._root._snapshot_pending = true
	h._root._handshake_elapsed = 0.0
	h._root._handshake_retries = 0
	h._root._snapshot_elapsed = 0.0   # the snapshot deadline counts from this join, not from the last one
	net._m3.choose_character(second)
	var in_second: bool = second != "" and await h._await_until(func():
		return net.own_character_id == second and not h._root._snapshot_pending, h._step_timeout() * 2.0)
	await h._await_settle(1.0 * h._time_scale)
	# Leave again, and enter with the first.
	net.disconnect_all()
	await h._await_settle(h.RECONNECT_WAIT_SECS * h._time_scale)
	net.chosen_character = first
	net.awaiting_character = false
	h._root._snapshot_pending = true
	h._root._handshake_elapsed = 0.0
	h._root._handshake_retries = 0
	h._root._snapshot_elapsed = 0.0   # the snapshot deadline counts from this join, not from the last one
	var in_first := false
	if join_host(h) == OK:
		in_first = await h._await_until(func():
			return net.own_character_id == first and not h._root._snapshot_pending, h._step_timeout() * 2.0)
	GameBus.character_roster_synced.disconnect(on_list)
	net.chosen_character = ""
	var good: bool = one and second != "" and in_second and in_first
	h._report("character_roster", h.verdict(good, true), TOKEN if good else "listed%d-one%d-made%d-second%d-first%d" % [
		int(listed), int(one), int(second != ""), int(in_second), int(in_first)])

## Phase 302 — the host's copy of the planet bake. The host holds a small bake it first serves with one byte flipped
## under the genuine hash; the client asks for it, and must refuse it (the fetch fails on the hash) and, as the
## caller does, bake from the seed and find the host's hash. Then the host serves the real bytes, and the client
## fetches them and ends with exactly the host's bytes. Both sides derive the bake from the same seed and size.
const BAKE_SEED := 7
const BAKE_W := 48
const BAKE_H := 24
const BAKE_CIRC := 800000.0
const PlanetBake := preload("res://src/terrain/planet_bake.gd")
const BakeTransfer := preload("res://src/networking/bake_transfer.gd")
func planet_bake_fetch(h: Node) -> void:
	var bake: RefCounted = h._root._networking._m3.bake
	var genuine: PackedByteArray = PlanetBake.to_bytes(PlanetBake.bake_planet(BAKE_SEED, BAKE_W, BAKE_H, BAKE_CIRC, 12))
	var hash: String = PlanetBake.hash_hex(genuine)
	if h._role == "host":
		var bad := genuine.duplicate()
		bad[bad.size() / 2] ^= 0x55
		bake.serve_bake(bad)
		bake.serve.hash = hash   # the host announces the genuine hash and serves bytes that are not
		var count: int = BakeTransfer.chunk_count(bad.size())
		var served_all: bool = await h._await_until(func(): return _served_at_least(bake, count), h._step_timeout() * 2.0)
		bake.serve_bake(genuine)   # the second request is served the real bake
		var done: bool = served_all and await h._await_until(func(): return _served_at_least(bake, 2 * count), h._step_timeout() * 2.0)
		h._report("planet_bake_fetch", h.verdict(done, true), "corrupt-refused-then-host-bytes" if done else "served_all%d" % int(served_all))
		return
	await h._await_settle(1.0 * h._time_scale)
	var results: Array = []
	var on_fetched := func(ok: bool, bytes: PackedByteArray, expected: String) -> void: results.append({ "ok": ok, "bytes": bytes, "hash": expected })
	GameBus.planet_bake_fetched.connect(on_fetched)
	bake.start_fetch(hash, BAKE_W, BAKE_H)
	var first: bool = await h._await_until(func(): return results.size() >= 1, h._step_timeout())
	var refused: bool = first and not bool(results[0]["ok"]) and (results[0]["bytes"] as PackedByteArray).is_empty()
	# The fallback: this machine's own bake from the seed is the one the host announced.
	var local_ok: bool = PlanetBake.hash_hex(PlanetBake.to_bytes(PlanetBake.bake_planet(BAKE_SEED, BAKE_W, BAKE_H, BAKE_CIRC, 12))) == hash
	await h._await_settle(BakeTransfer.OFFER_INTERVAL_MS / 1000.0 * 1.25)   # one offer per peer per interval
	bake.start_fetch(hash, BAKE_W, BAKE_H)
	var second: bool = await h._await_until(func(): return results.size() >= 2, h._step_timeout())
	GameBus.planet_bake_fetched.disconnect(on_fetched)
	var got: bool = second and bool(results[1]["ok"]) and results[1]["bytes"] == genuine
	var ok := refused and local_ok and got
	h._report("planet_bake_fetch", h.verdict(ok, true), "corrupt-refused-then-host-bytes" if ok else
		"first%d-refused%d-local%d-second%d-got%d" % [int(first), int(refused), int(local_ok), int(second), int(got)])

func _served_at_least(bake: RefCounted, n: int) -> bool:
	for peer in bake.serve._peers:
		if int(bake.serve._peers[peer]["served"]) >= n:
			return true
	return false

## Phase 300 — a client digs with a stone shovel: the host plans the brush from the shovel it gave the client's
## player, broadcasts the one `dig` op, and the host and the client hold the same runs on every tile the brush
## bounds touch (the bounds come from the op each side saw, so the two also agree on what was dug).
func dig_brush_synced(h: Node) -> void:
	var voxel: Node = h._root._voxel
	var ops: Array = []
	var on_changed := func(action: String, _p: Vector3, _n: Vector3, material: String) -> void:
		if action == "dig":
			ops.append(material)
	GameBus.block_changed.connect(on_changed)
	# Phase 372: the digger's own machine is told what the dig gave and shows it; the host's player, the other of the
	# two players here, gets no line of it.
	var lines_before: int = _gathered_lines(h)
	var detail := ""
	var ok := false
	if h._role == "host":
		var bound: String = h._live_bound_id()
		var pack: Node = h._root._registry.get_inventory(bound)
		var before: Dictionary = pack.get_contents().duplicate()
		var added: bool = pack.add_item("StoneShovel", 1)   # the client digs once it sees it in its pack
		GameBus.held_item_intent.emit("StoneShovel", bound)   # Phase 309: and holds it, work reads the hand
		h._root._chest_wiring._push_inventory(bound)   # the client reads its own copy of the bag
		var dug: bool = await h._await_until(func() -> bool: return not ops.is_empty(), h._step_timeout() * 4.0)
		await h._await_settle(1.5 * h._time_scale)
		detail = _dig_runs(voxel, ops) if dug else "no_dig_came-added%d-bound%s" % [int(added), bound]
		ok = dug
		if _gathered_lines(h) != lines_before:
			ok = false
			detail = "host_shows_the_clients_gathered_line"
		# A shovelful is many units: take the yield back so later steps (loot pickup) find the pack under its carry
		# limit. The shovel stays: the client may hold it, and a swing's held item must still be in the host's pack.
		var extra: Dictionary = {}
		var now: Dictionary = pack.get_contents()
		for item in now:
			var n: int = int(now[item]) - int(before.get(item, 0))
			if n > 0 and item != "StoneShovel":
				extra[item] = n
		if not extra.is_empty():
			pack.consume_items(extra)
			h._root._chest_wiring._push_inventory(bound)
	else:
		var shovel: bool = await h._await_until(func() -> bool: return h._root._inventory.get_item_count("StoneShovel") >= 1 and GearTiers.wielded(h._root._character) == "StoneShovel", h._step_timeout() * 2.0)   # the pack AND the synced held item: work reads the hand
		if not shovel:
			h._report("dig_brush_synced", "fail", "shovel_never_synced-%s-wielded%s" % [str(h._root._inventory.get_contents().keys()), GearTiers.wielded(h._root._character)])
			GameBus.block_changed.disconnect(on_changed)
			return
		var body: Vector3 = h._root._player.get_position()
		var xz := Vector2(body.x + PREDICT_OFFSET_M, body.z)
		var top: float = voxel.get_voxel_height_at(xz)
		voxel._edit.prebuild_edit("mine", Vector3(xz.x, top - 0.05, xz.y), Vector3.UP, "")
		GameBus.block_mine_requested.emit(Vector3(xz.x, top - 0.05, xz.y), Vector3.UP, "", {})
		var got: bool = await h._await_until(func() -> bool: return not ops.is_empty() and voxel.get_voxel_height_at(xz) < top, h._step_timeout() * 3.0)
		await h._await_settle(1.5 * h._time_scale)
		detail = _dig_runs(voxel, ops) if got else "never_dug"
		ok = got
		if got and not await h._await_until(func() -> bool: return _gathered_lines(h) == lines_before + 1, h._step_timeout()):
			ok = false
			detail = "gathered_lines%d-want%d" % [_gathered_lines(h), lines_before + 1]
	GameBus.block_changed.disconnect(on_changed)
	h._report("dig_brush_synced", h.verdict(ok, true), detail)

## Phase 372 — the gathered lines this peer's chat has shown.
func _gathered_lines(h: Node) -> int:
	return (h._root._chat.lines() as Array).filter(func(l: Dictionary) -> bool: return str((l["msg"] as Dictionary).get("key", "")).begins_with("chat.gathered")).size()

## The canonical runs of every tile the last `dig` op's bounds touch: one string both peers must hold.
func _dig_runs(voxel: Node, ops: Array) -> String:
	var d: Dictionary = VoxelDig.decode(str(ops[-1]))
	if d.is_empty():
		return "bad_op"
	var b: Array = DigBrush.bounds(d["op"])
	var parts: Array = []
	for tx in range(b[0], b[1] + 1):
		for tz in range(b[2], b[3] + 1):
			var runs: Array = []
			for run in voxel.get_runs_at_tile(Vector2i(tx, tz)):
				runs.append("%.3f-%.3f:%s" % [float(run["bottom"]), float(run["top"]), str(run["material"])])
			parts.append("%d,%d=%s" % [tx, tz, ",".join(runs)])
	return "%s;%s" % [str(ops[-1]).split("|")[0], ";".join(parts)]

## Phase 301 — a client flattens with the stone shovel (kept from `dig_brush_synced`) beside that step's pit, soil in
## its pack for the fill: the host plans the op and the plane from its own copy, broadcasts the one `shape` op, and
## the host and the client hold the same runs and the same filled spans on every tile the op's bounds touch.
func ground_flatten_synced(h: Node) -> void:
	var voxel: Node = h._root._voxel
	var ops: Array = []
	var on_changed := func(action: String, _p: Vector3, _n: Vector3, material: String) -> void:
		if action == "shape":
			ops.append(material)
	GameBus.block_changed.connect(on_changed)
	var detail := ""
	var ok := false
	if h._role == "host":
		var bound: String = h._live_bound_id()
		var pack: Node = h._root._registry.get_inventory(bound)
		var before: Dictionary = pack.get_contents().duplicate()
		var added := false
		for n in [FLATTEN_SOIL, 20, 10, 5, 2, 1]:   # as much as the pack still carries after the earlier steps
			if pack.add_item("Soil", n):
				added = true
				break
		h._root._chest_wiring._push_inventory(bound)
		var came: bool = await h._await_until(func() -> bool: return not ops.is_empty(), h._step_timeout() * 4.0)
		await h._await_settle(1.5 * h._time_scale)
		detail = _shape_runs(voxel, ops) if came else "no_flatten_came-added%d-bound%s" % [int(added), bound]
		ok = came
		var extra: Dictionary = {}   # the soil and the cut's yield go back, so later steps find the pack as it was
		var now: Dictionary = pack.get_contents()
		for item in now:
			var n: int = int(now[item]) - int(before.get(item, 0))
			if n > 0 and item != "StoneShovel":
				extra[item] = n
		if not extra.is_empty():
			pack.consume_items(extra)
			h._root._chest_wiring._push_inventory(bound)
	else:
		var soil: bool = await h._await_until(func() -> bool: return h._root._inventory.get_item_count("Soil") >= 1 \
			and h._root._inventory.get_item_count("StoneShovel") >= 1 and GearTiers.wielded(h._root._character) == "StoneShovel", h._step_timeout() * 2.0)   # Phase 309: the synced hand too
		if not soil:
			h._report("ground_flatten_synced", "fail", "soil_never_synced-%s" % str(h._root._inventory.get_contents().keys()))
			GameBus.block_changed.disconnect(on_changed)
			return
		var body: Vector3 = h._root._player.get_position()
		var xz := Vector2(body.x + PREDICT_OFFSET_M + 0.5, body.z)
		var top: float = voxel.get_voxel_height_at(xz)
		GameBus.ground_shape_requested.emit("flatten", Vector3(xz.x, top, xz.y), Vector3.UP, "", {})
		var got: bool = await h._await_until(func() -> bool: return not ops.is_empty() and voxel._predict.pending_count() == 0, h._step_timeout() * 3.0)
		await h._await_settle(1.5 * h._time_scale)
		detail = _shape_runs(voxel, ops) if got else "never_flattened-pending%d" % voxel._predict.pending_count()
		ok = got
	GameBus.block_changed.disconnect(on_changed)
	if not ops.is_empty() and not VoxelShape.decode(str(ops[-1])).is_empty():
		var c: Array = VoxelShape.decode(str(ops[-1]))["op"]["centre"]
		h.set_meta("flatten_centre", Vector3(c[0], c[1], c[2]) * 0.001)   # where `ground_flatten_host` acts next
	h._report("ground_flatten_synced", h.verdict(ok, true), detail)

const FLATTEN_SOIL := 40

## Phase 301 review — the host's own player flattens two metres beside the client's flatten (a shovel and soil put
## in its own pack, the aim two steps over the ground so the plane fills): now the client is the peer that did not
## act, and it must mirror the host's one `shape` op into the same runs and filled spans as the host.
func ground_flatten_host(h: Node) -> void:
	var voxel: Node = h._root._voxel
	var ops: Array = []
	var on_changed := func(action: String, _p: Vector3, _n: Vector3, material: String) -> void:
		if action == "shape":
			ops.append(material)
	GameBus.block_changed.connect(on_changed)
	var at: Variant = h.get_meta("flatten_centre", null)
	var detail := "no_client_flatten_before"
	var ok := false
	if at is Vector3 and h._role == "host":
		# The client finishes `ground_flatten_synced` later than the host (it waits for its prediction to settle): the
		# host waits for it to be listening here, or its op lands in the client's previous step.
		await h._await_settle(4.0 * h._time_scale)
		var pack: Node = h._root._inventory
		var before: Dictionary = pack.get_contents().duplicate()
		pack.add_item("StoneShovel", 1)
		GameBus.held_item_intent.emit("StoneShovel", "")   # Phase 309: work reads the held item
		for n in [FLATTEN_SOIL, 20, 10, 5, 2, 1]:
			if pack.add_item("Soil", n):
				break
		var xz := Vector2((at as Vector3).x + 2.0, (at as Vector3).z)
		var top: float = voxel.get_voxel_height_at(xz)
		GameBus.ground_shape_requested.emit("flatten", Vector3(xz.x, top + 0.25, xz.y), Vector3.UP, "", {})
		var came: bool = await h._await_until(func() -> bool: return not ops.is_empty(), h._step_timeout() * 2.0)
		await h._await_settle(1.5 * h._time_scale)
		detail = _shape_runs(voxel, ops) if came else "host_flatten_refused-soil%d" % pack.get_item_count("Soil")
		ok = came
		var extra: Dictionary = {}   # the host's pack back as it was
		var now: Dictionary = pack.get_contents()
		for item in now:
			var n: int = int(now[item]) - int(before.get(item, 0))
			if n > 0:
				extra[item] = n
		if not extra.is_empty():
			pack.consume_items(extra)
	elif at is Vector3:
		var came: bool = await h._await_until(func() -> bool: return not ops.is_empty(), h._step_timeout() * 4.0)
		await h._await_settle(1.5 * h._time_scale)
		detail = _shape_runs(voxel, ops) if came else "host_flatten_never_came"
		ok = came
	GameBus.block_changed.disconnect(on_changed)
	h._report("ground_flatten_host", h.verdict(ok, true), detail)

## The canonical runs and filled spans of every tile the last `shape` op's bounds touch: one string both peers hold.
func _shape_runs(voxel: Node, ops: Array) -> String:
	var d: Dictionary = VoxelShape.decode(str(ops[-1]))
	if d.is_empty():
		return "bad_op"
	var b: Array = DigBrush.bounds(d["op"])
	var parts: Array = []
	for tx in range(b[0], b[1] + 1):
		for tz in range(b[2], b[3] + 1):
			var runs: Array = []
			for run in voxel.get_runs_at_tile(Vector2i(tx, tz)):
				runs.append("%.3f-%.3f:%s" % [float(run["bottom"]), float(run["top"]), str(run["material"])])
			for seg in VoxelRunsRef.fill_spans(voxel._edits.get(voxel._tile_key(Vector2i(tx, tz)), [])):
				runs.append("fill%.3f-%.3f:%s" % [float(seg[0]), float(seg[1]), str(seg[2])])
			parts.append("%d,%d=%s" % [tx, tz, ",".join(runs)])
	return "%s;%s" % [str(d["kind"]), ";".join(parts)]

## Phase 235 — roads. The host's own player lays a strip of stone paving (the shovel's `pave` work, a road item each
## tile) beside RENDEZVOUS. The client walks onto it at a pace above the off-road speed cap and inside the road's: the
## host accepts every report (no correction). Then the client walks the same pace on open ground: the host corrects
## it (a teleport back) because it reads its own voxels, not what the client says. Both peers report the strip's tile
## count and the two outcomes, so the line only matches when the client's roads are the host's.
const ROAD_TILES := 44
const ROAD_Z := 20.25
const ROAD_X0 := 4.25
const ROAD_LEG_M := 0.7      # per ROAD_LEG_S: 7 m/s, between the walking cap (5.6) and the road's (7.9)
const ROAD_LEG_S := 0.1
const ROAD_OFF_LEG_M := 0.8  # 8 m/s on open ground: drains the one-second budget in about two seconds
func road_walk_synced(h: Node) -> void:
	var voxel: Node = h._root._voxel
	var edits_before: int = RoadMap.road_tiles(voxel._edits).size()
	await h._await_settle(1.0 * h._time_scale)
	var detail := ""
	var ok := false
	if h._role == "host":
		var peer: int = h._peer_id()
		h._root._networking._teleport_pending.erase(peer)   # a pending teleport of an earlier step is not this step's correction
		# `admin_moves_synced` left the client on `/speed 2` and `/fly`, which multiply its cap: walk this step as a
		# plain walker, and give the moves back after.
		var bound: String = h._live_bound_id()
		var moves: Dictionary = h._root._chat.admin_moves_of(bound).duplicate()
		h._root._chat._send_moves(bound, 1.0, false)
		var pack: Node = h._root._inventory
		var had: Dictionary = pack.get_contents().duplicate()
		pack.add_item("StoneShovel", 1)
		GameBus.held_item_intent.emit("StoneShovel", "")   # Phase 309: work reads the held item
		var why: Array = []   # the first refusal, so a failing line says why
		var on_note := func(key: String, _args: Array, _pid: String) -> void:
			if why.is_empty() and key.begins_with("road.") and key != RoadRules.key("laid"):
				why.append(key)
		var on_struct := func(_pid: String, action: String, ok_: bool, reason: String) -> void:
			if why.is_empty() and action == "pave" and not ok_:
				why.append(reason)
		GameBus.system_message.connect(on_note)
		GameBus.structure_resolved.connect(on_struct)
		for i in ROAD_TILES:
			var xz := Vector2(ROAD_X0 + 0.5 * i, ROAD_Z)
			pack.add_item("StonePaving", 1)   # one at a time: the whole strip's paving is more than a pack carries
			GameBus.ground_shape_requested.emit("pave", Vector3(xz.x, voxel.get_voxel_height_at(xz), xz.y), Vector3.UP, "", {})
		GameBus.system_message.disconnect(on_note)
		GameBus.structure_resolved.disconnect(on_struct)
		var laid: int = RoadMap.road_tiles(voxel._edits).size() - edits_before
		var top0: String = RoadRules.top_material_at(voxel, Vector2(ROAD_X0, ROAD_Z))
		var now: Dictionary = pack.get_contents()
		var extra: Dictionary = {}   # the host's pack goes back as it was
		for item in now:
			var n: int = int(now[item]) - int(had.get(item, 0))
			if n > 0:
				extra[item] = n
		if not extra.is_empty():
			pack.consume_items(extra)
		# The client walks the strip: the host must see it arrive at the far end, never pulled back on the way.
		var end_x := ROAD_X0 + 0.5 * (ROAD_TILES - 1)
		var corrections: Array = [0]
		var watch := func() -> void:
			if h._root._networking._teleport_pending.has(peer):
				corrections[0] += 1
		var arrived: bool = await h._await_until(func() -> bool:
			watch.call()
			return absf(h._root._networking.get_last_known_state(peer).x - end_x) < 1.5 and corrections[0] == 0, h._step_timeout() * 6.0)
		# Then the client's open-ground walk: a correction must come.
		var corrected: bool = await h._await_until(func() -> bool: return h._root._networking._teleport_pending.has(peer), h._step_timeout() * 6.0)
		h._root._chat._send_moves(bound, float(moves["speed"]), bool(moves["fly"]))
		ok = laid == ROAD_TILES and arrived and corrected
		detail = "road%d-%s-%s" % [laid, "walked" if arrived else "not_walked", "corrected" if corrected else "not_corrected"]
		if laid != ROAD_TILES:
			detail += "-why_%s-top_%s" % [str(why[0]) if not why.is_empty() else "none", top0 if top0 != "" else "none"]
	else:
		var laid_seen: bool = await h._await_until(func() -> bool: return RoadMap.road_tiles(voxel._edits).size() - edits_before >= ROAD_TILES, h._step_timeout() * 3.0)
		var laid: int = RoadMap.road_tiles(voxel._edits).size() - edits_before
		var player: Node = h._root._player
		# The host takes the admin moves away for this step (see the host branch): walk only once they are gone.
		await h._await_until(func() -> bool: return is_equal_approx(player.admin_speed_factor, 1.0) and not player.flying, h._step_timeout())
		var seen0: int = h._teleports_seen.size()
		h._report_actual = true
		# To the strip's start at an ordinary pace (the host caps a walker at 5.6 m/s off road).
		var from := Vector2(h.RENDEZVOUS.x, h.RENDEZVOUS.z)
		var start := Vector2(ROAD_X0, ROAD_Z)
		var legs := maxi(1, ceili(from.distance_to(start)))
		for i in range(0, legs + 1):
			var p := from.lerp(start, float(i) / float(legs))
			player.place_at_world_pos(WorldPos.from_world(p.x, voxel.get_voxel_height_at(p) + 1.0, p.y))
			h._report_position()
			await h._await_settle(0.3)
		# Along the road at road speed.
		var x := ROAD_X0
		var end_x := ROAD_X0 + 0.5 * (ROAD_TILES - 1)
		while x < end_x:
			x = minf(x + ROAD_LEG_M, end_x)
			player.place_at_world_pos(WorldPos.from_world(x, voxel.get_voxel_height_at(Vector2(x, ROAD_Z)) + 1.0, ROAD_Z))
			h._report_position()
			await h._await_settle(ROAD_LEG_S)
		await h._await_settle(0.5 * h._time_scale)
		var pulled_on_road: bool = h._teleports_seen.size() > seen0
		# Off the road (8 m north of the strip), at 8 m/s.
		var off_z := ROAD_Z + 8.0
		var q := Vector2(end_x, off_z)
		var walk_in := maxi(1, ceili(Vector2(end_x, ROAD_Z).distance_to(q)))
		for i in range(1, walk_in + 1):   # a slow leg off the strip (the host reads the road under the last position: this one is on it)
			var pp := Vector2(end_x, ROAD_Z).lerp(q, float(i) / float(walk_in))
			player.place_at_world_pos(WorldPos.from_world(pp.x, voxel.get_voxel_height_at(pp) + 1.0, pp.y))
			h._report_position()
			await h._await_settle(0.3)
		await h._await_settle(1.0 * h._time_scale)
		var seen1: int = h._teleports_seen.size()
		var ox := end_x
		for i in 40:
			ox -= ROAD_OFF_LEG_M
			var op := Vector2(ox, off_z)
			player.place_at_world_pos(WorldPos.from_world(op.x, voxel.get_voxel_height_at(op) + 1.0, op.y))
			h._report_position()
			await h._await_settle(ROAD_LEG_S)
			if h._teleports_seen.size() > seen1:
				break
		var corrected: bool = h._teleports_seen.size() > seen1
		# Walk back to RENDEZVOUS under the walking cap, so the reports after this step are not a jump.
		await h._await_settle(1.0 * h._time_scale)
		var here: Vector3 = player.get_position()
		var back := Vector2(here.x, here.z)
		var legs_back := maxi(1, ceili(back.distance_to(from)))
		for i in range(1, legs_back + 1):
			var pb := back.lerp(from, float(i) / float(legs_back))
			player.place_at_world_pos(WorldPos.from_world(pb.x, voxel.get_voxel_height_at(pb) + 1.0, pb.y))
			h._report_position()
			await h._await_settle(0.3)
		h._report_actual = false
		h._report_position()
		ok = laid_seen and laid == ROAD_TILES and not pulled_on_road and corrected
		detail = "road%d-%s-%s" % [laid, "walked" if not pulled_on_road else "not_walked", "corrected" if corrected else "not_corrected"]
	h._report("road_walk_synced", h.verdict(ok, true), detail)
	await preload("res://src/tests/net_harness_motion.gd").new().forged_motion_refused(h)

## Phase 300 — one slab mined with the brush off: `sand_settles` checks the sand lands exactly one step down, and a
## brush dig would cut several steps under it.
static func slab_mine(voxel: Node, pos: Vector3, normal: Vector3) -> Dictionary:
	var was: bool = voxel._edit.brush_enabled
	voxel._edit.brush_enabled = false
	var mined: Dictionary = voxel.mine_block(pos, normal)
	voxel._edit.brush_enabled = was
	return mined

## Step 7d2 — Phase 125: the host puts two waystones 80 m apart, the first under the client, attunes the
## client to both and stocks the fare; the client asks to travel from the first to the second over the
## socket. The client lands at the second stone and the host sees its next report from there.
const WAYSTONE_GAP_M := 80.0
func waystone_travel(h: Node) -> void:
	# The client was just sent home by the step before: let its reports settle so the stone sits where it stands.
	# Scaled with the link: on a slow link the host's last known position lags the teleport by seconds, and a
	# stone placed at the stale spot is out of reach of the client forever.
	await h._await_settle(3.0 * h._time_scale)
	# The client reports RENDEZVOUS while its body stood elsewhere (the /bring's landing, then home), so the host's
	# speed check walks the body back to it in pull-backs a second apart. A stone placed mid-walk is left behind by
	# the next pull-back (wan_bad: every run). Both sides wait for the walk to end with the body at RENDEZVOUS.
	var rendezvous: Dictionary = WorldPos.from_world(h.RENDEZVOUS.x, h.RENDEZVOUS.y, h.RENDEZVOUS.z)
	if h._role == "host":
		var target: String = h._bound_id()
		var peer: int = h._peer_id()
		await h._await_until(func():
			var at: Dictionary = h._root._networking.get_last_known_exact(peer)
			return not at.is_empty() and at["chunk"] == rendezvous["chunk"] and (at["local"] as Vector3).distance_to(rendezvous["local"]) < 1.0, h._step_timeout())
		var got_exact: bool = await h._await_until(func(): return not h._root._networking.get_last_known_exact(peer).is_empty(), h._step_timeout())
		var seen: Dictionary = h._root._networking.get_last_known_exact(peer)
		if not got_exact or seen.is_empty():
			h._report("waystone_travel", "fail", "no_client_position")
			return
		h._client_home_exact = seen
		var base: Vector3 = WorldPos.to_scene(seen, seen["chunk"])
		var a: String = h._root._station.place_station("waystone", base)
		var b: String = h._root._station.place_station("waystone", base + Vector3(WAYSTONE_GAP_M, 0.0, 0.0))
		h._root._waystones.note_exact(a, seen)
		var dest := { "chunk": seen["chunk"], "local": (seen["local"] as Vector3) + Vector3(WAYSTONE_GAP_M, 0.0, 0.0) }
		h._root._waystones.note_exact(b, WorldPos.normalized(dest))
		h._root._registry.record_waystones(target, [a, b])
		# Push the list to the client as an attune would: it names the stones from this sync.
		GameBus.waystones_synced.emit(target, h._root._registry.get_waystones(target))
		h._root._registry.get_inventory(target).add_item(h._root._waystones.rules()["costItem"], 5)
		var want: Dictionary = WorldPos.normalized(dest)
		var ok: bool = await h._await_until(func():
			var now_at: Dictionary = h._root._networking.get_last_known_exact(peer)
			return not now_at.is_empty() and now_at["chunk"] == want["chunk"] \
				and (now_at["local"] as Vector3).distance_to(want["local"]) < 2.0, h._step_timeout())
		h._report("waystone_travel", h.verdict(ok, true), "travelled-to-second-stone" if ok else "no_travel")
		return
	# No pull-back for a second: the walk is over. The body then stands where it reports (RENDEZVOUS), on the stone.
	var quiet := { "seen": h._teleports_seen.size(), "ms": Time.get_ticks_msec() }   # a lambda captures locals by value
	await h._await_until(func():
		if h._teleports_seen.size() != int(quiet["seen"]):
			quiet["seen"] = h._teleports_seen.size()
			quiet["ms"] = Time.get_ticks_msec()
		return Time.get_ticks_msec() - int(quiet["ms"]) >= int(1500.0 * h._time_scale), h._step_timeout())
	GameBus.player_teleport.emit(rendezvous)
	var home: Dictionary = h._root._player.get_world_pos()
	# The two stones are the ones the host attuned this client to, read from the synced attunement list
	# rather than assuming the host's station counter started at zero. The list is sorted as text, so the
	# order of placement (first stone at the client, second 80 m on) comes from the id's number.
	if not await h._await_until(func(): return h._root._waystones._view.size() >= 2, h._step_timeout()):
		h._report("waystone_travel", "fail", "no_attunements_synced")
		return
	var ids: Array = (h._root._waystones._view as Array).duplicate()
	ids.sort_custom(func(x, y): return int(str(x).get_slice("_", 1)) < int(str(y).get_slice("_", 1)))
	var from_id := str(ids[ids.size() - 2])
	var to_id := str(ids[ids.size() - 1])
	var before: int = h._teleports_seen.size()
	var tries := 0
	var got: bool = false
	while tries < int(h._step_timeout()) and not got:
		GameBus.waystone_travel_intent.emit(from_id, to_id, "")
		tries += 1
		got = await h._await_until(func(): return h._teleports_seen.size() > before, 1.0)
	# The host checks the 80 m gap from its own record of the client; here the body must stand on the
	# exact landing the host sent.
	var near := false
	if got:
		var want: Dictionary = h._teleports_seen.back()
		await h._await_until(func(): return h._root._chunk_manager.is_chunk_built(want["chunk"]), h._step_timeout())
		var at: Dictionary = h._root._player.get_world_pos()
		near = at["chunk"] == want["chunk"] and (at["local"] as Vector3).distance_to(want["local"]) < 1.0
	h._report_actual = true
	h._report_position()
	await h._await_settle(2.5)
	h._report_actual = false
	h._report_position()
	h._report("waystone_travel", h.verdict(got and near, true), "travelled-to-second-stone" if (got and near) else "no_travel-got%d-near%d" % [int(got), int(near)])
	GameBus.player_teleport.emit(home)
	await h._await_settle(1.0)

## Phase 314 — the selected hotbar item is the hand on both sides. The host lays a rock boulder beside RENDEZVOUS (where
## the client reports standing) and gives the client a stone pick without holding it for it; the client selects it
## (the hotbar's intent), waits for its OWN hand to come back from the host (`held_own`, read through
## `held_for_work`), and starts a mine on the boulder. The host accepts the hold, and no `hold.needs_pick` notice is
## sent to or reaches the client. The client cancels the hold once it starts: nothing is mined away.
const BouldersRules := preload("res://src/terrain/boulders_rules.gd")
const TutorialMarker := preload("res://src/tutorial/tutorial_marker.gd")
const PICK_ITEM := "StonePick"
const PICK_ROCK_XZ := Vector2(10.25, 10.25)   # beside RENDEZVOUS (16, 16), clear of the digs at body + 1.5 m
const PICK_ROCK_HOVER_M := 2.0   # the aim's height above the ground: on no run's top, so the host takes the column's surface

func pick_mines_rock(h: Node) -> void:
	var notices := [0]
	var on_note := func(key: String, _args: Array, target: String) -> void:
		if key == BouldersRules.needs_pick_key() and (h._role != "host" or target == h._live_bound_id()):
			notices[0] += 1
	GameBus.system_message.connect(on_note)
	var voxel: Node = h._root._voxel
	if h._role == "host":
		var bound: String = h._live_bound_id()
		if bound == "":
			GameBus.system_message.disconnect(on_note)
			h._report("pick_mines_rock", "fail", "no_bound_peer")
			return
		voxel._edit.lay_boulders([{ "xz": PICK_ROCK_XZ, "radius": 1.0, "height": 0.6, "material": "Ferrite" }])
		var aim := Vector3(PICK_ROCK_XZ.x, voxel.get_voxel_height_at(PICK_ROCK_XZ) + PICK_ROCK_HOVER_M, PICK_ROCK_XZ.y)
		var tgt: Dictionary = voxel.work_target(aim, Vector3.UP, {})
		var rock: bool = bool(tgt.get("natural", false)) and TutorialMarker.is_rock(str(tgt.get("material", "")))
		var accepted := [false]
		var peer: int = h._peer_id()
		var on_anim := func(p: int, kind: String) -> void:
			if p == peer and kind == "mine":
				accepted[0] = true
		GameBus.work_anim_changed.connect(on_anim)
		var pack: Node = h._root._registry.get_inventory(bound)
		pack.add_item(PICK_ITEM, 1)   # the client selects it itself: the host sends no held intent here
		h._root._chest_wiring._push_inventory(bound)
		var got: bool = await h._await_until(func() -> bool: return bool(accepted[0]), h._step_timeout() * 4.0)
		var held: bool = h._root._held_item_wiring.held_of(bound) == PICK_ITEM
		await h._await_settle(2.0 * h._time_scale)   # the client reports while this side still answers
		GameBus.work_anim_changed.disconnect(on_anim)
		GameBus.system_message.disconnect(on_note)
		var ok: bool = rock and got and held and notices[0] == 0
		h._report("pick_mines_rock", h.verdict(ok, true), "pick-held-mine-accepted" if ok
			else "rock%d-accepted%d-held%d-notices%d" % [int(rock), int(got), int(held), notices[0]])
		return
	var inv: Node = h._root._inventory
	var started := [false]
	var on_started := func(_key: String, _dur: float, action: String, _material: String) -> void:
		if action == "mine":
			started[0] = true
	GameBus.work_started.connect(on_started)
	var has_pick: bool = await h._await_until(func() -> bool: return inv.get_item_count(PICK_ITEM) >= 1, h._step_timeout() * 2.0)
	var hand := false
	if has_pick:
		GameBus.held_item_intent.emit(PICK_ITEM, "")   # what the hotbar sends when the pick's box is selected
		hand = await h._await_until(func() -> bool: return str(inv.held_for_work("mine")) == PICK_ITEM, h._step_timeout() * 2.0)
	var no_pick_needed: bool = hand and not voxel._edit.needs_pick(true, "Ferrite", inv)
	if hand:
		var aim := Vector3(PICK_ROCK_XZ.x, voxel.get_voxel_height_at(PICK_ROCK_XZ) + PICK_ROCK_HOVER_M, PICK_ROCK_XZ.y)
		GameBus.work_start_requested.emit("block", "", aim, Vector3.UP, {}, "")
		await h._await_until(func() -> bool: return bool(started[0]), h._step_timeout() * 2.0)
		GameBus.work_cancel_requested.emit("")   # the hold is what is checked; nothing is mined away
	await h._await_settle(1.0 * h._time_scale)   # a late notice would still be counted
	GameBus.work_started.disconnect(on_started)
	GameBus.system_message.disconnect(on_note)
	var ok: bool = hand and no_pick_needed and bool(started[0]) and notices[0] == 0
	h._report("pick_mines_rock", h.verdict(ok, true), "pick-held-mine-accepted" if ok
		else "pick%d-hand%d-nopick%d-started%d-notices%d" % [int(has_pick), int(hand), int(no_pick_needed), int(started[0]), notices[0]])

## Phase 322 — a client casts a rod at water and the catch arrives in its pack. The host gives the client's player a
## rod in hand and declares every point river water (the harness world has no river at the rendezvous), the client
## casts, and the host's FishingSlice lands a trout the pack sync carries back.
func fish_catch_synced(h: Node) -> void:
	await h._await_settle(1.0 * h._time_scale)
	if h._role == "host":
		var bound: String = h._live_bound_id()
		var pack: Node = h._root._registry.get_inventory(bound) if bound != "" else null
		if pack == null:
			h._report("fish_catch_synced", "fail", "no_owner")
			return
		var slice: Node = h._root._fishing_wiring.slice
		var was: Callable = slice.water_kind_of
		slice.water_kind_of = func(_x: float, _z: float) -> String: return "river"
		var reasons: Array = []
		var on_fish := func(pid: String, _item: String, _qty: int, reason: String) -> void: reasons.append("%s:%s" % [pid.left(4), reason])
		GameBus.fish_resolved.connect(on_fish)
		pack.add_item("WoodenRod", 1)
		h._root._chest_wiring._push_inventory(bound)   # the client selects the rod itself: the host sends no held intent here
		var caught: bool = await h._await_until(func() -> bool: return pack.get_item_count("RiverTrout") > 0, h._step_timeout() * 6.0)
		slice.water_kind_of = was
		GameBus.fish_resolved.disconnect(on_fish)
		h._report("fish_catch_synced", h.verdict(caught, true), "caught" if caught else "never_caught-" + ",".join(reasons.slice(0, 3)))
		return
	var inv: Node = h._root._inventory
	if not await h._await_until(func() -> bool: return inv.get_item_count("WoodenRod") >= 1, h._step_timeout()):
		h._report("fish_catch_synced", "fail", "no_rod")
		return
	GameBus.held_item_intent.emit("WoodenRod", "")   # what the hotbar sends when the rod's box is selected
	if not await h._await_until(func() -> bool: return str(inv.held_for_work("fish")) == "WoodenRod", h._step_timeout()):
		h._report("fish_catch_synced", "fail", "rod_not_held")
		return
	var tries := 0
	while inv.get_item_count("RiverTrout") < 1 and tries < 6:
		GameBus.fish_intent.emit("cast", { "dx": 0.0, "dz": -3.0 }, "")
		tries += 1
		await h._await_until(func() -> bool: return inv.get_item_count("RiverTrout") >= 1, 3.0)
	var got: bool = inv.get_item_count("RiverTrout") >= 1
	h._report("fish_catch_synced", h.verdict(got, true), "caught" if got else "never_caught")

## Phase 357 — client: chop `tree` to half, stop, chop again. The host kept the work, so the second answer is about half
## the first. Reports a failing `chop_in_reach` itself and returns false; leaves `h._work_dur` at the second answer.
func chop_resumed(h: Node, tree: String, first_dur: float) -> bool:
	await h._await_settle(first_dur * 0.5)
	GameBus.work_cancel_requested.emit("")
	await h._await_settle(0.5)
	h._work_dur = 0.0
	GameBus.work_start_requested.emit("tree", tree, Vector3.ZERO, Vector3.UP, {}, "")
	if not await h._await_until(func(): return h._work_dur > 0.0, h._step_timeout()):
		h._report("chop_in_reach", "fail", "no_work_restarted")
		return false
	if h._work_dur > first_dur * 0.65:
		h._report("chop_in_reach", "fail", "work_not_kept-%.1f-of-%.1f" % [h._work_dur, first_dur])
		return false
	return true

## A player id bound to some connection that is not `old_id` ("" when none): the identity the
## rejoining client was minted.
static func _new_identity(h: Node, old_id: String) -> String:
	for pid in h._root._networking._player_ids:
		var bound := str(h._root._networking._player_ids[pid])
		if bound != "" and bound != old_id:
			return bound
	return ""

## Step 14 (Phase 53) — a new player given a friend code spawns beside that friend.
##
## The client drops its connection and rejoins as a NEW player (no claimed id) carrying the
## handle of the identity it just had, which is OFFLINE by now and whose record on disk still
## holds the RENDEZVOUS it was placed at — so the host finds the friend through the disk and
## places the newcomer within the fabric's radius of it. The client's own body arrives within
## the same radius of RENDEZVOUS. Both sides report the same token.
##
## The host can be here well before the client (the step before ends when each side is satisfied), so its deadline for the
## new identity starts when the client says it is here (`_announce_ready`), or when the new identity is already in.
func spawn_near_friend(h: Node) -> void:
	var friend_pos := Vector2(h.RENDEZVOUS.x, h.RENDEZVOUS.z)
	var radius: float = float(h._root.SpawnFinder.rule()["friend_radius"]) + 1.0
	if h._role == "host":
		var old_id: String = h._bound_player_id
		await h._await_client_ready("near_friend", old_id, func() -> bool: return _new_identity(h, old_id) != "")
		var ok: bool = await h._await_until(func(): return _new_identity(h, old_id) != "", (61.0 + h._root._networking._m2.motion.RELOCATE_MIN_MSEC / 1000.0) * h._time_scale)
		if not ok:
			h._report("spawn_near_friend", "fail", "no_new_identity")
			return
		var fresh := _new_identity(h, old_id)
		var arr: Variant = h._root._registry.get_record(fresh).get("position", [])
		var dist: float = 1.0e12
		if arr is Array and (arr as Array).size() >= 3:
			dist = Vector2(float(arr[0]), float(arr[2])).distance_to(friend_pos)
		# The joiner's world snapshot is still queued behind the emulated link: drain it before the next
		# steps, or a short host timeline quits the process under a client that is mid-snapshot.
		await h._await_link_drained()
		await h._await_settle(2.0 * h._time_scale)
		h._report("spawn_near_friend", h.verdict(dist <= radius, true),
			"near-friend" if dist <= radius else "placed_%dm_away" % int(dist))
		return
	var old_handle := str(h._root._networking.claimed_handle)
	var ready := {}
	var leave_at := Time.get_ticks_msec() + 1000 + int(h._root._networking._m2.motion.RELOCATE_MIN_MSEC)   # Phase 235: the far step's jump used the relocation window
	while Time.get_ticks_msec() < leave_at:
		h._announce_ready("near_friend", ready)
		await h._await_settle(0.25)
	# Re-pin the friend's position and let it reach the host before leaving (a delayed link may still hold an earlier one).
	h._report_position()
	await h._await_settle(2.0 * h._time_scale)
	h._root._networking.disconnect_all()
	await h._await_settle(h.RECONNECT_WAIT_SECS * h._time_scale)
	h._root._networking.claimed_player_id = ""
	h._root._networking._m3.player_key = preload("res://src/networking/player_key.gd").ephemeral()   # Phase 228: a new key is a new player
	h._root._networking.friend_code = old_handle
	if join_host(h) != OK:
		h._report("spawn_near_friend", "fail", "rejoin_failed")
		return
	h._root._snapshot_pending = true
	# #864: the join connects unverified, then reconnects pinned (`NetSession._reconnect_pinned`); a handshake asked
	# before that is dropped, so wait for the pinned link and only then start the retry budget and the deadlines.
	await h._await_until(func(): return bool(h._root._networking._m3.cert_verified), h._step_timeout())
	h._root._handshake_elapsed = 0.0
	h._root._handshake_retries = 0
	h._root._snapshot_elapsed = 0.0   # the snapshot deadline counts from this join, not from the last one
	h._root._networking.request_handshake()
	var arrived: bool = await h._await_until(
		func():
			if str(h._root._networking.claimed_handle) in ["", old_handle] or h._root._snapshot_pending:
				return false
			# Under a delayed link the host's placement reaches the body a moment after the snapshot completes.
			var p: Vector3 = h._root._player.get_position()
			return Vector2(p.x, p.z).distance_to(friend_pos) <= radius,
		h._step_timeout() * 2.0)
	var body: Vector3 = h._root._player.get_position()
	var d: float = Vector2(body.x, body.z).distance_to(friend_pos)
	var good: bool = arrived and d <= radius
	h._report("spawn_near_friend", h.verdict(good, true),
		"near-friend" if good else "not_near-arrived%d-%dm" % [int(arrived), int(d)])
