extends "res://src/tests/test_support.gd"
## Phase 337 — the player key backup (`KeyBackup`): seal, open, refuse, restore; and the legacy id cache (#863).

const KeyBackup := preload("res://src/networking/key_backup.gd")
const PlayerKey := preload("res://src/networking/player_key.gd")
const Ed25519 := preload("res://src/networking/ed25519_signature.gd")
const I18n := preload("res://src/core/i18n.gd")

const DIR := "user://test_key_backup_337/"
const KeyBackupUI := preload("res://src/ui/key_backup_ui.gd")
const BootWiring := preload("res://src/core/boot_wiring.gd")
const PASS := "correct horse battery"

func register() -> void:
	_run_test("key backup: sealed and opened with the same passphrase gives the same seed and fingerprint", _test_round_trip)
	_run_test("key backup: a wrong passphrase, a flipped byte and an unknown version are refused and keep the key", _test_refusals)
	_run_test("key backup: the file holds no run of the seed, and a low iteration count is refused", _test_audit)
	_run_test("key backup: a restore moves the old key aside, owner-only, and load_or_create returns the restored key", _test_restore)
	_run_test("key backup: a cached legacy id lives with its host's fingerprint; an old cache has none", _test_legacy_cache)
	_run_test("key backup: every new key exists in en and pt_BR", _test_keys)
	_run_test("key backup: #899 a backup path gets .json when the player left it off", _test_backup_path_899)
	_run_test("key backup: #899 the rows work on the game's key folder, which --identity-dir sets", _test_identity_dir_899)
	_run_test("key backup: #899 a backup and a restore from the rows write and replace the key in that folder", _test_rows_in_step_899)
	_run_test("key backup: #899 a threaded job shows a busy line, holds the buttons, refuses a second job and ends with its result", _test_threaded_899)

func _clean() -> void:
	for f in DirAccess.get_files_at(DIR):
		DirAccess.remove_absolute(DIR.path_join(f))
	DirAccess.make_dir_recursive_absolute(DIR)

func _flip_hex(text: String, field: String) -> String:
	var d: Dictionary = JSON.parse_string(text)
	var h: String = d[field]
	d[field] = ("0" if h[0] != "0" else "1") + h.substr(1)
	return JSON.stringify(d)

func _test_round_trip() -> void:
	var key := PlayerKey.ephemeral()
	var text := KeyBackup.seal(key["seed"], PASS)
	assert_true(text != "", "sealed")
	var info := KeyBackup.inspect(text)
	assert_eq(str(info["fingerprint"]), str(key["fingerprint"]), "the fingerprint is readable before the passphrase")
	var opened := KeyBackup.open(text, PASS)
	assert_eq(str(opened["error"]), "", "opens")
	assert_eq(opened["seed"], key["seed"], "same seed")
	assert_eq(PlayerKey.keyed(opened["seed"], false)["fingerprint"], key["fingerprint"], "same fingerprint")

func _test_refusals() -> void:
	_clean()
	var key := PlayerKey.load_or_create(DIR)
	var text := KeyBackup.seal(key["seed"], PASS)
	assert_eq(str(KeyBackup.open(text, "wrong")["error"]), "options.key.fail_passphrase", "wrong passphrase")
	assert_eq(str(KeyBackup.open(_flip_hex(text, "ciphertext"), PASS)["error"]), "options.key.fail_passphrase", "a ciphertext byte")
	assert_eq(str(KeyBackup.open(_flip_hex(text, "salt"), PASS)["error"]), "options.key.fail_passphrase", "a salt byte")
	assert_eq(str(KeyBackup.open(_flip_hex(text, "iv"), PASS)["error"]), "options.key.fail_passphrase", "an iv byte")
	var d: Dictionary = JSON.parse_string(text)
	d["fingerprint"] = str(d["fingerprint"]).replace("ed25519:", "ed25519:0")
	assert_eq(str(KeyBackup.open(JSON.stringify(d), PASS)["error"]), "options.key.fail_passphrase", "a header byte")
	d = JSON.parse_string(text)
	d["version"] = 2
	assert_eq(str(KeyBackup.open(JSON.stringify(d), PASS)["error"]), "options.key.fail_version", "an unknown version")
	assert_eq(str(KeyBackup.open("not json", PASS)["error"]), "options.key.fail_format", "not a backup")
	var path := DIR.path_join("bad.json")
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(_flip_hex(text, "ciphertext"))
	f.close()
	var res := KeyBackup.restore(DIR, path, PASS)
	assert_true(str(res["error"]) != "", "a tampered file is refused")
	assert_eq(str(PlayerKey.load_or_create(DIR)["fingerprint"]), str(key["fingerprint"]), "the current key stays")
	_clean()
	DirAccess.remove_absolute(DIR)

func _test_audit() -> void:
	var key := PlayerKey.ephemeral()
	var seed: PackedByteArray = key["seed"]
	var text := KeyBackup.seal(seed, PASS)
	assert_false(text.to_utf8_buffer().hex_encode().contains(seed.hex_encode()) or text.contains(seed.hex_encode()), "no seed in the output")
	assert_false(text.to_utf8_buffer().hex_encode().contains(seed.slice(0, 8).hex_encode()), "not even a run of it")
	assert_eq(KeyBackup.seal(seed, PASS, KeyBackup.MIN_ITERATIONS - 1), "", "sealing below the floor is refused")
	var d: Dictionary = JSON.parse_string(text)
	d["iterations"] = KeyBackup.MIN_ITERATIONS - 1
	assert_eq(str(KeyBackup.open(JSON.stringify(d), PASS)["error"]), "options.key.fail_iterations", "a low count on restore")

func _test_restore() -> void:
	_clean()
	var old := PlayerKey.load_or_create(DIR)
	var other := PlayerKey.ephemeral()
	var path := DIR.path_join("backup.json")
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(KeyBackup.seal(other["seed"], PASS))
	f.close()
	var res := KeyBackup.restore(DIR, path, PASS)
	assert_eq(str(res["error"]), "", "restored")
	assert_eq(str(PlayerKey.load_or_create(DIR)["fingerprint"]), str(other["fingerprint"]), "the next load returns the restored key")
	var aside := ""
	for n in DirAccess.get_files_at(DIR):
		if n.begins_with(PlayerKey.KEY_FILE + ".replaced-"):
			aside = DIR.path_join(n)
	assert_true(aside != "", "the old key is kept aside")
	assert_eq(str(PlayerKey.keyed(PlayerKey.read_key(aside)["seed"], false)["fingerprint"]), str(old["fingerprint"]), "and it is the old one")
	if OS.get_name() in ["Linux", "macOS"]:
		assert_eq(FileAccess.get_unix_permissions(aside) & 0x3f, 0, "owner-only")
	assert_eq(str(KeyBackup.back_up(DIR, DIR.path_join("out.json"), "")), "options.key.fail_empty", "an empty passphrase is refused")
	assert_eq(str(KeyBackup.back_up(DIR, DIR.path_join("out.json"), PASS)), "", "a backup of the current key is written")
	assert_eq(str(KeyBackup.open(FileAccess.get_file_as_string(DIR.path_join("out.json")), PASS)["fingerprint"]), str(other["fingerprint"]), "of the restored key")
	_clean()
	DirAccess.remove_absolute(DIR)

func _test_legacy_cache() -> void:
	var file := PersistenceSlice.CLIENT_ID_FILE
	var had := FileAccess.file_exists(file)
	var before := FileAccess.get_file_as_string(file) if had else ""
	var p := PersistenceSlice.new()
	var f := FileAccess.open(file, FileAccess.WRITE)
	f.store_string(JSON.stringify({ "player_id": "player_1_1_old" }))
	f.close()
	assert_eq(p.load_client_identity(), "player_1_1_old", "an old-format cache loads")
	assert_eq(p.load_client_identity_host(), "", "with no host bound")
	p.save_client_identity("player_1_1_new", "ed25519:abc")
	assert_eq(p.load_client_identity(), "player_1_1_new", "a new cache keeps the id")
	assert_eq(p.load_client_identity_host(), "ed25519:abc", "and the host's fingerprint")
	if had:
		f = FileAccess.open(file, FileAccess.WRITE)
		f.store_string(before)
		f.close()
	else:
		DirAccess.remove_absolute(file)
	p.free()

func _test_keys() -> void:
	var parsed := I18n.parse_csv(I18n.CATALOG_PATH)
	var keys := ["options.key_backup", "options.key_restore", "options.key.backup_title", "options.key.restore_title",
		"options.key.passphrase", "options.key.restore_ask", "options.key.backup_done", "options.key.restore_done",
		"options.key.working_backup", "options.key.working_restore"]
	keys.append_array(KeyBackup.REASONS)
	for k in keys:
		for loc in ["en", "pt_BR"]:
			assert_true(str((parsed["catalog"][loc] as Dictionary).get(k, "")) != "", "%s in %s" % [k, loc])

## #899 — the save dialog filters `*.json` but takes whatever name was typed: the rows add the extension.
func _test_backup_path_899() -> void:
	assert_eq(KeyBackupUI.backup_path("/home/a/my key"), "/home/a/my key.json", "no extension: .json added")
	assert_eq(KeyBackupUI.backup_path("/home/a/key.json"), "/home/a/key.json", "already .json: kept")
	assert_eq(KeyBackupUI.backup_path("/home/a/key.JSON"), "/home/a/key.JSON", "any case of .json: kept")
	assert_eq(KeyBackupUI.backup_path("/home/a/key.txt"), "/home/a/key.txt.json", "another extension: .json after it")
	assert_eq(KeyBackupUI.backup_path("/home/a.b/key"), "/home/a.b/key.json", "a dot in a folder is not an extension")
	assert_eq(KeyBackupUI.backup_path(""), "", "no path: none")

## #899 — the rows read the game's key folder when they act, so a `--identity-dir` override (parsed at boot into
## `KeyBackup.identity_dir`) is the folder backed up and restored; a folder the window sets wins.
func _test_identity_dir_899() -> void:
	var was := KeyBackup.identity_dir
	var ui := KeyBackupUI.new()
	assert_eq(ui.key_dir(), was, "by default the game's folder")
	var bw := BootWiring.new()
	bw.parse_host_args(PackedStringArray(["--identity-dir", "user://second_client_899/"]))
	assert_eq(bw.identity_dir, "user://second_client_899/", "the boot wiring takes the override")
	assert_eq(ui.key_dir(), "user://second_client_899/", "and the rows follow it")
	bw.parse_host_args(PackedStringArray(["--identity-dir", "/etc/"]))
	assert_eq(ui.key_dir(), "user://second_client_899/", "an invalid override changes nothing")
	ui.identity_dir = DIR
	assert_eq(ui.key_dir(), DIR, "a folder set on the rows wins")
	KeyBackup.identity_dir = was
	ui.free()

## #899 — in step (`threaded` off): a backup from the rows seals the key of their folder and a restore replaces it.
func _test_rows_in_step_899() -> void:
	_clean()
	var mine := PlayerKey.load_or_create(DIR)
	var ui := KeyBackupUI.new()
	ui.threaded = false
	ui.identity_dir = DIR
	var out := DIR.path_join("rows.json")
	assert_true(ui.start_job(false, out, PASS), "the backup runs")
	assert_eq(str(ui.last_result()["error"]), "", "and succeeds")
	assert_eq(ui.status_text(), I18n.t("options.key.backup_done"), "the done line shows")
	assert_eq(str(KeyBackup.open(FileAccess.get_file_as_string(out), PASS)["fingerprint"]), str(mine["fingerprint"]), "of this folder's key")
	var other := PlayerKey.ephemeral()
	var path := DIR.path_join("other.json")
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(KeyBackup.seal(other["seed"], PASS))
	f.close()
	assert_true(ui.start_job(true, path, "not it"), "a restore with a wrong passphrase runs")
	assert_eq(str(ui.last_result()["error"]), "options.key.fail_passphrase", "and is refused")
	assert_eq(str(PlayerKey.load_or_create(DIR)["fingerprint"]), str(mine["fingerprint"]), "the key is untouched")
	assert_true(ui.start_job(true, path, PASS), "the restore runs")
	assert_eq(str(ui.last_result()["fingerprint"]), str(other["fingerprint"]), "it names the restored key")
	assert_eq(ui.status_text(), I18n.t("options.key.restore_done", [str(other["fingerprint"])]), "the done line names it")
	assert_eq(str(PlayerKey.load_or_create(DIR)["fingerprint"]), str(other["fingerprint"]), "the folder's key is replaced")
	ui.free()
	_clean()
	DirAccess.remove_absolute(DIR)

## #899 — on a worker thread: while it runs the buttons are disabled, the busy line shows and a second job is refused;
## `_process` joins it and shows its result (pumped here by hand, no frames pass in the suite).
func _test_threaded_899() -> void:
	_clean()
	var mine := PlayerKey.load_or_create(DIR)
	var ui := KeyBackupUI.new()
	ui.identity_dir = DIR
	var out := DIR.path_join("threaded.json")
	assert_true(ui.start_job(false, out, PASS), "the job starts")
	assert_true(ui.busy(), "it is running")
	assert_true(ui._backup_button.disabled and ui._restore_button.disabled, "both buttons wait")
	assert_eq(ui.status_text(), I18n.t("options.key.working_backup"), "the busy line shows")
	assert_false(ui.start_job(true, out, PASS), "a second job is refused while one runs")
	var deadline := Time.get_ticks_msec() + 60000
	while ui.busy() and Time.get_ticks_msec() < deadline:
		OS.delay_msec(10)
		ui._process(0.0)
	assert_false(ui.busy(), "the job ended")
	assert_false(ui._backup_button.disabled or ui._restore_button.disabled, "the buttons are back")
	assert_eq(str(ui.last_result()["error"]), "", "it succeeded")
	assert_eq(ui.status_text(), I18n.t("options.key.backup_done"), "the done line replaces the busy one")
	assert_eq(str(KeyBackup.open(FileAccess.get_file_as_string(out), PASS)["fingerprint"]), str(mine["fingerprint"]), "the file seals this folder's key")
	# a window freed mid-job joins its worker first
	assert_true(ui.start_job(false, DIR.path_join("again.json"), PASS), "another job starts")
	ui.free()
	assert_true(FileAccess.file_exists(DIR.path_join("again.json")), "the freed window's job still finished")
	_clean()
	DirAccess.remove_absolute(DIR)
