extends RefCounted
## Phase 299 — a host's signing key and world id (brought forward from Phase 228, which reuses them).
##
## PlayerKeyIdentity (Phase 227) decides the algorithm: ed25519, every key, fingerprint and signature tagged with it.
## A host keeps one key in its data folder, beside its DTLS certificate (`user://` for a listen host, the save folder
## for a dedicated server), and loads the same key on every later boot: a key that changed is what a client's recent
## servers warn about. The file holds the 32-byte private seed and a random world id, is created owner-only
## and renamed into place (`save_owner_only`). A missing or unreadable file is replaced by a new key, logged;
## an unreadable one is first moved aside to `host_key.json.bad-<unix time>`.
##
## A fingerprint is "<tag>:" + hex SHA-256 of the public key; its short form, shown to players, is the first
## SHORT_HEX_DIGITS hex digits (PlayerKeyIdentity.fingerprint).

const Diag := preload("res://src/core/diag.gd")
const Ed25519 := preload("res://src/networking/ed25519_signature.gd")

const KEY_FILE := "host_key.json"
const ALGORITHM := "ed25519"
## The algorithm tags this build accepts (PlayerKeyIdentity.accepted); any other is refused.
const ACCEPTED := ["ed25519"]
## The one-byte tag a signed status answer carries for its algorithm (0 = unsigned).
const TAG_BYTES := { "ed25519": 1 }
const SHORT_HEX_DIGITS := 16
const WORLD_ID_BYTES := 16
const OWNER_FILE := FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER
const OWNER_DIR := OWNER_FILE | FileAccess.UNIX_EXECUTE_OWNER
const OTHERS := 0x3f   ## the group and other bits
const FIRST_BOOT := "no saved host key"

## { seed, public_key, fingerprint, world_id, created }. `seed` is empty only when no key could be made or saved and
## no Ed25519 is available at all (never in practice: the GDScript reference always is).
static func load_or_create(dir: String) -> Dictionary:
	var path := dir.path_join(KEY_FILE)
	var saved := read_key(path)
	if str(saved["error"]) == "":
		return _keyed(saved["seed"], str(saved["world_id"]), false)
	var reason := str(saved["error"])
	if reason != FIRST_BOOT:
		# Kept beside it, never overwritten: a file this build cannot read (a newer build's, a failed read) may still
		# be the server's identity, which an operator can put back.
		DirAccess.rename_absolute(path, "%s.bad-%d" % [path, int(Time.get_unix_time_from_system())])
	var seed := Ed25519.generate_seed()
	var world_id := Crypto.new().generate_random_bytes(WORLD_ID_BYTES).hex_encode()
	var err := _save(dir, path, seed, world_id)
	if err == OK and reason == FIRST_BOOT:
		print("[Server] made the host's signing key in %s" % dir)
	elif err == OK:
		Diag.warn("HostKey: %s, so a new signing key was made in %s" % [reason, dir])
	else:
		Diag.warn("HostKey: %s; a new signing key was made but could not be saved in %s (%s), so it lasts this run only" % [
			reason, dir, error_string(err)])
	return _keyed(seed, world_id, true)

## A key made in memory only (tests, a host with nowhere to save).
static func ephemeral() -> Dictionary:
	return _keyed(Ed25519.generate_seed(), Crypto.new().generate_random_bytes(WORLD_ID_BYTES).hex_encode(), true)

static func _keyed(seed: PackedByteArray, world_id: String, created: bool) -> Dictionary:
	var pk := Ed25519.public_key(seed)
	return { "seed": seed, "public_key": pk, "fingerprint": fingerprint(pk), "world_id": world_id, "created": created }

## The saved key at `path`: { seed, world_id, error }, error "" when it reads.
static func read_key(path: String) -> Dictionary:
	var out := { "seed": PackedByteArray(), "world_id": "", "error": "" }
	if not FileAccess.file_exists(path):
		out["error"] = FIRST_BOOT
		return out
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK or not (json.data is Dictionary):
		out["error"] = "the saved host key is unreadable"
		return out
	var d: Dictionary = json.data
	if str(d.get("algorithm", "")) != ALGORITHM:
		out["error"] = "the saved host key uses another algorithm"
		return out
	var seed := hex_bytes(d.get("seed", ""), Ed25519.SEED_BYTES)
	var world_id := str(d.get("world_id", ""))
	if seed.is_empty() or hex_bytes(world_id, WORLD_ID_BYTES).is_empty():
		out["error"] = "the saved host key is unreadable"
		return out
	out["seed"] = seed
	out["world_id"] = world_id
	return out

static func _save(dir: String, path: String, seed: PackedByteArray, world_id: String) -> Error:
	return save_owner_only(dir, path, JSON.stringify({ "algorithm": ALGORITHM, "seed": seed.hex_encode(), "world_id": world_id }))

## Write `text` to `path` as a file only its owner can read (Phase 228's player key and `HostTls` use it too).
## Phase 394: Godot creates files with the process umask, so the file is created inside a new directory already made
## owner-only: no other user can open it at any moment, even while it is empty. It gets its own owner-only mode there
## and is then renamed into place. A system without Unix modes keeps the folder's own access rules.
static func save_owner_only(dir: String, path: String, text: String) -> Error:
	var err := DirAccess.make_dir_recursive_absolute(dir)
	if err != OK and not DirAccess.dir_exists_absolute(dir):
		return err
	var closed_dir := _make_closed_dir(path)
	if closed_dir == "":
		return ERR_CANT_CREATE
	var tmp := closed_dir.path_join("key")
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		err = FileAccess.get_open_error()
		DirAccess.remove_absolute(closed_dir)
		return err
	FileAccess.set_unix_permissions(tmp, OWNER_FILE)
	f.store_string(text)
	err = f.get_error()
	f.close()
	if err == OK:
		err = DirAccess.rename_absolute(tmp, path)
	if err != OK:
		DirAccess.remove_absolute(tmp)
	DirAccess.remove_absolute(closed_dir)
	return err

## A new, empty, owner-only directory beside `path`, or "" when it cannot be made. A file system that
## ignores or refuses modes (FAT, some mounts) is said in the log: refusing would leave that player without a key.
static func _make_closed_dir(path: String) -> String:
	var made := "%s.%d.%d.tmp" % [path, OS.get_process_id(), Time.get_ticks_usec()]
	if DirAccess.make_dir_absolute(made) != OK:
		return ""
	FileAccess.set_unix_permissions(made, OWNER_DIR)   # its result is not the answer: a FAT mount refuses the call, others ignore it
	if FileAccess.get_unix_permissions(made) & OTHERS != 0:   # 0 on a system without Unix modes
		Diag.warn("HostKey: %s is on a file system that ignores file modes; the key there is as private as its folder" % made.get_base_dir())
	return made

## "<tag>:" + hex SHA-256 of `public_key`; "" for a key of the wrong size.
static func fingerprint(public_key: PackedByteArray, tag: String = ALGORITHM) -> String:
	if public_key.size() != Ed25519.PUBLIC_KEY_BYTES:
		return ""
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(public_key)
	return tag + ":" + h.finish().hex_encode()

## The fingerprint as shown to players: its first SHORT_HEX_DIGITS hex digits, grouped by four.
static func short_fingerprint(fp: String) -> String:
	var hex := fp.get_slice(":", 1) if fp.contains(":") else fp
	hex = hex.left(SHORT_HEX_DIGITS)
	var parts: Array = []
	for i in range(0, hex.length(), 4):
		parts.append(hex.substr(i, 4))
	return " ".join(PackedStringArray(parts))

## Lower-case hex of exactly `n` bytes from untrusted input → the bytes, else empty.
static func hex_bytes(v: Variant, n: int) -> PackedByteArray:
	if not (v is String):
		return PackedByteArray()
	var s: String = v
	if s.length() != n * 2:
		return PackedByteArray()
	for c in s:
		if not ((c >= "0" and c <= "9") or (c >= "a" and c <= "f")):
			return PackedByteArray()
	return s.hex_decode()
