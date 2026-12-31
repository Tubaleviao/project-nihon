extends RefCounted
## Phase 330 — the player menu: right-click another player's body to open a small menu with Trade, then Friend request.
## Also the Accept / Decline card for a friend request addressed to the local player. Both actions name the target by
## its peer id only; the host resolves it, checks it is another player in range and answers a refusal with a key.

const CarcassHover := preload("res://src/player/carcass_hover.gd")

## The entries, in order. Each one's label key is `playermenu.<entry>`. Phase 345: the last is `block`, or `unblock`
## for a player already in the own block list.
const ENTRIES: Array = ["trade", "friend", "block"]
## Pick radius (m) of a player's body around its centre, and the centre's height above the feet.
const PICK_RADIUS_M := 1.0
const CENTRE_LIFT_M := 0.9

var sl: Node
var positions: Dictionary = {}   # peer id -> world position of another player
var _menu: PanelContainer = null
var _target_peer: int = -1
var _card: PanelContainer = null
var _card_label: Label = null
var _request_id: String = ""

func _init(ui: Node) -> void:
	sl = ui
	GameBus.remote_player_state.connect(_on_remote_state)
	GameBus.friend_request_received.connect(_on_request_received)
	GameBus.peer_disconnected.connect(_on_peer_disconnected)
	sl.tree_exiting.connect(unwire)   # the bus outlives the UI: leave it with the UI

func unwire() -> void:
	if GameBus.peer_disconnected.is_connected(_on_peer_disconnected):
		GameBus.peer_disconnected.disconnect(_on_peer_disconnected)
	if GameBus.remote_player_state.is_connected(_on_remote_state):
		GameBus.remote_player_state.disconnect(_on_remote_state)
	if GameBus.friend_request_received.is_connected(_on_request_received):
		GameBus.friend_request_received.disconnect(_on_request_received)

func _on_peer_disconnected(peer: int) -> void:
	positions.erase(peer)
	if _target_peer == peer:
		close()

func _on_remote_state(peer: int, pos: Vector3) -> void:
	positions[peer] = pos

## The peer whose body the ray `from` + t·`dir` (scene space) passes through, or -1 (a creature or the ground opens nothing).
func pick(from: Vector3, dir: Vector3, origin: Vector3) -> int:
	var cands: Array = []
	for peer in positions:
		cands.append({ "id": str(peer), "point": (positions[peer] as Vector3) + origin + Vector3(0.0, CENTRE_LIFT_M, 0.0) })
	var id := CarcassHover.under_ray(from, dir, cands, PICK_RADIUS_M)
	return int(id) if id != "" else -1

func is_open() -> bool:
	return _menu != null and is_instance_valid(_menu) and _menu.visible

## The labels of the open menu's buttons, in order.
func open_entries() -> Array:
	var out: Array = []
	if _menu != null:
		for b in _menu.get_child(0).get_children():
			out.append((b as Button).get_meta("entry"))
	return out

func open_for(peer: int, at: Vector2) -> void:
	close()
	_target_peer = peer
	_menu = PanelContainer.new()
	var box := VBoxContainer.new()
	for listed in ENTRIES:
		var entry: String = "unblock" if listed == "block" and blocked_handle(peer) != "" else str(listed)
		var b := Button.new()
		b.set_meta("entry", entry)
		sl._set_tr(b, "text", "playermenu." + str(entry))
		b.pressed.connect(choose.bind(str(entry)))
		box.add_child(b)
	_menu.add_child(box)
	_menu.position = at
	sl._ui.add_child(_menu)

## The handle of the blocked player at `peer`, "" when that body is not in the own block list.
func blocked_handle(peer: int) -> String:
	if sl.friend_slice != null:
		for r: Dictionary in sl.friend_slice.social.synced_blocked:
			if int(r["peer"]) == peer:
				return str(r["handle"])
	return ""

## `deferred`: closing from one of the menu's own buttons must not free it inside that button's signal.
func close(deferred: bool = false) -> void:
	if _menu != null and is_instance_valid(_menu):
		_menu.get_parent().remove_child(_menu)
		if deferred:
			_menu.queue_free()
		else:
			_menu.free()
	_menu = null

## Run one entry on the menu's target, then close.
func choose(entry: String) -> void:
	var peer := _target_peer
	var blocked := blocked_handle(peer)
	close(true)
	if peer < 0:
		return
	var token: String = "@peer:%d" % peer
	if entry == "trade":
		var tr: Node = sl.trade_slice
		if tr == null:
			return
		var r: Dictionary = tr.request_trade("player", token)
		sl.push_toast(sl.I18n.t("trade.request.sent" if bool(r.get("success", false)) or str(r.get("reason", "")) == "forwarded" else str(r.get("reason", "trade.refused.busy"))))
	elif (entry == "block" or entry == "unblock") and sl.friend_slice != null:
		var on := entry == "block"
		var s: Dictionary = sl.friend_slice.social.set_block("player", token if on else blocked, on)
		var refused := str(s.get("reason", ""))
		if not bool(s.get("success", false)) and refused != "forwarded":
			sl.push_toast(sl.I18n.t(refused))
		else:
			sl.push_toast(sl.I18n.t("social.blocked" if on else "social.unblocked"))
	elif entry == "friend" and sl.friend_slice != null:
		var f: Dictionary = sl.friend_slice.request("player", token)
		var why := str(f.get("reason", ""))
		sl.push_toast(sl.I18n.t("friend.request.sent" if bool(f.get("success", false)) or why == "forwarded" else why))

## From `UiSlice._input`: a right-click press on another player's body opens the menu (true: consumed, so the camera look
## does not start); any other press closes an open menu first.
func handle_input(event: InputEvent) -> bool:
	if not (event is InputEventMouseButton) or not event.pressed:
		return false
	var vp: Viewport = sl.get_viewport()
	if is_open():
		var over: Control = vp.gui_get_hovered_control()
		if over == null or not _menu.is_ancestor_of(over):
			close()   # any other click closes it; the click still goes where it was aimed
		return false
	if event.button_index != MOUSE_BUTTON_RIGHT or sl.player_slice == null or not sl.player_slice.world_input_allowed():
		return false
	if vp.gui_get_hovered_control() != null:
		return false
	var cam: Camera3D = vp.get_camera_3d()
	if cam == null:
		return false
	var at: Vector2 = event.position
	var peer := pick(cam.project_ray_origin(at), cam.project_ray_normal(at), sl.player_slice.scene_offset())
	if peer < 0:
		return false
	open_for(peer, at)
	return true

# --- the friend request card -------------------------------------------------------------------------

func _on_request_received(id: String, from_name: String) -> void:
	_request_id = id
	if _card == null:
		_build_card()
	_card.visible = true
	_card_label.text = sl.I18n.t("friend.request.text", [from_name])

func card_visible() -> bool:
	return _card != null and _card.visible

func _build_card() -> void:
	_card = PanelContainer.new()
	_card.anchor_left = 0.5
	_card.anchor_right = 0.5
	_card.offset_left = -200.0
	_card.offset_right = 200.0
	_card.offset_top = 170.0
	var box := HBoxContainer.new()
	_card_label = Label.new()
	_card_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(_card_label)
	for accept in [true, false]:
		var b := Button.new()
		sl._set_tr(b, "text", "trade.request.accept" if accept else "trade.request.decline")
		b.pressed.connect(answer.bind(accept))
		box.add_child(b)
	_card.add_child(box)
	_card.visible = false
	sl._ui.add_child(_card)

func answer(accept: bool) -> void:
	if _request_id == "" or sl.friend_slice == null:
		return
	var id := _request_id
	_request_id = ""
	_card.visible = false
	var r: Dictionary = sl.friend_slice.answer(id, "player", accept)
	var why := str(r.get("reason", ""))
	if not bool(r.get("success", false)) and why != "" and why != "forwarded":
		sl.push_toast(sl.I18n.t(why))   # Phase 336: e.g. the two-sided write failed
