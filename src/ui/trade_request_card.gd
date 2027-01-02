extends RefCounted
## Phase 331 — the Accept / Decline card for a pending trade request: a HUD card, not a window, so the invited player's
## movement is untouched until they accept.

const UiPalette := preload("res://src/ui/ui_palette.gd")
var sl: Node
var _card: PanelContainer = null
var _label: Label = null
var _request_id: String = ""
var _answered_id: String = ""   # the request this player already answered (a client waits for the host sync)
var _closed_id: String = ""   # a trade the player closed: a sync still in flight must not reopen its window

func _init(ui: Node) -> void:
	sl = ui

## The Start button: ask the nearest other online player. On a client the host picks (`TradeSlice.NEAREST`) and
## answers a refusal with a system line. False on the host when nobody is there (the merchant path opens at once).
func request_nearest() -> bool:
	var tr: Node = sl.trade_slice
	if not tr.is_authoritative:
		tr.request_trade("player", tr.NEAREST)
		sl.push_toast(sl.I18n.t("trade.request.sent"))
		return true
	var other: String = tr.nearest_other()
	if other == "":
		return false
	var r: Dictionary = tr.request_trade("player", other)
	var ok: bool = bool(r.get("success", false))
	sl.push_toast(sl.I18n.t("trade.request.sent" if ok else str(r.get("reason", "trade.refused.busy"))))
	return true

## Show (or hide) the card for the request addressed to the local player.
func refresh() -> void:
	if sl.trade_slice == null or sl._ui == null:
		return
	# The asker's side: the target accepted, so the open trade needs its window (and its way out) here too.
	var open: Dictionary = sl.trade_slice.open_trade_for("player")
	if not open.is_empty() and str(open["id"]) != sl._active_trade_id and str(open["id"]) != _closed_id:
		sl._active_trade_id = str(open["id"])
		sl.open_window(sl.WINDOW_TRADE)
	var req: Dictionary = sl.trade_slice.request_for("player")
	_request_id = str(req.get("id", ""))
	if _card == null:
		_build()
	_card.visible = _request_id != "" and _request_id != _answered_id
	if _card.visible:
		var who: String = str(req["parties"][0])
		_label.add_theme_color_override("font_color", UiPalette.color("request_trade"))
		_label.text = sl.I18n.t("trade.request.text", [sl.PartyLabel.name_for((req.get("names", {}) as Dictionary).get(who) if req.get("names") is Dictionary else null, who, sl.party_name_of)])

func _build() -> void:
	_card = PanelContainer.new()
	_card.anchor_left = 0.5
	_card.anchor_right = 0.5
	_card.offset_left = -200.0
	_card.offset_right = 200.0
	_card.offset_top = 130.0
	var box := HBoxContainer.new()
	_label = Label.new()
	_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(_label)
	var yes := Button.new()
	sl._set_tr(yes, "text", "trade.request.accept")
	yes.pressed.connect(func() -> void: _answer(true))
	box.add_child(yes)
	var no := Button.new()
	sl._set_tr(no, "text", "trade.request.decline")
	no.pressed.connect(func() -> void: _answer(false))
	box.add_child(no)
	_card.add_child(box)
	_card.visible = false
	sl._ui.add_child(_card)

## Accept opens the trade window; decline closes the request. Both go through the trade slice.
func _answer(accept: bool) -> void:
	if _request_id == "":
		return
	var id := _request_id
	_answered_id = id   # one click: a second intent would only meet the busy refusal
	if accept:
		# The window opens from `refresh` once the host's sync shows the trade open (the host may refuse).
		var r: Dictionary = sl.trade_slice.accept(id, "player")
		var reason := str(r.get("reason", ""))
		if reason.begins_with("trade.refused."):
			sl.push_toast(sl.I18n.t(reason))
	else:
		sl.trade_slice.reject(id, "player")
	refresh()
	sl.refresh_trade()

## The window's Start button: a request to the nearest other player, else the merchant's fixed offer at once.
func start_pressed() -> void:
	var tr: Node = sl.trade_slice
	if tr == null or request_nearest():
		return
	sl._active_trade_id = tr.start_trade("player", "merchant")
	# The merchant proposes a fixed offer (10 hawk feathers, wants nothing) and accepts; the player completes with "Accept trade".
	tr.propose(sl._active_trade_id, "merchant", { "hawk_feather": 10 }, {})
	tr.accept(sl._active_trade_id, "merchant")
	sl.refresh_trade()

## Closing the trade window rejects the open player trade (and any pending merchant one), so no body stays held.
func window_closed() -> void:
	var tr: Node = sl.trade_slice
	if tr == null or sl._active_trade_id == "":
		return
	var t: Dictionary = tr.get_trade(sl._active_trade_id)
	if str(t.get("state", "")) == "pending":
		tr.reject(sl._active_trade_id, "player")
		_closed_id = sl._active_trade_id
	sl._active_trade_id = ""

func accept_pressed() -> void:
	if sl.trade_slice == null or sl._active_trade_id == "":
		return
	# Phase 382: the player's first offer clears the accepts, so the merchant agrees again. A player is asked for nothing here.
	var merchant: bool = "merchant" in sl.trade_slice.get_trade(sl._active_trade_id).get("parties", [])
	sl.trade_slice.propose(sl._active_trade_id, "player", {}, { "hawk_feather": 10 } if merchant else {})
	if merchant:
		sl.trade_slice.accept(sl._active_trade_id, "merchant")
	sl.trade_slice.accept(sl._active_trade_id, "player")
	sl.refresh_trade()
	sl.refresh_inventory()
