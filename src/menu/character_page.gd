extends RefCounted
## Phase 364 — the main menu's Characters page: the player's profiles (`ProfileStore`), Play (needs a selection),
## Create (the creation screen inside the menu, its doll from a standalone CharacterSlice), Delete with a
## confirmation, and Back. Play with a profile opens the worlds page, whose choices then carry it.
##
## Presentation only, like the rest of the menu: a profile is checked with `CreationRules` (name and choice; the
## per-host taken-name check happens on the host) and saved on this machine.

const I18n := preload("res://src/core/i18n.gd")
const CreationRules := preload("res://src/character/creation_rules.gd")
const CreationScreen := preload("res://src/ui/creation_screen.gd")
const CharacterSlice := preload("res://src/character/character_slice.gd")
const ProfileStoreScript := preload("res://src/character/profile_store.gd")

var menu: Node = null   # the MainMenu (owns this page)
## Where profiles live: "" is ProfileStore's own root (tests use a temp folder).
var root: String = ""

var _list: VBoxContainer = null
var _play: Button = null
var _delete: Button = null
var _selected: String = ""
var _rows: Dictionary = {}   # id → Button
var _confirm_label: Label = null
var _pending_delete: String = ""
var screen: CreationScreen = null
var _doll: CharacterSlice = null
## A closed screen waiting to be freed: it closes from inside its own signal (`created`, `back_requested`), where it
## cannot be freed, so it leaves the tree then and is freed by `flush` (the menu's next frame, or the menu's exit).
var _retired: Control = null

func _init(owner_menu: Node) -> void:
	menu = owner_menu

func profiles() -> Array:
	return ProfileStoreScript.list(root)

func selected() -> String:
	return _selected

## The selected profile as read back from disk, {} when none.
func selected_profile() -> Dictionary:
	return ProfileStoreScript.load_profile(_selected, root) if _selected != "" else {}

func select(id: String) -> void:
	_selected = id if not ProfileStoreScript.load_profile(id, root).is_empty() else ""
	_sync_buttons()

## Play: open the worlds page for the selected profile. False without one.
func play() -> bool:
	if selected_profile().is_empty():
		return false
	menu.show_page(menu.PAGE_PLAY)
	return true

## What a row reads as: the name, the level (the skill total of its stored deltas) and when it was played last.
static func row_text(p: Dictionary, level: int) -> String:
	if int(p["last_played"]) <= 0:
		return I18n.t("menu.character.row_never", [str(p["name"]), str(level)])
	return I18n.t("menu.character.row", [str(p["name"]), str(level), I18n.date(int(p["last_played"]))])

# ---------------------------------------------------------------------------
# Create: the creation screen inside the menu
# ---------------------------------------------------------------------------

func open_create() -> void:
	close_create()
	_doll = CharacterSlice.new()
	_doll.name = "CreationDollSlice"
	menu.add_child(_doll)
	var doll := _doll
	screen = CreationScreen.new()
	screen.menu_mode = true
	screen.closable = true
	screen.visual_builder = func(c: Dictionary) -> Node3D:
		return doll.build_avatar("creation_doll", doll.deserialize_appearance(doll.creation_recipe(c)))["root"]
	screen.palette = doll.palette_color
	screen.created.connect(save_creation)
	screen.back_requested.connect(cancel_create)
	menu.overlay_parent().add_child(screen)
	menu.show_page(menu.PAGE_CREATE)

## The screen's choice: checked, saved as a new profile and shown selected. Returns the refusal reason ("" saved).
func save_creation(c: Dictionary) -> String:
	var reason := CreationRules.creation_refusal(CreationRules.intent_fields(c))
	if reason == "" and ProfileStoreScript.name_in_use(str(c.get("name", "")), root):
		reason = ProfileStoreScript.R_NAME_PROFILE   # Phase 364 review: one name, one local profile
	var p := ProfileStoreScript.make(CreationRules.intent_fields(c)) if reason == "" else {}
	if reason == "" and not ProfileStoreScript.save(p, root):
		reason = "write"
	if reason != "":
		if screen != null:
			if reason == "write":
				screen._error.text = I18n.t("menu.character.error_write")
			else:
				screen.show_refusal(reason)
		return reason
	close_create()
	menu.show_page(menu.PAGE_CHARACTERS)
	select(str(p["id"]))
	return ""

func cancel_create() -> void:
	close_create()
	menu.show_page(menu.PAGE_CHARACTERS)

## Close the screen and free its doll's slice (leaving the page, or the menu); the screen is freed by `flush`.
func close_create() -> void:
	flush()
	if screen != null and is_instance_valid(screen):
		if screen.get_parent() != null:
			screen.get_parent().remove_child(screen)
		_retired = screen
	screen = null
	if _doll != null and is_instance_valid(_doll):
		if _doll.get_parent() != null:
			_doll.get_parent().remove_child(_doll)
		_doll.free()
	_doll = null

## Free a closed screen (never from inside its own signal).
func flush() -> void:
	if _retired != null and is_instance_valid(_retired):
		_retired.free()
	_retired = null

# ---------------------------------------------------------------------------
# Delete, with a confirmation
# ---------------------------------------------------------------------------

func request_delete(id: String = "") -> void:
	var p := ProfileStoreScript.load_profile(id if id != "" else _selected, root)
	if p.is_empty():
		return
	_pending_delete = str(p["id"])
	menu.show_page(menu.PAGE_CONFIRM_CHARACTER)
	_confirm_label.text = I18n.t("menu.character.delete_confirm", [str(p["name"])])

func pending_delete() -> String:
	return _pending_delete

func confirm_delete() -> bool:
	var ok := _pending_delete != "" and ProfileStoreScript.remove(_pending_delete, root)
	if ok and _pending_delete == _selected:
		_selected = ""
	_pending_delete = ""
	menu.show_page(menu.PAGE_CHARACTERS)
	return ok

func cancel_delete() -> void:
	_pending_delete = ""
	menu.show_page(menu.PAGE_CHARACTERS)

# ---------------------------------------------------------------------------
# Layout
# ---------------------------------------------------------------------------

func build_list(parent: Control) -> Control:
	var box: VBoxContainer = menu._page_box(parent, menu.PAGE_CHARACTERS)
	var head := Label.new()
	head.text = I18n.t("menu.character.title")
	box.add_child(head)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 220)
	box.add_child(scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_list)
	_play = menu._button(box, "menu.character.play", func() -> void: play())
	menu._button(box, "menu.character.create", open_create)
	_delete = menu._button(box, "menu.character.delete", func() -> void: request_delete())
	menu._button(box, "menu.back", func() -> void: menu.show_page(menu.PAGE_HOME))
	_sync_buttons()
	return box

func build_confirm(parent: Control) -> Control:
	var box: VBoxContainer = menu._page_box(parent, menu.PAGE_CONFIRM_CHARACTER)
	_confirm_label = Label.new()
	_confirm_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_confirm_label)
	menu._button(box, "menu.character.delete_yes", func() -> void: confirm_delete())
	menu._button(box, "menu.cancel", cancel_delete)
	return box

func refresh() -> void:
	if _list == null:
		return
	for c in _list.get_children():
		_list.remove_child(c)
		c.free()
	_rows.clear()
	var all := profiles()
	if _selected != "" and all.filter(func(p: Dictionary) -> bool: return str(p["id"]) == _selected).is_empty():
		_selected = ""
	if all.is_empty():
		var none := Label.new()
		none.text = I18n.t("menu.character.none")
		_list.add_child(none)
	for p in all:
		var id := str(p["id"])
		var b := Button.new()
		b.toggle_mode = true
		b.text = row_text(p, ProfileStoreScript.level_of(id, root))
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.pressed.connect(func() -> void: select(id))
		_list.add_child(b)
		_rows[id] = b
	_sync_buttons()

func _sync_buttons() -> void:
	for id in _rows:
		var b: Button = _rows[id]
		if is_instance_valid(b):
			b.set_pressed_no_signal(id == _selected)
	if _play != null:
		_play.disabled = _selected == ""
	if _delete != null:
		_delete.disabled = _selected == ""
