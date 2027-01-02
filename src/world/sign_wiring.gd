extends "res://src/core/wiring.gd"
## Sign wiring (Phase 351) — signs: binds a placed sign station to its placer, takes the write intents, sends each
## peer the text of the signs in its interest area (never a world-wide broadcast), saves and loads them, draws the
## text on the board (`Label3D`) and opens the sign's window. `SignSlice` holds the host's rules.

const SignSlice := preload("res://src/world/sign_slice.gd")
const SignRules := preload("res://src/world/sign_rules.gd")
const SignWindow := preload("res://src/ui/sign_window.gd")

## Seconds between two passes over who is near which sign.
const SYNC_SEC := 0.5
## Most signs one packet carries.
const MAX_PER_PACKET := 32
const RATE_TOLD_MS := 2000
## Height of the board's middle over the station's foot, and how far the text stands off its face (metres).
const BOARD_Y := 0.52   # the model stands on the marker's foot, 0.5 m under the station's position
const BOARD_Z := 0.065

## Host: station id -> nothing until placed; peer id -> { station id -> what was last sent }.
var _sent: Dictionary = {}
var _clock := 0.0
## Host: player id -> msec it was last told that it writes too often.
var _rate_told: Dictionary = {}
## Client: station id -> { t: text, m: mine } as the host last sent it.
var synced: Dictionary = {}
var _labels: Dictionary = {}    # station id -> Label3D
var window: Control = null

func make_slice(ctx: GameRoot) -> Node:
	root = ctx
	var slice := SignSlice.new()
	slice.clans = root._clans
	slice.position_of = func(pid: String) -> Variant: return root._chest_wiring.player_pos(pid)
	slice.sign_pos = func(id: String) -> Variant:
		var st: Dictionary = root._station.get_station(id)
		return st["position"] if not st.is_empty() else null
	slice.muted = func(pid: String) -> bool: return root._chat != null and root._chat.moderation.silenced(pid)
	return slice

func _connect_all() -> void:
	connect_bus(GameBus.station_placed, _on_station_placed)
	connect_bus(GameBus.station_removed, _on_station_removed)
	connect_bus(GameBus.sign_intent, _on_intent)
	connect_bus(GameBus.sign_clear_requested, _on_clear_requested)
	connect_bus(GameBus.clan_disbanded, _on_clan_disbanded)
	connect_bus(GameBus.player_joined, _on_player_joined)
	connect_bus(GameBus.station_window_requested, _on_window_requested)

func _on_station_placed(station_id: String, type: String, _position: Vector3) -> void:
	if root._is_client or root._signs == null or type != SignRules.station_type():
		return
	var pid := str(root._station.get_station(station_id).get("owner", ""))
	if pid == "":
		pid = str(root._registry.local_player_id)
	var clan_mode: bool = root._structures != null and str(root._structures.build_mode(pid)) == "clan"
	root._signs.register(station_id, pid, clan_mode)

func _on_station_removed(station_id: String) -> void:
	if not root._is_client and root._signs != null:
		root._signs.forget(station_id)

func _on_clan_disbanded(clan_id: String, heir: String) -> void:
	if not root._is_client and root._signs != null:
		root._signs.clan_disbanded(clan_id, heir)

func _on_player_joined(peer_id: int, _player_id: String, _reconnected: bool) -> void:
	_sent.erase(peer_id)   # a fresh connection knows nothing

## A client forwards its own write (the host binds who sent it); the host resolves its own player's and a peer's.
func _on_intent(station_id: String, text: String, player_id: String) -> void:
	if root._is_client:
		if player_id == "" and root._networking != null:
			root._networking._broadcast({ "type": "sign_intent", "id": station_id.left(32), "text": text.left(512) })
		return
	if root._signs == null:
		return
	var pid := player_id if player_id != "" else str(root._registry.local_player_id)
	var why: String = root._signs.set_text(pid, station_id, text)
	if why == "rate":
		# The writer hears that the text was not kept, but a flood is answered once in `RATE_TOLD_MS`.
		var now := Time.get_ticks_msec()
		if now - int(_rate_told.get(pid, -RATE_TOLD_MS)) < RATE_TOLD_MS:
			return
		if _rate_told.size() >= SignSlice.MAX_EDITORS:
			_rate_told.clear()
		_rate_told[pid] = now
	GameBus.system_message.emit("sign.saved" if why == "" else "sign.refused." + why, [], pid)

## `/clearsign` (the chat slice has checked the admin): empty the written sign nearest the admin, and log it.
func _on_clear_requested(player_id: String) -> void:
	if root._is_client or root._signs == null:
		return
	var here: Variant = root._chest_wiring.player_pos(player_id)
	var best := ""
	var best_d := float(SignRules.rules()["reachMetres"])
	for id: String in root._signs.ids():
		var at: Variant = root._signs.sign_pos.call(id)
		if here is Vector3 and at is Vector3 and root._signs.text_of(id) != "" and (here as Vector3).distance_to(at) <= best_d:
			best = id
			best_d = (here as Vector3).distance_to(at)
	var was: Variant = root._signs.clear(best) if best != "" else null
	if was == null:
		GameBus.system_message.emit("sign.refused.no_sign", [], player_id)
		return
	var moderation: Object = root._chat.moderation
	if not moderation.store.log_action({ "time": Time.get_datetime_string_from_unix_time(moderation.store.now()) + "Z",
			"actor": player_id, "actor_name": root._chat._name_of(player_id), "action": "clearsign",
			"target": best, "target_name": str(was).replace("\n", " ").left(60), "duration": 0, "reason": "" }):
		GameBus.system_message.emit("moderation.refused.not_saved", [], player_id)
	GameBus.system_message.emit("sign.cleared", [], player_id)

# --- sync ------------------------------------------------------------------------------------------------

func tick(delta: float) -> void:
	_draw_labels()
	if root._is_client or root._signs == null or root._networking == null or not root._networking.has_method("send_own_state"):
		return
	_clock += delta
	if _clock < SYNC_SEC:
		return
	_clock = 0.0
	sync_peers()

## Host: send every peer the signs in its interest area that it has not seen as they are now.
func sync_peers() -> void:
	var here := {}
	for player_id: String in root._registry.get_online_player_ids():
		var peer: int = root._registry.get_peer_id(player_id)
		if peer <= 1 or not root._networking.has_last_known_state(peer):
			continue
		here[peer] = true
		var seen: Dictionary = _sent.get_or_add(peer, {})
		var out := {}
		for id: String in root._signs.ids():
			var at: Variant = root._signs.sign_pos.call(id)
			if out.size() >= MAX_PER_PACKET or not (at is Vector3) or not root._networking.in_aoi(peer, at):
				continue
			var entry := { "t": root._signs.text_of(id), "m": root._signs.is_owner(player_id, id) }
			if seen.get(id) != entry:
				seen[id] = entry
				out[id] = entry
		if not out.is_empty():
			root._networking.send_own_state(peer, { "signs": out })
	for peer: int in _sent.keys():
		if not here.has(peer):
			_sent.erase(peer)

## Client: adopt what the host sent.
func apply_own_view(data: Dictionary) -> void:
	var raw: Variant = data.get("signs", null)
	if not (raw is Dictionary):
		return
	for id: Variant in (raw as Dictionary).keys().slice(0, MAX_PER_PACKET):
		var e: Variant = raw[id]
		if id is String and e is Dictionary and (synced.size() < SignSlice.MAX_SIGNS or synced.has(id)):
			synced[str(id).left(32)] = { "t": SignRules.clip(str(e.get("t", ""))), "m": bool(e.get("m", false)) }

# --- this machine ----------------------------------------------------------------------------------------

## The sign `id` as this machine's player knows it: { t, m }.
func view(id: String) -> Dictionary:
	if root._is_client:
		return synced.get(id, { "t": "", "m": false })
	if root._signs == null:
		return { "t": "", "m": false }
	return { "t": root._signs.text_of(id), "m": root._signs.is_owner(str(root._registry.local_player_id), id) }

func _on_window_requested(station_id: String) -> void:
	if str(root._station.get_station(station_id).get("type", "")) != SignRules.station_type() or root._ui == null:
		return
	if window == null or not is_instance_valid(window):
		window = SignWindow.new()
		window.saved.connect(func(id: String, text: String) -> void: GameBus.sign_intent.emit(id, text, ""))
		root._ui._ui.add_child(window)
	var v := view(station_id)
	window.open(station_id, str(v["t"]), bool(v["m"]))

## The text on each board near this machine's player; a sign that is gone takes its label with it.
func _draw_labels() -> void:
	if root._station == null or (root._player != null and not root._player.is_inside_tree()):
		return
	var live := {}
	var offset: Vector3 = root._station.scene_offset()
	for st: Dictionary in root._station.get_all_stations():
		if str(st.get("type", "")) != SignRules.station_type():
			continue
		var id := str(st["id"])
		var text := str(view(id)["t"])
		if text == "" or not root._station.render_visuals:
			continue
		live[id] = true
		var label: Label3D = _labels.get(id)
		if label == null:
			label = make_label()
			_labels[id] = label
			root._station.add_child(label)
		if label.text != text:
			label.text = text
		var turn := float(int(st.get("rotation", 0))) * PI * 0.5
		label.position = (st["position"] as Vector3) + offset + Vector3(0.0, BOARD_Y, 0.0) + Vector3(0.0, 0.0, BOARD_Z).rotated(Vector3.UP, turn)
		label.rotation.y = turn
	for id: String in _labels.keys():
		if not live.has(id):
			(_labels[id] as Node).queue_free()
			_labels.erase(id)

## A board's text: never translated, drawn only up to `labelMetres` away.
static func make_label() -> Label3D:
	var label := Label3D.new()
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.pixel_size = 0.0035
	label.font_size = 40
	label.outline_size = 8
	label.visibility_range_end = float(SignRules.rules()["labelMetres"])
	return label

# --- persistence -----------------------------------------------------------------------------------------

func to_data() -> Dictionary:
	return root._signs.to_data() if root._signs != null else {}

func load_record(world: Dictionary) -> void:
	if root._signs != null:
		root._signs.from_data(world.get("signs", {}), func(id: String) -> bool:
			return str(root._station.get_station(id).get("type", "")) == SignRules.station_type())
