extends RefCounted
## Phase 228 — the player's keypair: who this client is to every host it joins.
##
## PlayerKeyIdentity (Phase 227): a player is a public key (ed25519). The client makes its key on first boot in
## `user://identity/` (PlayerKeyIdentity.privateKey) and reuses it after that; the private seed never leaves this
## machine. The file is made owner-only while still empty and renamed into place (`HostKey.save_owner_only`).
## Losing the file means a new player on every host, as losing a save does. An unreadable file is moved aside to
## `player_key.json.bad-<unix time>` (it may still be the player's identity, which they can put back) and a new key
## is made.
##
## `--identity-dir <path>` (game_root) points a client at another folder: two clients on one machine (a test, a
## second account) need two keys, since a host refuses a key that a live peer already holds.

const Diag := preload("res://src/core/diag.gd")
const Ed25519 := preload("res://src/networking/ed25519_signature.gd")
const HostKey := preload("res://src/networking/host_key.gd")

const DEFAULT_DIR := "user://identity/"
const KEY_FILE := "player_key.json"
const ALGORITHM := HostKey.ALGORITHM
const FIRST_BOOT := "no saved player key"

## { seed, public_key, fingerprint, created }. The key is always usable; `created` is true when it was made now.
static func load_or_create(dir: String = DEFAULT_DIR) -> Dictionary:
	var path := dir.path_join(KEY_FILE)
	var saved := read_key(path)
	if str(saved["error"]) == "":
		return keyed(saved["seed"], false)
	var reason := str(saved["error"])
	if reason != FIRST_BOOT:
		DirAccess.rename_absolute(path, "%s.bad-%d" % [path, int(Time.get_unix_time_from_system())])
	var seed := Ed25519.generate_seed()
	var err := HostKey.save_owner_only(dir, path,
			JSON.stringify({ "algorithm": ALGORITHM, "seed": seed.hex_encode() }))
	if err == OK and reason == FIRST_BOOT:
		print("[Client] made this player's key in %s" % dir)
	elif err == OK:
		Diag.warn("PlayerKey: %s, so a new key was made in %s" % [reason, dir])
	else:
		Diag.warn("PlayerKey: %s; a new key was made but could not be saved in %s (%s), so it lasts this run only" % [
			reason, dir, error_string(err)])
	return keyed(seed, true)

## A key made in memory only (a stress bot, a test, a second identity a harness step plays).
static func ephemeral() -> Dictionary:
	return keyed(Ed25519.generate_seed(), true)

static func keyed(seed: PackedByteArray, created: bool) -> Dictionary:
	var pk := Ed25519.public_key(seed)
	return { "seed": seed, "public_key": pk, "fingerprint": HostKey.fingerprint(pk), "created": created }

## The saved key at `path`: { seed, error }, error "" when it reads.
static func read_key(path: String) -> Dictionary:
	var out := { "seed": PackedByteArray(), "error": "" }
	if not FileAccess.file_exists(path):
		out["error"] = FIRST_BOOT
		return out
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK or not (json.data is Dictionary):
		out["error"] = "the saved player key is unreadable"
		return out
	var d: Dictionary = json.data
	if str(d.get("algorithm", "")) != ALGORITHM:
		out["error"] = "the saved player key uses another algorithm"
		return out
	var seed := HostKey.hex_bytes(d.get("seed", ""), Ed25519.SEED_BYTES)
	if seed.is_empty():
		out["error"] = "the saved player key is unreadable"
		return out
	out["seed"] = seed
	return out
