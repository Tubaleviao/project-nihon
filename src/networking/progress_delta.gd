extends RefCounted
## Phase 230 — a signed progress delta: the skill XP a character gained in one world since the last delta.
##
## The issuing host signs (ed25519, Phase 227 `places.progressDelta`) the canonical text of every other field with its
## host key (Phase 299). The delta carries the issuer's public key so any host can verify it; the issuer fingerprint
## must be the fingerprint of that key. XP never comes from the client: a client only stores and presents deltas.

const HostKey := preload("res://src/networking/host_key.gd")
const Ed25519 := preload("res://src/networking/ed25519_signature.gd")

const DOMAIN := "nihon-progress-delta-v1"
const MAX_SKILLS := 64

const R_MALFORMED := "import.refused.malformed"
const R_SIGNATURE := "import.refused.signature"

## A signed delta. `host_key` is a HostKey dictionary; `skill_xp` { skill: positive int }.
static func make(host_key: Dictionary, player_key: String, character_id: String, skill_xp: Dictionary, sequence: int) -> Dictionary:
	var d := {
		"id": Crypto.new().generate_random_bytes(16).hex_encode(),
		"playerKey": player_key, "characterId": character_id,
		"issuerKey": str(host_key["fingerprint"]),
		"issuerPublicKey": (host_key["public_key"] as PackedByteArray).hex_encode(),
		"worldId": str(host_key["world_id"]), "skillXp": skill_xp.duplicate(), "sequence": sequence,
	}
	d["signature"] = Ed25519.sign(host_key["seed"], message(d)).hex_encode()
	return d

## The bytes that are signed: every field but the signature, skills sorted, no ambiguity between fields.
static func message(d: Dictionary) -> PackedByteArray:
	var xp: Dictionary = d.get("skillXp", {}) if d.get("skillXp", {}) is Dictionary else {}
	var names := xp.keys()
	names.sort()
	var parts: Array = []
	for n in names:
		parts.append("%s=%d" % [str(n), int(xp[n])])
	var text := "\n".join([DOMAIN, str(d.get("id", "")), str(d.get("playerKey", "")), str(d.get("characterId", "")),
			str(d.get("issuerKey", "")), str(d.get("issuerPublicKey", "")), str(d.get("worldId", "")),
			str(int(d.get("sequence", 0))), ",".join(parts)])
	return text.to_utf8_buffer()

## True when `d` has every field with the right type and sane skills (positive integers, bounded names).
static func well_formed(d: Variant) -> bool:
	if not d is Dictionary:
		return false
	for k in ["id", "playerKey", "characterId", "issuerKey", "issuerPublicKey", "worldId", "signature"]:
		if not d.get(k) is String or str(d[k]) == "" or str(d[k]).length() > 200:
			return false
	if not _whole(d.get("sequence")) or int(d["sequence"]) < 0:
		return false
	var xp: Variant = d.get("skillXp")
	if not xp is Dictionary or (xp as Dictionary).is_empty() or (xp as Dictionary).size() > MAX_SKILLS:
		return false
	for k in xp:
		if not k is String or k == "" or k.length() > 32 or not _whole(xp[k]) or int(xp[k]) <= 0 or float(xp[k]) > 1.0e9:
			return false
	return true

## "" when the signature is valid for the issuer key the delta names, else a refusal key.
static func verify(d: Variant) -> String:
	if not well_formed(d):
		return R_MALFORMED
	var pk := HostKey.hex_bytes(d["issuerPublicKey"], 32)
	var sig := HostKey.hex_bytes(d["signature"], 64)
	if pk.is_empty() or sig.is_empty() or HostKey.fingerprint(pk) != str(d["issuerKey"]):
		return R_SIGNATURE
	return "" if Ed25519.verify(pk, message(d), sig) else R_SIGNATURE

## An integer, or a float with a whole value: JSON gives back every number as a float.
static func _whole(v: Variant) -> bool:
	return v is int or (v is float and is_finite(v) and v == floorf(v) and absf(v) < 1.0e12)
