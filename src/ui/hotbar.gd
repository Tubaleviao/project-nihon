extends VBoxContainer
## Hotbar — rows of boxes along the bottom of the screen (Minecraft-style) for the things a player
## wants one keypress or click away: placeable blocks, gear and skills.
##
## The bottom row has 9 boxes on the keys 1–9. Items the player carries that are usable at
## once (a placeable block, a piece of gear) drop into the first free box on their own, a click selects
## a box. An arrow at the end of the row inserts a second row below it. Its boxes are the player's
## own: drag anything in, then right-click a box to choose the key that fires it.
##
## Anything can be dragged onto a box: an item from the inventory, a skill from the Character window,
## or another box (they swap). A box dragged off the bar into the world is emptied. Dragging an item
## from the inventory into the world drops it on the ground; the UI slice handles that end of the
## drag.
##
## This node owns presentation, the box contents and the shortcut keys. The effect of a selection
## (set the place material, equip) is applied by the UI slice, which listens to `slot_selected`.
## A skill box emits `GameBus.skill_slot_triggered`; what the skill does belongs to the slice
## that implements its behaviors.
##
## Pure, headless-testable statics: `kind_of`, `fill`, `place`, `swap`, `bind_allowed`,
## `digit_slot`, `slot_for_key`, `parse_state`, `state_to_json`, `hint_for`.

const EquipmentRules := preload("res://src/character/equipment_rules.gd")
const I18n := preload("res://src/core/i18n.gd")
const SkillTiers := preload("res://src/core/skill_tiers.gd")
const GearTiers := preload("res://src/character/gear_tiers.gd")
## Phase 229 — a skill box whose ability the equipped weapon (or the skill) cannot reach is drawn dimmed.
const DIMMED := Color(0.5, 0.5, 0.5, 0.8)
const StationRules := preload("res://src/world/station_rules.gd")
const VehicleRules := preload("res://src/world/vehicle_rules.gd")

signal slot_selected(index: int, item_id: String)
## A drag began from a box; the UI slice uses it to empty the box if it is dropped in the world.
signal drag_began(payload: Dictionary)
## A short message for the player (choosing a shortcut key); the UI slice shows it.
signal notice(text: String)

const COLUMNS := 9
const SLOT_COUNT := 18            # row 1 = 0..8 (keys 1-9), row 2 = 9..17 (player-chosen keys)
const SLOT_PX := 56.0
const MORE_PX := 28.0
const ConsumableRules := preload("res://src/inventory/consumable_rules.gd")
const KIND_BLOCK := "block"
const KIND_GEAR := "gear"
const KIND_SKILL := "skill"
const KIND_STATION := "station"   # Phase 268 — a station item: selecting it arms the placement ghost
const KIND_VEHICLE := "vehicle"   # Phase 234 — a raft or boat: selecting it arms the boat placement click
const KIND_NONE := ""
const SKILL_PREFIX := "skill:"
const MAX_ENTRY_LEN := 64
const FLASH_SECONDS := 0.18

## Keys the game already uses; a box shortcut can never take them (so a bound key cannot
## fire two things). Letters are movement, combat and building. Phase 214: the window letters are Alt+letter now
## (`WindowShortcuts`), so the bare ones (I, K, H, T...) are free for a box; a box key is always a bare letter,
## so an Alt+letter can never be bound.
const RESERVED_KEYS: Array = [
	KEY_W, KEY_A, KEY_S, KEY_D, KEY_F, KEY_R, KEY_B, KEY_N, KEY_V, KEY_E, KEY_G, KEY_T,
	KEY_Q,
	KEY_Z, KEY_ESCAPE, KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_TAB, KEY_SLASH, KEY_BACKSPACE,
	KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META, KEY_QUESTION,
	KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9,
]

const COLOR_IDLE := Color(0.08, 0.08, 0.10, 0.72)
const COLOR_SELECTED := Color(0.22, 0.20, 0.10, 0.92)
const BORDER_IDLE := Color(0.45, 0.45, 0.5, 0.9)
const BORDER_SELECTED := Color(1.0, 0.85, 0.3, 1.0)

## Contents per box: an item id, `skill:<Key>`, or "" for empty. Fixed length SLOT_COUNT.
var slots: Array = []
## Shortcut keycode per box (0 = none). Boxes 0..8 are fixed to 1–9 and ignore this.
var binds: Array = []
var selected: int = 0
var expanded: bool = false
## Where the contents, shortcuts and expansion persist ("" = nowhere). A client-only view setting.
var save_path: String = ""
## `Callable(item_id: String) -> Texture2D` (or null); set by the UI slice.
var icon_loader: Callable = Callable()
## `Callable() -> Dictionary` of item id -> quantity held; set by the UI slice.
var held_provider: Callable = Callable()
## `Callable() -> Dictionary` of material -> slabs still placeable out of broken items (Phase 370); set by the UI slice.
var credit_provider: Callable = Callable()
## `Callable() -> Dictionary` of skill key -> tier name; set by the UI slice.
var tier_provider: Callable = Callable()
## Phase 229 — `Callable() -> String`: the item the local player wields (held, else worn main hand; "" bare).
var weapon_provider: Callable = Callable()
## `Callable() -> String`: this machine's player id; gear changes of other players are ignored when set.
var local_player_provider: Callable = Callable()
## Phase 310 — (item_id) -> [left, max] of the instance work wears (Phase 309 holds an item, wear lands on its most-worn usable copy), [] when it has no durability.
var durability_provider: Callable = Callable()

## Items the player took off the bar by hand: auto-fill leaves them out until they are used up.
var _declined: Dictionary = {}
## #1011 — food ids seen in the pack while on the bar, and the last unit of one being eaten: id -> ticks (ms).
var _food_held: Dictionary = {}
var _eating: Dictionary = {}
## How long after this machine asked to eat its last unit the pack may still answer.
const EATING_MS := 5000
var _buttons: Array = []
var _keys: Array = []
var _bars: Array = []   # Phase 310 — one durability ColorRect per box
var _row1: HBoxContainer = null
var _row2: HBoxContainer = null
var _more: Button = null
var _menu: PopupMenu = null
var _menu_slot: int = -1
## Box waiting for its shortcut key (-1 = none).
var _binding: int = -1

func _init() -> void:
	name = "Hotbar"
	add_theme_constant_override("separation", 4)
	alignment = BoxContainer.ALIGNMENT_BEGIN
	for i in SLOT_COUNT:
		slots.append("")
		binds.append(0)

func build() -> void:
	# Phase 229 — the skill boxes dim by the wielded weapon: redraw when the held item or the worn set changes.
	GameBus.held_item_synced.connect(_on_gear_changed)
	GameBus.equipment_changed.connect(_on_gear_changed)
	GameBus.player_identity_assigned.connect(_on_identity_assigned)
	# Row 1 (keys 1-9) is created first so `_buttons[i]` is box i; it is always visible and the
	# optional second row sits below it. The arrow's column is mirrored by a spacer so the rows align.
	_row1 = _make_row(0, COLUMNS)
	add_child(_row1)
	_more = Button.new()
	_more.custom_minimum_size = Vector2(MORE_PX, SLOT_PX)
	_more.focus_mode = Control.FOCUS_NONE
	_more.pressed.connect(func(): set_expanded(not expanded))
	_row1.add_child(_more)
	_row2 = _make_row(COLUMNS, SLOT_COUNT)
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(MORE_PX, SLOT_PX)
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_row2.add_child(spacer)
	add_child(_row2)
	_menu = PopupMenu.new()
	_menu.add_item(I18n.t("hotbar.menu_set"), 0)
	_menu.add_item(I18n.t("hotbar.menu_clear"), 1)
	_menu.add_item(I18n.t("hotbar.menu_empty"), 2)
	_menu.id_pressed.connect(_on_menu_pressed)
	add_child(_menu)
	load_state()
	_render()   # not refresh(): the inventory may not be wired yet, and nothing held would empty the saved boxes

func _make_row(from: int, to: int) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 4)
	for i in range(from, to):
		var b := Button.new()
		b.custom_minimum_size = Vector2(SLOT_PX, SLOT_PX)
		b.focus_mode = Control.FOCUS_NONE
		b.clip_text = true
		b.expand_icon = true
		b.add_theme_font_size_override("font_size", 14)
		b.pressed.connect(activate.bind(i))
		b.gui_input.connect(_on_slot_gui_input.bind(i))
		b.set_drag_forwarding(_get_drag.bind(i, b), _can_drop, _drop.bind(i))
		var key := Label.new()
		key.position = Vector2(4.0, 1.0)
		key.mouse_filter = Control.MOUSE_FILTER_IGNORE
		key.add_theme_font_size_override("font_size", 11)
		key.add_theme_color_override("font_color", Color(1.0, 0.85, 0.3))
		key.add_theme_color_override("font_outline_color", Color(0, 0, 0))
		key.add_theme_constant_override("outline_size", 3)
		b.add_child(key)
		var bar := ColorRect.new()   # Phase 310 — thin durability bar along the bottom, hidden at full
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bar.visible = false
		var mark := Label.new()
		mark.text = BAR_BROKEN_MARK
		mark.visible = false
		mark.position = Vector2(SLOT_PX - 24.0, -SLOT_PX + 12.0)
		mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
		mark.add_theme_color_override("font_color", Color(0.9, 0.2, 0.2))
		mark.add_theme_color_override("font_outline_color", Color(0, 0, 0))
		mark.add_theme_constant_override("outline_size", 3)
		bar.add_child(mark)
		b.add_child(bar)
		_bars.append(bar)
		row.add_child(b)
		_buttons.append(b)
		_keys.append(key)
	return row

# ---------------------------------------------------------------------------
# Pure helpers
# ---------------------------------------------------------------------------

## What using an entry does: a placeable block, a wearable, a skill, or nothing.
static func kind_of(entry: String, materials: Dictionary, equip_slot: String) -> String:
	if entry == "":
		return KIND_NONE
	if is_skill(entry):
		return KIND_SKILL
	if materials.has(entry):
		return KIND_BLOCK
	if equip_slot != "":
		return KIND_GEAR
	if VehicleRules.is_vehicle_item(entry):
		return KIND_VEHICLE
	if StationRules.is_station_item(entry):
		return KIND_STATION
	return KIND_NONE

static func is_skill(entry: String) -> bool:
	return entry.begins_with(SKILL_PREFIX)

## #712 — true when pressing a box holding `entry` sends anything: a combat skill (its ability is resolved by the host).
static func fires(entry: String) -> bool:
	return is_skill(entry) and GearTiers.is_combat_skill(skill_key(entry))

static func skill_key(entry: String) -> String:
	return entry.trim_prefix(SKILL_PREFIX)

static func skill_entry(skill: String) -> String:
	return SKILL_PREFIX + skill

## Skill keys of `tiers` (key -> tier name), best tier first, ties by name.
static func ordered_skills(tiers: Dictionary) -> Array:
	var keys: Array = tiers.keys().map(func(k): return str(k))
	keys.sort_custom(func(a, b):
		var ra := SkillTiers.rank(str(tiers.get(a, "novice")))
		var rb := SkillTiers.rank(str(tiers.get(b, "novice")))
		return ra > rb if ra != rb else a < b)
	return keys

## The next box contents. A box whose ITEM is no longer held empties; a skill stays, and so does a food (Phase 341: the
## next catch goes back where the eaten one was) unless `gone` names it as sold, traded or stored away. Every held
## item for which `usable.call(id)` is true, that is not yet on the bar and was not taken
## off by hand (`declined`), takes the first free box of the bottom row, in sorted order, so the
## result is deterministic. Boxes never reshuffle.
static func fill(current: Array, held: Dictionary, usable: Callable, declined: Dictionary = {}, credit: Dictionary = {}, gone: Dictionary = {}) -> Array:
	var out: Array = []
	for i in SLOT_COUNT:
		var id := str(current[i]) if i < current.size() else ""
		# Phase 341 — an eaten-up food keeps its box: auto-fill would never put it back.
		var keep := id != "" and (is_skill(id) or int(held.get(id, 0)) > 0 or credit.has(id) or (ConsumableRules.is_edible(id) and not gone.has(id)))
		out.append(id if keep else "")
	var keys: Array = held.keys()
	for key in credit:   # Phase 370: a broken item still places
		if not held.has(key):
			keys.append(key)
	keys.sort()
	for key in keys:
		var id := str(key)
		if (int(held.get(key, 0)) <= 0 and not credit.has(key)) or out.has(id) or declined.has(id) or not bool(usable.call(id)):
			continue
		var free := out.find("")
		if free == -1 or free >= COLUMNS:
			break
		out[free] = id
	return out

## `slots` with `entry` in box `index`; if it was in another box it moves (never twice on the bar).
static func place(current: Array, index: int, entry: String) -> Array:
	var out := current.duplicate()
	if index < 0 or index >= SLOT_COUNT:
		return out
	for i in out.size():
		if entry != "" and out[i] == entry:
			out[i] = ""
	out[index] = entry
	return out

static func swap(current: Array, a: int, b: int) -> Array:
	var out := current.duplicate()
	if a < 0 or b < 0 or a >= SLOT_COUNT or b >= SLOT_COUNT:
		return out
	var tmp = out[a]
	out[a] = out[b]
	out[b] = tmp
	return out

## Phase 196 — the key the gesture wheel is bound to now (kept by `GesturePanel`): reserved like the
## built-in keys, so a rebound wheel key cannot also fire a box.
static var gesture_key: int = KEY_Q

## Whether a key may become a box shortcut: a letter, a digit 0, or a function key that the game has
## not claimed.
static func bind_allowed(keycode: int) -> bool:
	return keycode != gesture_key and free_key(keycode)

## A letter, a digit 0 or a function key that no built-in action claims (the wheel key aside).
static func free_key(keycode: int) -> bool:
	if RESERVED_KEYS.has(keycode):
		return false
	return (keycode >= KEY_A and keycode <= KEY_Z) or keycode == KEY_0 or (keycode >= KEY_F1 and keycode <= KEY_F12)

## The box a bottom-row digit key fires: KEY_1 -> 0 ... KEY_9 -> 8, else -1.
static func digit_slot(keycode: int) -> int:
	var idx := keycode - KEY_1
	return idx if idx >= 0 and idx < COLUMNS else -1

## The second-row box bound to `keycode`, or -1.
static func slot_for_key(bound: Array, keycode: int) -> int:
	if keycode == 0:
		return -1
	for i in range(COLUMNS, SLOT_COUNT):
		if int(bound[i]) == keycode:
			return i
	return -1

## What the box does, for the line above the row and the tooltip.
static func hint_for(entry: String, kind: String, tier: String = "") -> String:
	match kind:
		KIND_BLOCK:
			return I18n.t("hotbar.hint_block", [I18n.content("item", entry)])
		KIND_GEAR:
			return I18n.t("hotbar.hint_gear", [I18n.content("item", entry)])
		KIND_SKILL:
			return I18n.t("hotbar.hint_skill", [I18n.content("skill", skill_key(entry)), (" (%s)" % tier) if tier != "" else ""])
	if ConsumableRules.is_edible(entry):   # Phase 341: food and drink put on the bar by hand
		return I18n.t("hotbar.hint_use", [I18n.content("item", entry)])
	return I18n.content("item", entry)

## Phase 229 — a skill box's state: { available, ability, tier_needed, reason }. A combat skill fires its highest
## ability the skill tier and the weapon both reach (`GearTiers.best_usable`); the box is unavailable when the
## skill reaches none, or the weapon reaches none of those it does (`tier_needed` is then the tier the box would
## need). #712 — any other skill has no action to fire yet (nothing resolves it, on the host or a client): its box is
## unavailable with NO_ACTION_REASON, and pressing it does nothing. It still grows from play.
const NO_ACTION_REASON := "hotbar.skill_no_action"
static func skill_box_state(skill: String, tier: String, weapon: Variant) -> Dictionary:
	if not GearTiers.is_combat_skill(skill):
		return { "available": false, "ability": "", "tier_needed": "", "reason": NO_ACTION_REASON }
	var ability := GearTiers.best_usable(skill, tier, weapon)
	if ability == "":
		var rows: Array = GearTiers.abilities_of(skill)
		var first: String = str((rows[0] as Dictionary)["tier"]) if not rows.is_empty() else ""
		return { "available": false, "ability": "", "tier_needed": first,
			"reason": "%s:%s:%s" % [GearTiers.SKILL_REFUSAL, skill, first] }
	var reason := GearTiers.check_ability(ability, tier, weapon)
	return { "available": reason == "", "ability": ability,
		"tier_needed": "" if reason == "" else str(GearTiers.ability_spec(ability).get("tier", "")), "reason": reason }

## Parse the saved state. Anything malformed falls back to an empty bar rather than injecting junk.
static func parse_state(text: String) -> Dictionary:
	var out := {"slots": [], "binds": [], "expanded": false}
	for i in SLOT_COUNT:
		out["slots"].append("")
		out["binds"].append(0)
	var json := JSON.new()
	if json.parse(text) != OK or not (json.data is Dictionary):
		return out
	var d: Dictionary = json.data
	var s = d.get("slots", null)
	if s is Array:
		for i in mini(s.size(), SLOT_COUNT):
			if s[i] is String and (s[i] as String).length() <= MAX_ENTRY_LEN:
				out["slots"][i] = s[i]
	var b = d.get("binds", null)
	if b is Array:
		for i in mini(b.size(), SLOT_COUNT):
			if (b[i] is float or b[i] is int) and i >= COLUMNS and bind_allowed(int(b[i])):
				out["binds"][i] = int(b[i])
	var ex = d.get("expanded", false)
	out["expanded"] = ex is bool and ex
	return out

static func state_to_json(slot_list: Array, bind_list: Array, is_expanded: bool) -> String:
	return JSON.stringify({"slots": slot_list, "binds": bind_list, "expanded": is_expanded})

# ---------------------------------------------------------------------------
# State
# ---------------------------------------------------------------------------

func selected_item() -> String:
	return str(slots[selected])

func kind_at(index: int) -> String:
	var entry := str(slots[index])
	return kind_of(entry, GameData.MATERIALS, "" if is_skill(entry) else _equip_slot(entry))

static func _equip_slot(item_id: String) -> String:
	return EquipmentRules.slot_of(item_id, GameData.ITEMS)

func _is_usable(item_id: String) -> bool:
	return kind_of(item_id, GameData.MATERIALS, _equip_slot(item_id)) != KIND_NONE

## A click or key on a box: a skill fires, anything else becomes the selection.
## #712 — only a skill with an action fires (a combat skill: `CombatWiring.on_skill_slot_triggered` sends the host an
## ability intent); a box of any other skill is drawn dimmed with NO_ACTION_REASON and a press does nothing.
func activate(index: int) -> void:
	if index < 0 or index >= SLOT_COUNT:
		return
	var entry := str(slots[index])
	if is_skill(entry):
		if not fires(entry):
			return
		GameBus.skill_slot_triggered.emit(index, skill_key(entry))
		_flash(index)
		return
	select_slot(index)

func select_slot(index: int) -> void:
	selected = clampi(index, 0, SLOT_COUNT - 1)
	_render()
	_announce_selection()

## Tell listeners what the selected box holds: `slot_selected`, and (Phase 268) the station item that arms the
## player's placement ghost ("" disarms it). Called whenever the selected box or its item changes, so an item
## filled into or taken out of the selected box arms or disarms the ghost without a re-select.
func _announce_selection() -> void:
	slot_selected.emit(selected, selected_item())
	GameBus.hotbar_station_selected.emit(selected_item() if kind_at(selected) == KIND_STATION else "")
	GameBus.hotbar_vehicle_selected.emit(selected_item() if kind_at(selected) == KIND_VEHICLE else "")
	# Phase 280 — the selected item is the held item. Phase 367: an empty box is an empty hand; a skill box sends its
	# entry, for which the host holds the worn main hand (casting keeps the weapon in hand).
	GameBus.held_item_intent.emit(_intent_item(), "")

## Phase 314 — a (re)join starts with empty hands on both sides: the selected box is held again without a re-select.
func _on_identity_assigned(_player_id: String) -> void:
	GameBus.held_item_intent.emit(_intent_item(), "")

func _intent_item() -> String:
	return "" if kind_at(selected) == KIND_NONE else selected_item()

## Select the box holding `item_id`, without re-announcing when it already is selected.
func select_item(item_id: String) -> bool:
	var idx := slots.find(item_id)
	if idx == -1:
		return false
	if idx != selected:
		select_slot(idx)
	return true

func set_expanded(open: bool) -> void:
	expanded = open
	_render()
	save_state()

## Re-read what is held, update the boxes, and re-announce the selection if its item changed.
func refresh() -> void:
	var held: Dictionary = held_provider.call() if held_provider.is_valid() else {}
	var credit := _credit()
	for id in _declined.keys():
		if int(held.get(id, 0)) <= 0 and not credit.has(id):
			_declined.erase(id)
	var before := selected_item()
	slots = fill(slots, held, _is_usable, _declined, credit, _food_gone(held))
	_render(held)
	if selected_item() != before:
		_announce_selection()

## This machine's player asks to eat one `item_id` (called before the unit leaves the pack).
func note_eating(item_id: String) -> void:
	if held_provider.is_valid() and int((held_provider.call() as Dictionary).get(item_id, 0)) == 1:
		_eating[item_id] = Time.get_ticks_msec()

## The foods on the bar whose last unit left the pack since the last refresh other than by being eaten.
func _food_gone(held: Dictionary) -> Dictionary:
	var gone := {}
	for entry: Variant in slots:
		var id := str(entry)
		if not ConsumableRules.is_edible(id):
			continue
		if int(held.get(id, 0)) > 0:
			_food_held[id] = true
		elif _food_held.erase(id):
			if Time.get_ticks_msec() - int(_eating.get(id, -EATING_MS)) >= EATING_MS:
				gone[id] = true
			_eating.erase(id)
	return gone

## Phase 370 — `{ material: slabs }` still placeable out of broken items.
func _credit() -> Dictionary:
	return credit_provider.call() if credit_provider.is_valid() else {}

## Empty a box by hand. An item taken off stays off until it is used up.
func clear_slot(index: int) -> void:
	if index < 0 or index >= SLOT_COUNT:
		return
	var entry := str(slots[index])
	if entry != "" and not is_skill(entry):
		_declined[entry] = true
	_set_slots(place(slots, index, ""))

## Put `entry` (an item id or `skill:<Key>`) into a box.
## An item it displaces counts as taken off by hand, so `fill` does not put it straight back in the next free box.
func assign(index: int, entry: String) -> void:
	_declined.erase(entry)
	if index >= 0 and index < SLOT_COUNT:
		var displaced := str(slots[index])
		if displaced != "" and displaced != entry and not is_skill(displaced):
			_declined[displaced] = true
	_set_slots(place(slots, index, entry))
	GameBus.tutorial_event.emit("hotbar_bound", {})   # Phase 186

func _set_slots(next: Array) -> void:
	var before := selected_item()
	slots = next
	_render()
	save_state()
	if selected_item() != before:
		_announce_selection()

# ---------------------------------------------------------------------------
# Keys
# ---------------------------------------------------------------------------

## Offer a key press to the bar. Returns true when it was used (a box fired, or a shortcut was
## being chosen), so the caller can stop other handlers from also reacting.
func handle_key(event: InputEventKey) -> bool:
	if not event.pressed or event.echo:
		return false
	var keycode := int(event.keycode)
	var modified: bool = event.ctrl_pressed or event.alt_pressed or event.meta_pressed
	if _binding >= 0:
		if modified and keycode != KEY_ESCAPE:   # Esc (even with a modifier) still cancels
			return true   # Phase 214: a box key is a bare key; Alt+letter is a window, never a binding
		_finish_binding(keycode)
		return true
	if modified:
		return false
	var d := digit_slot(keycode)
	if d != -1:
		activate(d)
		return true
	var s := slot_for_key(binds, keycode)
	if s != -1:
		activate(s)
		return true
	return false

func is_binding() -> bool:
	return _binding >= 0

func begin_binding(index: int) -> void:
	if index < COLUMNS or index >= SLOT_COUNT:
		return   # the bottom row is fixed to 1-9
	_binding = index
	set_expanded(true)
	_render()
	notice.emit(I18n.t("hotbar.press_key"))

func _finish_binding(keycode: int) -> void:
	var index := _binding
	_binding = -1
	if keycode == KEY_ESCAPE:
		pass
	elif keycode == KEY_BACKSPACE:
		binds[index] = 0
	elif bind_allowed(keycode):
		for i in SLOT_COUNT:
			if int(binds[i]) == keycode:
				binds[i] = 0
		binds[index] = keycode
	else:
		notice.emit(I18n.t("hotbar.key_taken", [OS.get_keycode_string(keycode)]))
		_binding = index
		return
	save_state()
	_render()

# ---------------------------------------------------------------------------
# Mouse: menu, drag and drop
# ---------------------------------------------------------------------------

func _on_slot_gui_input(event: InputEvent, index: int) -> void:
	if not (event is InputEventMouseButton) or not event.pressed or event.button_index != MOUSE_BUTTON_RIGHT:
		return
	_menu_slot = index
	_menu.set_item_disabled(0, index < COLUMNS)
	_menu.set_item_disabled(1, index < COLUMNS or int(binds[index]) == 0)
	_menu.set_item_disabled(2, str(slots[index]) == "")
	_menu.position = Vector2i(get_viewport().get_mouse_position()) if is_inside_tree() else Vector2i.ZERO
	_menu.popup()
	accept_event()

func _on_menu_pressed(id: int) -> void:
	match id:
		0:
			begin_binding(_menu_slot)
		1:
			binds[_menu_slot] = 0
			save_state()
			_render()
		2:
			clear_slot(_menu_slot)

func _get_drag(_at: Vector2, index: int, source: Control) -> Variant:
	var entry := str(slots[index])
	if entry == "":
		return null
	var label := Label.new()
	label.text = I18n.content("skill", skill_key(entry)) if is_skill(entry) else I18n.content("item", entry)
	source.set_drag_preview(label)
	var payload := {"kind": "hotbar", "from": index, "id": entry}
	drag_began.emit(payload)
	return payload

func _can_drop(_at: Vector2, data: Variant) -> bool:
	return data is Dictionary and ["item", "skill", "hotbar"].has(str(data.get("kind", ""))) and str(data.get("id", "")) != ""

func _drop(_at: Vector2, data: Variant, index: int) -> void:
	if not _can_drop(_at, data):
		return
	match str(data["kind"]):
		"item":
			assign(index, str(data["id"]))
		"skill":
			assign(index, skill_entry(str(data["id"])))
		"hotbar":
			_set_slots(swap(slots, int(data["from"]), index))

# ---------------------------------------------------------------------------
# Persistence
# ---------------------------------------------------------------------------

func save_state() -> void:
	if save_path == "":
		return
	var f := FileAccess.open(save_path, FileAccess.WRITE)
	if f != null:
		f.store_string(state_to_json(slots, binds, expanded))

func load_state() -> void:
	if save_path == "" or not FileAccess.file_exists(save_path):
		return
	var parsed := parse_state(FileAccess.get_file_as_string(save_path))
	slots = parsed["slots"]
	binds = parsed["binds"]
	expanded = bool(parsed["expanded"])

# ---------------------------------------------------------------------------
# Drawing
# ---------------------------------------------------------------------------

func _flash(index: int) -> void:
	if index >= _buttons.size() or not is_inside_tree():
		return
	var b: Button = _buttons[index]
	b.modulate = Color(1.6, 1.5, 0.8)
	create_tween().tween_property(b, "modulate", Color.WHITE, FLASH_SECONDS)

func _key_text(index: int) -> String:
	if index < COLUMNS:
		return str(index + 1)
	if _binding == index:
		return "…"
	var k := int(binds[index])
	return OS.get_keycode_string(k) if k != 0 else ""

## The held item or the worn set changed: redraw the skill boxes (they dim by the wielded weapon).
func _on_gear_changed(player_id: String, _what: Variant) -> void:
	if not GearTiers.is_local_change(player_id, local_player_provider):
		return
	if not _buttons.is_empty():
		_render()

## The language changed: re-render the tooltips.
func relocalize() -> void:
	if _menu != null:
		_menu.set_item_text(0, I18n.t("hotbar.menu_set"))
		_menu.set_item_text(1, I18n.t("hotbar.menu_clear"))
		_menu.set_item_text(2, I18n.t("hotbar.menu_empty"))
	_render()

func _render(held: Dictionary = {}) -> void:
	if held.is_empty() and held_provider.is_valid():
		held = held_provider.call()
	var tiers: Dictionary = tier_provider.call() if tier_provider.is_valid() else {}
	var credit := _credit()
	var weapon: Variant = weapon_provider.call() if weapon_provider.is_valid() else ""
	if _row2 != null:
		_row2.visible = expanded
	if _more != null:
		_more.text = "▴" if expanded else "▾"
		_more.tooltip_text = I18n.t("hotbar.fewer") if expanded else I18n.t("hotbar.more_boxes")
	for i in _buttons.size():
		var b: Button = _buttons[i]
		var entry := str(slots[i])
		var picked := i == selected
		b.add_theme_stylebox_override("normal", _box(picked, false))
		b.add_theme_stylebox_override("hover", _box(picked, true))
		b.add_theme_stylebox_override("pressed", _box(picked, true))
		b.icon = null
		(_keys[i] as Label).text = _key_text(i)
		_draw_durability(i, entry)
		if entry == "":
			b.text = ""
			b.tooltip_text = ""
			b.modulate = Color.WHITE
			continue
		var kind := kind_at(i)
		if kind == KIND_SKILL:
			var skill := skill_key(entry)
			b.text = I18n.content("skill", skill).substr(0, 4)
			b.tooltip_text = hint_for(entry, kind, str(tiers.get(skill, "")))
			var state := skill_box_state(skill, str(tiers.get(skill, "novice")), weapon)
			b.modulate = Color.WHITE if bool(state["available"]) else DIMMED
			if not bool(state["available"]):
				b.tooltip_text += "\n" + I18n.reason_text(str(state["reason"]))
			continue
		b.modulate = DIMMED if ConsumableRules.is_edible(entry) and int(held.get(entry, 0)) <= 0 else Color.WHITE
		var slabs := int(credit.get(entry, 0))
		var tex: Texture2D = icon_loader.call(entry) if icon_loader.is_valid() else null
		var count := ("×%d" % int(held.get(entry, 0))) if kind == KIND_BLOCK or ConsumableRules.is_edible(entry) else ""
		if slabs > 0 and int(held.get(entry, 0)) <= 0:
			count = "+%d" % slabs   # Phase 370: no whole item left, but these slabs still place
		if tex != null:
			b.icon = tex
			b.text = count
			b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
			b.vertical_icon_alignment = VERTICAL_ALIGNMENT_TOP
		else:
			b.text = ("%s\n%s" % [I18n.content("item", entry).substr(0, 1).to_upper(), count]).strip_edges()
		b.tooltip_text = hint_for(entry, kind)
		if slabs > 0:
			b.tooltip_text += "\n" + I18n.t("hotbar.slabs_left", [slabs])

func _box(picked: bool, hover: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = (COLOR_SELECTED if picked else COLOR_IDLE).lightened(0.08 if hover else 0.0)
	sb.border_color = BORDER_SELECTED if picked else BORDER_IDLE
	sb.set_border_width_all(3 if picked else 1)
	sb.set_corner_radius_all(4)
	return sb

# ---------------------------------------------------------------------------
# Phase 310 — durability bar
# ---------------------------------------------------------------------------

const BAR_PX := 4.0
const BAR_BROKEN_MARK := "✖"

## Share of durability left (0..1), or -1 when the item has none.
static func durability_share(cur: float, max_d: float) -> float:
	if cur < 0.0 or max_d <= 0.0:
		return -1.0
	return clampf(cur / max_d, 0.0, 1.0)

## Green above half, yellow above a quarter, red below.
static func durability_color(share: float) -> Color:
	if share > 0.5:
		return Color(0.3, 0.8, 0.3)
	if share > 0.25:
		return Color(0.95, 0.8, 0.2)
	return Color(0.9, 0.2, 0.2)

func _draw_durability(index: int, entry: String) -> void:
	var bar: ColorRect = _bars[index]
	bar.visible = false
	if entry == "" or is_skill(entry) or not durability_provider.is_valid():
		return
	var d: Array = durability_provider.call(entry)
	if d.size() < 2:
		return
	var share := durability_share(float(d[0]), float(d[1]))
	if share < 0.0 or share >= 1.0:
		return
	var w := SLOT_PX - 8.0
	var broken := share <= 0.0
	bar.color = durability_color(share)
	bar.position = Vector2(4.0, SLOT_PX - BAR_PX - 3.0)
	bar.size = Vector2(w if broken else maxf(share * w, 1.0), BAR_PX)
	bar.visible = true
	(bar.get_child(0) as Label).visible = broken   # the broken mark

## The bar of box `index` (the tests read its fill).
func durability_bar_at(index: int) -> ColorRect:
	return _bars[index]
