extends RefCounted
## Phase 230 — importing a character's progress into this world.
##
## The joining client presents the progress deltas (`ProgressDelta`) it stored from other worlds. This host decides by
## its import policy: `local` ignores them (a fresh character), `trusted` keeps deltas signed by a listed host key,
## `open` keeps any signed delta (anyone can run a host, so never the default). A delta is applied only when its
## signature is valid, it was issued to the player key that signed this join, its issuer is accepted and is not this
## host (its own record already holds that XP), and (issuer, sequence) was not applied before for that key. The import
## is bounded by the fabric's CharacterPortability.importBounds. Nothing but skill XP is imported: the character
## arrives with no items, research, books or memberships because the caller adds XP to a fresh record only.
## The ledger of applied (issuer, sequence) pairs and the per-day XP are part of the host's save (`to_save`).

const ProgressDelta := preload("res://src/networking/progress_delta.gd")
const HostKey := preload("res://src/networking/host_key.gd")

const POLICY_LOCAL := "local"
const POLICY_TRUSTED := "trusted"
const POLICY_OPEN := "open"
## Keys whose rate counters are kept (`_recent` is evicted oldest first: it only slows imports down).
const MAX_KEYS := 4096
## The applied ledger is never evicted (#866: dropping a key's entry would let its deltas apply again). It is compact,
## one sequence watermark per (key, issuer, character) under a fixed-size hashed name, so it holds this many keys;
## past it a new key's import is refused whole (`R_FULL`) and the character starts fresh. Sources (issuer, character)
## kept per key: a delta from one more is refused (`R_FULL`). Worst case 16,384 × 16 short entries. Under `open`
## anyone can fill it with self-signed deltas (one more reason `open` is never the default).
const MAX_LEDGER_KEYS := 16384
const MAX_SOURCES := 16
const POLICIES := [POLICY_LOCAL, POLICY_TRUSTED, POLICY_OPEN]

const R_MALFORMED := "import.refused.malformed"
const R_POLICY := "import.refused.policy"
const R_COUNT := "import.refused.count"
const R_SIZE := "import.refused.size"
const R_RATE := "import.refused.rate"
const R_OTHER_KEY := "import.refused.other_key"
const R_ISSUER := "import.refused.issuer"
const R_OWN := "import.refused.own"
const R_DUPLICATE := "import.refused.duplicate"
const R_CAP_DELTA := "import.refused.cap_delta"
const R_CAP_DAY := "import.refused.cap_day"
const R_FULL := "import.refused.full"

var policy := POLICY_LOCAL
## Fingerprints of the host keys whose deltas a `trusted` policy accepts.
var trusted: Array = []
var own_fingerprint := ""
## Phase 364 — the world id this host signs with: only its own deltas FOR THIS WORLD are skipped as its own ("" keeps
## the Phase 230 rule, every delta it signed). A listen host's key is shared by every local world on the machine.
var own_world_id := ""
## Phase 364 review — the world id the shared key file names (`host_key.json`): before Phase 364 a listen host signed
## every local world's deltas with it, so a delta naming it (or no well-formed world id) is this key's own, never
## another local world's.
var key_world_id := ""
## Phase 364 — a listen host: deltas its own key signed in the machine's other local worlds count whatever the policy
## (the player's own worlds share progress), past the XP caps (the key is the player's own; the ledger still counts each
## once), for the listen host's own local player only (`evaluate(..., local = true)`): a guest's deltas keep the
## policy and the caps. A dedicated server leaves it off and keeps its policy for them.
var own_worlds := false
var bounds := {}
## { player key: { "s:<hash of issuer and character>": highest applied sequence } }. Deltas are applied in ascending
## (source, sequence) order and a source stops at its first daily-cap refusal, so every sequence at or under the
## watermark was applied or passed over. An issuer numbers one key's deltas across its characters, hence one mark per
## character. A client presents a character's newest deltas (`DeltaStore.MAX_PRESENT`), so a delta older than the
## newest presented one is never offered again either way. Exact pairs from a save made before #866
## ({ "<issuer>#<sequence>": true }) are kept as they are and still refuse what they name.
var _applied := {}
## { player key: { "day": int, "xp": int } }
var _daily := {}
## { player key: [unix seconds of recent imports] }
var _recent := {}

func _init(own: String = "", p: String = POLICY_LOCAL, trusted_keys: Array = [], b: Dictionary = {}) -> void:
	own_fingerprint = own
	policy = p if p in POLICIES else POLICY_LOCAL
	trusted = trusted_keys.duplicate()
	bounds = b if not b.is_empty() else default_bounds()

static func default_bounds() -> Dictionary:
	var row: Variant = GameData.WORLD_SYSTEMS["CharacterPortability"]
	return (row.importBounds as Dictionary).duplicate() if row != null else {}

## Evaluates one join's import. `player_key` is the fingerprint that signed the join; `deltas` is untrusted client
## data; `payload_bytes` its encoded size; `now` unix seconds. Returns
## { reason: String ("" = considered), xp: { skill: int }, applied: int, refused: [{ index, reason }] }.
## Records the applied pairs and counters itself, only for deltas it accepts; a whole-import refusal changes nothing.
## `local`: the listen host's own player (no connection), the only one the own-world exemption applies to.
func evaluate(player_key: String, deltas: Variant, payload_bytes: int, now: int, local: bool = false) -> Dictionary:
	var out := { "reason": "", "xp": {}, "applied": 0, "refused": [] }
	if policy == POLICY_LOCAL and not (own_worlds and local):
		out["reason"] = R_POLICY
		return out
	if not deltas is Array or (deltas as Array).is_empty():
		return out
	if (deltas as Array).size() > int(bounds["maxDeltas"]):
		out["reason"] = R_COUNT
		return out
	if payload_bytes > int(bounds["maxFileBytes"]):
		out["reason"] = R_SIZE
		return out
	if not _applied.has(player_key) and _applied.size() >= MAX_LEDGER_KEYS:
		out["reason"] = R_FULL
		return out
	_evict(_recent)   # bounded memory: keys are free to make
	var recent: Array = (_recent.get(player_key, []) as Array).filter(func(t: int) -> bool: return now - t < 3600)
	if recent.size() >= int(bounds["importsPerKeyPerHour"]):
		out["reason"] = R_RATE
		return out
	recent.append(now)
	_recent[player_key] = recent
	var ledger: Dictionary = _applied.get(player_key, {})
	var day := now / 86400
	var daily: Dictionary = _daily.get(player_key, { "day": day, "xp": 0 })
	if int(daily["day"]) != day:
		daily = { "day": day, "xp": 0 }
	ledger = ledger.duplicate()
	var sources := ledger.keys().filter(func(k: String) -> bool: return k.begins_with("s:")).size()
	var xp := {}
	var stopped := {}   # issuers past a daily-cap refusal in this import
	for i in _ascending(deltas as Array):
		var d: Variant = (deltas as Array)[i]
		var why := _refusal(player_key, d, ledger, daily, local)
		var src := _source(d) if ProgressDelta.well_formed(d) else ""
		if why == "" and stopped.has(src):
			why = R_CAP_DAY
		if why == "" and not ledger.has(src):
			if sources >= MAX_SOURCES:
				why = R_FULL
			else:
				sources += 1
		if why != "":
			out["refused"].append({ "index": i, "reason": why })
			if why == R_CAP_DAY:
				stopped[src] = true
			continue
		var total := 0
		for s in d["skillXp"]:
			xp[s] = int(xp.get(s, 0)) + int(d["skillXp"][s])
			total += int(d["skillXp"][s])
		ledger[src] = int(d["sequence"])
		if not _own_world_delta(d, local):
			daily["xp"] = int(daily["xp"]) + total
		out["applied"] += 1
	if ledger.is_empty():   # nothing applied, nothing to remember: a key that never imported takes no ledger slot
		return out
	_prune_daily(day)
	_applied[player_key] = ledger
	_daily[player_key] = daily
	out["xp"] = xp
	return out

static func _source(d: Dictionary) -> String:
	return "s:" + ("%s|%s" % [str(d["issuerKey"]), str(d["characterId"])]).sha256_text().left(24)

## The indices of `deltas`: well-formed ones by (source, sequence) ascending, then the rest (refused as malformed).
static func _ascending(deltas: Array) -> Array:
	var good: Array = []
	var bad: Array = []
	for i in deltas.size():
		(good if ProgressDelta.well_formed(deltas[i]) else bad).append(i)
	good.sort_custom(func(x: int, y: int) -> bool:
		var ix := _source(deltas[x])
		var iy := _source(deltas[y])
		return ix < iy if ix != iy else int(deltas[x]["sequence"]) < int(deltas[y]["sequence"]))
	return good + bad

## The day counters of keys with no ledger, and of other days, matter no more: drop them past MAX_KEYS.
func _prune_daily(day: int) -> void:
	if _daily.size() < MAX_KEYS:
		return
	for k in _daily.keys():
		if int(_daily[k]["day"]) != day or not _applied.has(k):
			_daily.erase(k)

## Keeps `table` under MAX_KEYS by dropping the oldest keys (insertion order), never the whole table.
static func _evict(table: Dictionary) -> void:
	while table.size() >= MAX_KEYS:
		table.erase(table.keys()[0])

func _refusal(player_key: String, d: Variant, ledger: Dictionary, daily: Dictionary, local: bool = false) -> String:
	# Cheap field checks first: the signature check (ed25519 in GDScript) is the costly one and the input is untrusted.
	if not ProgressDelta.well_formed(d):
		return R_MALFORMED
	if str(d["playerKey"]) != player_key:
		return R_OTHER_KEY
	var issuer := str(d["issuerKey"])
	if issuer == own_fingerprint and not _other_own_world(str(d["worldId"])):
		return R_OWN
	var own_world := _own_world_delta(d, local)
	if policy == POLICY_LOCAL and not own_world:
		return R_POLICY
	if policy == POLICY_TRUSTED and not own_world and not issuer in trusted:
		return R_ISSUER
	var seq := int(d["sequence"])
	if seq <= int(ledger.get(_source(d), -1)) or ledger.has("%s#%d" % [issuer, seq]):
		return R_DUPLICATE
	var total := 0
	for s in d["skillXp"]:
		if not GameData.SKILLS.has(str(s)):
			return R_MALFORMED   # only the game's own skills; junk names would bloat the record
		if int(d["skillXp"][s]) > int(bounds["maxXpPerDelta"]) and not own_world:
			return R_CAP_DELTA
		total += int(d["skillXp"][s])
	if int(daily["xp"]) + total > int(bounds["maxXpPerKeyPerDay"]) and not own_world:
		return R_CAP_DAY
	var bad := ProgressDelta.verify(d)
	if bad != "":
		return bad
	return ""

## Phase 364 — a delta this listen host's own key signed in another of the machine's local worlds, presented by the
## host's own local player (never a guest's).
func _own_world_delta(d: Dictionary, local: bool) -> bool:
	return local and own_worlds and str(d["issuerKey"]) == own_fingerprint and _other_own_world(str(d["worldId"]))

## Phase 364 review — `world_id` names another world than this one: well-formed, not this world's and not the shared
## key's own (what every local world signed with before Phase 364). False while this host has no world id of its own.
func _other_own_world(world_id: String) -> bool:
	if own_world_id == "" or world_id == own_world_id or world_id == key_world_id:
		return false
	return HostKey.hex_bytes(world_id, HostKey.WORLD_ID_BYTES).size() == HostKey.WORLD_ID_BYTES

## Adds an evaluated import's XP to `registry` for `player_id`; only skill XP, nothing else.
static func apply_to(registry: Object, player_id: String, result: Dictionary) -> void:
	for s in result["xp"]:
		registry.add_skill_xp(player_id, str(s), int(result["xp"][s]))

func to_save() -> Dictionary:
	return { "applied": _applied.duplicate(true), "daily": _daily.duplicate(true) }

func load_save(data: Variant) -> void:
	_applied = {}
	_daily = {}
	if not data is Dictionary:
		return
	var a: Variant = data.get("applied", {})
	if a is Dictionary:
		for k in a:
			if k is String and a[k] is Dictionary:
				var marks := {}
				for e in a[k]:
					var v: Variant = a[k][e]
					if not e is String:
						continue
					if v is bool and v and (e as String).contains("#"):   # an exact pair from before #866
						marks[e] = true
					elif (e as String).begins_with("s:") and _whole(v):
						marks[e] = int(v)
				if not marks.is_empty():
					_applied[k] = marks
	var dd: Variant = data.get("daily", {})
	if dd is Dictionary:
		for k in dd:
			if k is String and dd[k] is Dictionary and _whole(dd[k].get("day")) and _whole(dd[k].get("xp")):
				_daily[k] = { "day": int(dd[k]["day"]), "xp": int(dd[k]["xp"]) }

## JSON hands every number back as a float: a whole one counts as an int.
static func _whole(v: Variant) -> bool:
	return v is int or (v is float and v == floorf(v))
