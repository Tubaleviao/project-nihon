extends "res://src/tests/test_support.gd"
## Phase 337 — the player key backup (`KeyBackup`): seal, open, refuse, restore; and the legacy id cache (#863).

const KeyBackup := preload("res://src/networking/key_backup.gd")
const PlayerKey := preload("res://src/networking/player_key.gd")
const Ed25519 := preload("res://src/networking/ed25519_signature.gd")
const I18n := preload("res://src/core/i18n.gd")

const DIR := "user://test_key_backup_337/"
const PASS := "correct horse battery"

func register() -> void:
	_run_test("key backup: sealed and opened with the same passphrase gives the same seed and fingerprint", _test_round_trip)
	_run_test("key backup: a wrong passphrase, a flipped byte and an unknown version are refused and keep the key", _test_refusals)
	_run_test("key backup: the file holds no run of the seed, and a low iteration count is refused", _test_audit)
	_run_test("key backup: a restore moves the old key aside, owner-only, and load_or_create returns the restored key", _test_restore)
	_run_test("key backup: a cached legacy id lives with its host's fingerprint; an old cache has none", _test_legacy_cache)
	_run_test("key backup: every new key exists in en and pt_BR", _test_keys)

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
		"options.key.passphrase", "options.key.restore_ask", "options.key.backup_done", "options.key.restore_done"]
	keys.append_array(KeyBackup.REASONS)
	for k in keys:
		for loc in ["en", "pt_BR"]:
			assert_true(str((parsed["catalog"][loc] as Dictionary).get(k, "")) != "", "%s in %s" % [k, loc])
