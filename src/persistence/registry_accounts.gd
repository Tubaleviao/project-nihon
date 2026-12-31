extends RefCounted
## Phase 226 — the host's accounts: who connects, as opposed to the character a session plays.
##
## Every slice keys its state on the session's player id, which IS the character id (see CharacterRoster). This
## is the PlayerRegistry's account half: which account a connection presented and which of its characters it
## enters (`resolve`), the character list it is sent (`roster_view`), and making and deleting characters. It
## reads and writes the registry it belongs to (`reg`), whose `roster` is the table of accounts.

const CharacterRoster := preload("res://src/character/character_roster.gd")
const CreationRules := preload("res://src/character/creation_rules.gd")
const Diag := preload("res://src/core/diag.gd")

var reg: Node = null
## peer_id -> the account that connection entered as.
var _peer_accounts: Dictionary = {}
## peer_id -> the character its join intent asked for (absent: the account's last).
var _peer_characters: Dictionary = {}
## Phase 228 — peer_id -> the player key fingerprint the connection proved it holds (`JoinAuth`).
var _peer_keys: Dictionary = {}
## Phase 364 — peer_id -> the client profile its join intent carried (`clean_profile`), consumed by `resolve`.
var _peer_profiles: Dictionary = {}
## Phase 364 — character id -> the refusal its profile's creation got here ("name_taken", …), for the screen it opens.
var _profile_refusals: Dictionary = {}
## Most refusals kept (one per character whose profile creation failed; cleared on success).
const MAX_PROFILE_REFUSALS := 4096

func _init(registry: Node) -> void:
	reg = registry

## Which character a join enters. Phase 228: a keyed connection's account is the one its key is bound to
## (`bind_key`); a key bound to none gets a fresh account bound to it, whose first character takes the account id.
## `claimed_id` is read only for a connection with no key, which the network never delivers (the packet router
## drops every intent of an un-keyed peer): an in-process caller, which may claim an account no key is bound to.
## The character is the one the join intent asked for (`note_character_choice`), else the account's last.
## Returns { player_id, account, reconnected }, or {} when the join asked for a character that is not the
## account's (`playCharacter`) or the account is in play on another connection: refused with the list, nothing bound.
func resolve(peer_id: int, claimed_id: String) -> Dictionary:
	var wanted := str(_peer_characters.get(peer_id, ""))
	_peer_characters.erase(peer_id)
	var profile: Dictionary = _peer_profiles.get(peer_id, {})
	_peer_profiles.erase(peer_id)
	if not profile.is_empty():
		wanted = ""   # Phase 364: the profile names the character, through this account's own map
	var fp := str(_peer_keys.get(peer_id, ""))
	var account := ""
	if fp != "":
		account = reg.roster.account_of_key(fp)
		if account != "" and account_online(account):
			GameBus.character_roster_synced.emit(peer_id, roster_view(account, "play", "inPlay", wanted))
			return {}
	else:
		account = claimed_id if account_claimable(claimed_id) else ""
	var player_id := ""
	if account != "":
		if wanted != "" and reg.roster.account_of(wanted) != account:
			GameBus.character_roster_synced.emit(peer_id, roster_view(account, "play", "unknown", wanted))
			return {}
		player_id = wanted if wanted != "" else reg.roster.last_of(account)
		if not profile.is_empty():
			var made := profile_character(account, profile)
			if made.has("reason"):
				GameBus.character_roster_synced.emit(peer_id, roster_view(account, "play", str(made["reason"])))
				return {}
			player_id = str(made["id"])
		if player_id == "":
			# Every character was deleted: a join with no choice makes a fresh one.
			player_id = reg.mint_player_id()
			reg.roster.add_character(account, player_id)
		reg._ensure_record_loaded(player_id)
	else:
		if claimed_id != "" and fp == "":
			Diag.warn("PlayerRegistry: peer %d claimed unavailable id '%s' — minting a fresh identity" % [peer_id, claimed_id])
		account = reg.mint_player_id()
		player_id = account
		reg.roster.add_character(account, player_id)
		if fp != "":
			reg.roster.set_key(account, fp)
		if not profile.is_empty():
			player_id = str(profile_character(account, profile).get("id", player_id))   # the fresh first character
	_peer_accounts[peer_id] = account
	reg.roster.note_played(player_id, int(Time.get_unix_time_from_system()))
	var reconnected: bool = reg.has_player(player_id)
	if not profile.is_empty():
		reg.ensure_player(player_id)
		apply_profile_creation(player_id, profile)
	return { "player_id": player_id, "account": account, "reconnected": reconnected }

## Phase 228 — a connection proved it holds the key `fingerprint`. A key no account is bound to may bring the id a
## pre-Phase-228 client cached (`legacy_id`, `bindOnFirstKey`): an account no key is bound to yet is bound to this
## key now, once, and logged. Returns "" when the connection is keyed, else the refusal: `legacyBound` when the
## legacy id's account is bound to another key (a copied id is worthless once its owner has joined with a key).
## A legacy id naming no claimable account is ignored: the key joins as a new player.
func bind_key(peer_id: int, fingerprint: String, legacy_id: String = "") -> String:
	if fingerprint == "":
		return "keyInvalid"
	if reg.roster.account_of_key(fingerprint) == "" and legacy_id != "":
		if reg.roster.key_of(legacy_id) != "":
			Diag.warn("PlayerRegistry: peer %d presented an id already bound to another key — refused" % peer_id)
			return "legacyBound"
		if account_claimable(legacy_id) and reg.roster.set_key(legacy_id, fingerprint):
			print("[Server] account %s bound to player key %s (first key to present it)" % [
				legacy_id.left(24), fingerprint.get_slice(":", 1).left(16)])
	_peer_keys[peer_id] = fingerprint
	return ""

## The key fingerprint a connection proved ("" when none).
func key_of_peer(peer_id: int) -> String:
	return str(_peer_keys.get(peer_id, ""))

## The account a connection speaks for before it is bound to a character: its key's account ("" for a new key).
func keyed_account(peer_id: int) -> String:
	var fp := key_of_peer(peer_id)
	return reg.roster.account_of_key(fp) if fp != "" else ""

## Remember which character a connection's join intent asked for ("" for its account's last). Consumed by the
## next `resolve` of that peer; a malformed id is dropped, so the join falls back to the last.
func note_character_choice(peer_id: int, character_id: String) -> void:
	if character_id != "" and reg.looks_like_player_id(character_id):
		_peer_characters[peer_id] = character_id
	else:
		_peer_characters.erase(peer_id)

## Phase 364 — remember the client profile a connection's join intent carried (untrusted: see `clean_profile`). A
## malformed one is dropped, so the join goes on as one without a profile.
func note_profile_choice(peer_id: int, raw: Variant) -> void:
	var clean := clean_profile(raw)
	if clean.is_empty():
		_peer_profiles.erase(peer_id)
	else:
		_peer_profiles[peer_id] = clean

## Phase 364 — a profile as the wire or the menu carries it ({ id, name, gender, hair, hairColor, skinColor, eyeColor, eyes }), checked: the id is
## 32 lower-case hex digits, every text field a string of at most `CreationRules.MAX_FIELD_LEN`, no more than 8 keys;
## the choice fields go through `CreationRules.intent_fields`. {} when any check fails. Whether the name and choice
## pass is `create_character`'s call, so a refused one still names its character.
static func clean_profile(raw: Variant) -> Dictionary:
	if not (raw is Dictionary) or (raw as Dictionary).size() > 8:
		return {}
	var d: Dictionary = raw
	if not CharacterRoster.valid_profile_id(d.get("id", null)):
		return {}
	for k in ["name", "gender", "hair"]:
		if not (d.get(k, null) is String) or str(d[k]).length() > CreationRules.MAX_FIELD_LEN:
			return {}
	var c := CreationRules.intent_fields(d)
	c["name"] = CreationRules.normalize_name(str(c["name"]))
	c["id"] = str(d["id"])
	return c

## Phase 364 — the character of `account` that `profile` enters as, mapped once and for good: the one it is mapped
## to; else (a profile this server has not seen) a created character of the account with the profile's name that no
## profile maps yet (a character made before profiles); else an unmapped character never entered and never created
## (a fresh account's first); else a new one. { id } or { reason } (`limit`, `unknown`).
func profile_character(account: String, profile: Dictionary) -> Dictionary:
	var pid := str(profile.get("id", ""))
	if account == "" or not CharacterRoster.valid_profile_id(pid):
		return { "reason": "unknown" }
	var mapped: String = reg.roster.character_of_profile(account, pid)
	if mapped != "":
		return { "id": mapped }
	var skel := CreationRules.skeleton(CreationRules.normalize_name(str(profile.get("name", ""))))
	var fresh := ""
	for c: String in reg.roster.characters_of(account):
		var owner_profile: String = reg.roster.profile_of_character(account, c)
		var state := _creation_for_list(c)
		if CreationRules.is_created(state) and skel != "" and CreationRules.skeleton(str(state["name"])) == skel:
			# Phase 364 review — the account's character of this name, even when an older profile of the SAME account
			# maps it (a profile deleted and made again): the old mapping goes. Never another account's character.
			if owner_profile != "":
				reg.roster.unmap_profile(account, owner_profile)
			return { "id": c } if reg.roster.map_profile(account, pid, c) else { "reason": "limit" }
		if owner_profile != "":
			continue
		if fresh == "" and CreationRules.should_offer(state) and reg.roster.played_at(c) == 0:
			fresh = c
	if fresh == "":
		var made := create_character(account)
		if made.has("reason"):
			return made
		fresh = str(made["id"])
	return { "id": fresh } if reg.roster.map_profile(account, pid, fresh) else { "reason": "limit" }

## Phase 364 — a profile's character that has no creation yet takes the profile's, through the host's own
## validation (`PlayerRegistry.create_character`: name rules, names taken on this server, the choice table, the rate
## limit, the starting kit). Returns "" or the refusal, kept for the creation screen (`profile_refusal`). The record
## must be resident. A created or skipped character is left as it is.
func apply_profile_creation(player_id: String, profile: Dictionary) -> String:
	if not CreationRules.should_offer(reg.creation_of(player_id)):
		_profile_refusals.erase(player_id)
		return ""
	var reason: String = reg.create_character(player_id, profile)
	if reason == "":
		_profile_refusals.erase(player_id)
	else:
		if _profile_refusals.size() >= MAX_PROFILE_REFUSALS:
			_profile_refusals.clear()
		_profile_refusals[player_id] = reason
	return reason

## Phase 364 — why the profile's creation was refused for this character ("" for none): the creation screen opens
## with it, prefilled with the profile.
func profile_refusal(player_id: String) -> String:
	return str(_profile_refusals.get(player_id, ""))

func forget_peer(peer_id: int) -> void:
	_peer_accounts.erase(peer_id)
	_peer_characters.erase(peer_id)
	_peer_profiles.erase(peer_id)
	_peer_keys.erase(peer_id)

## The account bound to a connection ("" when none).
func get_account(peer_id: int) -> String:
	return str(_peer_accounts.get(peer_id, ""))

## The account a character belongs to; a character no roster names (a test's bare record) is its own account.
func account_of(character_id: String) -> String:
	var account: String = reg.roster.account_of(character_id)
	return account if account != "" else character_id

## Phase 396 — who `character_id`'s player is, in a form that outlives the character: the player key its account is bound
## to, or the account for one with no key.
func identity_of(character_id: String) -> String:
	var account := account_of(character_id)
	var fp: String = reg.roster.key_of(account)
	return fp if fp != "" else account

## Whether `identity` (an `identity_of` answer, maybe from before the account had a key) is `character_id`'s player.
func is_identity(character_id: String, identity: String) -> bool:
	return identity != "" and (identity == identity_of(character_id) or identity == account_of(character_id))

## Whether a connection may enter as `account` by its id: an account no key is bound to (Phase 228), an account this server knows (a pre-Phase-226 player record is
## adopted as one, `migrateSave`: its id becomes the account's first character), not this machine's own
## player's, not merely a later character's id, and with none of its characters in the world right now.
func account_claimable(account: String) -> bool:
	if account == "" or account == reg.local_account or account == reg.local_player_id:
		return false
	if reg.roster.key_of(account) != "":   # Phase 228: bound to a key, never claimable by id again
		return false
	if reg.roster.is_character(account) and reg.roster.account_of(account) != account:
		return false
	if not reg.roster.has_account(account):
		reg._ensure_record_loaded(account)
		if not reg.has_player(account):
			return false
		reg.roster.adopt_legacy(account)
	return not account_online(account)

## True when the account is this machine's own player's, or one of its characters holds a live connection.
func account_online(account: String) -> bool:
	if account == "":
		return false
	if account == reg.local_account:
		return true
	for character: String in reg.roster.characters_of(account):
		if reg.is_online(character):
			return true
	return false

## The character list the host sends a player (`listCharacters`): each character's name (its handle for one
## never named), look and last play, the account's last character, the limit, and the result of the action
## that asked for it. `reason` is "" on success, else a fabric refusal name (`CharacterRoster.refusal_key`).
func roster_view(account: String, op: String = "list", reason: String = "", id: String = "") -> Dictionary:
	var chars: Array = []
	for character: String in reg.roster.characters_of(account):
		var state := _creation_for_list(character)
		var created := CreationRules.is_created(state)
		chars.append({ "id": character, "name": str(state["name"]) if created else "", "handle": reg.public_handle(character),
			"look": CreationRules.look(state, "") if created else {}, "last_played": reg.roster.played_at(character), "created": created })
	return { "account": account, "characters": chars, "last": reg.roster.last_of(account), "limit": CharacterRoster.limit(),
		"result": { "op": op, "reason": CharacterRoster.refusal_key(reason) if reason != "" else "", "id": id } }

## A listed character's creation state: its resident record, else the one on disk, read WITHOUT making it
## resident (a list is not a join), else "none" (made on the list and never entered).
func _creation_for_list(character_id: String) -> Dictionary:
	if reg.has_player(character_id):
		return reg.creation_of(character_id)
	if reg._record_loader.is_valid():
		var data: Variant = reg._record_loader.call(character_id)
		if data is Dictionary:
			return CreationRules.sanitize_state((data as Dictionary).get("creation", {}))
	return CreationRules.sanitize_state({})

## Make a fresh character for `account` (`createCharacter`): { id } or { reason }. No record exists until it is
## entered, when it is placed like any new player; nothing is copied from the account's other characters.
func create_character(account: String) -> Dictionary:
	if not reg.is_authoritative or account == "" or not reg.roster.has_account(account):
		return { "reason": "unknown" }
	if reg.roster.count_of(account) >= CharacterRoster.limit():
		return { "reason": "limit" }
	var id: String = reg.mint_player_id()
	return { "id": id } if reg.roster.add_character(account, id) else { "reason": "limit" }

## Whether `confirm` (what the player typed) deletes `character_id` of `account`: "" or a refusal name. The text
## must be the character's name (its public handle for one never named); the host compares it, never the client.
func delete_refusal(account: String, character_id: String, confirm: String) -> String:
	if character_id == "" or reg.roster.account_of(character_id) != account:
		return "unknown"
	if reg.is_online(character_id):
		return "inPlay"
	var state := _creation_for_list(character_id)
	var name: String = str(state["name"]) if CreationRules.is_created(state) else reg.public_handle(character_id)
	return "" if confirm.strip_edges() == name else "confirm"

## The registry's half of deleting a character (after `delete_refusal` passed): it leaves the roster, its name is
## free again, its record leaves memory. The caller moves its clan and structures first and removes the file.
func drop_character(character_id: String) -> void:
	reg.roster.remove_character(character_id)
	if reg._names.has(character_id):
		var sk := CreationRules.skeleton(str(reg._names[character_id]))
		if str(reg._taken.get(sk, "")) == character_id:
			reg._taken.erase(sk)
		reg._names.erase(character_id)
	reg.evict_player(character_id)
