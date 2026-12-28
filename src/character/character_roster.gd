extends RefCounted
## Phase 226 — several characters per player. The fabric's `CharacterRoster` world system
## (fabric/gameplay/character_roster.js) splits the PLAYER (the account a client presents when it connects) from
## the CHARACTER (who walks the world). This is the host's table of which characters each account keeps.
##
## Every slice keeps keying its state on the session's player id, and that id IS the character id: a character's
## record, pack, skills, clan membership and owned structures are its own, so a new character starts from scratch
## and copies nothing from its siblings. The account is only who connects.
##
## Migration (`adopt_legacy`): a save from before Phase 226 has one record per player id. That id becomes the
## account AND its first character, so every world section keyed by it (names, clans, structures, chests) keeps
## resolving unchanged. Later characters get fresh ids. A fresh account's first character takes the account id
## too, so the rule is the same for every account.
##
## The table lives in the world record (`roster`) and is resident in full: an account claim must be checked
## against every character id (`account_of`), so one character's id can never be presented as an account.

const FALLBACK_LIMIT := 4
const FALLBACK_REFUSALS := {
	"limit": "characters.refuse.limit",
	"nameTaken": "creation.refuse.name_taken",
	"confirm": "characters.refuse.confirm",
	"unknown": "characters.refuse.unknown",
	"rateLimited": "characters.refuse.rate_limited",
}
## A runtime refusal the fabric's list does not name: the character (or its account) is in the world right now.
const IN_PLAY_REFUSAL := "characters.refuse.in_play"
## Most accounts a world record may restore (a hand-edited record cannot grow the table without bound).
const MAX_ACCOUNTS := 100000
## Phase 364 — most character profiles one account may map on this server (a profile id is the client's to mint, so
## the map is bounded like the character list; a profile past it is refused like a character past the limit).
const MAX_PROFILES := 64

## account -> { "characters": [character id, …] (oldest first), "last": character id, "played": { id: unix s },
##              "profiles": { profile id: character id } (Phase 364, world format 7; absent in older records) }
var _accounts: Dictionary = {}
## character id -> account
var _owner: Dictionary = {}
## Phase 228 — player key fingerprint -> account. An account's own entry keeps it as "key"; an account with none
## is from before Phase 228 and is bound once to the first key that presents its id (`set_key`).
var _by_key: Dictionary = {}

# ── fabric ───────────────────────────────────────────────────────────────

static func _fabric() -> Resource:
	return GameData.WORLD_SYSTEMS.get("CharacterRoster", null)

## Characters one player may keep on one server (`CharacterRoster.limit`).
static func limit() -> int:
	var res := _fabric()
	return int(res.limit) if res != null and int(res.limit) > 0 else FALLBACK_LIMIT

## The locale key the host refuses with for `reason` (`limit`, `nameTaken`, `confirm`, `unknown`, `rateLimited`).
static func refusal_key(reason: String) -> String:
	var res := _fabric()
	if res != null and (res.refusals as Dictionary).has(reason):
		return str(res.refusals[reason])
	return str(FALLBACK_REFUSALS.get(reason, IN_PLAY_REFUSAL if reason == "inPlay" else ""))

## What a deleted character's structures become: "clan" (its clan's, ownerless without one) or "ownerless".
static func on_delete() -> String:
	var res := _fabric()
	return str(res.onDelete) if res != null else "clan"

## Every locale key the host may send on the list (the catalog test holds each to `locale/ui.csv`).
static func refusal_keys() -> Array:
	var out: Array = []
	for reason: String in FALLBACK_REFUSALS:
		out.append(refusal_key(reason))
	out.append(IN_PLAY_REFUSAL)
	return out

# ── queries ──────────────────────────────────────────────────────────────

func has_account(account: String) -> bool:
	return _accounts.has(account)

## The account `character_id` belongs to, "" when it is no character on this server.
func account_of(character_id: String) -> String:
	return str(_owner.get(character_id, ""))

func is_character(character_id: String) -> bool:
	return _owner.has(character_id)

## The account's characters, oldest first.
func characters_of(account: String) -> Array:
	return (_accounts[account]["characters"] as Array).duplicate() if _accounts.has(account) else []

func count_of(account: String) -> int:
	return (_accounts[account]["characters"] as Array).size() if _accounts.has(account) else 0

## The character the account played last, else its oldest, else "".
func last_of(account: String) -> String:
	if not _accounts.has(account):
		return ""
	var a: Dictionary = _accounts[account]
	var chars: Array = a["characters"]
	if chars.has(str(a["last"])):
		return str(a["last"])
	return str(chars[0]) if not chars.is_empty() else ""

## Unix seconds the character was last entered, 0 for never.
func played_at(character_id: String) -> int:
	var account := account_of(character_id)
	return int((_accounts[account]["played"] as Dictionary).get(character_id, 0)) if account != "" else 0

## Phase 364 — a client profile id: 32 lower-case hex digits (`ProfileStore` mints them).
static func valid_profile_id(id: Variant) -> bool:
	if not (id is String) or (id as String).length() != 32:
		return false
	for c in (id as String):
		if not ((c >= "0" and c <= "9") or (c >= "a" and c <= "f")):
			return false
	return true

## Phase 364 — the character of `account` the client profile `profile_id` is mapped to on this server, "" for none.
## Only ever one of the account's own characters: a profile id is per account, never a way into another's.
func character_of_profile(account: String, profile_id: String) -> String:
	if not _accounts.has(account):
		return ""
	var cid := str((_accounts[account].get("profiles", {}) as Dictionary).get(profile_id, ""))
	return cid if account_of(cid) == account else ""

## Phase 364 — the profile a character of `account` is mapped from, "" for none.
func profile_of_character(account: String, character_id: String) -> String:
	if not _accounts.has(account):
		return ""
	var profiles: Dictionary = _accounts[account].get("profiles", {})
	for p: String in profiles:
		if str(profiles[p]) == character_id:
			return p
	return ""

## Phase 364 — map `profile_id` to `character_id` of `account`, once: false when the id is malformed, the character
## is not the account's, either side is already mapped, or the account is at MAX_PROFILES.
func map_profile(account: String, profile_id: String, character_id: String) -> bool:
	if not valid_profile_id(profile_id) or account_of(character_id) != account or account == "":
		return false
	if not _accounts[account].has("profiles"):
		_accounts[account]["profiles"] = {}
	var profiles: Dictionary = _accounts[account]["profiles"]
	if profiles.has(profile_id) or profile_of_character(account, character_id) != "" or profiles.size() >= MAX_PROFILES:
		return false
	profiles[profile_id] = character_id
	return true

## Phase 364 review — drop `profile_id`'s mapping in `account` (its character stays the account's). False for none.
func unmap_profile(account: String, profile_id: String) -> bool:
	if not _accounts.has(account) or not (_accounts[account].get("profiles", null) is Dictionary):
		return false
	return (_accounts[account]["profiles"] as Dictionary).erase(profile_id)

## Phase 344 — every account and character id: an account whose characters were all deleted is still a player.
func all_ids() -> Array:
	return _accounts.keys() + _owner.keys().filter(func(id: Variant) -> bool: return not _accounts.has(id))

func account_count() -> int:
	return _accounts.size()

## Phase 228 — the key fingerprint `account` is bound to ("" for none: a pre-Phase-228 account, or the host's own).
func key_of(account: String) -> String:
	return str((_accounts[account] as Dictionary).get("key", "")) if _accounts.has(account) else ""

## Phase 228 — the account a key fingerprint is bound to ("" for none).
func account_of_key(fingerprint: String) -> String:
	return str(_by_key.get(fingerprint, ""))

## A fingerprint as `HostKey.fingerprint` writes it: "<tag>:" and 64 lower-case hex digits.
static func valid_fingerprint(fp: String) -> bool:
	var tag := fp.get_slice(":", 0)
	var hex := fp.get_slice(":", 1)
	if fp.get_slice_count(":") != 2 or tag == "" or hex.length() != 64:
		return false
	for c in tag:
		if not ((c >= "a" and c <= "z") or (c >= "0" and c <= "9") or c == "+"):
			return false
	for c in hex:
		if not ((c >= "0" and c <= "9") or (c >= "a" and c <= "f")):
			return false
	return true

# ── changes ──────────────────────────────────────────────────────────────

## Open an empty account. Idempotent. Past MAX_ACCOUNTS it still opens (a join is never refused for it) but warns:
## the next load keeps only MAX_ACCOUNTS.
func add_account(account: String) -> void:
	if account != "" and not _accounts.has(account):
		if _accounts.size() == MAX_ACCOUNTS:
			push_warning("CharacterRoster: more than %d accounts on this server" % MAX_ACCOUNTS)
		_accounts[account] = { "characters": [], "last": "", "played": {} }

## Give `account` the character `character_id`. False when the id already belongs to a character, or the account
## is at the limit (the caller refuses first; this is the last guard).
func add_character(account: String, character_id: String) -> bool:
	if account == "" or character_id == "" or _owner.has(character_id):
		return false
	add_account(account)
	var chars: Array = _accounts[account]["characters"]
	if chars.size() >= limit():
		return false
	chars.append(character_id)
	_owner[character_id] = account
	return true

## Drop the character from its account; returns the account ("" when it was none). The account stays, empty.
func remove_character(character_id: String) -> String:
	var account := account_of(character_id)
	if account == "":
		return ""
	var a: Dictionary = _accounts[account]
	(a["characters"] as Array).erase(character_id)
	(a["played"] as Dictionary).erase(character_id)
	if str(a["last"]) == character_id:
		a["last"] = ""
	var profile := profile_of_character(account, character_id)
	if profile != "":
		(a["profiles"] as Dictionary).erase(profile)   # Phase 364: the profile gets a fresh character next time
	_owner.erase(character_id)
	return account

## Phase 228 — bind `account` to the key `fingerprint`, once: false when the account is unknown or already has a
## key, or the key is already some account's.
func set_key(account: String, fingerprint: String) -> bool:
	if not _accounts.has(account) or key_of(account) != "" or _by_key.has(fingerprint) or not valid_fingerprint(fingerprint):
		return false
	_accounts[account]["key"] = fingerprint
	_by_key[fingerprint] = account
	return true

## The character was entered now: it becomes its account's last, stamped `unix`.
func note_played(character_id: String, unix: int) -> void:
	var account := account_of(character_id)
	if account == "":
		return
	_accounts[account]["last"] = character_id
	_accounts[account]["played"][character_id] = unix

## A pre-Phase-226 player id (`migrateSave`): the id becomes an account whose first (and last) character is the
## id itself. A no-op (false) when it is already an account or already some account's character.
func adopt_legacy(player_id: String) -> bool:
	if player_id == "" or _accounts.has(player_id) or _owner.has(player_id):
		return false
	add_account(player_id)
	add_character(player_id, player_id)
	_accounts[player_id]["last"] = player_id
	return true

# ── record ───────────────────────────────────────────────────────────────

## The table as the world record stores it.
func to_data() -> Dictionary:
	return _accounts.duplicate(true)

## Restore the table from a world record. `valid_id` (`(id) -> bool`) screens every account and character id; a
## bad id, a character claimed twice, a list past the limit and an account past MAX_ACCOUNTS are dropped.
func from_data(raw: Variant, valid_id: Callable = Callable()) -> void:
	_accounts.clear()
	_owner.clear()
	_by_key.clear()
	if not (raw is Dictionary):
		return
	var accounts: Array = (raw as Dictionary).keys()
	accounts.sort()
	for account: Variant in accounts:
		if _accounts.size() >= MAX_ACCOUNTS:
			push_warning("CharacterRoster: the world record holds more than %d accounts; the rest were not loaded" % MAX_ACCOUNTS)
			break
		var a: Variant = raw[account]
		if not (account is String) or not (a is Dictionary) or not _ok(str(account), valid_id):
			continue
		add_account(account)
		var chars: Variant = (a as Dictionary).get("characters", [])
		if chars is Array:
			for c: Variant in chars:
				if c is String and _ok(c, valid_id):
					add_character(account, c)
		var played: Variant = (a as Dictionary).get("played", {})
		if played is Dictionary:
			for c: Variant in played:
				var at: Variant = played[c]
				if c is String and account_of(c) == account and (at is int or at is float) and float(at) >= 0.0:
					_accounts[account]["played"][c] = int(at)
		var last := str((a as Dictionary).get("last", ""))
		if account_of(last) == account:
			_accounts[account]["last"] = last
		var profiles: Variant = (a as Dictionary).get("profiles", {})   # Phase 364 (world format 7)
		if profiles is Dictionary:
			var pids: Array = (profiles as Dictionary).keys()
			pids.sort()
			for p: Variant in pids:
				if p is String and profiles[p] is String:
					map_profile(account, p, profiles[p])   # malformed, foreign, doubled or past the cap: dropped
		var key: Variant = (a as Dictionary).get("key", "")
		if key is String and key != "":
			set_key(account, key)   # a malformed or duplicate key is dropped: that account is claimable again by id only

static func _ok(id: String, valid_id: Callable) -> bool:
	return id != "" and (not valid_id.is_valid() or bool(valid_id.call(id)))
