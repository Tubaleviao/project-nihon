extends VBoxContainer
## Chest window (Phase 208) — what the open chest holds, put and take, and (for an owner) who may open it:
## the owner, their clan or everyone. A door shows only its access mode. Presentation only: every button emits
## a `GameBus.chest_intent` and the host decides. All text goes through `I18n`. `source` returns the view the
## host last sent (`ChestWiring.view`).
## Phase 365 — items move by drag and drop, no typing: the chest's stacks are slots (icon and count); a slot dragged
## onto the inventory (opened beside this window) takes it out, an inventory slot dropped here puts it in. A stack of
## more than one asks how many in the quantity dialog (Shift moves the whole stack), as dropping on the ground does.

const InputLabels := preload("res://src/ui/input_labels.gd")
const I18n := preload("res://src/core/i18n.gd")
const ChestRules := preload("res://src/world/chest_rules.gd")
const REFRESH_SEC := 0.5

## `() -> Dictionary`: what this player has open ({} for nothing).
var source: Callable = Callable()

var _status: Label = null
var _items: Label = null
var _feedback: Label = null
## Phase 365 — one slot per stack the chest holds.
var _grid: GridContainer = null
## `(item_id) -> Texture2D` (UiSlice's icon loader) and `(data) -> bool` / `(data) -> void` for an inventory slot
## dropped here (`UiSheetHud.chest_accepts_drop` / `drop_on_chest`). Unset, the slots show a glyph and accept nothing.
var icon_for: Callable = Callable()
var accepts_drop: Callable = Callable()
var on_drop: Callable = Callable()
## The items the grid was last built from, so a refresh with no change keeps the slots (and a drag in progress).
var _shown_items: Dictionary = {}
const SLOT_SIZE := Vector2(64, 64)
const COLUMNS := 5
## The payload kind of a chest slot being dragged.
const DRAG_KIND := "chest_item"
var _mode_row: HBoxContainer = null
var _item_row: VBoxContainer = null
var _controls: Array = []   # [Control, i18n key]
var _elapsed: float = 0.0

func _init() -> void:
	add_theme_constant_override("separation", 6)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_status)
	_mode_row = HBoxContainer.new()
	add_child(_mode_row)
	for mode: Variant in ChestRules.modes():
		var b := Button.new()
		b.pressed.connect(func() -> void: GameBus.chest_intent.emit("mode", { "mode": str(mode) }, ""))
		_mode_row.add_child(b)
		_controls.append([b, "chest.mode." + str(mode)])
	_item_row = VBoxContainer.new()
	add_child(_item_row)
	_items = Label.new()
	_items.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_item_row.add_child(_items)
	_grid = GridContainer.new()
	_grid.columns = COLUMNS
	_grid.custom_minimum_size = Vector2(COLUMNS * (SLOT_SIZE.x + 4), SLOT_SIZE.y)
	_item_row.add_child(_grid)
	set_drag_forwarding(Callable(), _can_drop, _drop)
	var close := Button.new()
	close.pressed.connect(func() -> void: GameBus.chest_intent.emit("close", {}, ""))
	add_child(close)
	_controls.append([close, "chest.close"])
	_feedback = Label.new()
	_feedback.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_feedback)

func _ready() -> void:
	GameBus.chest_resolved.connect(_on_resolved)
	visibility_changed.connect(refresh)
	refresh()

func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_elapsed += delta
	if _elapsed >= REFRESH_SEC:
		_elapsed = 0.0
		refresh()

## Phase 365 — the drop target (the panel and every slot): an inventory slot dropped anywhere on the window.
func _can_drop(_at: Vector2, data: Variant) -> bool:
	return accepts_drop.is_valid() and bool(accepts_drop.call(data))

func _drop(_at: Vector2, data: Variant) -> void:
	if on_drop.is_valid():
		on_drop.call(data)

## The drag source of a chest slot: the stack's id and count, kind `chest_item` (only the inventory takes it).
func _slot_drag(_at: Vector2, item_id: String, qty: int, source: Control) -> Variant:
	var label := Label.new()
	label.text = I18n.t("chest.item_entry", [I18n.content("item", item_id), qty])
	source.set_drag_preview(label)
	return drag_payload(item_id, qty)

static func drag_payload(item_id: String, qty: int) -> Dictionary:
	return { "kind": DRAG_KIND, "id": item_id, "quantity": qty }

## The slots for `items` (item -> count), sorted by id; rebuilt only when the contents changed.
func _fill_grid(items: Dictionary) -> void:
	if items == _shown_items and _grid.get_child_count() == items.size():
		return
	_shown_items = items.duplicate()
	for c in _grid.get_children():
		_grid.remove_child(c)
		c.queue_free()
	var keys: Array = items.keys()
	keys.sort()
	for k: Variant in keys:
		_grid.add_child(_make_slot(str(k), int(items[k])))

func _make_slot(item_id: String, qty: int) -> Button:
	var slot := Button.new()
	slot.name = "Slot_%s" % item_id
	slot.custom_minimum_size = SLOT_SIZE
	slot.clip_text = true
	slot.tooltip_text = I18n.t("chest.item_entry", [I18n.content("item", item_id), qty])
	var tex: Variant = icon_for.call(item_id) if icon_for.is_valid() else null
	if tex is Texture2D:
		slot.icon = tex
		slot.expand_icon = true
		slot.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		slot.vertical_icon_alignment = VERTICAL_ALIGNMENT_TOP
		slot.text = "×%d" % qty
	else:
		slot.text = "%s\n×%d" % [I18n.content("item", item_id), qty]
	slot.set_drag_forwarding(_slot_drag.bind(item_id, qty, slot), _can_drop, _drop)
	return slot

## The slot of `item_id` (null when the chest holds none); the suite drags from it.
func slot_of(item_id: String) -> Button:
	return _grid.get_node_or_null("Slot_%s" % item_id) as Button

## The host resolves every player's intents on this bus; it only re-renders here (the actor's result line
## comes as a system message).
func _on_resolved(_player_id: String, _action: String, _ok: bool, _reason: String) -> void:
	refresh()

func view() -> Dictionary:
	var v: Variant = source.call() if source.is_valid() else {}
	return v if v is Dictionary else {}

## Re-render from the last view (also re-applies the active language).
func refresh() -> void:
	for pair: Array in _controls:
		var c: Control = pair[0]
		if c is Button:
			(c as Button).text = I18n.t(str(pair[1]))
	var v := view()
	if v.is_empty():
		_status.text = I18n.t("chest.none", [InputLabels.action_keys(InputLabels.INTERACT)])
		_mode_row.visible = false
		_item_row.visible = false
		return
	var what := I18n.t("chest.kind.%s" % str(v.get("type", "")))
	_status.text = I18n.t("chest.status", [what, I18n.t("chest.mode." + str(v.get("mode", ""))), int(v.get("hp", 0)), int(v.get("max_hp", 0))])
	_mode_row.visible = bool(v.get("owner", false))
	_item_row.visible = ChestRules.holds_items(str(v.get("type", "")))
	var items: Dictionary = v.get("items", {})
	_fill_grid(items)
	_items.text = I18n.t("chest.items", [int(v.get("used", 0)), int(v.get("capacity", 0))])
	if items.is_empty():
		_items.text += " " + I18n.t("chest.empty")
