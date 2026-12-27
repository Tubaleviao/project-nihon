extends VBoxContainer
## Phase 337 — the options window's key rows: Back up key and Restore key over `KeyBackup`. A file dialog picks the path,
## a passphrase dialog seals or opens; a restore shows the backup's fingerprint and replaces the key only after the confirm.
## Presentation only: the sealing is `KeyBackup`; every text is an `options.*` catalog key.
## #899 — the key folder is the running game's (`identity_dir`, from `--identity-dir` through `KeyBackup.identity_dir`
## unless the window sets one), a backup path gets `.json` when the player left it off, and the seal or open (200,000
## PBKDF2 rounds) runs on a worker thread while the rows show a busy line, so the window never freezes.

const KeyBackup := preload("res://src/networking/key_backup.gd")
const I18n := preload("res://src/core/i18n.gd")

var _backup_button: Button = null
var _restore_button: Button = null
var _status: Label = null
var _file_dialog: FileDialog = null
var _pass_dialog: ConfirmationDialog = null
var _pass_edit: LineEdit = null
var _pass_note: Label = null
var _path := ""
var _restoring := false
## #899 — the folder whose key is backed up or replaced; "" means the game's (`KeyBackup.identity_dir`).
var identity_dir := ""
## #899 — off only in the suite, which runs a job in step to read its result without frames.
var threaded := true
var _job: Thread = null
var _job_restoring := false
## #899 — set when a job ends: `{ restoring, error, fingerprint }`; read by `last_result()`.
var _result: Dictionary = {}

const BACKUP_EXTENSION := "json"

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
	set_process(false)

## The key folder this window works on.
func key_dir() -> String:
	return identity_dir if identity_dir != "" else KeyBackup.identity_dir

## #899 — a backup path with the `.json` the file dialog filters on, added when the player typed a name without it.
static func backup_path(path: String) -> String:
	if path == "" or path.get_extension().to_lower() == BACKUP_EXTENSION:
		return path
	return path + "." + BACKUP_EXTENSION

func relocalize() -> void:
	_backup_button.text = I18n.t("options.key_backup")
	_restore_button.text = I18n.t("options.key_restore")
	_pass_edit.placeholder_text = I18n.t("options.key.passphrase")

func _pick(restoring: bool) -> void:
	if busy():
		return
	_restoring = restoring
	_say("")
	_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE if restoring else FileDialog.FILE_MODE_SAVE_FILE
	_file_dialog.title = I18n.t("options.key.restore_title" if restoring else "options.key.backup_title")
	_file_dialog.popup_centered_ratio(0.6)

func _on_file(path: String) -> void:
	_path = path if _restoring else backup_path(path)
	_pass_edit.text = ""
	_pass_dialog.title = I18n.t("options.key.restore_title" if _restoring else "options.key.backup_title")
	if _restoring:
		var info := KeyBackup.inspect(FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else "")
		if str(info["error"]) != "":
			_say(I18n.t(str(info["error"])))
			return
		_pass_note.text = I18n.t("options.key.restore_ask", [str(info["fingerprint"])])
	else:
		_pass_note.text = I18n.t("options.key.passphrase_rule", [KeyBackup.MIN_PASSPHRASE_CHARS, KeyBackup.MIN_DISTINCT_CHARS])
	_pass_dialog.popup_centered()

func _on_confirm() -> void:
	var pass_text := _pass_edit.text
	_pass_edit.text = ""
	start_job(_restoring, _path, pass_text)

## #899 — seal or open on a worker thread (in step when `threaded` is off); the buttons wait and a busy line shows
## until `_process` sees the job end. Returns false when a job is already running.
func start_job(restoring: bool, path: String, passphrase: String) -> bool:
	if busy():
		return false
	_job_restoring = restoring
	_result = {}
	var dir := key_dir()
	if not threaded:
		_finish(_run(restoring, dir, path, passphrase))
		return true
	_set_busy(true)
	_say(I18n.t("options.key.working_restore" if restoring else "options.key.working_backup"))
	_job = Thread.new()
	_job.start(_run.bind(restoring, dir, path, passphrase))
	set_process(true)
	return true

## The job itself, on the worker: only `KeyBackup`'s statics and the files, nothing of the scene tree.
static func _run(restoring: bool, dir: String, path: String, passphrase: String) -> Dictionary:
	if restoring:
		var res := KeyBackup.restore(dir, path, passphrase)
		return { "error": str(res["error"]), "fingerprint": str(res["fingerprint"]) }
	return { "error": KeyBackup.back_up(dir, path, passphrase), "fingerprint": "" }

func _process(_delta: float) -> void:
	if _job == null:
		set_process(false)
		return
	if _job.is_alive():
		return
	_finish(_job.wait_to_finish())

func _finish(res: Dictionary) -> void:
	_job = null
	set_process(false)
	_set_busy(false)
	_result = { "restoring": _job_restoring, "error": str(res.get("error", "")), "fingerprint": str(res.get("fingerprint", "")) }
	var err := str(_result["error"])
	if err != "":
		_say(I18n.t(err))
	elif _job_restoring:
		_say(I18n.t("options.key.restore_done", [str(_result["fingerprint"])]))
	else:
		_say(I18n.t("options.key.backup_done"))

## Whether a seal or open is running.
func busy() -> bool:
	return _job != null

## The last finished job: `{ restoring, error, fingerprint }`, `{}` before any.
func last_result() -> Dictionary:
	return _result.duplicate()

func status_text() -> String:
	return _status.text if _status.visible else ""

func _set_busy(on: bool) -> void:
	_backup_button.disabled = on
	_restore_button.disabled = on

## A window closed mid-job still waits for its worker (a Thread must be joined before it is freed).
func _exit_tree() -> void:
	if _job != null:
		_finish(_job.wait_to_finish())

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _job != null:
		_job.wait_to_finish()
		_job = null

func _say(text: String) -> void:
	_status.text = text
	_status.visible = text != ""
