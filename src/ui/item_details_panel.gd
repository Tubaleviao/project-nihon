extends PopupPanel
## Phase 310 — right click on an inventory item: its details with the actions (repair, equip, read…) under them.
## Name, icon, category and traits (Phase 296), damage, what it can do, durability as a number and a bar, weight and
## stack count. A popup: Esc or a click outside closes it. Every label is a catalog key.

const I18n := preload("res://src/core/i18n.gd")
const ItemTooltip := preload("res://src/ui/item_tooltip.gd")
const EquipmentRules := preload("res://src/character/equipment_rules.gd")
const HotbarScript := preload("res://src/ui/hotbar.gd")

var sl: Node = null
var item_id: String = ""
var actions: Array = []
var _box: VBoxContainer = null
## What the last `open_for` drew, for the tests: { name, text, bar_share, action_labels }.
var shown: Dictionary = {}

func setup(slice: Node) -> void:
	sl = slice
	name = "ItemDetails"
	window_input.connect(_on_window_input)
	_box = VBoxContainer.new()
	_box.custom_minimum_size = Vector2(260, 0)
	add_child(_box)

## The damage line of an item ("Damage: Slashing 12"), "" for an item that does no damage.
static func damage_line(id: String) -> String:
	var parts: Array = []
	var dmg: Dictionary = EquipmentRules.combat_damage(id)
	var keys: Array = dmg.keys()
	keys.sort()
	for k in keys:
		if float(dmg[k]) > 0.0:
			parts.append("%s %s" % [I18n.content("damage", str(k)), I18n.number(float(dmg[k]), 1)])
	return I18n.t("ui.detail_damage", [", ".join(parts)]) if not parts.is_empty() else ""

func open_for(id: String, item_actions: Array, at: Vector2i) -> void:
	item_id = id
	actions = item_actions
	_rebuild()
	position = at
	popup()

func close() -> void:
	hide()

## Esc closes the popup (the Window's own click-outside closing is native to PopupPanel).
func _on_window_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		close()
		set_input_as_handled()

func _rebuild() -> void:
	for c in _box.get_children():
		_box.remove_child(c)
		c.free()
	var inv = sl.inventory_slice
	var qty: int = int(sl.bag_contents().get(item_id, 0))
	var head := HBoxContainer.new()
	var tex: Texture2D = sl._load_item_icon(sl.item_icon_key(item_id))
	if tex != null:
		var icon := TextureRect.new()
		icon.texture = tex
		icon.custom_minimum_size = Vector2(40, 40)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		head.add_child(icon)
	var title := Label.new()
	title.text = I18n.content("item", item_id)
	title.add_theme_font_size_override("font_size", 18)
	head.add_child(title)
	_box.add_child(head)
	var lines: Array = []
	var eq := ItemTooltip.equipment_lines(item_id).strip_edges()
	if eq != "":
		lines.append(eq)
	var dl := damage_line(item_id)
	if dl != "":
		lines.append(dl)
	var desc: String = sl.item_description(item_id)
	if desc != "":
		lines.append(desc)
	var share := -1.0
	if inv != null:
		var cur: float = inv.get_active_durability(item_id)
		var max_d: float = inv.get_max_durability(item_id)
		share = HotbarScript.durability_share(cur, max_d) if inv.get_item_count(item_id) > 0 else -1.0
		if share >= 0.0:
			lines.append(I18n.t("ui.detail_durability", [I18n.number(cur, 0), I18n.number(max_d, 0)]))
		if inv.has_method("item_weight"):
			lines.append(I18n.t("ui.detail_weight", [I18n.number(inv.item_weight(item_id), 2)]))
	lines.append(I18n.t("ui.detail_quantity", [I18n.number(float(qty), 0)]))
	var body := Label.new()
	body.text = "\n".join(lines)
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.custom_minimum_size = Vector2(250, 0)
	_box.add_child(body)
	if share >= 0.0:
		var bar := ProgressBar.new()
		bar.max_value = 1.0
		bar.value = share
		bar.show_percentage = false
		bar.custom_minimum_size = Vector2(250, 8)
		bar.modulate = HotbarScript.durability_color(share)
		bar.name = "DurabilityBar"
		_box.add_child(bar)
	_box.add_child(HSeparator.new())
	var labels: Array = []
	for a in actions:
		var btn := Button.new()
		btn.text = str(a["label"])
		btn.pressed.connect(_on_action.bind(str(a["action"])))
		_box.add_child(btn)
		labels.append(btn.text)
	shown = {"name": title.text, "text": body.text, "bar_share": share, "action_labels": labels}

func _on_action(action: String) -> void:
	hide()
	sl.dispatch_item_action(item_id, action)
