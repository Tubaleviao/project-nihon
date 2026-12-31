extends PanelContainer
## Phase 351 — the small window of a sign: its owner edits the lines and saves; anyone else reads them. Player text
## is shown as written: never a translation key. Presentation only; `saved` carries what was typed to the host.

const I18n := preload("res://src/core/i18n.gd")
const SignRules := preload("res://src/world/sign_rules.gd")

signal saved(station_id: String, text: String)

var station_id := ""
var editable := false
var _title: Label
var _edit: TextEdit
var _read: Label
var _save: Button
var _close: Button

func _init() -> void:
	name = "SignWindow"
	visible = false
	set_anchors_preset(Control.PRESET_CENTER)
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BOTH
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(320, 0)
	add_child(box)
	_title = Label.new()
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_title)
	_edit = TextEdit.new()
	_edit.custom_minimum_size = Vector2(0, 120)
	box.add_child(_edit)
	_read = Label.new()
	_read.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_read.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	box.add_child(_read)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_child(row)
	_save = Button.new()
	_save.focus_mode = Control.FOCUS_NONE
	_save.pressed.connect(save)
	row.add_child(_save)
	_close = Button.new()
	_close.focus_mode = Control.FOCUS_NONE
	_close.pressed.connect(close)
	row.add_child(_close)

## Show the sign `id` with `text`; `mine` lets this player edit it.
func open(id: String, text: String, mine: bool) -> void:
	station_id = id
	editable = mine
	_title.text = I18n.t("sign.title")
	_save.text = I18n.t("sign.save")
	_close.text = I18n.t("sign.close")
	_edit.visible = mine
	_save.visible = mine
	_read.visible = not mine
	_edit.text = text
	_edit.placeholder_text = I18n.t("sign.hint", [int(SignRules.rules()["maxLines"]), int(SignRules.rules()["maxCharsPerLine"])])
	_read.text = text if text != "" else I18n.t("sign.blank")
	visible = true
	if mine and is_inside_tree():
		_edit.grab_focus()

func typed() -> String:
	return _edit.text

func set_typed(text: String) -> void:
	_edit.text = text

func shown() -> String:
	return _read.text

func save() -> void:
	if editable and station_id != "":
		saved.emit(station_id, _edit.text)
	close()

func close() -> void:
	_edit.release_focus()
	visible = false
	station_id = ""
