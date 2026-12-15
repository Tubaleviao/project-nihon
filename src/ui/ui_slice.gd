extends Node
## UI slice — window system exposing inventory, technology, crafting, trade,
## market, and proposals. Each window is a PanelContainer on a shared CanvasLayer,
## toggled with Alt + a letter (`WindowShortcuts.TABLE`) or ? (controls)
## and closed with ESC or the window's ✕ button. Every window drags by its title
## bar and reopens where it was left (Phase 46). Opening a window
## never touches the mouse: the pointer is always free (Phase 85) and only
## held-right-click captures it for the camera. A click on a window is consumed
## by the window, so no attack/mine slips through an open menu.
## Planned split: the next window builders go to ui_windows.gd, the next sheet/HUD ones to ui_sheet_hud.gd.
## Plug contract (GameBus signals consumed / emitted):
##   IN  : inventory_changed, item_picked_up, block_mined, block_placed,
##         craft_resolved, research_resolved, technology_unlocked
##   OUT : craft_requested(recipe_id), research_requested(tech_id)
##
## Public API:
##   toggle_window(panel) / open_window(panel) / close_window(panel)
##   is_window_open(panel) -> bool
##   any_window_open()      -> bool
##   inventory_lines()      -> Array[String]     (pure projection, testable)
##   crafting_rows()        -> Array[Dictionary] (pure projection, testable)
##   technology_rows()      -> Array[Dictionary] (pure projection, testable)
##   inventory_rows()       -> Array[Dictionary] (slot grid projection, testable)
##   controls_rows()        -> Array[Dictionary] (the `?` legend, testable)
##   clamp_window_position / item_icon_key / item_actions / action_intent (pure)
##
## Window layout persistence: positions are a CLIENT-ONLY view setting in `user://ui_layout.json`
## (not on the player record): no authority, differs per machine, never replicated. The file holds at most
## one entry per known window key, is overwritten in place, and unknown keys are dropped on load, so nothing
## accumulates and there is no per-connection state to evict.
const Diag := preload("res://src/core/diag.gd")
const I18n := preload("res://src/core/i18n.gd")
const TextFocus := preload("res://src/ui/text_focus.gd")
const PauseMenuScript := preload("res://src/ui/pause_menu.gd")
const LocaleSettings := preload("res://src/core/locale_settings.gd")

const WINDOW_INVENTORY  := "inventory"
const WINDOW_TECHNOLOGY := "technology"
const WINDOW_CRAFTING   := "crafting"
const WINDOW_TRADE      := "trade"
const WINDOW_MARKET     := "market"
const WINDOW_PROPOSALS  := "proposals"
const WINDOW_CONTROLS   := "controls"
const WINDOW_ATTRIBUTES := "attributes"   # Phase 214 — the Phase 179 character window, split in two
const WINDOW_EQUIPMENT  := "equipment"
const WINDOW_SKILLS     := "skills"
const WINDOW_MAP        := "map"
const WINDOW_SETTLEMENT := "settlement"
const WINDOW_CLAN       := "clan"   # Phase 204
const WINDOW_CHEST      := "chest"  # Phase 208 — opened by using a chest or door (U), never by a hotkey
const WINDOW_GESTURES  := "gestures"
const WINDOW_ADMIN     := "admin"   # Phase 182 — admins only (`is_admin`)
const WINDOW_STATION   := "station" # Phase 269 — opened by using a placed crafting station (U), never by a hotkey

const WindowShortcuts := preload("res://src/ui/window_shortcuts.gd")
const InputLabels := preload("res://src/ui/input_labels.gd")   # Phase 220
## Phase 214 — {window, keycode} rows, Alt implied; the only place a window letter is written.
const WINDOW_SHORTCUTS: Array = WindowShortcuts.TABLE
const TutorialCard := preload("res://src/tutorial/tutorial_card.gd")
const WINDOW_KEYS := [WINDOW_INVENTORY, WINDOW_TECHNOLOGY, WINDOW_CRAFTING, WINDOW_TRADE, WINDOW_MARKET, WINDOW_PROPOSALS,
	WINDOW_CONTROLS, WINDOW_ATTRIBUTES, WINDOW_EQUIPMENT, WINDOW_SKILLS, WINDOW_MAP, WINDOW_SETTLEMENT, WINDOW_CLAN, WINDOW_CHEST, WINDOW_GESTURES, WINDOW_ADMIN, WINDOW_STATION]

const MouseIconScript := preload("res://src/ui/mouse_icon.gd")
const EquipmentRules := preload("res://src/character/equipment_rules.gd")
const HotbarScript := preload("res://src/ui/hotbar.gd")
const DropQuantityDialog := preload("res://src/ui/drop_quantity_dialog.gd")   # Phase 264
const WindowDockScript := preload("res://src/ui/window_dock.gd")
const MapWindowScript := preload("res://src/ui/map_window.gd")
const SettlementPanelScript := preload("res://src/ui/settlement_panel.gd")
const GesturePanelScript := preload("res://src/ui/gesture_panel.gd")
const CharacterSheet := preload("res://src/ui/character_sheet.gd")
const CreationScreen := preload("res://src/ui/creation_screen.gd")
const CreationRules := preload("res://src/character/creation_rules.gd")
const AttributeRules := preload("res://src/character/attribute_rules.gd")
const WindowFocus := preload("res://src/ui/window_focus.gd")   # Phase 317
const CraftWindowScript := preload("res://src/ui/craft_window.gd")   # Phase 269

## Pixels of a window that must stay reachable on every edge when dragged.
const DRAG_VISIBLE_MARGIN := 48.0
## Largest stored window coordinate a layout file may carry; beyond it the entry is junk.
const LAYOUT_MAX_COORD := 100000.0
const LAYOUT_PATH := "user://ui_layout.json"
const UiIcons := preload("res://src/ui/ui_icons.gd")
const SkillWheelLayout := preload("res://src/ui/skill_wheel_layout.gd")
const SkillWheelView := preload("res://src/ui/skill_wheel_view.gd")
const SkillsWindow := preload("res://src/ui/skills_window.gd"); const GearTiers := preload("res://src/character/gear_tiers.gd"); const PartyLabel := preload("res://src/ui/party_label.gd")
const SkillPagePanel := preload("res://src/ui/skill_page_panel.gd")
const SkillFocus := preload("res://src/character/skill_focus.gd")
const ICON_KEY_FORMAT := "icons/items/%s.png.raw"
const SLOT_SIZE := Vector2(72, 72)
const INVENTORY_COLUMNS := 5

## Set by game_root after instantiation.
const UiSheetHud := preload("res://src/ui/ui_sheet_hud.gd")
const UiWindows := preload("res://src/ui/ui_windows.gd")
var _m2 := UiWindows.new(self)

var _m1 := UiSheetHud.new(self)
var _crafting := preload("res://src/ui/ui_crafting.gd").new(self)   # Phase 269

var inventory_slice: Node = null
## Phase 47 — the character slice: the Character window reads the local avatar's
## worn set and stats from it, and equips through its `apply_equipment`.
var character_slice: Node = null
var crafting_slice: Node = null
var technology_slice: Node = null
var market_slice: Node = null
var proposal_slice: Node = null
var trade_slice: Node = null
var party_name_of: Callable   ## Phase 292 — host: a player's character name (registry), for rows its own blobs leave unnamed
## The voxel slice owns the place-material selection the hotbar drives.
var voxel_slice: Node = null

## HUD: item/skill boxes along the bottom, window shortcuts under the health bar.
var hotbar: VBoxContainer = null
var window_dock: VBoxContainer = null
## The player body, for where a dropped item lands (`drop_point()`); set by game_root.
var player_slice: Node = null
## False when this machine is a client: its pack is the host's, so a drop to the ground is refused.
var drops_enabled: bool = true
## The payload of the drag in flight (set by the drag sources), read when the drag ends.
var _drag_payload: Dictionary = {}
var _skill_wheel: Control = null
var _skills_window: Control = null
var _skills_signature: int = 0
## Brief line shown when a drag-drop is refused.
var _hud_notice: Label = null

var _ui: CanvasLayer = null
## Set while the loading screen holds world input (`GameBus.world_input_frozen`). The
## window keys and Escape are refused meanwhile: the loading screen restores the mouse
## capture it saved on `finish()`, so a window opened during loading would be left open
## under a captured mouse, and clicks would reach the world through the menu.
var _world_input_frozen: bool = false
var _panels: Dictionary = {}                 # panel name -> PanelContainer
var _inventory_usage: Label = null
var _inventory_grid: GridContainer = null
var _inventory_empty: Label = null
var _character_stats: Label = null
## Phase 53 — the player's own public handle (their friend code) and the spawn note.
var own_handle: String = ""
var _friend_code_label: Label = null   # Phase 222 — it, its Copy button (`_m1`) and the notice live in the map window
var _spawn_notice_label: Label = null
## Phase 117 — the HUD toast channel: a bounded, de-duplicated queue shown one at a time.
const TOAST_MAX := 8
const TOAST_SECONDS := 6.0
var _toast_label: Label = null
## Phase 131 — controls whose text is a catalog key: [{node, prop, key}] (see `_set_tr`).
var _bound: Array = []
var _controls_box: VBoxContainer = null
var _language_button: Button = null
var _toast_queue: Array[String] = []
var _toast_shown: String = ""
var _toast_left: float = 0.0
var _character_grid: GridContainer = null
## Phase 179 — the sheet: slot columns around the doll, the attribute / derived-stat / skills panels.
var _sheet_left: VBoxContainer = null
var _sheet_right: VBoxContainer = null
var _sheet_doll: CharacterSheet.Doll = null
var _sheet_name: Label = null; var title_wiring: RefCounted = null   # Phase 273: title_wiring is set by game_root (the own title record)
var _sheet_attributes: VBoxContainer = null
var _sheet_stats: GridContainer = null
var _sheet_skills: HBoxContainer = null
var _sheet_signature: int = 0
var _doll_signature: int = 0
var item_details: PopupPanel = null   # Phase 310 — right click on an inventory item (`item_details_panel.gd`)
var _drag_key: String = ""
var _drag_moved: bool = false
## Resolved icon path -> Texture2D (or null); the path changes when a pack mounts.
var _icon_cache: Dictionary = {}
var _drag_grab: Vector2 = Vector2.ZERO
var layout_path: String = LAYOUT_PATH
## Phase 111 — the Map window's canvas; game_root wires its terrain, player and minimap.
var map_window: Control = null
var settlement_slice: Node = null
var settlement_panel: Control = null
var clan_panel: Control = null   # Phase 204 — bound to its slice by ClanWiring
var chest_panel: Control = null  # Phase 208 — bound to its view by ChestWiring
var is_admin: bool = false   # Phase 182 — the host said this player is an admin (`set_admin`)
var _layout: Dictionary = {}                 # window key -> Vector2
var _crafting_box: VBoxContainer = null
## Phase 269 — the hand and station windows' bodies, the placed stations (game_root) and the open station's id.
var hand_window: VBoxContainer = null
var station_window: VBoxContainer = null
var station_slice: Node = null
var station_id: String = ""
var station_type: String = ""
var _repair_feedback: Label = null
var _technology_box: VBoxContainer = null
var _technology_feedback: Label = null
# Phase 270 — the technology tree (zoom canvas), its toolbar balance and the selected node's details.
var _tech_tree: Control = null
var _tech_balance: Label = null
var _tech_detail: VBoxContainer = null
var _market_box: VBoxContainer = null
var _proposal_box: VBoxContainer = null
# Phase 24 social/economy window widgets (trade / market / proposals).
var _active_trade_id: String = ""
## Phase 331 — returns the id of the other player to ask (set by game_root), "" when nobody else is online.
var trade_target: Callable = Callable()
var _trade_status: Label = null
var _market_item_select: OptionButton = null
var _market_qty: LineEdit = null
var _market_price: LineEdit = null
var _market_feedback: Label = null
var _proposal_title: LineEdit = null
var _proposal_body: LineEdit = null
var _proposal_feedback: Label = null
## `str(character_rows())` at the last grid build; an unchanged one skips the rebuild.
var _character_rows_signature: int = 0

## Phase 181 — the character creation screen (built when first shown, on its own layer above the windows), this
## machine's own creation state, and the character sheet's "create character" button.
var creation_screen: Control = null
var _creation_layer: CanvasLayer = null
## Phase 264 — how many of a stack a world drop lets go of; built on first use.
var drop_dialog: Control = null
var _creation_state: Dictionary = { "state": CreationRules.STATE_NONE }
var _creation_known: bool = false   # Phase 221: set once the authority's state arrived (see ui_windows)
var _sheet_create_button: Button = null

## Phase 224 — the Esc menu (built on first open) and the open windows in opening order (Esc closes the top one).
var pause_menu: Control = null
var _pause_layer: CanvasLayer = null
var _open_order: Array = []

func _ready() -> void:
	_build_ui()
	GameBus.locale_changed.connect(_on_locale_changed)
	GameBus.craft_resolved.connect(_on_craft_resolved)
	GameBus.spawn_notice.connect(_on_spawn_notice)
	GameBus.worldgen_version_mismatch.connect(_on_worldgen_version_mismatch)
	GameBus.worldgen_fingerprint_mismatch.connect(_on_worldgen_fingerprint_mismatch)
	GameBus.repair_resolved.connect(_on_repair_resolved)
	GameBus.research_resolved.connect(_on_research_resolved)
	GameBus.research_points_synced.connect(_on_research_points_synced)
	GameBus.technology_unlocked.connect(_on_technology_unlocked)
	GameBus.own_skill_tier_gained.connect(_announce_tier); GameBus.skill_tier_recorded.connect(_on_skill_tier_recorded); GameBus.title_unlocked.connect(_m1.on_title_unlocked)   # Phase 272: a new tier toasts and opens its page; Phase 273: a new title toasts
	GameBus.trade_synced.connect(func(_d: Dictionary) -> void: refresh_trade_request())   # Phase 331
	GameBus.system_message.connect(_on_system_notice)   # Phase 260: a notice is also a toast
	GameBus.item_picked_up.connect(_on_item_picked_up)
	GameBus.inventory_changed.connect(_on_inventory_changed)
	GameBus.character_appearance_changed.connect(_on_character_appearance_changed)
	GameBus.block_mined.connect(_on_block_mined)
	GameBus.block_placed.connect(_on_block_placed)
	GameBus.market_listing_created.connect(_on_market_listing_created)
	GameBus.market_listing_purchased.connect(_on_market_listing_purchased)
	GameBus.market_listing_expired.connect(_on_market_listing_expired)
	GameBus.proposal_submitted.connect(_on_proposal_submitted)
	GameBus.proposal_ratified.connect(_on_proposal_ratified)
	GameBus.world_input_frozen.connect(_on_world_input_frozen)
	GameBus.block_place_material_changed.connect(_on_place_material_changed)
	GameBus.character_creation_resolved.connect(_m2.on_creation_resolved)
	GameBus.station_window_requested.connect(open_station_window)   # Phase 269
	refresh_all()

func _on_world_input_frozen(frozen: bool) -> void:
	_world_input_frozen = frozen

## Phase 219 — the ONE query for "a text field has the keyboard" (see `text_focus.gd`): while it is true no world
## input reaches the game (movement, jump, fly, hotbar keys, window shortcuts, mouse-look).
static func is_typing() -> bool:
	return TextFocus.is_typing()

func _input(event: InputEvent) -> void:
	# Phase 264 — the drop dialog's number field owns the keyboard: Enter drops, Esc cancels (before Esc leaves it).
	if drop_dialog != null and drop_dialog.handle_key(event):
		if is_inside_tree():
			get_viewport().set_input_as_handled()
		return
	# Phase 219 — Esc in any text field leaves the field first (a second Esc closes the windows).
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE and TextFocus.leave():
		if is_inside_tree():
			get_viewport().set_input_as_handled()
		return
	if _world_input_frozen or is_creation_open():
		return
	# Phase 224 — the Esc menu holds the keyboard: Esc closes it, nothing else reaches a window or the hotbar.
	if is_pause_menu_open():
		if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
			close_pause_menu()
			if is_inside_tree():
				get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed:
		# Typing into a text field must not trigger window hotkeys (Esc still leaves the field).
		if is_typing() and event.keycode != KEY_ESCAPE:
			return
		# Phase 214 — Alt + a letter opens a window. Matched before the wheel and the hotbar so Alt+Q is Equipment, not
		# the wheel; not while the hotbar waits for a box key (it swallows a modified key itself).
		if (hotbar == null or not hotbar.is_binding()) and not GesturePanelScript.awaiting_key:
			var shortcut := WindowShortcuts.window_for_event(event)
			if shortcut != "":
				WindowShortcuts.consume(int(event.keycode))   # #558: releasing Alt first must not resume walking
				if not event.echo:   # a held key repeats: one press, one toggle
					toggle_window(shortcut)
				if is_inside_tree():
					get_viewport().set_input_as_handled()
				return
		# Phase 159 — the gesture wheel (Q by default, rebindable) outranks a hotbar box on the same key, except
		# while the hotbar waits for a box's key. Phase 196: a rebind takes the next key (see `handle_key`).
		var wheel: int = GesturePanelScript.handle_key(event, hotbar != null and hotbar.is_binding())
		if wheel != GesturePanelScript.KEY_IGNORED:
			if wheel == GesturePanelScript.KEY_TOGGLE:
				toggle_window(WINDOW_GESTURES)
			else:   # a rebind ended or was refused: every label naming the key re-renders
				_on_locale_changed(TranslationServer.get_locale())
			if is_inside_tree():
				get_viewport().set_input_as_handled()
			return
		# Phase 317 — Space is the focused window's primary action; with none it does nothing (and the body does not jump).
		if focused_window != "" and not is_typing() and event.is_action("jump"):
			if not event.echo: window_primary_action(focused_window)
			if is_inside_tree():
				get_viewport().set_input_as_handled()
			return
		# The hotbar first: 1-9 and the player's own box shortcuts, or a key being chosen for a box.
		if hotbar != null and (focused_window == "" or hotbar.is_binding()) and hotbar.handle_key(event):   # Phase 317: a focused window owns the digits
			if is_inside_tree():
				get_viewport().set_input_as_handled()
			return
		# `?` is matched on the character it produces: it is not Shift+/ on every layout.
		if event.unicode == 63:
			toggle_window(WINDOW_CONTROLS)
			return
		if event.keycode == KEY_ESCAPE and not event.echo:
			handle_escape()
			if is_inside_tree():
				get_viewport().set_input_as_handled()

# ---------------------------------------------------------------------------
# HUD: hotbar / skill bar / window dock
# ---------------------------------------------------------------------------

func _build_hud() -> void:
	_m1._build_hud()

# ---------------------------------------------------------------------------
# Drag and drop
# ---------------------------------------------------------------------------

func _on_drag_began(payload: Dictionary) -> void:
	_drag_payload = payload

## The drag source for an inventory slot: carries the item id; hold Shift on release to drop the whole stack.
func _inventory_drag(_at: Vector2, item_id: String, qty: int, source: Control) -> Variant:
	var label := Label.new()
	label.text = "%s ×%d" % [I18n.content("item", item_id), qty] if qty > 1 else I18n.content("item", item_id)
	source.set_drag_preview(label)
	_drag_payload = {"kind": "item", "id": item_id, "quantity": qty}
	return _drag_payload

func _skill_drag(_at: Vector2, skill: String, source: Control) -> Variant:
	var label := Label.new()
	label.text = I18n.content("skill", skill)
	source.set_drag_preview(label)
	_drag_payload = {"kind": "skill", "id": skill}
	return _drag_payload

func _on_drag_end() -> void:
	if _drag_payload.is_empty():
		return
	var payload := _drag_payload
	_drag_payload = {}
	var vp := get_viewport() if is_inside_tree() else null
	if vp == null or vp.gui_is_drag_successful():
		return
	# Phase 179: an equipped item dragged off its slot and released anywhere else comes off.
	if str(payload.get("kind", "")) == "equipped":
		dispatch_item_action(str(payload.get("id", "")), "unequip")
		return
	# Released over a control that refused it (a window, the hotbar edge): nothing happens.
	# Released over the bare world: the drop target is the ground.
	if vp.gui_get_hovered_control() == null:
		finish_world_drop(payload, Input.is_key_pressed(KEY_SHIFT))

## A drag that ended in the world (Phase 264: a stack above one asks how many first). See `ui_sheet_hud.gd`.
func finish_world_drop(payload: Dictionary, whole_stack: bool) -> String: return _m1.finish_world_drop(payload, whole_stack)
func open_drop_dialog(item_id: String, qty: int) -> String: return _m1.open_drop_dialog(item_id, qty)
func is_drop_dialog_open() -> bool: return drop_dialog != null and drop_dialog.is_open()
func request_drop(item_id: String, quantity: int) -> String: return _m1.request_drop(item_id, quantity)

func _notify(text: String) -> void:
	if _hud_notice == null:
		return
	_hud_notice.text = text
	if is_inside_tree():
		var t := create_tween()
		t.tween_interval(3.0)
		t.tween_callback(func(): _hud_notice.text = "")

## Apply what a hotbar selection means: a block becomes the place material, gear is worn, and
## anything else (or an empty box) clears the place material so a stray click places nothing.
func _on_hotbar_selected(index: int, item_id: String) -> void:
	if voxel_slice == null:
		return
	var kind: String = hotbar.kind_at(index)
	var material := item_id if kind == HotbarScript.KIND_BLOCK else ""
	if voxel_slice.get_place_material() != material:
		voxel_slice.set_place_material(material)
		GameBus.block_place_material_changed.emit(material)
	if kind == HotbarScript.KIND_GEAR:
		dispatch_item_action(item_id, "equip")

## R (cycle material) and any other path that changes the place material: follow it on the bar.
func _on_place_material_changed(material: String) -> void:
	if hotbar != null and material != "" and hotbar.selected_item() != material:
		hotbar.select_item(material)

func refresh_hud() -> void:
	# Until the inventory is wired nothing is "held", and refresh() would empty every saved item box.
	if hotbar != null and inventory_slice != null:
		hotbar.refresh()
	if window_dock != null:
		var open: Array = []
		for key in _panels:
			if _panels[key].visible:
				open.append(key)
		window_dock.mark_open(open)

# ---------------------------------------------------------------------------
# Window state
# ---------------------------------------------------------------------------

func is_window_open(panel: String) -> bool:
	var p: Control = _panels.get(panel, null)
	return p != null and p.visible

func any_window_open() -> bool:
	for panel in _panels:
		if _panels[panel].visible:
			return true
	return false

## Phase 317 — the window that owns the input ("" = the world does). Opening a window or clicking inside it
## focuses it; clicking the world (PlayerSlice) or closing it returns the focus to the world.
var focused_window: String = ""

func focus_window(key: String) -> void: WindowFocus.focus(self, key)
func clear_window_focus() -> void: WindowFocus.clear(self)

## Phase 317 — a click no control took is a click on the world: it takes the focus back (the wheel does not).
func _unhandled_input(event: InputEvent) -> void:
	if focused_window != "" and event is InputEventMouseButton and event.pressed and event.button_index <= MOUSE_BUTTON_MIDDLE:
		clear_window_focus()

func window_primary_action(key: String) -> bool: return WindowFocus.primary_action(self, key)

func open_window(panel: String) -> void:
	var p: Control = _panels.get(panel, null)
	if p == null or (panel == WINDOW_ADMIN and not is_admin):
		return
	if panel == WINDOW_CRAFTING and _repair_feedback != null: _repair_feedback.text = ""
	if panel == WINDOW_STATION and station_id == "": return   # Phase 269 — only a station opens its window
	if not p.visible: Sound.play("ui.window_open")   # Phase 276 — every window opens through here
	# Phase 328 — one window at a time (the only place a window is shown)
	for other in _panels.keys():
		if other != panel and _panels[other].visible: close_window(other)
	p.visible = true
	_open_order.erase(panel)
	_open_order.append(panel)
	focus_window(panel)   # Phase 317
	refresh_all()
	_m1.place_on_open(panel, p)   # Phase 222 — kept on screen; some wholly
	GameBus.tutorial_event.emit("window_opened", { "window": panel })   # Phase 186

func close_window(panel: String) -> void:
	var p: Control = _panels.get(panel, null)
	if p == null:
		return
	if p.visible: Sound.play("ui.window_close")   # Phase 276 — and closes through here (or `_close_all_windows`)
	p.visible = false
	_open_order.erase(panel)
	_drag_key = ""
	if panel == focused_window: clear_window_focus()   # Phase 317
	if panel == WINDOW_STATION: station_id = ""
	refresh_hud()

func toggle_window(panel: String) -> void:
	if is_window_open(panel): close_window(panel)
	else: open_window(panel)

func _close_all_windows() -> void:
	if any_window_open(): Sound.play("ui.window_close")   # one close for the lot
	for panel in _panels:
		_panels[panel].visible = false
	_open_order.clear()
	_drag_key = ""
	clear_window_focus()   # Phase 317
	refresh_hud()

## Phase 224 — the Esc menu and Esc's order (field, top window, menu): see `ui_windows.gd`.
func handle_escape() -> String: return _m2.handle_escape()
func close_top_window() -> bool: return _m2.close_top_window()
func is_pause_menu_open() -> bool: return pause_menu != null and pause_menu.is_open()
func open_pause_menu() -> void: _m2.open_pause_menu()
func close_pause_menu() -> void: _m2.close_pause_menu()

## Phase 131 — set a control's text from a catalog key and remember it, so a language switch can
## re-apply it. `prop` is the property name ("text", "tooltip_text", "placeholder_text").
func _set_tr(ctrl: Control, prop: String, key: String, args_fn: Callable = Callable()) -> void:
	ctrl.set(prop, I18n.t(key, args_fn.call() if args_fn.is_valid() else []))
	_bound.append({"node": ctrl, "prop": prop, "key": key, "args": args_fn})

## The language changed: re-apply every bound control, rebuild the data-driven lists and the controls
## panel, and refresh the HUD, so no window needs a restart.
func _on_locale_changed(_locale: String) -> void:
	for b in _bound:
		if is_instance_valid(b["node"]):
			var args_fn: Callable = b.get("args", Callable())
			(b["node"] as Control).set(b["prop"], I18n.t(b["key"], args_fn.call() if args_fn.is_valid() else []))
	_refill_controls()
	if creation_screen != null:
		creation_screen.refresh()
	if _gesture_box != null:
		GesturePanelScript.relabel(_gesture_box, GameData.GESTURES)
	if hotbar != null:
		hotbar.relocalize()
	if window_dock != null:
		window_dock.relocalize()
	if _friend_code_label != null:
		_friend_code_label.text = friend_code_text(own_handle)
	refresh_all()

func refresh_all() -> void:
	refresh_inventory()
	refresh_crafting()
	refresh_technology()
	refresh_market()
	refresh_proposals()
	refresh_trade()
	refresh_character()
	refresh_hud()

# ---------------------------------------------------------------------------
# Pure projections (testable without a scene tree)
# ---------------------------------------------------------------------------

## One display line per carried item ("Ferrite ×5"), sorted by key. Durable
## items append a durability readout ("FerritePick ×1  [80/80]").
func inventory_lines() -> Array:
	var lines: Array = []
	if inventory_slice == null:
		return lines
	var contents: Dictionary = bag_contents()
	if contents.is_empty():
		return lines
	var keys: Array = contents.keys()
	keys.sort()
	for item_id in keys:
		lines.append("%s ×%d%s" % [I18n.content("item", str(item_id)), contents[item_id], durability_bar(item_id)])
	return lines

## Where a dragged window may sit: at least DRAG_VISIBLE_MARGIN px of it stays
## inside the viewport on every edge, and the title bar (top) never leaves the
## screen, so a window can never be dragged fully off-screen.
static func clamp_window_position(pos: Vector2, window_size: Vector2, viewport: Vector2) -> Vector2:
	var min_x := DRAG_VISIBLE_MARGIN - window_size.x
	var max_x := maxf(min_x, viewport.x - DRAG_VISIBLE_MARGIN)
	var max_y := maxf(0.0, viewport.y - DRAG_VISIBLE_MARGIN)
	return Vector2(clampf(pos.x, min_x, max_x), clampf(pos.y, 0.0, max_y))

## Where a stored window sits so it is wholly inside the viewport (top-left pinned if it is
## larger than the viewport). Stricter than `clamp_window_position`, which only keeps a margin
## of a dragged window on screen.
static func fit_window_position(pos: Vector2, window_size: Vector2, viewport: Vector2) -> Vector2:
	return Vector2(clampf(pos.x, 0.0, maxf(0.0, viewport.x - window_size.x)),
		clampf(pos.y, 0.0, maxf(0.0, viewport.y - window_size.y)))

## Parse a stored layout. Malformed JSON, unknown window keys and non-numeric
## entries are dropped, so a hand-edited or stale file cannot inject state.
static func parse_layout(text: String) -> Dictionary:
	var out: Dictionary = {}
	# Instance parse() returns an error code instead of printing one to the log.
	var json := JSON.new()
	if json.parse(text) != OK:
		return out
	var parsed = json.data
	if not (parsed is Dictionary):
		return out
	for key in WINDOW_KEYS:
		var pos = layout_entry(parsed.get(key, null))
		if pos != null:
			out[key] = pos
	return out

## One saved window position: a Vector2 for a two-number array of sane finite values, else null.
## NaN/inf or an absurd magnitude from a hand-edited file would poison clamp, so it is skipped.
static func layout_entry(v: Variant) -> Variant:
	if v is Array and v.size() == 2 and (v[0] is float or v[0] is int) and (v[1] is float or v[1] is int):
		var pos := Vector2(float(v[0]), float(v[1]))
		if is_finite(pos.x) and is_finite(pos.y) and absf(pos.x) <= LAYOUT_MAX_COORD and absf(pos.y) <= LAYOUT_MAX_COORD:
			return pos
	return null

static func layout_to_json(layout: Dictionary) -> String:
	var d: Dictionary = {}
	for key in WINDOW_KEYS:
		if layout.has(key):
			var v: Vector2 = layout[key]
			d[key] = [v.x, v.y]
	return JSON.stringify(d)

## Canonical overlay key for an item's icon. Derivation only: the overlay
## decides at fill time whether a pack or the public placeholder answers.
static func item_icon_key(item_id: String) -> String:
	return ICON_KEY_FORMAT % item_id

static var glyph_calls := 0  # debug guard: the suite fails if a row moves it (Phase 176)
## First glyph of the item name, painted when no icon asset exists.
static func item_glyph(item_id: String) -> String:
	glyph_calls += 1
	return item_id.substr(0, 1).to_upper() if item_id != "" else "?"

## Right-click actions an item supports, each { action, label }: repair (a held, non-pristine item with a fabric
## repair spec), equip and (Phase 209) read. `repairable` (item id -> true) saves recomputing `repair_rows()`.
func item_actions(item_id: String, repairable = null) -> Array:
	if repairable == null:
		repairable = {}
		for r in repair_rows():
			repairable[str(r["id"])] = true
	var actions: Array = []
	if repairable.has(item_id):
		actions.append({"action": "repair", "label": I18n.t("ui.repair")})
	actions.append_array(_m2.writing_actions(item_id))
	var slot := EquipmentRules.slot_of(item_id, GameData.ITEMS)
	# The worn copy offers Unequip in the Character window, not Equip; a spare copy of the worn item may still
	# be put on in its place.
	if slot != "" and character_slice != null and (str(_local_worn().get(slot, "")) != item_id or int(bag_contents().get(item_id, 0)) > 0):
		actions.append({"action": "equip", "label": I18n.t("ui.equip_slot", [slot])})
	return actions

## The bus intent an action maps to: { signal, args }, or {} for an unknown action.
static func action_intent(item_id: String, action: String) -> Dictionary:
	match action:
		"repair":
			return {"signal": "repair_requested", "args": [item_id]}
		"equip":
			return {"signal": "equip", "args": [item_id]}
		"unequip":
			return {"signal": "unequip", "args": [item_id]}
		"read":
			return {"signal": "writing_intent", "args": ["read", item_id, ""]}
	return {}

## Emit the bus intent for an item action. Returns false for an unknown action.
func dispatch_item_action(item_id: String, action: String) -> bool:
	var intent := action_intent(item_id, action)
	if intent.is_empty():
		return false
	match str(intent["signal"]):
		"repair_requested":
			GameBus.repair_requested.emit(item_id)
		"equip", "unequip":
			return _dispatch_equipment(str(intent["signal"]), item_id)
		"writing_intent":
			GameBus.writing_intent.emit("read", item_id, "")
		_:
			return false
	return true

## Phase 47 — equip / unequip on the local avatar. `apply_equipment` and
## `clear_equipment` stay the only mutation path; the slot is the fabric's.
func _dispatch_equipment(kind: String, item_id: String) -> bool:
	if character_slice == null:
		return false
	var char_id := str(character_slice.get_player_character())
	var slot := EquipmentRules.slot_of(item_id, GameData.ITEMS)
	if char_id == "" or slot == "":
		return false
	if kind == "equip":
		# Only what the bag holds can be worn; the host would drop the claim anyway, and
		# wearing it here first would leave this client showing gear the host disowns.
		if inventory_slice == null or int(inventory_slice.get_item_count(item_id)) <= 0:
			return false
		if not bool(character_slice.apply_equipment(char_id, slot, item_id)):
			return false
		# Phase 315 — equipping in a hand slot and selecting the item are the same act: it becomes the held item
		# (Phase 314's host state) and the hotbar selection moves to its box, if it has one.
		# Only the main hand: a shield in the off hand must not replace the tool being held.
		if slot == "MainHand":
			# Moving the selection to the item's box announces the new hand itself. Otherwise (no box, or the box is
			# already selected, which announces nothing) the hand is announced here, last, so the selection's
			# current box cannot re-announce over it.
			var moved: bool = hotbar != null and hotbar.selected_item() != item_id and hotbar.select_item(item_id)
			if not moved:
				GameBus.held_item_intent.emit(item_id, "")
		return true
	return bool(character_slice.clear_equipment(char_id, slot))

## Phase 47 — one row per fabric `equipmentSlot` (sorted): { slot, item, icon_key,
## tooltip, actions }. `item` is "" for an empty slot.
func character_rows() -> Array: return _m2.character_rows()
func character_sheet_rows() -> Array: return _m1.character_sheet_rows()
func slot_accepts_drop(slot: String, data: Variant) -> bool: return _m1.slot_accepts_drop(slot, data)
func drop_on_slot(slot: String, data: Variant) -> bool: return _m1.drop_on_slot(slot, data)
func drop_refusal(slot: String, data: Variant) -> String: return _m1.drop_refusal(slot, data)
func _slot_drag(at: Vector2, item_id: String, source: Control) -> Variant: return _m1.slot_drag(at, item_id, source)
## The Character window's totals line, summed from fabric values only.
func character_stats_text() -> String:
	var totals := EquipmentRules.totals(_local_worn(), GameData.ITEMS)
	return I18n.t("ui.defense", [int(totals.get("defense", 0))])

func _local_worn() -> Dictionary:
	if character_slice == null:
		return {}
	var char_id := str(character_slice.get_player_character())
	if char_id == "":
		return {}
	return character_slice.get_equipment_set(char_id)

## Fabric description of an item ("" when the item has no definition).
static func item_description(item_id: String) -> String:
	# Phase 267 — the catalog's description in the active locale, not the fabric's design prose.
	return I18n.content("item", item_id, "desc") if I18n.has_content("item", item_id, "desc") else ""

func inventory_rows() -> Array:
	return _m2.inventory_rows()

func bag_contents() -> Dictionary: return _m2.bag_contents()
func _on_system_notice(k: String, a: Array, t: String) -> void: _m2.on_system_notice(k, a, t)

## The `?` legend rows ({ action, keys, desc, mouse }); built in `input_labels.gd` (Phase 220).
static func controls_rows() -> Array: return InputLabels.controls_rows()

func inventory_usage_text() -> String:
	if inventory_slice == null:
		return ""
	return I18n.t("ui.usage", [
		I18n.number(inventory_slice.get_current_weight(), 1),
		I18n.number(inventory_slice.get_max_weight(), 1),
		inventory_slice.get_total_slots_used(),
		inventory_slice.get_max_slots(),
	])

## Durability readout for a held durable item ("  [80/80]"), or "" when the
## item has no durability model or is not held.
func durability_bar(item_id: String) -> String:
	if inventory_slice == null or not inventory_slice.has_method("get_durability"):
		return ""
	if inventory_slice.get_item_count(item_id) <= 0:
		return ""
	var cur: float = inventory_slice.get_durability(item_id)
	if cur < 0.0:
		return ""
	var max_d: float = inventory_slice.get_max_durability(item_id)
	var cond := ""
	if inventory_slice.has_method("get_condition"):
		cond = str(inventory_slice.get_condition(item_id))
	if cond == "pristine" or cond == "":
		return "  [%d/%d]" % [int(cur), int(max_d)]
	return "  [%d/%d %s]" % [int(cur), int(max_d), cond]

## One row per recipe: { id, can_craft, reason, inputs, outputs }.
func crafting_rows() -> Array: return _crafting.crafting_rows()

## Phase 269 — the crafting windows' projections and the station window (see `ui_crafting.gd`).
func craft_cards(type: String) -> Array: return _crafting.craft_cards(type)
func open_station_window(id: String) -> bool: return _crafting.open_station_window(id)
func check_station_reach(pos: Vector3) -> bool: return _crafting.check_station_reach(pos)
func _retitle(key: String) -> void: _crafting.retitle(key)

func repair_rows() -> Array:
	return _m1.repair_rows()

func technology_rows() -> Array:
	return _m2.technology_rows()

## One row per active market listing: { id, seller, seller_name, item_id, quantity, price }.
func market_rows() -> Array:
	var rows: Array = []
	if market_slice == null:
		return rows
	for listing in market_slice.get_listings():
		var l: Dictionary = listing
		rows.append({
			"id": str(l["id"]),
			"seller": str(l["seller"]), "seller_name": PartyLabel.name_for(l.get("seller_name"), str(l["seller"]), party_name_of),
			"item_id": str(l["item_id"]),
			"icon_key": item_icon_key(str(l["item_id"])),
			"quantity": int(l["quantity"]),
			"price": float(l["price"]),
		})
	return rows

## One row per proposal: { id, title, author, author_name, state, for, against }.
func proposal_rows() -> Array:
	var rows: Array = []
	if proposal_slice == null:
		return rows
	for p in proposal_slice.get_all_proposals():
		var votes: Dictionary = p.get("votes", {})
		var for_count: int = 0
		var against_count: int = 0
		for voter in votes:
			if votes[voter] == "for":
				for_count += 1
			else:
				against_count += 1
		rows.append({
			"id": str(p["id"]),
			"title": str(p.get("title", "")),
			"author": str(p.get("author", "")), "author_name": PartyLabel.name_for(p.get("author_name"), str(p.get("author", "")), party_name_of),
			"state": str(p.get("state", "proposed")),
			"for": for_count,
			"against": against_count,
		})
	return rows

## Sorted list of inventory item ids currently held (feeds the market "list"
## item selector). Empty when no inventory is wired.
func listable_items() -> Array:
	var out: Array = []
	if inventory_slice == null:
		return out
	var contents: Dictionary = bag_contents()   # worn gear is not offered for sale
	for item_id in contents:
		if int(contents[item_id]) > 0:
			out.append(str(item_id))
	out.sort()
	return out

## A tech is researchable from the window only when still locked and every
## prerequisite is unlocked. Material availability is validated at research time
## (begin_research), not here.
func _can_research(_tech_id: String, status: String, data: Dictionary) -> bool:
	if status != "locked":
		return false
	for req in data.get("requires", []):
		if not technology_slice.is_unlocked(str(req)):
			return false
	return true

# ---------------------------------------------------------------------------
# Rendering
# ---------------------------------------------------------------------------

## A row removed from a grid is `queue_free`d (it may be the control whose signal is running), but it
## has no parent until that lands, so the slice keeps it: freed with the slice if the frame never
## comes (a `--quit` boot, the test suite) rather than left an orphan. Owner: this slice.
var _retired: Array = []
## Freed entries are filtered out only once the list reaches this size, then it doubles from what
## survived, so a burst of N retirements prunes O(log N) times instead of rescanning on every call.
const RETIRED_PRUNE_MIN := 8
var _retired_prune_at: int = RETIRED_PRUNE_MIN
## How many times `_retire` has pruned, for the tests.
var retired_prunes: int = 0

func _retire(c: Node) -> void:
	c.queue_free()
	_retired.append(c)
	if _retired.size() >= _retired_prune_at:
		_retired = _retired.filter(func(n): return is_instance_valid(n))
		retired_prunes += 1
		_retired_prune_at = maxi(RETIRED_PRUNE_MIN, _retired.size() * 2)

func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_END:
		_on_drag_end()
	elif what == NOTIFICATION_PREDELETE:
		for n in _retired:
			if is_instance_valid(n):
				n.free()
		_retired.clear()

func refresh_inventory() -> void:
	if _inventory_grid == null:
		return
	_inventory_usage.text = inventory_usage_text()
	for c in _inventory_grid.get_children():
		_inventory_grid.remove_child(c)
		_retire(c)
	var rows: Array = inventory_rows()
	_inventory_empty.visible = rows.is_empty()
	for row in rows:
		_inventory_grid.add_child(_make_slot(row))

## Icons resolve here, at fill time: caching the texture per item would paint a
## placeholder over real art once a pack mounts (or the reverse).
func _make_slot(row: Dictionary) -> Control:
	var slot := Button.new()
	slot.custom_minimum_size = SLOT_SIZE
	slot.tooltip_text = str(row["tooltip"])
	slot.clip_text = true
	var tex: Texture2D = _load_item_icon(str(row["icon_key"]))
	if tex != null:
		slot.icon = tex
		slot.expand_icon = true
		slot.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		slot.vertical_icon_alignment = VERTICAL_ALIGNMENT_TOP
		slot.text = "×%d" % int(row["quantity"])
	else:
		slot.text = "%s\n×%d" % [item_glyph(str(row["id"])), int(row["quantity"])]
	if str(row["durability"]).contains(" "):
		slot.modulate = Color(1.0, 0.9, 0.8)
	slot.gui_input.connect(_on_slot_gui_input.bind(str(row["id"]), row["actions"]))
	slot.set_drag_forwarding(_inventory_drag.bind(str(row["id"]), int(row["quantity"]), slot), Callable(), Callable())
	return slot

func _load_item_icon(key: String) -> Texture2D:
	var path := AssetOverlay.resolve_path(key)
	if _icon_cache.has(path):
		return _icon_cache[path]
	var tex: Texture2D = null
	if FileAccess.file_exists(path):
		tex = AssetOverlay.load_texture(key)
	_icon_cache[path] = tex
	return tex

func _on_slot_gui_input(event: InputEvent, item_id: String, actions: Array) -> void:
	if not (event is InputEventMouseButton) or not event.pressed:
		return
	if event.button_index == MOUSE_BUTTON_LEFT and event.double_click:
		dispatch_item_action(item_id, UiWindows.primary_action(actions))   # "" (nothing to do) is refused
		return
	if event.button_index != MOUSE_BUTTON_RIGHT:
		return
	if item_details == null:
		return
	item_details.open_for(item_id, actions, Vector2i(get_viewport().get_mouse_position()))

## Only the local avatar's gear is shown in the Character window; NPC changes are noise.
func _on_character_appearance_changed(iid: String, _appearance: Dictionary) -> void:
	if character_slice == null or str(iid) == str(character_slice.get_player_character()):
		refresh_character()
		refresh_inventory()   # worn gear leaves the Inventory grid, unworn gear comes back

## The friend-code line of the Character window. Pure.
static func friend_code_text(handle: String) -> String:
	return I18n.t("ui.friend_code", [handle if handle != "" else I18n.t("ui.friend_code_none")])

# ---------------------------------------------------------------------------
# Phase 181 — character creation
# ---------------------------------------------------------------------------

## Show the creation screen (built on first use, bodies in ui_windows; `from_sheet`: Back and Esc close it).
func show_creation(state: Dictionary = {}, from_sheet: bool = false) -> void: _m2.show_creation(state, from_sheet)
func hide_creation() -> void: _m2.hide_creation()
func is_creation_open() -> bool: return creation_screen != null and creation_screen.visible
func creation_button_shown() -> bool: return _m2.creation_button_shown()

## This machine's own creation state changed (the host's answer, or the join snapshot).
func set_creation_state(state: Dictionary) -> void:
	_creation_state = CreationRules.sanitize_state(state)
	_creation_known = true
	refresh_character()

## The name the local player is shown by on the character sheet.
func own_display_name() -> String:
	return CreationRules.display_name(_creation_state, own_handle)

func set_own_handle(handle: String) -> void:
	own_handle = handle
	if _friend_code_label != null:
		_friend_code_label.text = friend_code_text(handle)

func _on_copy_friend_code_pressed() -> void:
	if own_handle != "":
		DisplayServer.clipboard_set(own_handle)

func _on_spawn_notice(message: String) -> void:
	_m1.show_spawn_notice(message)

## Phase 71 — the host's world record came from another generator version.
func _on_worldgen_version_mismatch(recorded: int, running: int) -> void:
	push_toast(I18n.t("ui.worldgen_version", [recorded, running]))

## Phase 114 — the fabric's world or biome parameters changed since the world was saved. Recorded land
## keeps its shape; only land nobody has visited yet follows the new parameters.
func _on_worldgen_fingerprint_mismatch(_saved: int, _current: int) -> void:
	push_toast(I18n.t("ui.worldgen_fingerprint"))

## Queue a HUD toast. A text already queued or on screen is not added twice; past TOAST_MAX the
## oldest queued toast is dropped. Returns whether it was queued.
func push_toast(text: String) -> bool:
	if text == "" or text == _toast_shown or _toast_queue.has(text):
		return false
	_toast_queue.append(text)
	while _toast_queue.size() > TOAST_MAX:
		_toast_queue.pop_front()
	_show_next_toast()
	return true

## The queued toasts (not counting the one on screen), oldest first.
func toast_queue() -> Array[String]:
	return _toast_queue

## The toast on screen, "" when none.
func toast_shown() -> String:
	return _toast_shown

## Age the toast on screen by `delta` seconds and bring up the next queued one when it expires.
func advance_toasts(delta: float) -> void:
	if _toast_shown != "":
		_toast_left -= delta
		if _toast_left > 0.0:
			return
		_toast_shown = ""
		if _toast_label != null:
			_toast_label.text = ""
	_show_next_toast()

func _show_next_toast() -> void:
	if _toast_shown != "" or _toast_queue.is_empty():
		return
	_toast_shown = _toast_queue.pop_front()
	_toast_left = TOAST_SECONDS
	if _toast_label != null:
		_toast_label.text = _toast_shown

func _process(delta: float) -> void:
	if _toast_shown != "":
		advance_toasts(delta)
	if station_id != "" and player_slice != null and is_window_open(WINDOW_STATION):
		check_station_reach(player_slice.get_position())

## One row per skill the player has, best tier first: { id, tier, tooltip }. Pure given the table.
static func skills_rows(tiers: Dictionary) -> Array:
	var rows: Array = []
	for skill in HotbarScript.ordered_skills(tiers):
		rows.append({"id": skill, "tier": str(tiers[skill]), "tooltip": I18n.t("ui.skill_tip", [I18n.content("skill", str(skill)), tiers[skill]])})
	return rows

func _refresh_skills() -> void:
	if _skill_wheel == null or crafting_slice == null:
		return
	var unlocked: Dictionary = {}
	if "profession_slice" in crafting_slice and crafting_slice.profession_slice != null:
		unlocked = crafting_slice.profession_slice.get_unlocked()
	var rows := SkillWheelView.rows(crafting_slice.get_skills(), unlocked)
	var focus_sig := [rows.hash(), SkillFocus.local_view.hash(), SkillsWindow.xp_hash()].hash()
	if focus_sig == _skills_signature:
		return
	_skills_signature = focus_sig
	_skill_wheel.set_rows(rows["nodes"], rows["professions"])
	if _skills_window != null: _skills_window.refresh_focus()
	# A skill's node can still be dragged to the hotbar, as the old grid's buttons could.
	for id in _skill_wheel.nodes:
		var skill: String = str(SkillWheelLayout.fabric_nodes()[id]["skill"])
		(_skill_wheel.nodes[id] as Button).set_drag_forwarding(_skill_drag.bind(skill, _skill_wheel.nodes[id]), Callable(), Callable())

func refresh_character() -> void:
	_m1.refresh_character()

func refresh_crafting() -> void:
	_m2.refresh_crafting()

## The local player's research-point balance (Phase 124); 0 with no technology slice.
func research_points() -> int:
	return 0 if technology_slice == null else int(technology_slice.get_points())

func refresh_technology() -> void:
	_m2.refresh_technology()

func refresh_market() -> void:
	if _market_box != null:
		for child in _market_box.get_children():
			child.queue_free()
		for row in market_rows():
			var r: Dictionary = row
			var hbox := HBoxContainer.new()
			hbox.add_theme_constant_override("separation", 8)
			var btn := Button.new()
			btn.text = I18n.t("ui.buy")
			btn.pressed.connect(_on_market_buy_pressed.bind(str(r["id"])))
			hbox.add_child(btn)
			_add_row_icon(hbox, str(r["icon_key"]))
			var lbl := Label.new()
			lbl.text = PartyLabel.listing_line(r, own_display_name())
			hbox.add_child(lbl)
			_market_box.add_child(hbox)
	_refresh_market_item_selector()

func _refresh_market_item_selector() -> void:
	if _market_item_select == null:
		return
	var selected: int = _market_item_select.selected
	_market_item_select.clear()
	for item_id in listable_items():
		_market_item_select.add_item(I18n.content("item", str(item_id)))
		_market_item_select.set_item_metadata(_market_item_select.item_count - 1, str(item_id))
	if _market_item_select.item_count > 0:
		_market_item_select.selected = clampi(selected, 0, _market_item_select.item_count - 1)

func refresh_proposals() -> void:
	if _proposal_box == null:
		return
	for child in _proposal_box.get_children():
		child.queue_free()
	for row in proposal_rows():
		var r: Dictionary = row
		var hbox := HBoxContainer.new()
		hbox.add_theme_constant_override("separation", 8)
		var lbl := Label.new()
		lbl.text = PartyLabel.proposal_line(r, own_display_name())
		hbox.add_child(lbl)
		if str(r["state"]) == "proposed":
			var for_btn := Button.new()
			for_btn.text = I18n.t("ui.for")
			for_btn.pressed.connect(_on_proposal_vote_pressed.bind(str(r["id"]), "for"))
			hbox.add_child(for_btn)
			var against_btn := Button.new()
			against_btn.text = I18n.t("ui.against")
			against_btn.pressed.connect(_on_proposal_vote_pressed.bind(str(r["id"]), "against"))
			hbox.add_child(against_btn)
		_proposal_box.add_child(hbox)

func refresh_trade() -> void:
	_m2.refresh_trade()

## Human-readable summary of the active trade session, or a prompt when none is
## open. Pure projection so it is testable without a scene tree.
func _trade_status_text() -> String:
	if trade_slice == null:
		return I18n.t("trade.unavailable")
	if _active_trade_id == "":
		return I18n.t("trade.none")
	var t: Dictionary = trade_slice.get_trade(_active_trade_id)
	if t.is_empty():
		return I18n.t("trade.ended")
	var state: String = str(t.get("state", "pending"))
	if state == "completed":
		return I18n.t("trade.completed")
	if state == "rejected":
		return I18n.t("trade.rejected")
	return I18n.t("trade.open", [_active_trade_id])

# ---------------------------------------------------------------------------
# Bus handlers
# ---------------------------------------------------------------------------

func _on_craft_pressed(recipe_id: String) -> void:
	GameBus.craft_requested.emit(recipe_id)

func _on_repair_pressed(item_id: String) -> void:
	GameBus.repair_requested.emit(item_id)

func _on_research_pressed(tech_id: String) -> void:
	GameBus.research_requested.emit(tech_id)

func _on_close_pressed(panel: String) -> void:
	close_window(panel)

func _on_craft_resolved(result: Dictionary) -> void:
	# Phase 34 — gated like the repair/research feedback below: a listen host resolves
	# crafts for remote peers too, and their outcome must not clear the local player's
	# repair feedback label.
	if _repair_feedback != null and _belongs_to_local_player(result):
		_repair_feedback.text = ""
	refresh_crafting()
	refresh_inventory()

func _on_repair_resolved(result: Dictionary) -> void:
	if _repair_feedback != null and _belongs_to_local_player(result):
		if result.get("success", false):
			_repair_feedback.text = I18n.t("ui.repaired", [I18n.content("item", str(result.get("item_id", "")))])
		else:
			_repair_feedback.text = "%s: %s" % [I18n.content("item", str(result.get("item_id", ""))), I18n.reason_text(str(result.get("reason", "?")))]
	refresh_crafting()
	refresh_inventory()

func _on_research_resolved(result: Dictionary) -> void:
	# Phase 260 — a discovery is announced by its notice toast; the panel label would say it twice.
	if _technology_feedback != null and _belongs_to_local_player(result) and str(result.get("reason", "")) != "discovered":
		if result.get("success", false):
			var key := "ui.tech_unlocked" if str(result.get("status", "")) == "unlocked" else "ui.researching"  # Phase 209: a read book
			_technology_feedback.text = I18n.t(key, [I18n.content("tech", str(result.get("tech_id", "")))])
		else:
			_technology_feedback.text = "%s: %s" % [I18n.content("tech", str(result.get("tech_id", ""))), I18n.reason_text(str(result.get("reason", "?")))]
	if is_window_open(WINDOW_TECHNOLOGY): refresh_technology()   # a closed window is redrawn when it opens (`refresh_all`)

func _on_research_points_synced(player_id: String, _points: int) -> void:
	_m2.on_research_points_synced(player_id)

## Phase 272 — the local player reached a new tier: a toast, the wheel's node pulses and the skill's page is open.
func _on_skill_tier_recorded(player_id: String, skill: String, tier: String) -> void:
	if crafting_slice != null and player_id == crafting_slice.local_player_id():
		SkillsWindow.sync_xp(crafting_slice.get("player_registry"), player_id); _announce_tier(skill, tier)   # host: synced XP is up to 1 s old
func _announce_tier(skill: String, tier: String) -> void:
	if _skills_window == null: return
	_skills_window.announce(skill, tier)
	push_toast(I18n.t("ui.skill_unlocked_toast", [I18n.content("skill", skill), I18n.t(SkillPagePanel.TIER_KEY % tier)]))

func _on_technology_unlocked(_tech_id: String, _player_id: String) -> void:   # open windows only (~7 ms shut); `open_window` redraws
	if is_window_open(WINDOW_TECHNOLOGY): refresh_technology()
	if is_window_open(WINDOW_CRAFTING) or is_window_open(WINDOW_STATION): refresh_crafting()

## Whether a resolved action concerns THIS machine's player. A listen host resolves
## craft / repair / research for remote peers too (Phase 34), and their outcome must
## not be reported in the local player's feedback labels.
func _belongs_to_local_player(result: Dictionary) -> bool:
	var pid := str(result.get("player_id", ""))
	if pid == "":
		return true
	if technology_slice != null and technology_slice.has_method("local_player_id"):
		return pid == str(technology_slice.local_player_id())
	return true

func _on_item_picked_up(_item_id: String, _quantity: int) -> void:
	refresh_inventory()
	refresh_hud()

func _on_inventory_changed() -> void:
	if is_window_open(WINDOW_INVENTORY): refresh_inventory()   # a shut bag or market is rebuilt on open (`refresh_all`): ~8 ms a harvest
	refresh_hud()
	# Phase 213 — a row per recipe (~200 ms) on every pack change, any player's: a closed list is rebuilt on open.
	if is_window_open(WINDOW_CRAFTING) or is_window_open(WINDOW_STATION):
		refresh_crafting()
	if is_window_open(WINDOW_MARKET): _refresh_market_item_selector()

func _on_block_mined(_material: String, _quantity: int, _position: Vector3) -> void:
	refresh_inventory()
	refresh_hud()

func _on_block_placed(_material: String, _position: Vector3) -> void:
	refresh_inventory()

func _on_market_listing_created(_listing_id: String, _seller: String, _item_id: String, _quantity: int, _price: float) -> void:
	refresh_market()

func _on_market_listing_purchased(_listing_id: String, _buyer: String, _item_id: String, _quantity: int) -> void:
	refresh_market()

func _on_market_listing_expired(_listing_id: String) -> void:
	refresh_market()

func _on_proposal_submitted(_proposal_id: String) -> void:
	refresh_proposals()

func _on_proposal_ratified(_proposal_id: String, _title: String) -> void:
	refresh_proposals()

func _on_market_buy_pressed(listing_id: String) -> void:
	if market_slice != null:
		market_slice.buy(listing_id, "player")
	refresh_market()
	refresh_inventory()

## Phase 331 — the toast card that answers a trade request: no window, no movement hold.
var _trade_request_card: PanelContainer = null
var _trade_request_label: Label = null
var _trade_request_id: String = ""

## Show (or hide) the request card for the request addressed to the local player.
func refresh_trade_request() -> void:
	if trade_slice == null or _ui == null:
		return
	var req: Dictionary = trade_slice.request_for("player")
	_trade_request_id = str(req.get("id", ""))
	if _trade_request_card == null:
		_trade_request_card = PanelContainer.new()
		_trade_request_card.anchor_left = 0.5
		_trade_request_card.anchor_right = 0.5
		_trade_request_card.offset_left = -200.0
		_trade_request_card.offset_right = 200.0
		_trade_request_card.offset_top = 130.0
		var box := HBoxContainer.new()
		_trade_request_label = Label.new()
		_trade_request_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.add_child(_trade_request_label)
		var yes := Button.new()
		_set_tr(yes, "text", "trade.request.accept")
		yes.pressed.connect(func() -> void: _answer_trade_request(true))
		box.add_child(yes)
		var no := Button.new()
		_set_tr(no, "text", "trade.request.decline")
		no.pressed.connect(func() -> void: _answer_trade_request(false))
		box.add_child(no)
		_trade_request_card.add_child(box)
		_trade_request_card.visible = false
		_ui.add_child(_trade_request_card)
	_trade_request_card.visible = _trade_request_id != ""
	if _trade_request_id != "":
		var who: String = str(req["parties"][0])
		_trade_request_label.text = I18n.t("trade.request.text", [party_name_of.call(who) if party_name_of.is_valid() else who])

## Accept or decline the pending request. Neither opens a window here: an accepted trade opens via `open_window`.
func _answer_trade_request(accept: bool) -> void:
	if trade_slice == null or _trade_request_id == "":
		return
	var id := _trade_request_id
	if accept:
		trade_slice.accept(id, "player")
		_active_trade_id = id
		open_window(WINDOW_TRADE)
	else:
		trade_slice.reject(id, "player")
	refresh_trade_request()
	refresh_trade()

func _on_trade_start_pressed() -> void:
	if trade_slice == null:
		return
	# Phase 331: with another player online the button sends a REQUEST to the nearest one; the trade opens when they accept.
	var other: String = str(trade_target.call()) if trade_target.is_valid() else ""
	if other != "":
		var r: Dictionary = trade_slice.request_trade("player", other)
		if not bool(r.get("success", false)) and str(r.get("reason", "")) != "forwarded":
			push_toast(I18n.t(str(r.get("reason", "trade.refused.busy"))))
		else:
			push_toast(I18n.t("trade.request.sent"))
		return
	_active_trade_id = trade_slice.start_trade("player", "merchant")
	# The merchant proposes a fixed offer (10 hawk feathers, wants nothing) and
	# accepts; the player completes the exchange with "Accept trade".
	trade_slice.propose(_active_trade_id, "merchant", { "hawk_feather": 10 }, {})
	trade_slice.accept(_active_trade_id, "merchant")
	refresh_trade()

func _on_trade_accept_pressed() -> void:
	if trade_slice == null or _active_trade_id == "":
		return
	trade_slice.propose(_active_trade_id, "player", {}, { "hawk_feather": 10 })
	trade_slice.accept(_active_trade_id, "player")
	refresh_trade()
	refresh_inventory()

func _on_market_list_pressed() -> void:
	if market_slice == null or _market_item_select == null:
		return
	if _market_item_select.item_count == 0:
		return
	var item_id: String = str(_market_item_select.get_item_metadata(_market_item_select.selected))
	var qty: int = int(_market_qty.text) if _market_qty != null else 1
	var price: float = float(_market_price.text) if _market_price != null else 1.0
	if qty <= 0:
		qty = 1
	if price < 0.0:
		price = 0.0
	var id: String = market_slice.list_item("player", item_id, qty, price)
	if _market_feedback != null:
		if id != "":
			_market_feedback.text = I18n.t("market.listed", [I18n.content("item", item_id), qty, I18n.number(price, 2)])
		else:
			_market_feedback.text = I18n.t("market.list_failed", [I18n.content("item", item_id)])
	refresh_market()

func _on_proposal_submit_pressed() -> void:
	if proposal_slice == null:
		return
	var title := _proposal_title.text if _proposal_title != null else ""
	var body := _proposal_body.text if _proposal_body != null else ""
	if title.strip_edges() == "":
		return
	proposal_slice.submit_proposal("player", title, body)
	_proposal_title.text = ""
	_proposal_body.text = ""
	if _proposal_feedback != null:
		_proposal_feedback.text = I18n.t("proposal.submitted")
	refresh_proposals()

func _on_proposal_vote_pressed(proposal_id: String, verdict: String) -> void:
	if proposal_slice == null:
		return
	var result: Dictionary = proposal_slice.vote(proposal_id, "player", verdict)
	if _proposal_feedback != null:
		if result.get("success", true):
			_proposal_feedback.text = I18n.t("proposal.voted")
		else:
			_proposal_feedback.text = I18n.t("proposal.vote_rejected", [I18n.reason_text(str(result.get("reason", "?")))])
	refresh_proposals()

# ---------------------------------------------------------------------------
# UI construction
# ---------------------------------------------------------------------------

func _build_ui() -> void:
	_m1._build_ui()

func set_admin(admin: bool) -> void:
	_m2.set_admin(admin)

func _build_map_content() -> Control:
	return _m2._build_map_content()

## Phase 125 — a refused travel is said on the toast channel; a success needs no words (the world moves).
func _on_waystone_resolved(player_id: String, ok: bool, reason: String) -> void:
	if ok:
		return
	# A listen host resolves remote peers' intents too; only the owner is told why.
	if player_id != "" and technology_slice != null and player_id != str(technology_slice.local_player_id()):
		return
	push_toast(I18n.t(WAYSTONE_REFUSALS.get(reason, "waystone.default")))

## Reason code → catalog key.
const WAYSTONE_REFUSALS := {
	"unknown_player": "waystone.unknown_player",
	"rate_limited": "waystone.rate_limited",
	"same_stone": "waystone.same_stone",
	"missing_stone": "waystone.missing_stone",
	"not_attuned_from": "waystone.not_attuned_from",
	"not_attuned_to": "waystone.not_attuned_to",
	"too_far": "waystone.too_far",
	"cooldown": "waystone.cooldown",
	"no_cost": "waystone.no_cost",
	"unreachable": "waystone.unreachable",
}

func _build_window(key: String, title: String, content: Control, position: Vector2, title_args: Callable = Callable()) -> PanelContainer:
	return _m1._build_window(key, title, content, position, title_args)

# ---------------------------------------------------------------------------
# Window drag + layout persistence
# ---------------------------------------------------------------------------

## Test seam: a non-zero value stands in for the viewport size.
var viewport_size_override := Vector2.ZERO

func _viewport_size() -> Vector2:
	if viewport_size_override != Vector2.ZERO:
		return viewport_size_override
	if is_inside_tree():
		return get_viewport().get_visible_rect().size
	return Vector2(1280, 720)

func _load_layout() -> void:
	_layout = {}
	if FileAccess.file_exists(layout_path):
		_layout = parse_layout(FileAccess.get_file_as_string(layout_path))

func _save_layout() -> void:
	# Write a temp file then rename, so a crash mid-write cannot truncate the layout.
	var tmp_path := layout_path + ".tmp"
	var f := FileAccess.open(tmp_path, FileAccess.WRITE)
	if f == null:
		Diag.warn("[UiSlice] cannot write %s" % tmp_path)
		return
	f.store_string(layout_to_json(_layout))
	f.close()
	if DirAccess.rename_absolute(tmp_path, layout_path) != OK:
		Diag.warn("[UiSlice] cannot replace %s" % layout_path)
		DirAccess.remove_absolute(tmp_path)

## Put every stored window where it lies fully inside the viewport. Runs once at build and again
## after the first layout pass, when the panels' real sizes are known.
func _apply_layout() -> void:
	for key in _layout:
		var panel: Control = _panels.get(key, null)
		if panel != null:
			panel.position = fit_window_position(_layout[key], panel.custom_minimum_size.max(panel.size), _viewport_size())

## The selector's label: the active language by its own name.
static func language_button_text() -> String:
	var loc := LocaleSettings.current()
	var key := "locale." + loc
	return I18n.t("settings.language", [I18n.t(key) if I18n.has_key(key) else loc])

func _on_language_pressed() -> void:
	LocaleSettings.set_locale(LocaleSettings.next_locale(), GameBus)

## Phase 159 — the gesture wheel window; a pick closes it. Labels re-render on a language change.
var _gesture_box: Control = null

func _build_gesture_content() -> Control:
	_gesture_box = GesturePanelScript.build(GameData.GESTURES, func() -> void: toggle_window(WINDOW_GESTURES))
	return _gesture_box

func _build_controls_content() -> Control:
	_controls_box = VBoxContainer.new()
	_controls_box.add_theme_constant_override("separation", 5)
	# Phase 131 — the language selector: one button that steps through the catalog's locales.
	_language_button = Button.new()
	_language_button.focus_mode = Control.FOCUS_NONE
	_language_button.pressed.connect(_on_language_pressed)
	_controls_box.add_child(_language_button)
	TutorialCard.add_settings(_controls_box)   # Phase 186 — the toggle and Restart tutorial sit beside it
	_refill_controls()
	return _controls_box

func _refill_controls() -> void:
	_m2._refill_controls()

func _build_inventory_content() -> Control:
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	_inventory_usage = Label.new()
	_inventory_usage.add_theme_font_size_override("font_size", 15)
	vbox.add_child(_inventory_usage)
	_inventory_empty = Label.new()
	_set_tr(_inventory_empty, "text", "ui.empty")
	vbox.add_child(_inventory_empty)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 220)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(scroll)
	_inventory_grid = GridContainer.new()
	_inventory_grid.columns = INVENTORY_COLUMNS
	scroll.add_child(_inventory_grid)
	return vbox

func _build_skills_content() -> Control:
	var title := Label.new()
	_set_tr(title, "text", "ui.skills_title")
	title.add_theme_font_size_override("font_size", 15)
	var fit := Button.new()
	_set_tr(fit, "text", "ui.skills_fit")
	_skills_window = SkillsWindow.new()
	_skills_window.build(title, fit); _m1.wire_skill_page(_skills_window.page)
	_skill_wheel = _skills_window.wheel
	return _skills_window

## Phase 269 — the hand window: a card grid of the recipes with no station (repairs listed under it).
func _build_crafting_content() -> Control:
	hand_window = CraftWindowScript.new()
	hand_window.setup(self, "")
	_repair_feedback = hand_window.feedback
	_crafting_box = hand_window.list_box
	return hand_window

func _build_technology_content() -> Control:
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	_technology_feedback = Label.new()
	_technology_feedback.add_theme_font_size_override("font_size", 14)
	vbox.add_child(_technology_feedback)
	_m2.build_tech_tree(vbox)
	var scroll := ScrollContainer.new()
	scroll.name = "TechWritingScroll"
	scroll.custom_minimum_size = Vector2(0, _m2.TECH_WRITING_MIN_HEIGHT)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_technology_box = VBoxContainer.new()
	_technology_box.add_theme_constant_override("separation", 4)
	_technology_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_technology_box)
	vbox.add_child(scroll)
	return vbox

func _build_trade_content() -> Control:
	return _m2.build_trade_content()

func _build_market_content() -> Control:
	return _m1._build_market_content()

func _build_proposals_content() -> Control:
	return _m2._build_proposals_content()

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

## Icon key of a recipe's first output item ("" when it has none).
func _first_output_icon_key(outputs: Array) -> String:
	for e in outputs:
		var item := str(e.get("item", ""))
		if item != "":
			return item_icon_key(item)
	return ""

## Prepend a small item icon to a craft/repair/market row; a row whose item has no icon asset stays text-only.
func _add_row_icon(hbox: HBoxContainer, key: String) -> void:
	if key == "":
		return
	var tex: Texture2D = _load_item_icon(key)
	if tex == null:
		return
	var rect := TextureRect.new()
	rect.texture = tex
	rect.custom_minimum_size = Vector2(24, 24)
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	hbox.add_child(rect)

func _fmt_entries(entries: Array) -> String:
	return I18n.content_entries(entries)
