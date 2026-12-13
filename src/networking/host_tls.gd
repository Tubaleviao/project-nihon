extends RefCounted
## Phase 323 — the game's ENet traffic runs over DTLS, with no plaintext fallback.
##
## A host makes one self-signed certificate and key with Godot's `Crypto` the first time it hosts, keeps them in its
## data folder (`user://` for a listen host, the save folder for a dedicated server) and loads the same pair on every
## later boot. A missing or unreadable pair is replaced by a new one, and the replacement is logged. The key and the certificate
## share one PEM file, written to an owner-only temporary file and renamed into place, so a save cut short or two hosts
## booting at once never leave a key beside another key's certificate.
##
## Community servers have no CA-signed certificate, and Godot's DTLS does not show a client the certificate it was
## given, so a join pins the certificate in two connections (Phase 228 review):
## 1. The client connects with `client_options()` (unverified) and reads only the host's `server_hello`, which carries
##    the certificate's PEM and the host key's signature over `dtls | host key fingerprint | certificate hash`
##    (`cert_message`). The client checks that signature (and, for a listed server, that the key is the listed one).
## 2. It drops that connection and connects again with `pinned_client_options(cert)`, which makes mbedTLS refuse any
##    other certificate. Only on that connection does the key handshake run, and the join proof signs the certificate
##    hash too (`JoinAuth.message`), so the host refuses a proof made over another DTLS session's certificate.
## A man-in-the-middle can no longer terminate DTLS on both sides and relay the key handshake: the pinned connection
## needs the host's DTLS private key, and the signed hash needs the host key. A typed address with no known host key is
## still trust-on-first-use: whoever answers it can present a key of its own, but a proof made for that key does not
## verify at the real host. The status port, LAN discovery and registry traffic stay plaintext (public listing data).
##
## Post-quantum: Godot's DTLS (mbedTLS) has no post-quantum key exchange, so the handshake is classical.

const Diag := preload("res://src/core/diag.gd")

const PAIR_FILE := "host_dtls.pem"
const KEY_BITS := 2048
## The subject and issuer of the self-signed certificate. It names no host: a client pins the certificate itself, and
## checks the name against COMMON_NAME.
const SUBJECT := "CN=project-nihon-host,O=Project Nihon"
const COMMON_NAME := "project-nihon-host"
## The most PEM text a client reads from a `server_hello` (an RSA-2048 certificate is about 1.1 KB).
const MAX_CERT_PEM := 8192
const NOT_BEFORE := "20260101000000"
const NOT_AFTER := "20991231235959"
## `read_pair`'s reason when there is no file: a host's first boot, logged as a plain line.
const FIRST_BOOT := "no saved certificate"
const CERT_BEGIN := "-----BEGIN CERTIFICATE-----"
const CERT_END := "-----END CERTIFICATE-----"

## The pair in `dir`: { "key": CryptoKey, "cert": X509Certificate, "created": bool }. Loads the saved pair when it
## reads; otherwise makes a new pair, saves it and logs why. "key" and "cert" are null only when a new pair could not be
## made at all.
static func load_or_create(dir: String) -> Dictionary:
	var path := dir.path_join(PAIR_FILE)
	var saved := read_pair(path)
	if str(saved["error"]) == "":
		return { "key": saved["key"], "cert": saved["cert"], "created": false }
	var reason := str(saved["error"])
	var made := _make_pair()
	if made.is_empty():
		Diag.error("HostTls: could not make a DTLS certificate (%s)" % reason)
		return { "key": null, "cert": null, "created": false }
	var err := _save_pair(dir, path, made["key"], made["cert"])
	if err == OK and reason == FIRST_BOOT:
		print("[Server] made the host's DTLS certificate in %s" % dir)   # the normal first boot: no warning
	elif err == OK:
		Diag.warn("HostTls: %s, so a new DTLS certificate was made in %s" % [reason, dir])
	else:
		Diag.warn("HostTls: %s; a new DTLS certificate was made but could not be saved in %s (%s), so it lasts this run only" % [
			reason, dir, error_string(err)])
	return { "key": made["key"], "cert": made["cert"], "created": true }

## The saved pair at `path`: { key, cert, error }, error "" when both parts read, else why not.
static func read_pair(path: String) -> Dictionary:
	var out := { "key": null, "cert": null, "error": "" }
	if not FileAccess.file_exists(path):
		out["error"] = FIRST_BOOT
		return out
	var text := FileAccess.get_file_as_string(path)
	var a := text.find(CERT_BEGIN)
	var b := text.find(CERT_END, maxi(a, 0))
	if a < 0 or b < 0:
		out["error"] = "the saved DTLS certificate is missing"
		return out
	var key := CryptoKey.new()
	if key.load_from_string(text.substr(0, a) + text.substr(b + CERT_END.length())) != OK:
		out["error"] = "the saved DTLS key is unreadable"
		return out
	var cert := X509Certificate.new()
	if cert.load_from_string(text.substr(a, b + CERT_END.length() - a)) != OK:
		out["error"] = "the saved DTLS certificate is unreadable"
		return out
	out["key"] = key
	out["cert"] = cert
	return out

static func _make_pair() -> Dictionary:
	var crypto := Crypto.new()
	var key := crypto.generate_rsa(KEY_BITS)
	if key == null:
		return {}
	var cert := crypto.generate_self_signed_certificate(key, SUBJECT, NOT_BEFORE, NOT_AFTER)
	if cert == null:
		return {}
	return { "key": key, "cert": cert }

## Write the pair to a temporary file made owner-only while still empty, then rename it over `path`.
static func _save_pair(dir: String, path: String, key: CryptoKey, cert: X509Certificate) -> Error:
	var err := DirAccess.make_dir_recursive_absolute(dir)
	if err != OK and not DirAccess.dir_exists_absolute(dir):
		return err
	var tmp := "%s.%d.%d.tmp" % [path, OS.get_process_id(), Time.get_ticks_usec()]
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.close()
	FileAccess.set_unix_permissions(tmp, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER)
	f = FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		DirAccess.remove_absolute(tmp)
		return FileAccess.get_open_error()
	f.store_string(key.save_to_string() + cert.save_to_string())
	err = f.get_error()
	f.close()
	if err == OK:
		err = DirAccess.rename_absolute(tmp, path)
	if err != OK:
		DirAccess.remove_absolute(tmp)
	return err

## The host's server options from the pair in `dir`, or null when no pair could be made.
static func server_options(dir: String) -> TLSOptions:
	var pair := load_or_create(dir)
	if pair["key"] == null or pair["cert"] == null:
		return null
	return TLSOptions.server(pair["key"], pair["cert"])

## The client's first-connection options: encrypted, the host's certificate unverified (see the header). Nothing but
## the host's `server_hello` is read on such a connection.
static func client_options() -> TLSOptions:
	return TLSOptions.client_unsafe()

## The client's pinned options: mbedTLS accepts only `cert` (the self-signed certificate the host key signed).
static func pinned_client_options(cert: X509Certificate) -> TLSOptions:
	return TLSOptions.client(cert, COMMON_NAME)

## A certificate's hash: SHA-256 of its canonical PEM, hex. "" for null.
static func cert_hash(cert: X509Certificate) -> String:
	if cert == null:
		return ""
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(cert.save_to_string().to_utf8_buffer())
	return ctx.finish().hex_encode()

## A certificate from a `server_hello`'s PEM text, or null when it is not one (or too long to read).
static func parse_cert(pem: Variant) -> X509Certificate:
	if not (pem is String) or (pem as String).length() > MAX_CERT_PEM or not (pem as String).begins_with(CERT_BEGIN):
		return null
	var cert := X509Certificate.new()
	return cert if cert.load_from_string(pem) == OK else null

## What the host key signs to vouch for its DTLS certificate: `dtls|<host fingerprint>|<certificate hash>`.
static func cert_message(host_fingerprint: String, hash_hex: String) -> PackedByteArray:
	return ("dtls|%s|%s" % [host_fingerprint, hash_hex]).to_utf8_buffer()
