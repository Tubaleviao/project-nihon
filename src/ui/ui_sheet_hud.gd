extends RefCounted
## The HUD, the character sheet and drags: `_build_hud`/`_build_ui`/`_build_window`, the Character window (attributes, equipment, doll, titles, skill page), drop dialogs and the market content builder. Methods moved verbatim out of `ui_slice.gd` (Phase 154, renamed Phase 257). `sl` is the owning slice; each moved method keeps a forwarder there. Does not hold: the inventory, technology, crafting, trade, creation and pause windows (`ui_windows.gd`).

const WindowStyle := preload("res://src/ui/window_style.gd")
const UiIcons := preload("res://src/ui/ui_icons.gd")
const TitleRules := preload("res://src/character/title_rules.gd")
const GearTiers := preload("res://src/character/gear_tiers.gd")
const ChestPanel := preload("res://src/ui/chest_panel.gd")   # Phase 365

var sl: Node
var _sheet_title: OptionButton = null
var _sheet_title_ids: Array = []   # Phase 273 — the ids the title picker lists, after "none"
## Phase 222 — the friend code's Copy button (in the map window), the specialty (in the Attributes scroll, below
## the attributes) and the respawn / build-as row.
var friend_code_copy: Button = null
var sheet_specialty: VBoxContainer = null
var sheet_own_row: HBoxContainer = null
## Phase 222 — windows that open wholly on screen, at the size their refreshed content needs. The others
## only keep a margin on screen (`clamp_window_position`), so a window dragged half off stays there.
const FIT_ON_OPEN := ["attributes", "equipment", "map", "crafting", "station"]   # Phase 288: the crafting windows are tall

func place_on_open(key: String, p: Control) -> void:
	WindowStyle.fit(p, sl._viewport_size())   # Phase 328 — never bigger than the game window
	if key in FIT_ON_OPEN:
		p.reset_size()   # the size the refreshed content needs, not a stale one
		p.size = p.size.min(WindowStyle.max_size(sl._viewport_size()))
	# Phase 328 — every window opens wholly inside the viewport (Phase 222 let the others keep half off).
	p.position = sl.fit_window_position(p.position, p.size, sl._viewport_size())

## Phase 328 — the viewport changed: every open window is fitted to it again and kept on screen.
func refit_windows() -> void:
	for key in sl._panels:
		if sl._panels[key].visible:
			place_on_open(key, sl._panels[key])

## Phase 222 — the spawn notice (in the map window). A longer notice can make an open map taller: re-fit it.
func show_spawn_notice(message: String) -> void:
	if sl._spawn_notice_label == null:
		return
	sl._spawn_notice_label.text = message
	sl._spawn_notice_label.tooltip_text = message
	var map: Control = sl._panels.get("map", null)
	if map != null and map.visible:
		place_on_open("map", map)

func _init(slice: Node) -> void:
	sl = slice

func _build_hud() -> void:
	sl.hotbar = sl.HotbarScript.new()
	sl.hotbar.anchor_left = 0.5
	sl.hotbar.anchor_right = 0.5
	sl.hotbar.anchor_top = 1.0
	sl.hotbar.anchor_bottom = 1.0
	sl.hotbar.offset_left = -300.0
	sl.hotbar.offset_right = 300.0
	sl.hotbar.offset_top = -13.0
	sl.hotbar.offset_bottom = -12.0
	sl.hotbar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	sl.hotbar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	sl.hotbar.save_path = sl.layout_path.get_basename() + "_hotbar.json"
	sl.hotbar.icon_loader = func(item_id: String) -> Texture2D: return sl._load_item_icon(sl.item_icon_key(item_id))
	sl.hotbar.held_provider = func() -> Dictionary:
		return sl.inventory_slice.get_contents() if sl.inventory_slice != null else {}
	sl.hotbar.credit_provider = func() -> Dictionary:
		return sl.voxel_slice.loose_credit() if sl.voxel_slice != null else {}
	sl.hotbar.tier_provider = func() -> Dictionary:
		return sl.crafting_slice.get_skills() if sl.crafting_slice != null else {}
	sl.hotbar.weapon_provider = func() -> Array: return GearTiers.wielded_items(sl.character_slice, sl.inventory_slice)
	sl.hotbar.local_player_provider = local_player_id
	sl.hotbar.durability_provider = func(item_id: String) -> Array:   # Phase 310: [left, max], [] without a model
		if sl.inventory_slice == null or sl.inventory_slice.get_item_count(item_id) <= 0:
			return []
		var cur: float = sl.inventory_slice.get_active_durability(item_id)
		return [] if cur < 0.0 else [cur, sl.inventory_slice.get_max_durability(item_id)]
	sl.hotbar.build()
	sl.hotbar.slot_selected.connect(sl._on_hotbar_selected)
	sl.hotbar.drag_began.connect(sl._on_drag_began)
	sl.hotbar.notice.connect(sl._notify)
	sl._ui.add_child(sl.hotbar)

	sl._ui.add_child(preload("res://src/ui/xp_sign.gd").new())   # Phase 373: beside the hotbar

	# Under the health bar (top-left, see PlayerSlice._build_hud).
	sl.window_dock = sl.WindowDockScript.new()
	sl.window_dock.offset_left = 12.0
	sl.window_dock.offset_top = 48.0
	sl.window_dock.save_path = sl.layout_path.get_basename() + "_dock.json"
	sl.window_dock.build()
	sl.window_dock.window_toggled.connect(sl.toggle_window)
	sl._ui.add_child(sl.window_dock)

	sl._hud_notice = Label.new()
	sl._hud_notice.anchor_left = 0.5
	sl._hud_notice.anchor_right = 0.5
	sl._hud_notice.anchor_top = 1.0
	sl._hud_notice.anchor_bottom = 1.0
	sl._hud_notice.offset_left = -300.0
	sl._hud_notice.offset_right = 300.0
	sl._hud_notice.offset_top = -180.0
	sl._hud_notice.offset_bottom = -156.0
	sl._hud_notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sl._hud_notice.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sl._hud_notice.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	sl._hud_notice.add_theme_constant_override("outline_size", 5)
	sl._ui.add_child(sl._hud_notice)

	sl._toast_label = Label.new()
	sl._toast_label.anchor_left = 0.5
	sl._toast_label.anchor_right = 0.5
	sl._toast_label.offset_left = -300.0
	sl._toast_label.offset_right = 300.0
	sl._toast_label.offset_top = 60.0
	sl._toast_label.offset_bottom = 120.0
	sl._toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sl._toast_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sl._toast_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sl._toast_label.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
	sl._toast_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	sl._toast_label.add_theme_constant_override("outline_size", 5)
	sl._toast_label.text = sl._toast_shown
	sl._ui.add_child(sl._toast_label)

## One row per held repairable item: { id, can_repair, reason, station, materials }.
## Only durable items that have a fabric repair spec AND are currently held AND
## are not pristine are listed — a pristine item needs no repair, and stackable
## materials have no repair spec.
func repair_rows() -> Array:
	var rows: Array = []
	if sl.crafting_slice == null or sl.inventory_slice == null:
		return rows
	var ids: Array = sl.inventory_slice.get_contents().keys()
	ids.sort()
	for item_id in ids:
		var iid = str(item_id)
		var spec: Dictionary = sl.crafting_slice.get_repair_spec(iid)
		if spec.is_empty():
			continue
		var check: Dictionary = sl.crafting_slice.can_repair(iid, spec)
		# Skip items whose only blocker is being pristine — they need no repair.
		# Filter on can_repair's reason (which already reflects the condition)
		# rather than re-deriving "pristine" here.
		if str(check.get("reason", "")) == "already_pristine":
			continue
		rows.append({
			"id": iid,
			"can_repair": bool(check.get("success", false)),
			"reason": str(check.get("reason", "")),
			"station": str(spec.get("station", "")),
			"icon_key": sl.item_icon_key(iid),
			"materials": sl._fmt_entries(spec.get("materials", [])),
		})
	return rows

func refresh_character() -> void:
	if sl._character_grid == null:
		return
	sl._refresh_skills()
	sl._character_stats.text = sl.character_stats_text()
	_refresh_sheet()
	# An appearance change that left the worn set alone (a palette tweak, a LOD swap)
	# produces the same rows; rebuilding the whole grid for it is wasted work.
	var rows = sl.character_rows()
	var signature: int = rows.hash()
	if signature == sl._character_rows_signature and sl._character_grid.get_child_count() > 0:
		return
	sl._character_rows_signature = signature
	for holder in [sl._character_grid, sl._sheet_left, sl._sheet_right]:
		for c in holder.get_children():
			holder.remove_child(c)
			sl._retire(c)
	for row in rows:
		var slot = Button.new()
		slot.custom_minimum_size = sl.SLOT_SIZE
		slot.tooltip_text = str(row["tooltip"])
		slot.clip_text = true
		var tex: Texture2D = sl._load_item_icon(str(row["icon_key"])) if str(row["icon_key"]) != "" else null
		if tex != null:
			slot.icon = tex
			slot.expand_icon = true
			slot.text = str(row["slot"])
		else:
			slot.text = "%s\n%s" % [row["slot"], sl.item_glyph(str(row["item"])) if str(row["item"]) != "" else "—"]
		slot.gui_input.connect(sl._on_slot_gui_input.bind(str(row["item"]), row["actions"]))
		var slot_name := str(row["slot"])
		slot.set_drag_forwarding(sl._slot_drag.bind(str(row["item"]), slot),
				func(_at: Vector2, data: Variant) -> bool: return sl._m1.slot_accepts_drop(slot_name, data),
				func(_at: Vector2, data: Variant) -> void: sl.drop_on_slot(slot_name, data))
		match sl.CharacterSheet.column_of(str(row["slot"])):
			"left":
				sl._sheet_left.add_child(slot)
			"right":
				sl._sheet_right.add_child(slot)
			_:
				sl._character_grid.add_child(slot)

## Phase 179 — the attribute, derived-stat and skills panels, the name above the doll and the doll itself.
## Rebuilt only when the projection changed.
func _refresh_sheet() -> void:
	var rows: Array = sl.character_sheet_rows()
	var panel_rows := rows.filter(func(r): return str(r["section"]) != "slot")
	var signature: int = panel_rows.hash()
	sl._sheet_name.text = sl.own_display_name()
	# Phase 181 — the creation screen stays reachable from the sheet until a character exists (Phase 221: as the
	# host's synced state says).
	if sl._sheet_create_button != null:
		sl._sheet_create_button.visible = sl.creation_button_shown()
	_refresh_titles()
	_refresh_doll()
	if signature == sl._sheet_signature and sl._sheet_attributes.get_child_count() > 0:
		return
	sl._sheet_signature = signature
	for holder in [sl._sheet_attributes, sheet_specialty, sl._sheet_stats, sl._sheet_skills]:
		for c in holder.get_children():
			holder.remove_child(c)
			sl._retire(c)
	for row in panel_rows:
		match str(row["section"]):
			"attribute":
				var line := HBoxContainer.new()
				line.tooltip_text = str(row["tooltip"])
				var icon := TextureRect.new()
				icon.texture = UiIcons.load_icon(str(row["icon_key"]))
				icon.custom_minimum_size = Vector2(24, 24)
				icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
				icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
				line.add_child(icon)
				var label := Label.new()
				label.text = "%s %d" % [row["name"], int(row["value"])]
				label.custom_minimum_size = Vector2(130, 0)
				line.add_child(label)
				var bar := ProgressBar.new()
				bar.min_value = 0.0
				bar.max_value = 1.0
				bar.value = float(row["progress"])
				bar.show_percentage = false
				bar.custom_minimum_size = Vector2(120, 12)
				bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
				line.add_child(bar)
				sl._sheet_attributes.add_child(line)
			"specialty":
				var sline := HBoxContainer.new()
				var sicon := TextureRect.new()
				sicon.texture = UiIcons.load_icon(str(row["icon_key"]))
				sicon.custom_minimum_size = Vector2(24, 24)
				sicon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
				sicon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
				sline.add_child(sicon)
				var slabel := Label.new()
				slabel.text = str(row["name"])
				sline.add_child(slabel)
				sheet_specialty.add_child(sline)
			"stat":
				var name_label := Label.new()
				name_label.text = str(row["label"])
				name_label.add_theme_font_size_override("font_size", 12)
				sl._sheet_stats.add_child(name_label)
				var value_label := Label.new()
				value_label.text = str(row["text"])
				value_label.add_theme_font_size_override("font_size", 12)
				sl._sheet_stats.add_child(value_label)
			"skill":
				var b := Button.new()
				b.custom_minimum_size = Vector2(sl.SLOT_SIZE.x, 64.0)
				b.clip_text = true
				UiIcons.style_skill_button(b, str(row["id"]), str(row["tier"]))
				b.add_theme_font_size_override("font_size", 12)
				b.tooltip_text = str(row["tooltip"])
				b.pressed.connect(sl.open_window.bind(sl.WINDOW_SKILLS))
				sl._sheet_skills.add_child(b)

## Phase 273 — fill the title list from the own record: "none" first, then every unlocked title, the worn one picked.
func _refresh_titles() -> void:
	if _sheet_title == null or sl.title_wiring == null:
		return
	var rec: Dictionary = sl.title_wiring.own_record()
	var ids: Array = TitleRules.unlocked_ids(rec)
	var chosen: String = TitleRules.chosen_of(rec)
	if ids == _sheet_title_ids and _sheet_title.item_count == ids.size() + 1:
		_sheet_title.select(0 if chosen == "" else ids.find(chosen) + 1)
		return
	_sheet_title_ids = ids
	_sheet_title.clear()
	_sheet_title.add_item(sl.I18n.t("ui.title_none"))
	for id in ids:
		_sheet_title.add_item(sl.I18n.content("title", str(id)))
	_sheet_title.select(0 if chosen == "" else ids.find(chosen) + 1)

## Rebuild the doll's rig from the local avatar's appearance and worn set when either changed.
func _refresh_doll() -> void:
	var ch: Node = sl.character_slice
	if ch == null or sl._sheet_doll == null:
		return
	var iid := str(ch.get_player_character())
	if iid == "":
		return
	var appearance: Dictionary = ch.get_appearance(iid)
	var worn: Dictionary = ch.get_equipment_set(iid)
	var equipment := {}
	for slot in worn:
		equipment[slot] = { "item": str(worn[slot]), "state": "equipped" }
	appearance["equipment"] = equipment
	var signature := appearance.hash()
	if signature == sl._doll_signature and sl._sheet_doll.has_rig():
		return
	sl._doll_signature = signature
	var built: Dictionary = ch.build_avatar("sheet_doll", ch.deserialize_appearance(appearance))
	sl._sheet_doll.rebuild(built.get("root", null))

## Phase 179 — the sheet's whole projection, one row per thing it shows, each with a `section`: "slot" (every
## equipment slot), "attribute" (all six), "stat" (every derived stat) and "skill" (the top skills by tier).
## Values are the body's synced attribute table run through the fabric formula.
func character_sheet_rows() -> Array:
	var rows: Array = []
	for r in sl.character_rows():
		var row: Dictionary = (r as Dictionary).duplicate()
		row["section"] = "slot"
		rows.append(row)
	var attrs := _local_attributes()
	rows.append_array(sl.CharacterSheet.attribute_rows(attrs, _local_growth()))
	rows.append_array(sl.CharacterSheet.stat_rows(attrs))
	var view: Dictionary = sl.settlement_slice.view() if sl.settlement_slice != null else {}
	rows.append_array(sl.CharacterSheet.specialty_rows(str((view.get("mine", {}) as Dictionary).get("specialty", ""))))
	rows.append_array(sl.CharacterSheet.skill_rows(sl.skills_rows(sl.crafting_slice.get_skills() if sl.crafting_slice != null else {})))
	return rows

func _local_attributes() -> Dictionary:
	return sl.AttributeRules.sanitize(sl.player_slice.get("attributes")) if sl.player_slice != null and sl.player_slice.get("attributes") != null else sl.AttributeRules.defaults()

func _local_growth() -> Dictionary:
	return sl.AttributeRules.sanitize_growth(sl.player_slice.get("attribute_growth")) if sl.player_slice != null and sl.player_slice.get("attribute_growth") != null else sl.AttributeRules.empty_growth()

## Phase 179 — dropping a bag item on a slot equips it through the same path as the context menu.
## Phase 315 — a hotbar box drops there too (a tool in a box goes to the hand slot).
func slot_accepts_drop(slot: String, data: Variant) -> bool:
	return slot_receives(data) and sl.EquipmentRules.slot_of(str((data as Dictionary).get("id", "")), GameData.ITEMS) == slot

## True for a payload a slot is asked about at all: a bag item or a hotbar box that names something. The slot
## takes the drop so `drop_on_slot` can say why it refuses one that does not fit, instead of the drag just failing.
func slot_receives(data: Variant) -> bool:
	return data is Dictionary and ["item", "hotbar"].has(str((data as Dictionary).get("kind", ""))) \
			and str((data as Dictionary).get("id", "")) != ""

## Phase 315 — why `data` cannot be equipped in `slot`: the `equip.refused.<reason>` suffix, "" when it can.
func drop_refusal(slot: String, data: Variant) -> String:
	if not slot_receives(data):
		return "not_item"
	var id := str((data as Dictionary).get("id", ""))
	if id.begins_with("skill:"):
		return "not_item"
	var own: String = sl.EquipmentRules.slot_of(id, GameData.ITEMS)
	if own == "":
		return "not_equipment"
	if own != slot:
		return "wrong_slot"
	if sl.character_slice == null:
		return "no_character"
	if sl.inventory_slice == null or int(sl.inventory_slice.get_item_count(id)) <= 0:
		return "not_in_bag"
	return ""

## The localized name of a worn slot ("Main hand", "Cabeça"); the raw id for a slot the catalog lacks.
func slot_label(slot: String) -> String:
	var key := "ui.slot." + slot
	return sl.I18n.t(key) if sl.I18n.has_key(key) else slot

func drop_on_slot(slot: String, data: Variant) -> bool:
	var reason := drop_refusal(slot, data)
	if reason != "":
		var id := str((data as Dictionary).get("id", "")) if data is Dictionary else ""
		sl.push_toast(sl.I18n.t("equip.refused." + reason, [sl.I18n.content("item", id) if id != "" else "", slot_label(slot)]))
		return false
	var item := str((data as Dictionary)["id"])
	if sl.dispatch_item_action(item, "equip"):
		return true
	sl.push_toast(sl.I18n.t("equip.refused.apply_failed", [sl.I18n.content("item", item)]))
	return false

func slot_drag(_at: Vector2, item_id: String, source: Control) -> Variant:
	if item_id == "":
		return null
	var label := Label.new()
	label.text = sl.I18n.content("item", item_id)
	source.set_drag_preview(label)
	sl._drag_payload = {"kind": "equipped", "id": item_id}
	return sl._drag_payload

## Phase 214 — the Phase 179 character window, split in two. Attributes: the name, the six attributes,
## derived stats and skills. Equipment (below): the paper doll and the equipment slots. `refresh_character` fills
## both through the same member fields.
## Phase 222 — it fits its frame: the friend code and spawn notice moved to the map window; the name, the
## respawn / build-as row and the attributes stay in view, and the specialty, derived stats and skills scroll.
func build_attributes_content() -> Control:
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	sl._sheet_name = Label.new()
	sl._sheet_name.add_theme_font_size_override("font_size", 16)
	sl._sheet_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(sl._sheet_name)
	# Phase 273 — the title shown under the name: none, or any unlocked one.
	_sheet_title = OptionButton.new()
	_sheet_title.tooltip_text = sl.I18n.t("ui.title_tooltip")
	_sheet_title.item_selected.connect(on_title_picked)
	vbox.add_child(_sheet_title)
	sl._sheet_create_button = Button.new()
	sl._set_tr(sl._sheet_create_button, "text", "creation.open")
	sl._sheet_create_button.pressed.connect(func() -> void: sl.show_creation({}, true))
	vbox.add_child(sl._sheet_create_button)
	# Phase 205 — who owns what the player builds next (respawn moved to the Game options, Phase 374). Each is
	# the matching chat command, so the host applies its own rules (cooldown, clan membership) either way.
	sheet_own_row = HBoxContainer.new()
	sheet_own_row.alignment = BoxContainer.ALIGNMENT_CENTER
	for entry: Array in [["structure.build_private", "/buildas private"], ["structure.build_clan", "/buildas clan"]]:
		var b := Button.new()
		sl._set_tr(b, "text", str(entry[0]))
		b.focus_mode = Control.FOCUS_NONE
		var line := str(entry[1])
		b.pressed.connect(func() -> void: GameBus.chat_intent.emit(line, ""))
		sheet_own_row.add_child(b)
	vbox.add_child(sheet_own_row)
	sl._character_stats = Label.new()
	sl._character_stats.add_theme_font_size_override("font_size", 15)
	vbox.add_child(sl._character_stats)
	sl._sheet_attributes = VBoxContainer.new()
	vbox.add_child(sl._sheet_attributes)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.custom_minimum_size = Vector2(0, ATTRIBUTES_SCROLL_HEIGHT)
	var rest := VBoxContainer.new()
	rest.add_theme_constant_override("separation", 6)
	rest.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(rest)
	sheet_specialty = VBoxContainer.new()
	rest.add_child(sheet_specialty)
	sl._sheet_stats = GridContainer.new()
	sl._sheet_stats.columns = 2
	sl._sheet_stats.add_theme_constant_override("h_separation", 14)
	rest.add_child(sl._sheet_stats)
	sl._sheet_skills = HBoxContainer.new()
	rest.add_child(sl._sheet_skills)
	vbox.add_child(scroll)
	return vbox

## Phase 222 — the scroll's height: the window stays inside the 648 px minimum viewport.
const ATTRIBUTES_SCROLL_HEIGHT := 200.0

func build_equipment_content() -> Control:
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	var body := HBoxContainer.new()
	body.alignment = BoxContainer.ALIGNMENT_CENTER
	sl._sheet_left = VBoxContainer.new()
	sl._sheet_right = VBoxContainer.new()
	sl._sheet_doll = sl.CharacterSheet.Doll.new()
	body.add_child(sl._sheet_left)
	body.add_child(sl._sheet_doll)
	body.add_child(sl._sheet_right)
	vbox.add_child(body)
	sl._character_grid = GridContainer.new()
	sl._character_grid.columns = sl.INVENTORY_COLUMNS
	vbox.add_child(sl._character_grid)
	var barber: Button = Button.new()   # Phase 236 — the Barber window, from the Character window
	barber.name = "BarberButton"
	barber.text = sl.I18n.t("ui.barber_open")
	barber.pressed.connect(func() -> void: sl.open_window(sl.WINDOW_BARBER))
	vbox.add_child(barber)
	return vbox

func _build_ui() -> void:
	sl._ui = CanvasLayer.new()
	sl._ui.name = "Windows"
	sl._ui.layer = 30
	sl.add_child(sl._ui)
	# Built first so every window draws above the HUD.
	sl._build_hud()

	sl._panels[sl.WINDOW_INVENTORY] = sl._build_window(sl.WINDOW_INVENTORY, "win.inventory", sl._build_inventory_content(), Vector2(24, 24))
	sl._panels[sl.WINDOW_TECHNOLOGY] = sl._build_window(sl.WINDOW_TECHNOLOGY, "win.technology", sl._build_technology_content(), Vector2(470, 24))
	sl._panels[sl.WINDOW_CRAFTING] = sl._build_window(sl.WINDOW_CRAFTING, "win.crafting", sl._build_crafting_content(), Vector2(24, 360))
	sl._panels[sl.WINDOW_TRADE] = sl._build_window(sl.WINDOW_TRADE, "win.trade", sl._build_trade_content(), Vector2(470, 360))
	sl._panels[sl.WINDOW_MARKET] = sl._build_window(sl.WINDOW_MARKET, "win.market", sl._build_market_content(), Vector2(24, 700))
	sl._panels[sl.WINDOW_PROPOSALS] = sl._build_window(sl.WINDOW_PROPOSALS, "win.proposals", sl._build_proposals_content(), Vector2(470, 700))
	sl._panels[sl.WINDOW_CONTROLS] = sl._build_window(sl.WINDOW_CONTROLS, "win.controls", sl._build_controls_content(), Vector2(916, 24))

	sl._panels[sl.WINDOW_ATTRIBUTES] = sl._build_window(sl.WINDOW_ATTRIBUTES, "win.attributes", build_attributes_content(), Vector2(916, 360))
	sl._panels[sl.WINDOW_EQUIPMENT] = sl._build_window(sl.WINDOW_EQUIPMENT, "win.equipment", build_equipment_content(), Vector2(560, 360))
	sl._panels[sl.WINDOW_SKILLS] = sl._build_window(sl.WINDOW_SKILLS, "win.skills", sl._build_skills_content(), Vector2(916, 700))
	sl._panels[sl.WINDOW_SETTLEMENT] = sl._build_window(sl.WINDOW_SETTLEMENT, "win.settlement", sl._m2._build_settlement_content(), Vector2(916, 80))
	sl._panels[sl.WINDOW_CLAN] = sl._build_window(sl.WINDOW_CLAN, "win.clan", sl._m2._build_clan_content(), Vector2(700, 80))
	sl._panels[sl.WINDOW_CHEST] = sl._build_window(sl.WINDOW_CHEST, "win.chest", sl._m2._build_chest_content(), Vector2(470, 200))
	sl.station_window = sl.CraftWindowScript.new()   # Phase 269 — the same card grid, for the open station's recipes
	sl.station_window.setup(sl, "")
	sl._panels[sl.WINDOW_STATION] = sl._build_window(sl.WINDOW_STATION, "win.station", sl.station_window, Vector2(470, 360),
		func() -> Array: return [sl._m2.station_name(sl.station_type)])   # Phase 269
	sl._m2.writing_window = preload("res://src/ui/writing_window.gd").new()   # Phase 332
	sl._m2.writing_window.setup(sl)
	sl._panels[sl.WINDOW_WRITING] = sl._build_window(sl.WINDOW_WRITING, "win.writing", sl._m2.writing_window, Vector2(470, 360))
	sl._m2.friends_window = preload("res://src/ui/friends_window.gd").new()   # Phase 336
	sl._m2.friends_window.setup(sl)
	sl._m2.barber_window = preload("res://src/ui/barber_window.gd").new()   # Phase 236
	sl._m2.barber_window.setup(sl)
	sl._panels[sl.WINDOW_BARBER] = sl._build_window(sl.WINDOW_BARBER, "win.barber", sl._m2.barber_window, Vector2(470, 360))
	sl._panels[sl.WINDOW_FRIENDS] = sl._build_window(sl.WINDOW_FRIENDS, "win.friends", sl._m2.friends_window, Vector2(700, 80))
	sl._panels[sl.WINDOW_GESTURES] = sl._build_window(sl.WINDOW_GESTURES, "win.gestures", sl._build_gesture_content(), Vector2(600, 200),
		func() -> Array: return [sl.GesturePanelScript.key_label()])
	sl._panels[sl.WINDOW_MAP] = sl._build_window(sl.WINDOW_MAP, "win.map", sl._build_map_content(), Vector2(200, 80))
	sl._panels[sl.WINDOW_ADMIN] = sl._build_window(sl.WINDOW_ADMIN, "win.admin", sl._m2._build_admin_content(), Vector2(600, 80))

	sl.item_details = preload("res://src/ui/item_details_panel.gd").new()
	sl.item_details.setup(sl)
	sl._ui.add_child(sl.item_details)
	sl._load_layout()
	sl._apply_layout()
	# The panels have no real size until their first layout pass: re-fit once it has run.
	sl._apply_layout.call_deferred()
	# A viewport resize (window drag, fullscreen toggle) re-fits too.
	if sl.is_inside_tree() and not sl.get_viewport().size_changed.is_connected(sl._apply_layout):
		sl.get_viewport().size_changed.connect(sl._apply_layout)
	if sl.is_inside_tree() and not sl.get_viewport().size_changed.is_connected(refit_windows):
		sl.get_viewport().size_changed.connect(refit_windows)   # Phase 328

## ONE handler for every window's title bar: press grabs, motion moves, release
## stores the position.
func on_title_gui_input(event: InputEvent, key: String) -> void:
	var panel: Control = sl._panels.get(key, null)
	if panel == null:
		return
	if event is InputEventMouseButton and event.pressed: sl.focus_window(key)   # Phase 317
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			sl._drag_key = key
			sl._drag_moved = false
			sl._drag_grab = panel.get_global_mouse_position() - panel.position
		elif sl._drag_key == key:
			sl._drag_key = ""
			if sl._drag_moved:
				sl._layout[key] = panel.position
				sl._save_layout()
	elif event is InputEventMouseMotion and sl._drag_key == key:
		if not (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
			sl._drag_key = ""
			return
		sl._drag_moved = true
		panel.position = sl.clamp_window_position(
			panel.get_global_mouse_position() - sl._drag_grab, panel.size, sl._viewport_size())

## `title` is a catalog key.
func _build_window(key: String, title: String, content: Control, position: Vector2, title_args: Callable = Callable()) -> PanelContainer:
	var panel = PanelContainer.new()
	panel.position = position
	panel.custom_minimum_size = Vector2(420, 300)
	panel.visible = false
	panel.add_theme_stylebox_override("panel", WindowStyle.opaque_style())   # Phase 328 — every window is opaque
	sl._ui.add_child(panel)

	var margin = MarginContainer.new()
	margin.add_theme_constant_override("margin_left", WindowStyle.PAD)
	margin.add_theme_constant_override("margin_right", WindowStyle.PAD)
	margin.add_theme_constant_override("margin_top", WindowStyle.PAD)
	margin.add_theme_constant_override("margin_bottom", WindowStyle.PAD)
	panel.add_child(margin)

	var vbox = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", WindowStyle.SEPARATION)
	margin.add_child(vbox)

	var bar = HBoxContainer.new()
	bar.mouse_filter = Control.MOUSE_FILTER_STOP
	bar.mouse_default_cursor_shape = Control.CURSOR_MOVE
	bar.gui_input.connect(on_title_gui_input.bind(key))
	vbox.add_child(bar)
	panel.set_meta("title_bar", bar)   # Phase 317 — the focus highlight lands on it
	panel.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and ev.pressed: sl.focus_window(key))   # a click inside the window focuses it

	var title_label = Label.new()
	sl._set_tr(title_label, "text", title, title_args)
	title_label.add_theme_font_size_override("font_size", 22)
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(title_label)

	var close = Button.new()
	close.text = "✕"
	close.pressed.connect(sl._on_close_pressed.bind(key))
	bar.add_child(close)

	# The body fills the window: a ScrollContainer inside it has no minimum height, so a body that
	# only takes its minimum size leaves the crafting and technology lists 0 px tall.
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	# Phase 328 — the body scrolls when it is taller than the window may be (`WindowStyle.fit`).
	var body_scroll := ScrollContainer.new()
	body_scroll.name = "BodyScroll"
	body_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	body_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	vbox.add_child(body_scroll)
	body_scroll.add_child(content)
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.set_meta("body_scroll", body_scroll)
	return panel

func _build_market_content() -> Control:
	var vbox = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	var list_lbl = Label.new()
	sl._set_tr(list_lbl, "text", "market.list_prompt")
	vbox.add_child(list_lbl)
	var list_row = HBoxContainer.new()
	list_row.add_theme_constant_override("separation", 6)
	sl._market_item_select = OptionButton.new()
	sl._market_item_select.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_row.add_child(sl._market_item_select)
	sl._market_qty = LineEdit.new()
	sl._market_qty.text = "1"
	sl._market_qty.custom_minimum_size = Vector2(40, 0)
	list_row.add_child(sl._market_qty)
	sl._market_price = LineEdit.new()
	sl._market_price.text = "1.0"
	sl._market_price.custom_minimum_size = Vector2(50, 0)
	list_row.add_child(sl._market_price)
	var list_btn = Button.new()
	sl._set_tr(list_btn, "text", "market.list")
	list_btn.pressed.connect(sl._on_market_list_pressed)
	list_row.add_child(list_btn)
	vbox.add_child(list_row)
	sl._market_feedback = Label.new()
	sl._market_feedback.add_theme_font_size_override("font_size", 13)
	vbox.add_child(sl._market_feedback)
	var browse_lbl = Label.new()
	sl._set_tr(browse_lbl, "text", "market.browse")
	vbox.add_child(browse_lbl)
	var scroll = ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sl._market_box = VBoxContainer.new()
	sl._market_box.add_theme_constant_override("separation", 4)
	sl._market_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(sl._market_box)
	vbox.add_child(scroll)
	return vbox

## A drag that ended in the world. An inventory item lands on the ground: a single item, or the whole
## stack with `whole_stack` (Shift), goes at once; a stack above one opens the drop dialog (Phase 264), which
## returns "dialog" and drops what it confirms. A hotbar box is simply emptied. Returns what happened, for tests.
func finish_world_drop(payload: Dictionary, whole_stack: bool) -> String:
	match str(payload.get("kind", "")):
		"hotbar":
			sl.hotbar.clear_slot(int(payload.get("from", -1)))
			return "cleared"
		"item":
			var id := str(payload.get("id", ""))
			var qty := int(payload.get("quantity", 1))
			if whole_stack or qty <= 1:
				return request_drop(id, maxi(qty, 1))
			return open_drop_dialog(id, qty)
	return ""

## Phase 264 — ask how many of `qty` to drop. Refused like a drop when drops are off or nothing is held.
func open_drop_dialog(item_id: String, qty: int) -> String:
	var refused := _drop_refusal(item_id, 1)
	if refused != "":
		return refused
	_quantity_dialog().open(item_id, qty, sl._load_item_icon(sl.item_icon_key(item_id)), "drop")
	return "dialog"

## The one quantity dialog (Phase 264), shared by the ground drop and the chest (Phase 365): what it confirms goes
## where its `purpose` says.
func _quantity_dialog() -> Control:
	if sl.drop_dialog == null:
		sl.drop_dialog = sl.DropQuantityDialog.new()
		sl.drop_dialog.confirmed.connect(_on_quantity_confirmed)
		(sl._ui if sl._ui != null else sl).add_child(sl.drop_dialog)
	return sl.drop_dialog

func _on_quantity_confirmed(id: String, q: int) -> void:
	var purpose := str(sl.drop_dialog.purpose)
	if purpose == "put" or purpose == "take":
		GameBus.chest_intent.emit(purpose, { "item": id, "qty": q }, "")
	else:
		request_drop(id, q)

# ---------------------------------------------------------------------------
# Phase 365 — the chest window and the inventory side by side: drag and drop moves items, no typing
# ---------------------------------------------------------------------------

## Whether the open chest window can take `data` (an inventory slot): only while a chest that holds items is open.
func chest_accepts_drop(data: Variant) -> bool:
	return data is Dictionary and str(data.get("kind", "")) == "item" and str(data.get("id", "")) != "" \
		and sl.is_window_open(sl.WINDOW_CHEST) and _chest_holds_items()

## Whether the inventory window can take `data`: a chest slot, while the chest window is open.
func inventory_accepts_drop(data: Variant) -> bool:
	return data is Dictionary and str(data.get("kind", "")) == ChestPanel.DRAG_KIND and str(data.get("id", "")) != "" \
		and sl.is_window_open(sl.WINDOW_CHEST)

func drop_on_chest(data: Variant) -> void:
	if chest_accepts_drop(data):
		chest_transfer("put", str(data["id"]), int(data.get("quantity", 1)), Input.is_key_pressed(KEY_SHIFT))

func drop_on_inventory(data: Variant) -> void:
	if inventory_accepts_drop(data):
		chest_transfer("take", str(data["id"]), int(data.get("quantity", 1)), Input.is_key_pressed(KEY_SHIFT))

## Move `qty` of `item_id` into ("put") or out of ("take") the open chest: one item or the whole stack (Shift) at
## once, a bigger stack through the quantity dialog, as a ground drop. The host checks and clamps every move
## (`ChestSlice`). Returns "sent" or "dialog", for tests.
func chest_transfer(action: String, item_id: String, qty: int, whole_stack: bool) -> String:
	if whole_stack or qty <= 1:
		GameBus.chest_intent.emit(action, { "item": item_id, "qty": maxi(qty, 1) }, "")
		return "sent"
	_quantity_dialog().open(item_id, qty, sl._load_item_icon(sl.item_icon_key(item_id)), action)
	return "dialog"

## Shift+click on an inventory stack while a chest is open: the whole stack goes in at once, no quantity dialog.
## Returns "sent", or "" when no chest that holds items is open (the click does what it did before).
func quick_put(item_id: String, qty: int) -> String:
	if item_id == "" or qty <= 0 or not chest_accepts_drop({ "kind": "item", "id": item_id, "quantity": qty }):
		return ""
	return chest_transfer("put", item_id, qty, true)

func _chest_holds_items() -> bool:
	if sl.chest_panel == null:
		return false
	return ChestPanel.ChestRules.holds_items(str(sl.chest_panel.view().get("type", "")))

## Ask for `quantity` of `item_id` to be dropped in front of the player. Returns "dropped",
## or the reason it was refused. The host clamps it to what the bag holds again (`InventorySlice`).
func request_drop(item_id: String, quantity: int) -> String:
	var refused := _drop_refusal(item_id, quantity)
	if refused != "":
		return refused
	var where := Vector3.ZERO
	if sl.player_slice != null and sl.player_slice.has_method("drop_point"):
		where = sl.player_slice.drop_point()
	GameBus.item_drop_requested.emit(item_id, mini(quantity, int(sl.inventory_slice.get_item_count(item_id))), where)
	return "dropped"

func _drop_refusal(item_id: String, quantity: int) -> String:
	if not sl.drops_enabled:
		sl._notify(sl.I18n.t("ui.drop_blocked"))
		return "client"
	if sl.inventory_slice == null or quantity <= 0 or int(sl.inventory_slice.get_item_count(item_id)) <= 0:
		return "none"
	return ""

## Phase 273 — a title unlocked for this machine's player (a remote player's, on a listen host, is not ours).
func on_title_unlocked(player_id: String, title: String) -> void:
	if player_id != "" and (sl.crafting_slice == null or player_id != str(sl.crafting_slice.local_player_id())):
		return
	sl.push_toast(sl.I18n.t("ui.title_unlocked_toast", [sl.I18n.content("title", title)]))
	if _sheet_title != null:
		sl._sheet_signature = 0   # the character window lists it on its next refresh

func on_title_picked(index: int) -> void:
	if index < 0 or index > _sheet_title_ids.size():
		return
	GameBus.title_choose_intent.emit("" if index == 0 else str(_sheet_title_ids[index - 1]), "")

## This machine's player id ("" when no technology slice knows it), for widgets that filter per-player signals.
func local_player_id() -> String:
	if sl.technology_slice != null and sl.technology_slice.has_method("local_player_id"):
		return str(sl.technology_slice.local_player_id())
	return ""

## Phase 229 — the skill page's gear providers: the local player's wielded items (worn-out ones as empty hands)
## and its id, so another player's gear change does not rebuild the page.
func wire_skill_page(page: Node) -> void:
	page.weapon_provider = func() -> Array: return GearTiers.wielded_items(sl.character_slice, sl.inventory_slice)
	page.local_player_provider = local_player_id
