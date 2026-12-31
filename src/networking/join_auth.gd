extends RefCounted
## Phase 228 — the host's half of the keyed join: a challenge-response that binds a connection to a player key.
##
## 1. The client sends `key_hello` with its algorithm tag and public key.
## 2. The host answers `key_challenge` with its own public key and a single-use nonce that expires
##    (PlayerKeyIdentity.nonceBytes, nonceTtlSeconds).
## 3. The client signs `join | host key fingerprint | nonce | DTLS certificate hash` (PlayerKeyIdentity.joinMessage)
##    and sends `key_proof`. Binding the host's key into the message stops a malicious host from relaying another
##    host's nonce to a victim and replaying the victim's answer there; binding the certificate the client pinned
##    (`HostTls`) ties the proof to this DTLS session, so a man-in-the-middle that terminates DTLS with a certificate
##    of its own cannot relay the proof to the host.
## 4. The host checks the fingerprint is its own and the signature, consumes the nonce, and only then counts the
##    connection as keyed (`fingerprint_of`). Until then the packet router accepts nothing else from the peer.
##
## Refused, each with a reason the client shows through `I18n.t()` (`reason_key`): an algorithm outside
## PlayerKeyIdentity.accepted, a key of the wrong size or not hex, a key a live peer already holds, an unknown,
## reused or expired nonce, a signature over another host's fingerprint, a bad signature. Every refusal counts
## against the peer's address; past MAX_FAILS in FAIL_WINDOW_MSEC the address is refused before any signature is
## checked (an Ed25519 verify is the expensive part, more so in the GDScript fallback). `keyInUse` comes only after
## a valid proof for a key a live peer holds: it is not counted and does not drop the new peer, the host drops the
## OLD connection instead (the proof shows the key's holder reconnected before it timed out), and the client's
## handshake retry then keys the new one. A copied public key without its private key never evicts anyone.
##
## Memory is bounded: one challenge per peer (dropped with the peer, `forget`), at most MAX_ADDRESSES failure
## counters and USED_NONCES_CAP remembered nonces (both cleared whole when full: a cleared nonce is still refused,
## as unknown, since a challenge is consumed by its first proof).

const Ed25519 := preload("res://src/networking/ed25519_signature.gd")
const HostKey := preload("res://src/networking/host_key.gd")
const ModerationRules := preload("res://src/admin/moderation_rules.gd")

const MAX_FAILS := 5
const FAIL_WINDOW_MSEC := 60000
const MAX_ADDRESSES := 4096
const USED_NONCES_CAP := 4096
## Fallbacks when the fabric decision is not loaded (it always is in the game).
const FALLBACK_NONCE_BYTES := 32
const FALLBACK_TTL_SECONDS := 30

## Every refusal this verifier gives, each shown as `menu.join.key_<reason>`. `legacyBound` comes from the
## registry (a pre-Phase-228 id already bound to another key), checked after the proof.
const REASONS := ["algorithm", "keySize", "keyInvalid", "keyInUse", "nonceUnknown", "nonceUsed", "nonceExpired",
	"wrongHost", "badSignature", "rateLimited", "legacyBound", "banned"]

## () -> Dictionary: the host's key (`HostKey.load_or_create`'s dictionary).
var host_key: Callable
## () -> String: the hash of the host's DTLS certificate (`HostTls.cert_hash`); unset or "" signs over "" (tests
## without DTLS).
var cert_hash: Callable = Callable()
## () -> int: monotonic milliseconds (tests drive it); unset reads the engine clock. Not a default lambda: one
## would hold this object and leak it in a reference cycle.
var now_msec: Callable = Callable()

## peer -> { nonce (hex), public_key (bytes), fingerprint, expires_ms }
var _challenges: Dictionary = {}
## peer -> fingerprint, for every keyed peer that is still connected.
var _keyed: Dictionary = {}
## address -> [failures, window start ms]
var _fails: Dictionary = {}
## nonce hex -> true, for every nonce a proof consumed (so a replay is named as one).
var _used: Dictionary = {}
## peer -> the nonce whose proof got `keyInUse`: a repeat of it is answered the same, not counted as a failure.
var _in_use_nonce: Dictionary = {}
## fingerprint -> { at_ms, left_s } of a proof refused as banned: for FAIL_WINDOW_MSEC its next hellos are refused with
## no challenge, so a banned key that reconnects in a loop costs one signature check a minute, not one a connection.
var _banned: Dictionary = {}
var refusals_total: int = 0

func _init(key_source: Callable = Callable(), cert_source: Callable = Callable()) -> void:
	host_key = key_source
	cert_hash = cert_source

static func reason_key(reason: String) -> String:
	if reason == "banned":
		return ModerationRules.key("banned")   # Phase 344 — takes the time left
	return "menu.join.key_" + (reason if reason in REASONS else "badSignature").to_snake_case()

static func nonce_bytes() -> int:
	var d: Resource = GameData.DECISIONS.get("PlayerKeyIdentity", null)
	return int(d.nonceBytes) if d != null and int(d.nonceBytes) >= 16 else FALLBACK_NONCE_BYTES

static func ttl_msec() -> int:
	var d: Resource = GameData.DECISIONS.get("PlayerKeyIdentity", null)
	return (int(d.nonceTtlSeconds) if d != null and int(d.nonceTtlSeconds) > 0 else FALLBACK_TTL_SECONDS) * 1000

## The fabric's accepted tags that this build can verify (only ed25519 today).
static func accepted() -> Array:
	var d: Resource = GameData.DECISIONS.get("PlayerKeyIdentity", null)
	var listed: Array = (d.accepted as Array) if d != null else HostKey.ACCEPTED
	return listed.filter(func(t: Variant) -> bool: return t in HostKey.ACCEPTED)

## The bytes a client signs: `join|<host fingerprint>|<nonce hex>|<DTLS certificate hash>` (PlayerKeyIdentity.joinMessage).
static func message(host_fingerprint: String, nonce_hex: String, dtls_cert_hash: String = "") -> PackedByteArray:
	return ("join|%s|%s|%s" % [host_fingerprint, nonce_hex, dtls_cert_hash]).to_utf8_buffer()

## Client: the proof for a challenge. `key` is `PlayerKey`'s dictionary; returns the signature as hex.
static func sign(key: Dictionary, host_fingerprint: String, nonce_hex: String, dtls_cert_hash: String = "") -> String:
	return Ed25519.sign(key["seed"], message(host_fingerprint, nonce_hex, dtls_cert_hash)).hex_encode()

func _now() -> int:
	return int(now_msec.call()) if now_msec.is_valid() else Time.get_ticks_msec()

func fingerprint_of(peer: int) -> String:
	return str(_keyed.get(peer, ""))

func is_keyed(peer: int) -> bool:
	return _keyed.has(peer)

func forget(peer: int) -> void:
	_in_use_nonce.erase(peer)
	_challenges.erase(peer)
	_keyed.erase(peer)

func _own_fingerprint() -> String:
	var key: Variant = host_key.call() if host_key.is_valid() else {}
	return str((key as Dictionary).get("fingerprint", "")) if key is Dictionary else ""

func _own_cert_hash() -> String:
	return str(cert_hash.call()) if cert_hash.is_valid() else ""

func _own_public_key() -> PackedByteArray:
	var key: Variant = host_key.call() if host_key.is_valid() else {}
	var pk: Variant = (key as Dictionary).get("public_key", PackedByteArray()) if key is Dictionary else null
	return pk if pk is PackedByteArray else PackedByteArray()

## A peer's hello. Returns { challenge: { host_key, nonce, ttl_s } }, { accepted: true } for a peer keyed already
## (a retried hello is answered again, never refused), or { reason }.
func hello(peer: int, address: String, algorithm: Variant, public_key_hex: Variant) -> Dictionary:
	if _keyed.has(peer):
		return { "accepted": true }
	if _limited(address):
		return _refuse(address, "rateLimited")
	if not (algorithm is String) or not ((algorithm as String) in accepted()):
		return _refuse(address, "algorithm")
	if not (public_key_hex is String):
		return _refuse(address, "keyInvalid")
	var hex: String = public_key_hex
	if hex.length() != Ed25519.PUBLIC_KEY_BYTES * 2:
		return _refuse(address, "keySize" if hex.length() > Ed25519.PUBLIC_KEY_BYTES * 2 else "keyInvalid")
	var pk := HostKey.hex_bytes(hex, Ed25519.PUBLIC_KEY_BYTES)
	if pk.is_empty():
		return _refuse(address, "keyInvalid")
	var fp := HostKey.fingerprint(pk, str(algorithm))
	var ban_left := _known_ban(fp)
	if ban_left != 0:
		refusals_total += 1
		return { "reason": "banned", "left_s": ban_left }
	# A key a live peer holds still gets a challenge: only a proof shows the hello comes from the key's holder, and
	# a proof for a held key evicts the old connection (`proof`).
	var own_pk := _own_public_key()
	if own_pk.is_empty():
		return _refuse(address, "wrongHost")   # not hosting: nothing to bind a proof to
	var now := _now()
	var live: Dictionary = _challenges.get(peer, {})
	if not live.is_empty() and str(live["fingerprint"]) == fp and int(live["expires_ms"]) > now:
		# A retried hello gets the same nonce: the proof for it may be on its way.
		return { "challenge": _challenge_packet(live, own_pk, now) }
	var c := {
		"nonce": Crypto.new().generate_random_bytes(nonce_bytes()).hex_encode(),
		"public_key": pk,
		"fingerprint": fp,
		"expires_ms": now + ttl_msec(),
	}
	_challenges[peer] = c
	return { "challenge": _challenge_packet(c, own_pk, now) }

func _challenge_packet(c: Dictionary, own_pk: PackedByteArray, now: int) -> Dictionary:
	return { "host_key": own_pk.hex_encode(), "nonce": str(c["nonce"]),
		"ttl_s": maxi(1, (int(c["expires_ms"]) - now) / 1000) }

## A peer's proof. Returns { fingerprint, public_key } when the peer is keyed now, else { reason }. The peer's
## challenge is consumed either way: a second proof needs a new hello.
func proof(peer: int, address: String, host_fingerprint: Variant, nonce_hex: Variant, signature_hex: Variant) -> Dictionary:
	if _keyed.has(peer):
		return { "fingerprint": str(_keyed[peer]), "public_key": PackedByteArray(), "again": true }
	if _limited(address):
		return _refuse(address, "rateLimited")
	var nonce := str(nonce_hex) if nonce_hex is String else ""
	if nonce != "" and _in_use_nonce.get(peer, "") == nonce:
		# A repeat of the proof that got `keyInUse` (a duplicated challenge signed twice): the same answer, uncounted.
		return { "reason": "keyInUse" }
	if nonce != "" and _used.has(nonce):
		return _refuse(address, "nonceUsed")
	var c: Dictionary = _challenges.get(peer, {})
	if c.is_empty() or nonce == "" or str(c["nonce"]) != nonce:
		return _refuse(address, "nonceUnknown")
	_challenges.erase(peer)
	if _used.size() >= USED_NONCES_CAP:
		_used.clear()
	_used[nonce] = true
	if _now() > int(c["expires_ms"]):
		return _refuse(address, "nonceExpired")
	var own := _own_fingerprint()
	if own == "" or not (host_fingerprint is String) or str(host_fingerprint) != own:
		return _refuse(address, "wrongHost")
	var sig := HostKey.hex_bytes(signature_hex, Ed25519.SIGNATURE_BYTES)
	if sig.is_empty() or not Ed25519.verify(c["public_key"], message(own, nonce, _own_cert_hash()), sig):
		return _refuse(address, "badSignature")
	var fp := str(c["fingerprint"])
	var holder := _holder(peer, fp)
	if holder != 0:
		# The key's holder reconnected before its old connection timed out (a crash, a dropped link): the signature
		# proves it, so the host drops the old connection (`evict`) and the client's handshake retry keys this one.
		_in_use_nonce[peer] = nonce
		return { "reason": "keyInUse", "evict": holder }
	_keyed[peer] = fp
	return { "fingerprint": fp, "public_key": c["public_key"] }

## Undo a proof the registry then refused (`legacyBound`): the peer is not keyed, and the refusal counts.
func revoke(peer: int, address: String, reason: String) -> Dictionary:
	_keyed.erase(peer)
	return _refuse(address, reason)

## Phase 344 — undo a proof whose key is banned. It is not a failure of the address: the proof was good, and other
## players may join from the same machine or network. `left_s`: the seconds left of the ban, negative for no end.
func refuse_banned(peer: int, left_s: int) -> Dictionary:
	if _banned.size() >= MAX_ADDRESSES:
		_banned.clear()
	_banned[fingerprint_of(peer)] = { "at_ms": _now(), "left_s": left_s }
	_keyed.erase(peer)
	refusals_total += 1
	return { "reason": "banned", "left_s": left_s }

## The seconds left of a ban `fp` was refused for within the last window (negative for no end), or 0.
func _known_ban(fp: String) -> int:
	if not _banned.has(fp):
		return 0
	var waited := _now() - int(_banned[fp]["at_ms"])
	var left := int(_banned[fp]["left_s"])
	if waited >= FAIL_WINDOW_MSEC or (left > 0 and waited >= left * 1000):
		_banned.erase(fp)
		return 0
	return left if left < 0 else maxi(1, left - waited / 1000)

## A ban was lifted: every key is checked again at its next proof.
func forget_bans() -> void:
	_banned.clear()

func keyed_peers() -> Array:
	return _keyed.keys()

## The peers keyed with `fp`.
func peers_of(fp: String) -> Array:
	return _keyed.keys().filter(func(p: Variant) -> bool: return str(_keyed[p]) == fp)

## The other live peer keyed with `fp`, or 0.
func _holder(peer: int, fp: String) -> int:
	for other: int in _keyed:
		if other != peer and str(_keyed[other]) == fp:
			return other
	return 0

func _limited(address: String) -> bool:
	var f: Array = _fails.get(address, [])
	if f.is_empty():
		return false
	if _now() - int(f[1]) >= FAIL_WINDOW_MSEC:
		_fails.erase(address)
		return false
	return int(f[0]) >= MAX_FAILS

func _refuse(address: String, reason: String) -> Dictionary:
	refusals_total += 1
	var now := _now()
	var f: Array = _fails.get(address, [])
	if f.is_empty() or now - int(f[1]) >= FAIL_WINDOW_MSEC:
		if not _fails.has(address) and _fails.size() >= MAX_ADDRESSES:
			_fails.clear()
		f = [0, now]
	f[0] = int(f[0]) + 1
	_fails[address] = f
	return { "reason": reason }
