extends RefCounted
## Phase 297 — the status query a host answers on its status port, and the protocol version a client and a host
## must share to play together.
##
## The wire is binary and fixed-size so the anti-abuse rules are checks on a length:
##   query  = "NHSQ" · format u8 · nonce u32 · zero padding, at least ANSWER_SIZE and at most QUERY_MAX bytes
##   answer = "NHSA" · format u8 · nonce u32 · protocol u16 · game port u16 · players u16 · max players u16 ·
##            instance u32 · game version (u8 length + UTF-8) · world name (u8 length + UTF-8), zero-padded to
##            exactly ANSWER_SIZE bytes
## A query is padded to at least the answer's size, so the port never sends more bytes than it was sent (no
## amplification of a spoofed source). The nonce is echoed so a client matches an answer to its own query (and
## times the round trip); `instance` is random per host process, so a host heard on both IPv4 and IPv6 is listed
## once. Names are the host's own text: shown as given, never translated.
##
## Phase 299 — format 2: the answer is signed. The query carries a 16-byte nonce (the u32 at byte 5 and NONCE_EXT_BYTES
## more at byte 9: a u32 alone could be harvested and replayed from another address), and a host with a key signs
## SIGN_DOMAIN · answer[0, SIG_AT) · its key fingerprint, the answer's bytes before the signature holding every field,
## the whole nonce and the algorithm tag. The fixed signed layout (PlayerKeyIdentity.statusAnswer, pinned by
## tools/check_portability.js): header 21 · game version 1 + 32 · world name 1 + 32 (the full name is in the registry's
## signed entry) · tag 1 · nonce bytes 12 · signature 64, zero-padded to ANSWER_SIZE. The public key is not in the
## answer (no room): the verifier names the key it expects (a registry entry's, a recent server's), so an address
## that cannot sign for that key over this query's nonce does not verify (`verify_answer`). Tag 0 is unsigned.

## The game's network protocol. Bump it whenever a client of the old version would misbehave against a host of the
## new one (or the reverse): a packet's meaning changed, a required field appeared. The join handshake and the
## status answer both carry it, and a client refuses a host whose version differs (`protocol_refusal`).
const Ed25519 := preload("res://src/networking/ed25519_signature.gd")
const HostKey := preload("res://src/networking/host_key.gd")

const PROTOCOL_VERSION := 6   # 6 = Phase 389 the host sends peer_left (server relay off); 5 = Phase 382 accept carries seen_rev; 4 = Phase 228 keyed join; 3 = Phase 299 signed status and entries (Phase 323: DTLS only)

## The status wire's own layout version (not the game's protocol): a query of another format gets no reply.
const FORMAT := 2
const QUERY_MAGIC := "NHSQ"
const ANSWER_MAGIC := "NHSA"
const ANSWER_SIZE := 192
const QUERY_MAX := 512
const VERSION_MAX_BYTES := 32
## A world name's cap where it is carried in full (the registry's entry, the heartbeat).
const NAME_MAX_BYTES := 96
## Phase 299 — the signed layout's fixed offsets.
const NAME_AT := 54
const STATUS_NAME_BYTES := 32
const TAG_AT := 87
const NONCE_EXT_AT := 88
const NONCE_EXT_BYTES := 12
const NONCE_BYTES := 16
const SIG_AT := 100
const SIG_BYTES := 64
## The query's byte that asks for a signed answer (after the nonce).
const SIGN_FLAG_AT := 21
## The algorithm tag byte: 0 unsigned, 1 ed25519 (HostKey.TAG_BYTES).
const TAG_UNSIGNED := 0
const TAG_ED25519 := 1
const SIGN_DOMAIN := "nihon-status-v1|"

## The status port when a host names none: the game port + 1 (`--status-port 0` turns it off).
static func default_status_port(game_port: int) -> int:
	return game_port + 1 if game_port < 65535 else 0

## #706 — the net harness's forged-build client: `--harness-game-version <v>` makes this process claim build `v`
## instead of its own, so the harness can prove a host refuses it. A client can only sabotage its own join with it:
## the host checks the claim against its own build and never trusts it any further. Honoured only beside
## `--menu-join` (the harness's third process), so a host or a player's client can never be booted with it.
const FORGE_VERSION_ARG := "--harness-game-version"
const FORGE_ONLY_WITH := "--menu-join"

## #706 — this build's identity: `application/config/version` (or the harness's forged one, see FORGE_VERSION_ARG).
## The join and roster intents, the host's hello and its refusal all carry it beside PROTOCOL_VERSION.
static func game_version() -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(FORGE_VERSION_ARG)
	if i >= 0 and i + 1 < args.size() and args.has(FORGE_ONLY_WITH):
		return valid_version(args[i + 1])
	return str(ProjectSettings.get_setting("application/config/version", ""))

## #706 — a build version read off the wire: the text when it is 1..VERSION_MAX_BYTES of `A-Z a-z 0-9 . _ + -`, else ""
## (missing, another type, oversized, or any other character: it is shown to the player, so no control, bidi or
## zero-width character may change how it reads).
static func valid_version(v: Variant) -> String:
	if not v is String:
		return ""
	var s: String = v
	if s.is_empty() or s.length() > VERSION_MAX_BYTES:
		return ""
	for c in s:
		var u := c.unicode_at(0)
		var ok := (u >= 48 and u <= 57) or (u >= 65 and u <= 90) or (u >= 97 and u <= 122) or c in [".", "_", "+", "-"]
		if not ok:
			return ""
	return s

## #706 — what a client shows when it cannot play on a host: { key, args } (args name the host's version, then this
## build's), or {} when it can. Another protocol is refused with the protocol keys; the same protocol on another
## build (or a host that names no valid build) with `menu.join.fail_version`.
static func build_refusal(own_protocol: int, own_version: String, host_protocol: int, host_version: Variant) -> Dictionary:
	var theirs := valid_version(host_version)
	var shown := theirs if theirs != "" else "?"
	var key := protocol_refusal(own_protocol, host_protocol)
	if key != "":
		return { "key": key, "args": [shown, own_version] }
	if theirs != own_version:
		return { "key": "menu.join.fail_version", "args": [shown, own_version] }
	return {}

## The catalog key a client shows when it cannot play on a host of `host_protocol`; "" when it can.
static func protocol_refusal(own_protocol: int, host_protocol: int) -> String:
	if host_protocol == own_protocol:
		return ""
	return "menu.join.fail_protocol_newer" if host_protocol > own_protocol else "menu.join.fail_protocol_older"

## A query carrying `nonce` and the NONCE_EXT_BYTES `ext` (zeros when not given), padded to ANSWER_SIZE. `sign` asks
## the host to sign its answer (byte SIGN_FLAG_AT): only a verifier that knows the key to expect asks, so LAN
## discovery and the join's status query cost the host no signature.
static func encode_query(nonce: int, ext: PackedByteArray = PackedByteArray(), sign: bool = false) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(ANSWER_SIZE)
	b.fill(0)
	_put_magic(b, QUERY_MAGIC)
	b.encode_u8(4, FORMAT)
	b.encode_u32(5, nonce & 0xFFFFFFFF)
	for i in mini(ext.size(), NONCE_EXT_BYTES):
		b[9 + i] = ext[i]
	b[SIGN_FLAG_AT] = 1 if sign else 0
	return b

## True when a query (`decode_query` accepted it) asks for a signed answer.
static func wants_signature(b: PackedByteArray) -> bool:
	return b.size() > SIGN_FLAG_AT and b[SIGN_FLAG_AT] == 1

## The 16-byte nonce of a query (`decode_query` must have accepted it): the u32 and the extension, as sent.
static func query_nonce(b: PackedByteArray) -> PackedByteArray:
	return b.slice(5, 5 + NONCE_BYTES)

## The 16-byte nonce a query made of `nonce` and `ext` carries.
static func full_nonce(nonce: int, ext: PackedByteArray) -> PackedByteArray:
	return query_nonce(encode_query(nonce, ext))

## The nonce of a well-formed query, or -1 for one the host must drop without a reply: shorter than the answer
## (amplification), over QUERY_MAX, another magic or another format.
static func decode_query(b: PackedByteArray) -> int:
	if b.size() < ANSWER_SIZE or b.size() > QUERY_MAX:
		return -1
	if not _has_magic(b, QUERY_MAGIC) or b.decode_u8(4) != FORMAT:
		return -1
	return int(b.decode_u32(5))

## The answer to the query `nonce` (with its NONCE_EXT_BYTES `ext`) for `info` ({protocol, game_port, players,
## max_players, instance, game_version, world_name}), signed by `key` (`HostKey.load_or_create`'s dictionary; {} leaves
## it unsigned). Always exactly ANSWER_SIZE bytes: long names are cut on a character boundary.
static func encode_answer(nonce: int, info: Dictionary, ext: PackedByteArray = PackedByteArray(), key: Dictionary = {}) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(ANSWER_SIZE)
	b.fill(0)
	_put_magic(b, ANSWER_MAGIC)
	b.encode_u8(4, FORMAT)
	b.encode_u32(5, nonce & 0xFFFFFFFF)
	b.encode_u16(9, clampi(int(info.get("protocol", PROTOCOL_VERSION)), 0, 65535))
	b.encode_u16(11, clampi(int(info.get("game_port", 0)), 0, 65535))
	b.encode_u16(13, clampi(int(info.get("players", 0)), 0, 65535))
	b.encode_u16(15, clampi(int(info.get("max_players", 0)), 0, 65535))
	b.encode_u32(17, int(info.get("instance", 0)) & 0xFFFFFFFF)
	_put_text(b, 21, str(info.get("game_version", "")), VERSION_MAX_BYTES)
	_put_text(b, NAME_AT, str(info.get("world_name", "")), STATUS_NAME_BYTES)
	for i in mini(ext.size(), NONCE_EXT_BYTES):
		b[NONCE_EXT_AT + i] = ext[i]
	var seed: PackedByteArray = key.get("seed", PackedByteArray())
	if seed.size() == Ed25519.SEED_BYTES:
		b[TAG_AT] = TAG_ED25519
		var sig := Ed25519.sign(seed, signed_bytes(b, str(key.get("fingerprint", ""))))
		for i in SIG_BYTES:
			b[SIG_AT + i] = sig[i]
	return b

## What a status answer's signature covers: SIGN_DOMAIN · answer[0, SIG_AT) · the signer's fingerprint.
static func signed_bytes(answer: PackedByteArray, fingerprint: String) -> PackedByteArray:
	var m := SIGN_DOMAIN.to_utf8_buffer()
	m.append_array(answer.slice(0, SIG_AT))
	m.append_array(fingerprint.to_utf8_buffer())
	return m

## True when `answer` is signed by `public_key` over the 16-byte `nonce` this verifier sent. False for an unsigned
## answer, another tag, another nonce, another key, or anything malformed.
static func verify_answer(answer: PackedByteArray, nonce: PackedByteArray, public_key: PackedByteArray) -> bool:
	if answer.size() != ANSWER_SIZE or nonce.size() != NONCE_BYTES or public_key.size() != Ed25519.PUBLIC_KEY_BYTES:
		return false
	if not _has_magic(answer, ANSWER_MAGIC) or answer.decode_u8(4) != FORMAT or answer[TAG_AT] != TAG_ED25519:
		return false
	if answer.slice(5, 9) != nonce.slice(0, 4) or answer.slice(NONCE_EXT_AT, NONCE_EXT_AT + NONCE_EXT_BYTES) != nonce.slice(4, NONCE_BYTES):
		return false
	var fp := HostKey.fingerprint(public_key)
	return Ed25519.verify(public_key, signed_bytes(answer, fp), answer.slice(SIG_AT, SIG_AT + SIG_BYTES))

## An answer → {nonce, protocol, game_port, players, max_players, instance, game_version, world_name}, or {} for
## anything malformed (wrong size, magic, format, a length past its cap, a game port of 0).
static func decode_answer(b: PackedByteArray) -> Dictionary:
	if b.size() != ANSWER_SIZE or not _has_magic(b, ANSWER_MAGIC) or b.decode_u8(4) != FORMAT:
		return {}
	var game_port := int(b.decode_u16(11))
	if game_port == 0:
		return {}
	var version := _get_text(b, 21, VERSION_MAX_BYTES)
	if version.is_empty():
		return {}
	var world := _get_text(b, NAME_AT, STATUS_NAME_BYTES)
	if world.is_empty():
		return {}
	var tag := int(b[TAG_AT])
	if tag != TAG_UNSIGNED and tag != TAG_ED25519:
		return {}
	return {
		"nonce": int(b.decode_u32(5)),
		"protocol": int(b.decode_u16(9)),
		"game_port": game_port,
		"players": int(b.decode_u16(13)),
		"max_players": int(b.decode_u16(15)),
		"instance": int(b.decode_u32(17)),
		"game_version": str(version[0]),
		"world_name": str(world[0]),
		"signed": tag != TAG_UNSIGNED,
	}

static func _put_magic(b: PackedByteArray, magic: String) -> void:
	var m := magic.to_ascii_buffer()
	for i in 4:
		b[i] = m[i]

static func _has_magic(b: PackedByteArray, magic: String) -> bool:
	return b.slice(0, 4) == magic.to_ascii_buffer()

## Write `text` at `at` as a length byte + UTF-8, cut to `max_bytes` on a character boundary. Returns the next
## free offset.
static func _put_text(b: PackedByteArray, at: int, text: String, max_bytes: int) -> int:
	var t := clean_text(text)
	var bytes := t.to_utf8_buffer()
	while bytes.size() > max_bytes:
		t = t.left(t.length() - 1)
		bytes = t.to_utf8_buffer()
	b.encode_u8(at, bytes.size())
	for i in bytes.size():
		b[at + 1 + i] = bytes[i]
	return at + 1 + bytes.size()

## [text] for a well-formed field at `at`, [] when its length is past `max_bytes` or the buffer.
static func _get_text(b: PackedByteArray, at: int, max_bytes: int) -> Array:
	if at >= b.size():
		return []
	var n := int(b.decode_u8(at))
	if n > max_bytes or at + 1 + n > b.size():
		return []
	return [clean_text(b.slice(at + 1, at + 1 + n).get_string_from_utf8())]

## A host's text as it may be shown: control characters dropped, outer whitespace trimmed.
static func clean_text(text: String) -> String:
	var out := ""
	for c in text:
		if c.unicode_at(0) >= 32 and c.unicode_at(0) != 127:
			out += c
	return out.strip_edges()
