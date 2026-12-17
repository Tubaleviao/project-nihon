extends VBoxContainer
## Phase 337 — the options window's key rows: Back up key and Restore key over `KeyBackup`. A file dialog picks the path,
## a passphrase dialog seals or opens; a restore shows the backup's fingerprint and replaces the key only after the confirm.
## Presentation only: the sealing is `KeyBackup`; every text is an `options.*` catalog key.

const KeyBackup := preload("res://src/networking/key_backup.gd")
const I18n := preload("res://src/core/i18n.gd")

var identity_dir: String = "user://identity/"
var _backup_button: Button = null
var _restore_button: Button = null
var _status: Label = null
var _file_dialog: FileDialog = null
var _pass_dialog: ConfirmationDialog = null
var _pass_edit: LineEdit = null
var _pass_note: Label = null
var _path := ""
var _restoring := false

func _init() -> void:
	name = "key_backup"
	var row := HBoxContainer.new()
	add_child(row)
	_backup_button = Button.new()
	_backup_button.name = "key_backup_button"
	_backup_button.focus_mode = Control.FOCUS_NONE
	_backup_button.pressed.connect(_pick.bind(false))
	row.add_child(_backup_button)
	_restore_button = Button.new()
	_restore_button.name = "key_restore_button"
	_restore_button.focus_mode = Control.FOCUS_NONE
	_restore_button.pressed.connect(_pick.bind(true))
	row.add_child(_restore_button)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.visible = false
	add_child(_status)
	_file_dialog = FileDialog.new()
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.use_native_dialog = true
	_file_dialog.add_filter("*.json")
	_file_dialog.file_selected.connect(_on_file)
	add_child(_file_dialog)
	_pass_dialog = ConfirmationDialog.new()
	var box := VBoxContainer.new()
	_pass_note = Label.new()
	_pass_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_pass_note.custom_minimum_size = Vector2(380, 0)
	box.add_child(_pass_note)
	_pass_edit = LineEdit.new()
	_pass_edit.secret = true
	box.add_child(_pass_edit)
	_pass_dialog.add_child(box)
	_pass_dialog.confirmed.connect(_on_confirm)
	add_child(_pass_dialog)
	relocalize()

func relocalize() -> void:
	_backup_button.text = I18n.t("options.key_backup")
	_restore_button.text = I18n.t("options.key_restore")
	_pass_edit.placeholder_text = I18n.t("options.key.passphrase")

func _pick(restoring: bool) -> void:
	_restoring = restoring
	_say("")
	_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE if restoring else FileDialog.FILE_MODE_SAVE_FILE
	_file_dialog.title = I18n.t("options.key.restore_title" if restoring else "options.key.backup_title")
	_file_dialog.popup_centered_ratio(0.6)

func _on_file(path: String) -> void:
	_path = path
	_pass_edit.text = ""
	_pass_dialog.title = I18n.t("options.key.restore_title" if _restoring else "options.key.backup_title")
	if _restoring:
		var info := KeyBackup.inspect(FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else "")
		if str(info["error"]) != "":
			_say(I18n.t(str(info["error"])))
			return
		_pass_note.text = I18n.t("options.key.restore_ask", [str(info["fingerprint"])])
	else:
		_pass_note.text = I18n.t("options.key.passphrase")
	_pass_dialog.popup_centered()

func _on_confirm() -> void:
	var pass_text := _pass_edit.text
	_pass_edit.text = ""
	if _restoring:
		var res := KeyBackup.restore(identity_dir, _path, pass_text)
		_say(I18n.t(str(res["error"])) if str(res["error"]) != "" \
				else I18n.t("options.key.restore_done", [str(res["fingerprint"])]))
	else:
		var err := KeyBackup.back_up(identity_dir, _path, pass_text)
		_say(I18n.t(err) if err != "" else I18n.t("options.key.backup_done"))

func _say(text: String) -> void:
	_status.text = text
	_status.visible = text != ""
