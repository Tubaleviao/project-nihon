extends RefCounted
## Phase 323 — the game's ENet traffic runs over DTLS, with no plaintext fallback.
##
## A host makes one self-signed certificate and key with Godot's `Crypto` the first time it hosts, keeps them in its
## data folder (`user://` for a listen host, the save folder for a dedicated server) and loads the same pair on every
## later boot. A missing or unreadable pair is replaced by a new one, and the replacement is logged.
##
## A client sets up DTLS with `TLSOptions.client_unsafe()`: community servers have no CA-signed certificate, so the
## client does not verify the host's. That stops a passive eavesdropper (shared Wi-Fi, a router on the path) from
## reading the join's account id or chat, but not an active man-in-the-middle; Phase 228's signed join, which binds the
## host's key, closes that. The status port, LAN discovery and registry traffic stay plaintext (public listing data).
##
## Post-quantum: Godot's DTLS (mbedTLS) has no post-quantum key exchange, so the handshake is classical.

const Diag := preload("res://src/core/diag.gd")

const KEY_FILE := "host_dtls.key"
const CERT_FILE := "host_dtls.crt"
const KEY_BITS := 2048
## The subject and issuer of the self-signed certificate: the client does not verify it, so it names no host.
const SUBJECT := "CN=project-nihon-host,O=Project Nihon"
const NOT_BEFORE := "20260101000000"
const NOT_AFTER := "20991231235959"
## `_load_failure`'s reason when neither file exists: a host's first boot, logged as a plain line.
const FIRST_BOOT := "no saved certificate"

## The pair in `dir`: { "key": CryptoKey, "cert": X509Certificate, "created": bool }. Loads the saved pair when both
## files read; otherwise makes a new pair, saves it (owner-only where the OS allows) and logs why. "key" and "cert" are
## null only when a new pair could not be made at all.
static func load_or_create(dir: String) -> Dictionary:
	var key_path := dir.path_join(KEY_FILE)
	var cert_path := dir.path_join(CERT_FILE)
	var reason := _load_failure(key_path, cert_path)
	if reason == "":
		var key := CryptoKey.new()
		var cert := X509Certificate.new()
		key.load(key_path)
		cert.load(cert_path)
		return { "key": key, "cert": cert, "created": false }
	var made := _make_pair()
	if made.is_empty():
		Diag.error("HostTls: could not make a DTLS certificate (%s)" % reason)
		return { "key": null, "cert": null, "created": false }
	var saved := _save_pair(dir, key_path, cert_path, made["key"], made["cert"])
	if saved == OK and reason == FIRST_BOOT:
		print("[Server] made the host's DTLS certificate in %s" % dir)   # the normal first boot: no warning
	elif saved == OK:
		Diag.warn("HostTls: %s, so a new DTLS certificate was made in %s" % [reason, dir])
	else:
		Diag.warn("HostTls: %s; a new DTLS certificate was made but could not be saved in %s (%s), so it lasts this run only" % [
			reason, dir, error_string(saved)])
	return { "key": made["key"], "cert": made["cert"], "created": true }

## Why the saved pair cannot be used, or "" when both files load. Exposed for the suite.
static func _load_failure(key_path: String, cert_path: String) -> String:
	if not FileAccess.file_exists(key_path) and not FileAccess.file_exists(cert_path):
		return FIRST_BOOT
	if not FileAccess.file_exists(key_path):
		return "the saved DTLS key is missing"
	if not FileAccess.file_exists(cert_path):
		return "the saved DTLS certificate is missing"
	if CryptoKey.new().load(key_path) != OK:
		return "the saved DTLS key is unreadable"
	if X509Certificate.new().load(cert_path) != OK:
		return "the saved DTLS certificate is unreadable"
	return ""

static func _make_pair() -> Dictionary:
	var crypto := Crypto.new()
	var key := crypto.generate_rsa(KEY_BITS)
	if key == null:
		return {}
	var cert := crypto.generate_self_signed_certificate(key, SUBJECT, NOT_BEFORE, NOT_AFTER)
	if cert == null:
		return {}
	return { "key": key, "cert": cert }

## Both files are replaced together: the old ones go first, so a save cut short leaves a missing file (a new pair on the
## next boot) rather than a key beside another key's certificate.
static func _save_pair(dir: String, key_path: String, cert_path: String, key: CryptoKey, cert: X509Certificate) -> Error:
	var err := DirAccess.make_dir_recursive_absolute(dir)
	if err != OK and not DirAccess.dir_exists_absolute(dir):
		return err
	for p in [cert_path, key_path]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)
	err = key.save(key_path)
	if err != OK:
		return err
	FileAccess.set_unix_permissions(key_path, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER)
	err = cert.save(cert_path)
	if err != OK:
		DirAccess.remove_absolute(key_path)
	return err

## The host's server options from the pair in `dir`, or null when no pair could be made.
static func server_options(dir: String) -> TLSOptions:
	var pair := load_or_create(dir)
	if pair["key"] == null or pair["cert"] == null:
		return null
	return TLSOptions.server(pair["key"], pair["cert"])

## The client's options: encrypted, the host's certificate unverified (see the header).
static func client_options() -> TLSOptions:
	return TLSOptions.client_unsafe()
