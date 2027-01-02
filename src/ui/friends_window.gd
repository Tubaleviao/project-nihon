extends VBoxContainer
## Phase 336 — the Friends window (Alt + F, and its dock box). It lists the friends the host synced to this player
## (`friends_list_synced`), online first. An online friend has Whisper, which opens the chat with `/msg <handle> `
## filled (Phase 204); every friend has Remove, which asks to confirm before the unfriend intent goes to the host.
## Offline friends show when they were last seen, in the player's locale. It also shows the presence toasts (a friend
## came online or left) unless the `friend_toasts` setting is off.
## Phase 345 — two tabs: the friends (an offline one has Write letter; every one has Block) and the blocked players
## (Unblock).

const I18n := preload("res://src/core/i18n.gd")
const FriendSlice := preload("res://src/social/friend_slice.gd")
const GameSettings := preload("res://src/core/game_settings.gd")

var _sl: Node
var _list: VBoxContainer
var _rows: Array = []
## The handle whose Remove is waiting for a confirm ("" = none).
var confirming: String = ""
## Phase 345 — the tab shown ("friends" or "blocked") and the own block list as last synced.
var tab: String = "friends"
var _blocked: Array = []
var _tabs: HBoxContainer

func setup(sl: Node) -> void:
	_sl = sl
	add_theme_constant_override("separation", 6)
	custom_minimum_size = Vector2(320, 0)
	_tabs = HBoxContainer.new()
	_tabs.name = "Tabs"
	for t in ["friends", "blocked"]:
		var b := _button("friends.tab_" + t, show_tab.bind(t))
		b.name = "Tab_" + t
		_tabs.add_child(b)
	add_child(_tabs)
	_list = VBoxContainer.new()
	_list.name = "FriendsList"
	_list.add_theme_constant_override("separation", 4)
	add_child(_list)
	GameBus.friends_list_synced.connect(_on_synced)
	GameBus.friend_presence_changed.connect(_on_presence)
	GameBus.blocked_list_synced.connect(_on_blocked)
	visibility_changed.connect(_on_visibility_changed)
	refresh()

func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE:
		return
	if GameBus.friends_list_synced.is_connected(_on_synced):
		GameBus.friends_list_synced.disconnect(_on_synced)
	if GameBus.friend_presence_changed.is_connected(_on_presence):
		GameBus.friend_presence_changed.disconnect(_on_presence)
	if GameBus.blocked_list_synced.is_connected(_on_blocked):
		GameBus.blocked_list_synced.disconnect(_on_blocked)

## The rows shown: the last synced list, online first.
func rows() -> Array:
	return _rows.duplicate(true)

## Pure: the status line of one row — online, last seen (date and time in the active locale) or plain offline.
static func status_text(row: Dictionary) -> String:
	if bool(row.get("online", false)):
		return I18n.t("friends.online")
	var seen := float(row.get("last_seen", 0.0))
	if seen <= 0.0:
		return I18n.t("friends.offline")
	return I18n.t("friends.last_seen", [I18n.date_time(int(seen))])

## Pure: the chat line Whisper fills in for a friend.
static func whisper_prefill(handle: String) -> String:
	return "/msg %s " % handle

func whisper(handle: String) -> void:
	GameBus.chat_compose_requested.emit(whisper_prefill(handle))

## Phase 345 — the Blocked tab's rows.
func blocked_rows() -> Array:
	return _blocked.duplicate(true)

func show_tab(which: String) -> void:
	tab = which
	confirming = ""
	refresh()

## Block (a friend) or unblock (from the Blocked tab), by public handle.
func set_block(handle: String, on: bool) -> void:
	if _sl == null or _sl.friend_slice == null:
		return
	var r: Dictionary = _sl.friend_slice.social.set_block("player", handle, on)
	var why := str(r.get("reason", ""))
	if not bool(r.get("success", false)) and why != "forwarded" and why != "":
		_sl.push_toast(I18n.t(why))

func ask_remove(handle: String) -> void:
	confirming = handle
	refresh()

func cancel_remove() -> void:
	confirming = ""
	refresh()

## Confirmed: the unfriend intent goes to the host (the host's own body answers at once, a client waits for the
## resync). A refusal is toasted.
func confirm_remove() -> void:
	var handle := confirming
	confirming = ""
	if handle != "" and _sl != null and _sl.friend_slice != null:
		var r: Dictionary = _sl.friend_slice.remove("player", handle)
		var why := str(r.get("reason", ""))
		if not bool(r.get("success", false)) and why != "forwarded" and why != "":
			_sl.push_toast(I18n.t(why))
	refresh()

func refresh() -> void:
	if _list == null:
		return
	for child in _list.get_children():
		child.hide()   # stays parented until the frame frees it (a pressed button may be the one being replaced)
		child.queue_free()
	var shown: Array = _blocked if tab == "blocked" else _rows
	if shown.is_empty():
		var empty := Label.new()
		empty.name = "Empty"
		empty.text = I18n.t("friends.blocked_empty" if tab == "blocked" else "friends.empty")
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_list.add_child(empty)
		return
	for r in shown:
		_list.add_child(_blocked_row(r) if tab == "blocked" else _row(r))

func _blocked_row(r: Dictionary) -> Control:
	var handle := str(r["handle"])
	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 8)
	var name_lbl := Label.new()
	name_lbl.text = str(r["name"]) if str(r["name"]) != "" else handle
	name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hbox.add_child(name_lbl)
	hbox.add_child(_button("friends.unblock", set_block.bind(handle, false)))
	return hbox

func _row(r: Dictionary) -> Control:
	var handle := str(r["handle"])
	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 8)
	var name_lbl := Label.new()
	name_lbl.text = str(r["name"]) if str(r["name"]) != "" else handle
	name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hbox.add_child(name_lbl)
	if confirming == handle:
		var ask := Label.new()
		ask.text = I18n.t("friends.remove_confirm", [name_lbl.text])
		hbox.add_child(ask)
		hbox.add_child(_button("friends.remove_yes", confirm_remove))
		hbox.add_child(_button("friends.remove_no", cancel_remove))
		return hbox
	var status := Label.new()
	status.text = status_text(r)
	status.modulate = Color(0.6, 1.0, 0.6) if bool(r["online"]) else Color(0.75, 0.75, 0.75)
	hbox.add_child(status)
	if bool(r["online"]):
		hbox.add_child(_button("friends.whisper", whisper.bind(handle)))
	else:
		hbox.add_child(_button("friends.write_letter", whisper.bind(handle)))   # `/msg` to an offline friend is a letter
	hbox.add_child(_button("friends.block", set_block.bind(handle, true)))
	hbox.add_child(_button("friends.remove", ask_remove.bind(handle)))
	return hbox

func _button(key: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = I18n.t(key)
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(action)
	return b

func _on_synced(rows: Array) -> void:
	_rows = FriendSlice.sanitize_rows(rows)
	if confirming != "" and not _rows.any(func(x: Dictionary) -> bool: return str(x["handle"]) == confirming):
		confirming = ""
	refresh()

func _on_blocked(rows: Array) -> void:
	_blocked = preload("res://src/social/social_slice.gd").sanitize_rows(rows)
	refresh()

func _on_presence(friend_name: String, online: bool) -> void:
	if _sl == null or not bool(GameSettings.get_value("friend_toasts")):
		return
	_sl.push_toast(I18n.t("friends.came_online" if online else "friends.went_offline", [friend_name]))

func _on_visibility_changed() -> void:
	if is_visible_in_tree() and _sl != null and _sl.friend_slice != null:
		_sl.friend_slice.refresh_own()
