extends RefCounted
## Phase 337 — a player key sealed with a passphrase, to move it to another machine or keep a copy.
##
## No UI here (the suite drives it). File: JSON with `format`, `version`, the key's `fingerprint` in clear (a restore
## says whose key it is before asking for the passphrase), the KDF (`pbkdf2-hmac-sha256`, `iterations`, a random 16-byte
## `salt`), the CBC `iv`, the `ciphertext` (AES-256-CBC, PKCS#7) and a `mac`. PBKDF2-HMAC-SHA256 makes a 32-byte master
## key; the encryption and MAC keys are HMAC(master, "enc") and HMAC(master, "mac"), so they are separate. Encrypt-then-MAC:
## the HMAC-SHA256 covers the header fields and the ciphertext, and is checked before anything is decrypted.
## A refusal is a reason key (`options.key.fail_*`, in both catalogs); a restore never touches the current key.

const Ed25519 := preload("res://src/networking/ed25519_signature.gd")
const HostKey := preload("res://src/networking/host_key.gd")
const PlayerKey := preload("res://src/networking/player_key.gd")

const FORMAT := "nihon-player-key-backup"
## 1 = Phase 337, at least 200,000 iterations; 2 = Phase 394, at least 600,000 (OWASP's figure for this KDF). Backups
## are written as VERSION and every version here opens. The MAC covers the version, so one cannot pass for another.
const VERSION := 2
const KDF := "pbkdf2-hmac-sha256"
const MIN_ITERATIONS_OF := { 1: 200000, 2: 600000 }
const MIN_ITERATIONS := 600000
## The weakest passphrase a new backup takes. Opening one asks nothing: old backups took any.
const MIN_PASSPHRASE_CHARS := 12
const MIN_DISTINCT_CHARS := 6
const MAX_ITERATIONS := 5000000
const SALT_BYTES := 16
const IV_BYTES := 16
const MAC_BYTES := 32
const MAX_FILE_BYTES := 4096
## The folder the running game keeps its key in (`--identity-dir` sets it at boot); the options window backs up and restores this one.
static var identity_dir: String = "user://identity/"
const REASONS := ["options.key.fail_format", "options.key.fail_version", "options.key.fail_iterations",
	"options.key.fail_passphrase", "options.key.fail_write", "options.key.fail_empty", "options.key.fail_unreadable",
	"options.key.fail_weak"]

## Why a new backup refuses `passphrase`: a reason key, or "". Spaces at the ends do not count.
static func passphrase_fault(passphrase: String) -> String:
	if passphrase.is_empty():
		return "options.key.fail_empty"
	var core := passphrase.strip_edges()
	var distinct := {}
	for c in core.to_lower():
		distinct[c] = true
	return "options.key.fail_weak" if core.length() < MIN_PASSPHRASE_CHARS or distinct.size() < MIN_DISTINCT_CHARS else ""

static func pbkdf2(passphrase: String, salt: PackedByteArray, iterations: int) -> PackedByteArray:
	var crypto := Crypto.new()
	var pw := passphrase.to_utf8_buffer()
	var block := salt.duplicate()
	block.append_array(PackedByteArray([0, 0, 0, 1]))
	var u := crypto.hmac_digest(HashingContext.HASH_SHA256, pw, block)
	var t := u.duplicate()
	for _i in range(1, iterations):
		u = crypto.hmac_digest(HashingContext.HASH_SHA256, pw, u)
		for j in 32:
			t[j] ^= u[j]
	return t

static func _keys(passphrase: String, salt: PackedByteArray, iterations: int) -> Dictionary:
	var master := pbkdf2(passphrase, salt, iterations)
	var crypto := Crypto.new()
	return {
		"enc": crypto.hmac_digest(HashingContext.HASH_SHA256, master, "enc".to_utf8_buffer()),
		"mac": crypto.hmac_digest(HashingContext.HASH_SHA256, master, "mac".to_utf8_buffer()) }

static func _mac_input(version: int, fingerprint: String, iterations: int, salt: PackedByteArray,
		iv: PackedByteArray, ciphertext: PackedByteArray) -> PackedByteArray:
	var head := "%s|%d|%s|%s|%d|" % [FORMAT, version, fingerprint, KDF, iterations]
	var out := head.to_utf8_buffer()
	out.append_array(salt)
	out.append_array(iv)
	out.append_array(ciphertext)
	return out

static func _pad(data: PackedByteArray) -> PackedByteArray:
	var n := 16 - data.size() % 16
	var out := data.duplicate()
	for _i in n:
		out.append(n)
	return out

## The sealed text for `seed`, or "" when the passphrase is too weak or the iteration count is under the floor.
static func seal(seed: PackedByteArray, passphrase: String, iterations: int = MIN_ITERATIONS) -> String:
	if passphrase_fault(passphrase) != "" or iterations < MIN_ITERATIONS or seed.size() != Ed25519.SEED_BYTES:
		return ""
	var crypto := Crypto.new()
	var salt := crypto.generate_random_bytes(SALT_BYTES)
	var iv := crypto.generate_random_bytes(IV_BYTES)
	var keys := _keys(passphrase, salt, iterations)
	var aes := AESContext.new()
	aes.start(AESContext.MODE_CBC_ENCRYPT, keys["enc"], iv)
	var ct := aes.update(_pad(seed))
	aes.finish()
	var fp := HostKey.fingerprint(Ed25519.public_key(seed))
	var mac := crypto.hmac_digest(HashingContext.HASH_SHA256, keys["mac"], _mac_input(VERSION, fp, iterations, salt, iv, ct))
	return JSON.stringify({ "format": FORMAT, "version": VERSION, "fingerprint": fp, "kdf": KDF, "iterations": iterations,
		"salt": salt.hex_encode(), "iv": iv.hex_encode(), "ciphertext": ct.hex_encode(), "mac": mac.hex_encode() })

## Parse the clear parts: { error, fingerprint, ... }; error "" when the file is a backup this build reads.
static func inspect(text: String) -> Dictionary:
	var out := { "error": "", "fingerprint": "" }
	if text.length() > MAX_FILE_BYTES:
		out["error"] = "options.key.fail_format"
		return out
	var json := JSON.new()
	if json.parse(text) != OK or not (json.data is Dictionary):
		out["error"] = "options.key.fail_format"
		return out
	var d: Dictionary = json.data
	if str(d.get("format", "")) != FORMAT:
		out["error"] = "options.key.fail_format"
		return out
	if not (d.get("version", null) is float or d.get("version", null) is int) or not MIN_ITERATIONS_OF.has(int(d["version"])) \
			or str(d.get("kdf", "")) != KDF:
		out["error"] = "options.key.fail_version"
		return out
	var it: Variant = d.get("iterations", null)
	if not (it is float or it is int) or int(it) < int(MIN_ITERATIONS_OF[int(d["version"])]) or int(it) > MAX_ITERATIONS:
		out["error"] = "options.key.fail_iterations"
		return out
	var salt := HostKey.hex_bytes(d.get("salt", null), SALT_BYTES)
	var iv := HostKey.hex_bytes(d.get("iv", null), IV_BYTES)
	var ct := HostKey.hex_bytes(d.get("ciphertext", null), 48)
	var mac := HostKey.hex_bytes(d.get("mac", null), MAC_BYTES)
	var fp: Variant = d.get("fingerprint", null)
	if salt.is_empty() or iv.is_empty() or ct.is_empty() or mac.is_empty() or not (fp is String):
		out["error"] = "options.key.fail_format"
		return out
	out.merge({ "fingerprint": fp, "iterations": int(it), "version": int(d["version"]), "salt": salt, "iv": iv,
		"ciphertext": ct, "mac": mac }, true)
	return out

## Open a sealed backup: { error, seed, fingerprint }. The MAC is checked before decrypting.
static func open(text: String, passphrase: String) -> Dictionary:
	var info := inspect(text)
	var out := { "error": str(info["error"]), "seed": PackedByteArray(), "fingerprint": str(info["fingerprint"]) }
	if out["error"] != "":
		return out
	var keys := _keys(passphrase, info["salt"], int(info["iterations"]))
	var want := Crypto.new().hmac_digest(HashingContext.HASH_SHA256, keys["mac"], _mac_input(
		int(info["version"]), str(info["fingerprint"]), int(info["iterations"]), info["salt"], info["iv"], info["ciphertext"]))
	if not _same(want, info["mac"]):
		out["error"] = "options.key.fail_passphrase"
		return out
	var aes := AESContext.new()
	aes.start(AESContext.MODE_CBC_DECRYPT, keys["enc"], info["iv"])
	var plain := aes.update(info["ciphertext"])
	aes.finish()
	var pad: int = plain[plain.size() - 1] if plain.size() > 0 else 0
	if pad < 1 or pad > 16 or plain.size() - pad != Ed25519.SEED_BYTES:
		out["error"] = "options.key.fail_format"
		return out
	var seed := plain.slice(0, Ed25519.SEED_BYTES)
	if HostKey.fingerprint(Ed25519.public_key(seed)) != info["fingerprint"]:
		out["error"] = "options.key.fail_format"
		return out
	out["seed"] = seed
	return out

static func _same(a: PackedByteArray, b: PackedByteArray) -> bool:
	if a.size() != b.size():
		return false
	var diff := 0
	for i in a.size():
		diff |= a[i] ^ b[i]
	return diff == 0

## Write the current key (in `dir`) sealed to `path`. Returns "" or a reason key.
static func back_up(dir: String, path: String, passphrase: String, iterations: int = MIN_ITERATIONS) -> String:
	var fault := passphrase_fault(passphrase)
	if fault != "":
		return fault
	var saved := PlayerKey.read_key(dir.path_join(PlayerKey.KEY_FILE))
	if str(saved["error"]) != "":
		return "options.key.fail_unreadable"
	var text := seal(saved["seed"], passphrase, iterations)
	if text == "":
		return "options.key.fail_iterations"
	return "" if HostKey.save_owner_only(path.get_base_dir(), path, text) == OK else "options.key.fail_write"

## Replace the key in `dir` with the opened `seed`; the old file is moved aside to `player_key.json.replaced-<unix time>`
## (owner-only, never deleted). Returns "" or a reason key.
static func install(dir: String, seed: PackedByteArray) -> String:
	var path := dir.path_join(PlayerKey.KEY_FILE)
	var aside := ""
	if FileAccess.file_exists(path):
		aside = "%s.replaced-%d" % [path, int(Time.get_unix_time_from_system())]
		var n := 1
		while FileAccess.file_exists(aside):
			aside = "%s.replaced-%d-%d" % [path, int(Time.get_unix_time_from_system()), n]
			n += 1
		if DirAccess.rename_absolute(path, aside) != OK:
			return "options.key.fail_write"
		FileAccess.set_unix_permissions(aside, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER)
	var err := HostKey.save_owner_only(dir, path,
			JSON.stringify({ "algorithm": PlayerKey.ALGORITHM, "seed": seed.hex_encode() }))
	if err != OK:
		if aside != "":
			DirAccess.rename_absolute(aside, path)   # put the old key back
		return "options.key.fail_write"
	return ""

## Restore from a file at `path`: { error, fingerprint }. `confirmed` is the player's yes after seeing the fingerprint.
static func restore(dir: String, path: String, passphrase: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return { "error": "options.key.fail_unreadable", "fingerprint": "" }
	var opened := open(FileAccess.get_file_as_string(path), passphrase)
	if str(opened["error"]) != "":
		return opened
	opened["error"] = install(dir, opened["seed"])
	return opened
