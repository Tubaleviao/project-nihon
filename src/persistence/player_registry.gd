extends Node
## Player registry — player identity and per-player records (Phase 33).
## Planned split: suggested, no phase yet: per-player record codecs to a player_records.gd.
## The registry is the single owner of the `peer_id → player_id` transport map
## and of every player-scoped record. `peer_id` is ENet's, and ENet reassigns it
## on every connection, so nothing durable may be keyed on it:
##
##   • `player_id` is a server-issued id minted on first join. It survives a
##     reconnect and a server restart, and it is the key for the record
##     (position, HP, appearance, technology) and the player's own inventory.
##   • A joining client may present a CACHED id. The host honours it only when it
##     already owns that record and no live peer holds it — i.e. a genuine
##     reconnect. Any other claim is ignored and a fresh id is minted, so a
##     spoofed id can never read or write another player's record
##     (the ratified PlayerIdentityModel decision). A record is loaded from disk LAZILY, on the claim that asks
##     for it (`set_record_loader`), not all at boot, and released again when the connection drops
##     (`evict_player`): the disk copy is the durable half, so only online players' records are held.
##   • Health is written from EVIDENCE, never from a claim. The local player's HP
##     comes off the live body (`record_hp`); a remote peer's HP is written only
##     when the HOST itself resolved it (`record_simulated_hp`). A value that
##     arrived client-declared is refused by both — see the two docstrings.
##   • Clients never mint, load, or store anything: `is_authoritative` is false
##     there and every mutating entry point returns early.
##
## Plug contract (GameBus signals consumed / emitted):
##   IN  : player_join_intent(peer_id, claimed_id)
##   OUT : player_joined(player_id, reconnected)
##         player_left(player_id)
##
## Public API:
##   set_local_player(player_id, inventory)      — bind the local player's id
##   set_record_loader(loader: Callable)         — inject the durable reader
##   resolve_identity(peer_id, claimed_id) -> String
##   unbind_peer(peer_id) -> String
##   get_player_id(peer_id) -> String            — "" when unknown
##   resolve_named_party(name) -> String         — a named counterparty (HANDLES only, Phase 37)
##   get_peer_id(player_id) -> int               — 0 when offline
##   is_online(player_id) -> bool
##   has_player(player_id) / get_player_ids() -> Array
##   get_online_player_ids() -> Array            — the ids a save should write
##   get_record(player_id) -> Dictionary
##   record_position(player_id, pos) / record_hp(player_id, hp)
##   get_hp(player_id) -> float                 — -1.0 when this machine holds none;
##                                                resolves the respawn deadline (Phase 39)
##   record_simulated_hp(player_id, hp)         — the HOST's own hit resolution (Phase 38)
##   simulated_hp_after_hit(hp, damage, max) -> float  — pure rule (static, Phase 38)
##   hp_after_respawn(hp, deadline, now, max) -> float — pure rule (static, Phase 39)
##   record_appearance(player_id, recipe) / record_technology(player_id, statuses)
##   record_flags(player_id, flags) / record_companions(player_id, ids)  — Phase 35
##   record_cooldowns(player_id, cooldowns) / get_cooldowns(player_id)   — Phase 37
##   live_cooldowns(cooldowns, now := -1.0) -> Dictionary  — pure prune (static)
##   get_skill_tier(player_id, skill) / record_skill(player_id, skill, tier)  — Phase 36
##   record_skills(player_id, tiers)
##   get_inventory(player_id) -> InventorySlice  — created on first access
##   set_inventory(player_id, inventory)
##   evict_player(player_id) -> bool             — drop an offline player's memory
##   get_player_data(player_id) -> Dictionary    — serializable record
##   apply_player_data(player_id, data) -> void
##   get_players_data() -> Dictionary / apply_players_data(data) -> void
const Diag := preload("res://src/core/diag.gd")
const ClientInput := preload("res://src/networking/client_input.gd")   # Phase 397
const TitleRules := preload("res://src/character/title_rules.gd")
const BedStore := preload("res://src/world/bed_store.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")
const TerrainSlice := preload("res://src/terrain/terrain_slice.gd")

const InventorySlice := preload("res://src/inventory/inventory_slice.gd")

const EquipmentRules := preload("res://src/character/equipment_rules.gd")

## Phase 39 — the shared rules of a player BODY, from a neutral module rather than from the
## local body's slice (`src/core/player_rules.gd`). Two of them matter here: the ceiling a
## simulated body is clamped to (`MAX_HP`) and the delay a downed body waits before it comes
## back (`RESPAWN_DELAY`). They must not be DUPLICATED — the host's floor for a PEER
## drifting from the ceiling the peer's own client respawns to is exactly the
## two-places-one-rule drift this phase is about — and they must not be read off
## `PlayerSlice` either: persistence preloading presentation is the wrong direction, for two
## numbers neither layer owns, and two review passes have now flagged it.
## **Review pass — this was `preload("res://src/player/player_slice.gd")` for exactly those
## two constants. The values are unchanged; only their home is, and `PlayerSlice` re-exports
## both names so no reader moved.**
const PlayerRules := preload("res://src/core/player_rules.gd")
const RecordSanitize := preload("res://src/persistence/record_sanitize.gd")
const AttributeRules := preload("res://src/character/attribute_rules.gd")
const CreationRules := preload("res://src/character/creation_rules.gd")
const SkillFocus := preload("res://src/character/skill_focus.gd")
const RegistryAccounts := preload("res://src/persistence/registry_accounts.gd")

## Phase 39 — how long a host-simulated peer stays down before its health reads back
## full. The Phase 37 cooldown shape, applied to the one deadline a body carries.
const RESPAWN_DELAY := PlayerRules.RESPAWN_DELAY
const RESPAWN_OWED_GRACE := 30.0   ## Phase 385: how late past its due time a respawn's jump may arrive

## Authoritative (host / dedicated server) or not (client). A client owns no
## records: it caches the id the host assigned and receives its state in the
## host's snapshot.
var is_authoritative: bool = true

## The local player's id on the authoritative machine (the listen host's human
## player / single-player). Persisted in the world record so a restart keeps it.
var local_player_id: String = ""

## peer_id (transport) → player_id (identity). The only thing keyed on the
## connection, and it is thrown away on disconnect.
var _peer_ids: Dictionary = {}
## Phase 226 — the session's player id is the CHARACTER id; `accounts` holds who connects (RegistryAccounts),
## `roster` which characters each account keeps, `local_account` the local player's account.
var accounts := RegistryAccounts.new(self)
var roster := RegistryAccounts.CharacterRoster.new()
var local_account: String = ""

## player_id → record: { player_id, position, hp, appearance, technology, flags,
## companions, skills }.
var _players: Dictionary = {}

## player_id → InventorySlice. The local player's entry is the game's existing
## inventory instance, so inventory is per-player without changing call sites.
var _inventories: Dictionary = {}

## Ids minted by this process, so two mints in the same second stay distinct.
var _mint_counter: int = 0
## CSPRNG source for the id's entropy. `RandomNumberGenerator` is NOT suitable: it
## is a fast PRNG, and the id is a bearer token.
var _crypto := Crypto.new()

## Bytes of CSPRNG entropy in a minted id (128 bits).
const ID_ENTROPY_BYTES := 16

## Phase 36 — the public-handle format (see public_handle).
const HANDLE_PREFIX := "p_"
## Hex characters of the sha256 digest kept in a handle (64 bits).
const HANDLE_HEX_CHARS := 16

## Loads a player record from durable storage (injected by game_root — the registry
## owns identity, not the save layout). Used to bring a record into memory the
## first time a peer claims it (see _ensure_record_loaded).
var _record_loader: Callable = Callable()

## Phase 53 — where a FRESH player lands. Injected by game_root (the registry owns identity, not
## the terrain): `(player_id, friend_code) -> { position: Vector3, source: String, message: String }`.
var _spawn_placer: Callable = Callable()
## Phase 53 — locates a friend by public handle among players that are not in memory (offline,
## evicted): `(handle) -> Variant` a Vector3 position or null.
var _friend_locator: Callable = Callable()
## Phase 196 — `(player_id, item, quantity) -> void`: a kit item the bag cannot take, at the player's feet.
var _ground_dropper: Callable = Callable()
## peer_id -> the friend code that peer's join intent carried; consumed by the placement.
var _friend_codes: Dictionary = {}
## Longest friend code a join intent may carry; a handle is `p_` + HANDLE_HEX_CHARS.
const MAX_FRIEND_CODE_LENGTH := 2 + HANDLE_HEX_CHARS

func _ready() -> void:
	GameBus.player_join_intent.connect(_on_player_join_intent)
	GameBus.equip_intent.connect(_on_equip_intent)
	GameBus.inventory_changed.connect(_on_inventory_changed_revalidate)

# ---------------------------------------------------------------------------
# Identity
# ---------------------------------------------------------------------------

## Mint a fresh, unique, connection-independent player id.
##
## The trailing component is 128 bits of CRYPTOGRAPHIC randomness, not the 16-bit
## `randi() & 0xFFFF` it used to be. The id is presented on a reconnect and is the
## only thing standing between a peer and a record (`resolve_identity` hands the
## record to whoever claims the id), so it is a bearer token: 16 bits is 65 536
## guesses, brute-forceable in one connect flood, and it would hand an attacker
## another player's inventory and position. The epoch + counter prefix is kept for
## human readability and same-second ordering only — the entropy is what secures it.
func mint_player_id() -> String:
	_mint_counter += 1
	var stamp: int = int(Time.get_unix_time_from_system())
	var entropy: String = _crypto.generate_random_bytes(ID_ENTROPY_BYTES).hex_encode()
	return "player_%d_%d_%s" % [stamp, _mint_counter, entropy]

func set_spawn_placer(placer: Callable) -> void:
	_spawn_placer = placer

func set_ground_dropper(dropper: Callable) -> void: _ground_dropper = dropper

func set_friend_locator(locator: Callable) -> void:
	_friend_locator = locator

## Remember the friend code a peer's join intent carried, until its identity is resolved. A code
## that is not shaped like a handle is dropped here, so no wire string reaches the placement.
func note_friend_code(peer_id: int, code: String) -> void:
	if is_valid_friend_code(code):
		_friend_codes[peer_id] = code
	else:
		_friend_codes.erase(peer_id)

static func is_valid_friend_code(code: String) -> bool:
	if not code.begins_with(HANDLE_PREFIX) or code.length() != MAX_FRIEND_CODE_LENGTH:
		return false
	for i in range(HANDLE_PREFIX.length(), code.length()):
		var c := code[i]
		if not ((c >= "0" and c <= "9") or (c >= "a" and c <= "f")):
			return false
	return true

## The last known world position of the player behind `handle`: the live record of a player in
## memory, else the locator's disk lookup. null when nobody has that handle.
func friend_position(handle: String) -> Variant:
	if not is_valid_friend_code(handle):
		return null
	for player_id in _players:
		if public_handle(str(player_id)) == handle:
			var p: Variant = _players[player_id].get("position", [])
			if p is Array and (p as Array).size() >= 3:
				return Vector3(float(p[0]), float(p[1]), float(p[2]))
	if _friend_locator.is_valid():
		return _friend_locator.call(handle)
	return null

## Place a freshly minted player: ask the injected placer (friend code first, else the
## colonization-aware search), record the position, and announce it.
func _place_new_player(peer_id: int, player_id: String) -> void:
	var code := str(_friend_codes.get(peer_id, ""))
	_friend_codes.erase(peer_id)
	if not _spawn_placer.is_valid():
		return
	var placed: Variant = _spawn_placer.call(player_id, code)
	if not (placed is Dictionary) or not ((placed as Dictionary).get("position", null) is Vector3):
		return
	var pos: Vector3 = placed["position"]
	record_position(player_id, pos)
	record_spawn(player_id, pos)
	GameBus.spawn_placed.emit(player_id, pos, str(placed.get("source", "search")), str(placed.get("message", "")))

## Inject the durable-storage reader used for a lazy record load. `loader` takes a
## player id and returns the record dictionary (or {} when there is none).
func set_record_loader(loader: Callable) -> void:
	_record_loader = loader

## Phase 36 — a player's PUBLIC HANDLE: the pseudonym every host → client payload names a player by (a
## listing's seller, a trade's parties, a proposal's author and voters). The PLAYER ID must never be
## broadcast: it is a bearer token — presenting it on join claims the record (`resolve_identity`) — so a
## client that learned another player's id could take that player's record (inventory, position,
## appearance, technology) simply by waiting for them to disconnect.
##
## DERIVED, not minted: `sha256(player_id)` truncated. It needs no record, so it answers for an OFFLINE
## seller named in a persisted listing whose record was long since evicted, and it survives a restart with
## the id it derives from. It is one-way: recovering the id is a preimage search over the id's 128 bits of
## CSPRNG entropy. A handle is also not a claim: `resolve_identity` only honours an id the registry owns,
## and no record is EVER keyed by a handle.
func public_handle(player_id: String) -> String:
	if player_id.is_empty():
		return ""
	return HANDLE_PREFIX + player_id.sha256_text().substr(0, HANDLE_HEX_CHARS)

## The player id behind a public handle, among the players this process can see: the
## online ones and the local player (both of which are exactly the players a session
## can be opened with). "" when no such player is here — a handle names someone, but
## only a player who is present can be acted with.
func player_id_for_handle(handle: String) -> String:
	if handle.is_empty() or not handle.begins_with(HANDLE_PREFIX):
		return ""
	if public_handle(local_player_id) == handle:
		return local_player_id
	for player_id in _players:
		var pid := str(player_id)
		if is_online(pid) and public_handle(pid) == handle:
			return pid
	return ""

## True when `candidate` is a `mint_player_id()` value — the shape test, not a
## registry lookup: an offline seller's id appears in a persisted listing (and in a
## client's synced copy) long after their record was evicted, and that id is a bearer
## token whether or not this process still holds the record for it. Used to find the
## ids inside a payload that has to be redacted (see NetworkingSlice.redact_for_client).
static func looks_like_player_id(candidate: String) -> bool:
	if not candidate.begins_with("player_"):
		return false
	var parts: PackedStringArray = candidate.split("_")
	if parts.size() != 4:
		return false
	if not parts[1].is_valid_int() or not parts[2].is_valid_int():
		return false
	return parts[3].length() == ID_ENTROPY_BYTES * 2 and parts[3].is_valid_hex_number(false)

## Bind the local player's identity to an existing inventory instance (the
## game's `_inventory`). Called by game_root on boot / after load.
func set_local_player(player_id: String, inventory: Node = null) -> void:
	local_player_id = player_id
	ensure_player(player_id)
	if inventory != null:
		set_inventory(player_id, inventory)

## Resolve (or mint) the identity behind a connection.
##
## A peer that is already bound keeps its id. A peer presenting `claimed_id` gets
## it back ONLY when the registry owns that record and no live peer holds it — the
## reconnect case. Everything else mints a fresh id, which is what makes a spoofed
## or unknown id harmless: the connecting peer simply becomes a new player and
## never touches the record it tried to claim.
##
## The LOCAL player's id is refused outright, in addition to the `is_online` guard:
## a listen host's own player is not bound to a peer id, so the peer-map lookup
## alone would not protect it, and every connecting client would be able to claim
## the host's inventory and position (see `is_online`).
func resolve_identity(peer_id: int, claimed_id: String = "") -> String:
	# Id authority sits on the server: a client never mints, never resolves, and
	# never bundles a record. It waits for the host's player_identity_assigned.
	if not is_authoritative:
		Diag.warn("PlayerRegistry: resolve_identity on a non-authoritative registry — ignored")
		return ""
	if _peer_ids.has(peer_id):
		# An ALREADY-bound peer keeps its id and is announced again (in-process
		# callers only: since Phase 389 the router ignores a joined peer's second
		# `join_intent`, so no client can make the host re-send a snapshot).
		# Idempotent: `ensure_player` is a no-op.
		GameBus.player_joined.emit(peer_id, str(_peer_ids[peer_id]), false)
		return str(_peer_ids[peer_id])
	# Phase 226 — the claim is an ACCOUNT; which of its characters is entered is RegistryAccounts.resolve's call
	# (records are loaded LAZILY there, on the claim; see _ensure_record_loaded). {} refuses: nothing is bound.
	var bind := accounts.resolve(peer_id, claimed_id)
	if bind.is_empty():
		return ""
	var player_id: String = bind["player_id"]
	var reconnected: bool = bind["reconnected"]
	_peer_ids[peer_id] = player_id
	ensure_player(player_id)
	if not reconnected:
		_place_new_player(peer_id, player_id)
	# A restored worn set is checked against the restored bag BEFORE `player_joined`: the
	# handshake snapshot is built from the record when that signal fires, so a later
	# check would hand the joiner a set it must then be told to take off.
	_equip_seq.erase(player_id)
	_equip_refusals.erase(player_id)
	_equip_revoke_pending.erase(player_id)
	revalidate_equipment(player_id)
	GameBus.player_joined.emit(peer_id, player_id, reconnected)
	return player_id

## Bring `player_id`'s record into memory if it is not already resident, using the
## injected loader. The authoritative boot does NOT read every record on disk — a
## record belonging to a player who never reconnects should not be resident — so a
## record is loaded the first time something actually asks for it: the reconnect
## claim. A no-op when the record is resident, when no loader is wired (isolated
## tests), or when there is no record on disk (a first join mints instead).
func _ensure_record_loaded(player_id: String) -> void:
	if player_id.is_empty() or _players.has(player_id):
		return
	if not _record_loader.is_valid():
		return
	var data: Variant = _record_loader.call(player_id)
	if data is Dictionary and not (data as Dictionary).is_empty():
		apply_player_data(player_id, data)

## Drop a connection's transport mapping. The record on disk is the player's
## durable identity, so the same player_id reconnects to it later; the IN-MEMORY
## copy is a different question and is released by `evict_player` once it is
## safe (which is why a reconnect re-loads rather than re-binds). Returns the id
## the connection held ("" when the peer was never bound).
func unbind_peer(peer_id: int) -> String:
	_friend_codes.erase(peer_id)
	accounts.forget_peer(peer_id)
	if not _peer_ids.has(peer_id):
		return ""
	var player_id := str(_peer_ids[peer_id])
	_peer_ids.erase(peer_id)
	return player_id

func get_player_id(peer_id: int) -> String:
	return str(_peer_ids.get(peer_id, ""))

## Phase 36 — resolve a counterparty NAME from a client payload to the player id it denotes, or "" when
## nothing this host can open a session with.
##
## A trade invite is the only client payload that names another player on purpose (every acting half is
## bound to its own connection instead), so this is the one place a name from the wire has to be resolved —
## against the ONLINE set: a session with an offline id could never be answered, so the invite is dropped
## rather than parked in the trade table. `is_online` covers the listen host's own player.
##
## Phase 37 — HANDLES ONLY. This used to answer an online player's RAW ID as well, which made it an
## online-status oracle: `resolve_named_party("player_<…>")` told a client whether that exact id was
## connected, and an id is a BEARER TOKEN (presenting it on join claims the record — see resolve_identity).
## A client learns ids nowhere legitimate any more (see NetworkingSlice.redact_for_client), so the only use
## left for accepting one was probing. A public handle is the name a payload may carry: derived, opaque,
## and a claim to nothing.
func resolve_named_party(party_name: String) -> String:
	if party_name.is_empty():
		return ""
	# player_id_for_handle is the whole rule: it answers "" unless the name is one of
	# OUR handles (the local player's included) for a player who is present here.
	return player_id_for_handle(party_name)

## The live peer currently holding `player_id`, or 0 when the player is offline.
func get_peer_id(player_id: String) -> int:
	for pid in _peer_ids:
		if str(_peer_ids[pid]) == player_id:
			return int(pid)
	return 0

## Every peer id bound to a player (the connected remote players), in one pass over the peer map.
func get_bound_peer_ids() -> Array:
	var out: Array = []
	for pid in _peer_ids:
		if int(pid) > 0:
			out.append(int(pid))
	return out

## The peer ids currently bound to a player (the peer map's keys), in no particular order.
func get_peer_ids() -> Array:
	return _peer_ids.keys()

## True when a live connection holds `player_id` — or when it is THIS machine's own
## local player, which is online by definition (it is the human at this keyboard).
##
## The local player has no peer mapping: a listen host never connects to itself, so
## `set_local_player()` records no `_peer_ids` entry and a bare peer-map lookup
## answered false. Every client could then claim the host's id and be handed the
## host's inventory and position, since the claim rule is "the record exists and is
## not online". This is the guard that closes that; `resolve_identity` also refuses
## the local id explicitly, so neither alone is load-bearing.
func is_online(player_id: String) -> bool:
	if player_id.is_empty():
		return false
	if player_id == local_player_id:
		return true
	return get_peer_id(player_id) != 0

func has_player(player_id: String) -> bool:
	return _players.has(player_id)

func get_player_ids() -> Array:
	var out: Array = _players.keys()
	out.sort()
	return out

## The ids whose RECORD a save should write: the players whose state can still
## change, i.e. the online ones — which includes the local player (see is_online).
## An offline player's record is already durable and cannot have changed since it
## was written (nothing can move it without a connection), so rewriting every
## long-gone player on every autosave only made the save cost grow with the number
## of players who had ever joined. Sorted, so the write order is deterministic.
func get_online_player_ids() -> Array:
	var out: Array = []
	for player_id in _players:
		if is_online(str(player_id)):
			out.append(str(player_id))
	out.sort()
	return out

# ---------------------------------------------------------------------------
# Records
# ---------------------------------------------------------------------------

## Create an empty record for `player_id` when it has none. Idempotent.
func ensure_player(player_id: String) -> Dictionary:
	if player_id.is_empty():
		return {}
	if not _players.has(player_id):
		_players[player_id] = {
			"player_id":  player_id,
			"position":   [0.0, 0.0, 0.0],
			"hp":         -1.0,
			"appearance": {},
			"technology": {},
			"flags":      {},
			"waystones":  [],
			"companions": [],
			"professions": {},
			"craft_counter": 0,
			"skills":     {},
			# Phase 161 — skill experience points, { skill: xp }; the level follows from the fabric's table.
			"skill_xp":   {}, "dig_remainder": {},   # Phase 300: the part of a yield unit a dig has not yet paid, { material: fraction }
			# Phase 178 — the six attributes ({ attribute: int }, base 10 each) and the growth banked toward the next
			# point ({ points, xp }). Host-owned: no client message writes either.
			"attributes": AttributeRules.defaults(),
			"attribute_growth": AttributeRules.empty_growth(),
			"cooldowns":  {},
			# Phase 47 — the worn set, { slot: item_key }.
			"equipment":  {},
			# Phase 39 — 0.0 = "no respawn pending", the same shape the -1.0 hp
			# sentinel has: an absent deadline and a downed body are different facts.
			"respawn_deadline": 0.0,
			# Phase 129 — active status effects, [{ effect, remaining }]; none by default.
			"status_effects": [],
			# Phase 181 — the character creation: { state: none | skipped | created, name, gender, hair, hairColor }.
			"creation": { "state": CreationRules.STATE_NONE },
			}
	return _players[player_id]

## Phase 129 — the effects (`[{ effect, remaining }]`) the host saved for `player_id`; a legacy record has none.
func get_status_effects(player_id: String) -> Array:
	var v: Variant = get_record(player_id).get("status_effects", [])
	return (v as Array).duplicate(true) if v is Array else []

## Phase 129 — host only: store the remaining effects on the player's record.
func record_status_effects(player_id: String, effects: Array) -> void:
	var rec := ensure_player(player_id)
	if rec.is_empty():
		return
	rec["status_effects"] = effects.duplicate(true)

func get_record(player_id: String) -> Dictionary:
	return _players.get(player_id, {})

func record_position(player_id: String, position: Vector3) -> void:
	var rec := ensure_player(player_id)
	if rec.is_empty():
		return
	rec["position"] = [position.x, position.y, position.z]
	_store_world_pos(rec, WorldPos.from_world(position.x, position.y, position.z))

## Phase 78 — record an exact `{chunk, local}` position: no float round trip, so a player far from
## the origin is stored as walked. `position` is derived in doubles, as `apply_player_data` does.
func record_world_pos(player_id: String, wp: Dictionary) -> void:
	var rec := ensure_player(player_id)
	if rec.is_empty():
		return
	wp = canonical_world_pos(WorldPos.normalized(wp))
	_store_world_pos(rec, wp)
	var chunk: Vector2i = wp["chunk"]
	var local: Vector3 = wp["local"]
	local = Vector3(clampf(local.x, 0.0, WorldPos.CHUNK_METERS), local.y, clampf(local.z, 0.0, WorldPos.CHUNK_METERS))
	rec["position"] = [chunk.x * WorldPos.CHUNK_METERS + local.x, local.y, chunk.y * WorldPos.CHUNK_METERS + local.z]

## Phase 78 — the position a snapshot's own record carries: the stored exact `{chunk, local}` as
## wire form (a legacy float-array record is migrated by `world_pos_of`), or the record's raw value
## when it holds no decodable position, so the client leaves its spawn alone.
static func snapshot_position(rec: Dictionary) -> Variant:
	var pos: Variant = rec.get("position", [])
	if WorldPos.is_wire(pos) or _has_chunk_local(rec):
		return WorldPos.pos_to_wire(world_pos_of(rec))
	return pos

## Phase 66 — remember where a player was PLACED, as `{chunk, local}` beside the live position, so
## a respawn after a restart or a reconnect goes back to the original spawn point rather than a
## fixed default. Only a placement writes it; walking about never does.
func record_spawn(player_id: String, position: Vector3) -> void:
	record_spawn_world_pos(player_id, WorldPos.from_world(position.x, position.y, position.z))

## Phase 87 — record an exact `{chunk, local}` spawn: no float round trip, so a player placed far
## from the origin respawns at the point it was placed at. `record_spawn` forwards here.
func record_spawn_world_pos(player_id: String, wp: Dictionary) -> void:
	var rec := ensure_player(player_id)
	if rec.is_empty():
		return
	rec["spawn"] = WorldPos.pos_to_wire(canonical_world_pos(WorldPos.normalized(wp)))

## The recorded spawn point as an exact `{chunk, local}`, or null when the record has none (a record
## from before Phase 66, or a malformed one) — the caller falls back to the saved position.
func spawn_of(player_id: String) -> Variant:
	return spawn_from_record(get_record(player_id))

static func spawn_from_record(rec: Dictionary) -> Variant:
	var sp: Variant = rec.get("spawn", null)
	if not (sp is Dictionary) or not _has_chunk_local(sp):
		return null
	return world_pos_of(sp)

## Phase 50 — a record keeps its position as `chunk` [cx, cz] + `local` [x, y, z] (exact at any
## distance from the origin); `position` stays beside them for the readers that want a Vector3.
static func _store_world_pos(rec: Dictionary, wp: Dictionary) -> void:
	var chunk: Vector2i = wp["chunk"]
	var local: Vector3 = wp["local"]
	rec["chunk"] = [chunk.x, chunk.y]
	rec["local"] = [local.x, local.y, local.z]

## True when `rec` carries a valid `chunk` + `local` (see `WorldPos.is_wire`, the one validator): a
## bad save or payload falls back to `position` rather than reaching int()/float() casts.
static func _has_chunk_local(rec: Dictionary) -> bool:
	return WorldPos.is_wire(rec)

## A record's position as { chunk, local }. A pre-Phase-50 record carries only the float
## `position`, which maps onto the chunk grid at the same coordinates (the old origin is the
## new origin), so an old save loads with its edits where they were.
static func world_pos_of(rec: Dictionary) -> Dictionary:
	var c: Variant = rec.get("chunk", null)
	var l: Variant = rec.get("local", null)
	if _has_chunk_local(rec):
		var wp := WorldPos.normalized({
			"chunk": Vector2i(int(c[0]), int(c[1])),
			"local": Vector3(float(l[0]), float(l[1]), float(l[2])),
		})
		return canonical_world_pos(wp)
	var p: Variant = rec.get("position", [0.0, 0.0, 0.0])
	if not (p is Array) or (p as Array).size() < 3:
		p = [0.0, 0.0, 0.0]
	for v in p:
		if not (v is int or v is float) or not is_finite(float(v)) or absf(float(v)) > 1.0e9:
			p = [0.0, 0.0, 0.0]
			break
	return canonical_world_pos(WorldPos.from_world(float(p[0]), float(p[1]), float(p[2])))

## Canonical X (a full lap is the same chunk) and Z between the poles (a position saved past a pole
## is folded over it), after `local` has been folded into the chunk, so no per-element check can be
## bypassed through `local`. The clamp still bounds a hostile Z far past a pole.
static func canonical_world_pos(wp: Dictionary) -> Dictionary:
	var out := wp.duplicate()
	if not (out.get("chunk") is Vector2i and out.get("local") is Vector3):
		return wp
	# Phase 119 — a Z far past a pole (a forged or corrupt save) is pulled onto the pole row on ITS side
	# before the fold: folding it first would mirror it to the other pole, then clamp it there.
	var pole := TerrainSlice.pole_chunks()
	var raw: Vector2i = out["chunk"]
	if absi(raw.y) > pole + TerrainSlice.FOLD_MARGIN_CHUNKS:
		out["chunk"] = Vector2i(raw.x, pole - 1 if raw.y > 0 else -pole)
		out["local"] = Vector3(out["local"].x, out["local"].y, 0.0)
	var fold := TerrainSlice.fold_world_pos(out, 0)
	var folded: Dictionary = fold["pos"]
	var chunk: Vector2i = TerrainSlice.wrap_chunk(folded["chunk"])
	out["chunk"] = Vector2i(chunk.x, clampi(chunk.y, -pole, pole))
	out["local"] = folded["local"]
	if chunk.y != out["chunk"].y:   # clamped onto a pole row: the local Z goes to that row's edge with it
		var l: Vector3 = out["local"]
		out["local"] = Vector3(l.x, l.y, 0.0)
	# A pole crossing turns the walker half a turn (see PlayerSlice.fold_to): the heading and velocity a
	# record carries turn with it, instead of being dropped by the fold.
	if fold["turned"]:
		if out.get("velocity") is Vector3:
			var v: Vector3 = out["velocity"]
			out["velocity"] = Vector3(-v.x, v.y, -v.z)
		if out.get("heading") is float:
			out["heading"] = fposmod(float(out["heading"]) + PI, TAU)
	return out

func get_world_pos(player_id: String) -> Dictionary:
	return world_pos_of(get_record(player_id))

## Record a player's HP — but ONLY for the local (host-simulated) player.
##
## A REMOTE peer's HP is client-declared: it arrives in the peer's own `player_moved` packet (see networking
## `_route_c2h`), and the host has no simulation of that peer's health to check it against. Writing it into
## the record made persistence into a durable cheat — a client that declared 9999 HP kept it across a
## reconnect, a restart and every future save. This process cannot vouch for that number, so it is not
## durable; the peer's HP is owned by the simulation on its own client and is revocable there.
##
## The local player's HP IS host-simulated and durable (see `is_online` for the same local-vs-remote split).
## Pure predicate, so the rule is testable alone.
##
## Phase 38 — a remote peer's HP is durable too, but through a DIFFERENT door: what the host RESOLVES itself
## is evidence and is written by `record_simulated_hp`. This method stays the live-body writer and still
## refuses a remote id, so the wire's declared value has no path into a record at all.
static func hp_is_authoritative_locally(player_id: String, local_id: String) -> bool:
	return player_id != "" and player_id == local_id

func record_hp(player_id: String, hp: float) -> void:
	if not hp_is_authoritative_locally(player_id, local_player_id):
		return
	var rec := ensure_player(player_id)
	if rec.is_empty():
		return
	rec["hp"] = hp

## The HP this machine holds for `player_id`, or -1.0 when it holds none.
##
## -1.0 is the "no number here" sentinel the record itself starts with
## (`ensure_player`), so a caller can tell a body it has never modelled from one at
## zero health. A simulation must seed such a body from full health rather than from
## a declared value — see `simulated_hp_after_hit`.
##
## Phase 39 — this is ONE of the two readers of the durable `hp` field, and it
## RESOLVES the respawn deadline rather than returning the stored value raw (the
## resolution itself lives in `hp_after_respawn`). Still a pure read: it writes
## nothing, which is why the deadline and not a rewritten `hp` is the durable fact —
## a write-on-read through `record_simulated_hp` would no-op on exactly the paths
## where that method refuses (a non-authoritative machine, the local id, a player with
## no resident record) while this read had already claimed full health.
func get_hp(player_id: String) -> float:
	return _resolved_hp(get_record(player_id))

## The smallest positive health that still counts as DOWN.
##
## Float arithmetic does not produce exact zeroes: a hit that lands a fraction short of the
## number it cancels leaves the body at ~1e-7 — alive by the letter of a `> 0.0` test, dead
## by every other measure, and (before this) with its respawn deadline CLEARED, so it stayed
## at an invisible sliver for the rest of the session and across every restart. The
## threshold is deliberately far below anything the game deals or heals (damage is
## fractional but never sub-milli), so it can only ever catch an arithmetic remainder, never
## a real hit point. **Review pass — the step was `hp != 0.0` in one place and `hp > 0.0`
## in another, which are two different numbers to be wrong by.**
const HP_EPSILON := 1.0e-4

## Whether `hp` is the number that means DOWN. ONE predicate, because two callers have to
## agree on it: `hp_after_respawn` decides whether a deadline applies, and
## `record_simulated_hp` decides whether to park one or clear it. While they disagreed by an
## epsilon the result was a body that could never come back — the writer cleared the deadline
## an epsilon-off value would have parked, and the reader then handed that sliver out as
## health forever.
##
## The `-1.0` "no number here" sentinel is NOT down (`hp >= 0.0`): this host never modelled
## that body, and a stale deadline beside the sentinel must not be able to invent health for
## it (see `hp_after_respawn`).
static func is_downed(hp: float) -> bool:
	return hp >= 0.0 and hp <= HP_EPSILON

## Phase 39 — pure: the HP a body has, given the deadline its respawn was parked on.
##
## The mirror image of `simulated_hp_after_hit`: that rule is the only thing that can
## take a body DOWN, and this is the only thing that can bring it back. Before it
## existed a host-simulated peer's HP was a subtract-only counter — `clampf(…, 0.0,
## max_hp)` cannot heal — so a peer a creature downed froze at zero for the rest of the
## session and across every restart, and the client handed that zero ended up `_alive ==
## false` with no countdown ever started (`PlayerSlice.set_hp` had no respawn half).
##
## Three cases, in this order:
##   • a body that is not DOWN (see `is_downed`) — real health, or the -1.0 "no number
##     here" sentinel — is returned unchanged. A deadline must not be able to invent health
##     for a body this process never modelled (a stale deadline beside the sentinel would
##     otherwise read as a full bar for a peer nothing here has ever hurt), nor for one that
##     is standing at 37;
##   • a downed body with no deadline (`deadline <= 0`) reads as the canonical ZERO, not as
##     the raw stored number: nothing is parked to bring it back, so it stays down. The zero
##     is returned rather than `hp` so a remainder left by float arithmetic cannot leak out
##     as health — one reading for "down", whichever way the number got there;
##   • a deadline still in the future reads as ZERO (the body is down, and waits), and one
##     that has passed reads as `max_hp` (the body is up again). The deadline's own instant
##     counts as passed.
##
## `now` is an argument (not a clock read) for the same reason `live_cooldowns` takes
## one: the rule is then testable without waiting five seconds. Static and pure, so it
## is asserted alone, beside `simulated_hp_after_hit`.
static func hp_after_respawn(hp: float, deadline: float, now: float = -1.0, max_hp: float = PlayerRules.MAX_HP) -> float:
	if not is_downed(hp):
		return hp
	if deadline <= 0.0:
		return 0.0
	var at: float = Time.get_unix_time_from_system() if now < 0.0 else now
	return max_hp if at >= deadline else 0.0

## The resolved HP of a record — the ONE place the deadline is applied to a stored
## value, so the live reader (`get_hp`) and the saved copy (`get_player_data`) cannot
## answer differently. Phase 38's lesson was a rule that ran on one reader being a
## reader-dependent rule; this keeps the resolution in one expression rather than two.
func _resolved_hp(rec: Dictionary) -> float:
	return hp_after_respawn(
		float(rec.get("hp", -1.0)),
		float(rec.get("respawn_deadline", 0.0)),
		-1.0,
		AttributeRules.stat("maxHp", AttributeRules.sanitize(rec.get("attributes", {})))
	)

## Phase 38 — pure: a peer's host-simulated HP after a resolved hit.
##
## An UNMODELLED body (the -1.0 sentinel) starts at FULL health. That is the only
## honest seed: the host holds no record of that peer's health, and it will not take
## the peer's own word for it — the value a peer declares on `player_moved` is what
## made a durable record a restart-proof cheat in the first place. A body the host has
## never resolved a hit against is therefore treated as fresh, and from that first hit
## onward the number is the host's own. Clamped to [0, max_hp]: a hit cannot heal, and
## a body this process simulates cannot exceed the same ceiling a local body has.
static func simulated_hp_after_hit(current_hp: float, damage: float, max_hp: float) -> float:
	var base := current_hp if current_hp >= 0.0 else max_hp
	return clampf(base - damage, 0.0, max_hp)

## Phase 38 — write the HOST's OWN resolution of a remote peer's health.
##
## The counterpart to `record_hp`, and the split between them is the whole point. A
## remote peer's HP that arrives over the wire is client-declared and refused. HP the
## host RESOLVED ITSELF — a creature's combat round, opened against a peer the host was
## already tracking (`combat_wiring.on_player_damaged`) — is the host's own evidence, the
## same standing as that peer's last-known position. Before this method existed there
## was nowhere to put it: Phase 37 forwarded the round to the peer's own client and let
## that client keep the number, so a modified client could ignore every hit and an
## honest one lost its health on every reconnect and every restart, because nothing on
## this machine was allowed to remember it.
##
## Refused for the LOCAL player (its live body owns that number, via `record_hp`), for
## an empty id, for a player this host holds no record for (fail closed rather than
## mint a record for a stranger), and on a non-authoritative machine (a client holds no
## records at all).
##
## Phase 39 — a resolved hit that takes the number to ZERO parks the peer's respawn on
## the record as a wall-clock deadline (`respawn_deadline`), and a hit that leaves it
## positive CLEARS that key. The deadline is the only thing that can bring a
## host-simulated body back (`hp_after_respawn`), so it has to be written where the
## number that needs it is written, and dropped the moment the body is up again — the
## prune `live_cooldowns` performs on the cooldown table, applied to the one deadline a
## body carries. A LIVE deadline is never replaced: a creature striking a peer that is
## already down would otherwise push its respawn further away on every round and the
## body would never come back, which is the soft-lock this phase exists to close.
func record_simulated_hp(player_id: String, hp: float) -> void:
	if not is_authoritative:
		return
	if player_id.is_empty() or hp_is_authoritative_locally(player_id, local_player_id):
		return
	var rec := get_record(player_id)
	if rec.is_empty():
		return
	rec["hp"] = hp
	if not is_downed(hp):
		# Cleared to the "no respawn pending" value rather than erased, so the record's
		# shape does not depend on its history: a reader can tell "no deadline" from
		# "absent key" without a sentinel of its own.
		#
		# One predicate with the reader (`hp_after_respawn`), not a second `> 0.0` test:
		# a hit that lands a fraction short of zero leaves a remainder here, and while
		# this half said "up" and the reader said "down" the body could neither come back
		# nor be counted as gone. Review pass.
		rec["respawn_deadline"] = 0.0
		return
	var now := Time.get_unix_time_from_system()
	if float(rec.get("respawn_deadline", 0.0)) <= now:
		rec["respawn_deadline"] = now + RESPAWN_DELAY
	rec["respawn_owed_until"] = float(rec["respawn_deadline"]) + RESPAWN_OWED_GRACE   # Phase 385: one jump, never saved up

func record_appearance(player_id: String, recipe: Dictionary) -> void:
	var rec := ensure_player(player_id)
	if rec.is_empty():
		return
	rec["appearance"] = recipe

func record_technology(player_id: String, statuses: Dictionary) -> void:
	var rec := ensure_player(player_id)
	if rec.is_empty():
		return
	rec["technology"] = statuses

## Phase 36 — one player's skill tier (e.g. Smithing → journeyman): the gate every
## crafting recipe and repair step is resolved against. Per-player, because a
## shared table let the first player to reach a tier unlock that tier's recipes for
## everybody on the server.
##
## Returns "" when the record holds no tier for that skill — the caller decides what
## a missing tier means (CraftingSlice reads it as the seed tier, novice), so the
## default lives in one place instead of two.
func get_skill_tier(player_id: String, skill: String) -> String:
	if skill == "":
		return ""
	var skills = get_record(player_id).get("skills", {})
	if skills is Dictionary:
		return str((skills as Dictionary).get(skill, ""))
	return ""

## Record one skill tier on a player's record (durable progression).
func record_skill(player_id: String, skill: String, tier: String) -> void:
	if skill == "" or tier == "":
		return
	var rec := ensure_player(player_id)
	if rec.is_empty():
		return
	var skills: Dictionary = rec.get("skills", {})
	if not (skills is Dictionary):
		skills = {}
	skills[skill] = tier
	rec["skills"] = skills

## Replace a player's whole tier table (restore path / bulk write).
func record_skills(player_id: String, tiers: Dictionary) -> void:
	var rec := ensure_player(player_id)
	if rec.is_empty():
		return
	rec["skills"] = tiers.duplicate()

## The player's taming flags (Phase 35) — e.g. `wolfBondHolder`, which the Ranger
## profession gate reads. Durable, because a flag is progression, not scenery.
func record_flags(player_id: String, flags: Dictionary) -> void:
	var rec := ensure_player(player_id)
	if rec.is_empty():
		return
	rec["flags"] = flags

## Phase 125 — the waystone station ids this player is attuned to, sorted and unique.
func get_waystones(player_id: String) -> Array:
	var raw: Variant = get_record(player_id).get("waystones", [])
	return (raw as Array).duplicate() if raw is Array else []

func record_waystones(player_id: String, station_ids: Array) -> void:
	var rec := ensure_player(player_id)
	if rec.is_empty():
		return
	rec["waystones"] = RecordSanitize.sanitize_waystones(station_ids)

## The saved and synced field sanitizers (`sanitize_waystones`, `sanitize_skill_xp`) live in RecordSanitize.
const MAX_WAYSTONES := RecordSanitize.MAX_WAYSTONES

func get_skill_xp(player_id: String, skill: String) -> int:
	var xp: Variant = get_record(player_id).get("skill_xp", {})
	return int((xp as Dictionary).get(skill, 0)) if xp is Dictionary else 0

## Add `amount` XP to one skill on the player's record; returns the new total.
func add_skill_xp(player_id: String, skill: String, amount: int) -> int:
	var rec := ensure_player(player_id)
	if rec.is_empty() or skill == "":
		return 0
	var xp: Dictionary = rec.get("skill_xp", {})
	xp[skill] = clampi(int(xp.get(skill, 0)) + amount, 0, 100000000)
	rec["skill_xp"] = xp
	return int(xp[skill])

## Phase 178 — the player's attributes as a complete { attribute: int } table (base 10 for a record without them).
func get_attributes(player_id: String) -> Dictionary:
	return AttributeRules.sanitize(get_record(player_id).get("attributes", {}))

## One derived stat for `player_id` (see `AttributeRules.stat`).
func stat_of(player_id: String, stat_id: String) -> float:
	return AttributeRules.stat(stat_id, get_attributes(player_id))

## The player's max HP: the Vitality-derived number (100 at base, `PlayerRules.MAX_HP`).
func max_hp_of(player_id: String) -> float:
	return stat_of(player_id, "maxHp") if has_player(player_id) else PlayerRules.MAX_HP

## Phase 207 review — players a deferred grant owes an `attributes_synced` (`flush_attribute_syncs`).
var _attr_sync_owed: Dictionary = {}

## Host: grant `amount` XP to `skill` and feed it to the attributes its category weights (Phase 178). Returns the
## attributes that gained a point; `GameBus.attributes_synced` is emitted on every grant, so the owner's client
## refreshes its attributes and growth bars. Refused (returns []) on a non-authoritative machine.
## Phase 207 review — with `defer_sync` (work grants) it is emitted at once only on a gained point, else owed.
func grant_skill_xp(player_id: String, skill: String, amount: int, defer_sync: bool = false) -> Array:
	if not is_authoritative or amount <= 0:
		return []
	var rec := ensure_player(player_id)
	if rec.is_empty():
		return []
	amount = SkillFocus.boost_record(rec, skill, amount)   # Phase 272: the dedication bonus, once, here
	add_skill_xp(player_id, skill, amount)
	var category := AttributeRules.category_of_skill(skill)
	var xp := float(amount)
	if category == "magic":
		xp *= stat_of(player_id, "magicXpFactor")
	var attrs := get_attributes(player_id)
	var growth := AttributeRules.sanitize_growth(rec.get("attribute_growth", {}))
	var gained := AttributeRules.grow(attrs, growth, category, xp)
	rec["attribute_growth"] = growth
	if not gained.is_empty():
		rec["attributes"] = attrs
	# Phase 179: emitted on every grant, not only on a gained point, so the owner's growth bar moves with the XP.
	if defer_sync and gained.is_empty():
		_attr_sync_owed[player_id] = true
	else:
		_attr_sync_owed.erase(player_id)
		GameBus.attributes_synced.emit(player_id, attrs)
	return gained

## Host: emit the `attributes_synced` deferred grants still owe, one per player. Returns how many.
func flush_attribute_syncs() -> int:
	var owed: Array = _attr_sync_owed.keys().filter(has_player)
	_attr_sync_owed = {}
	for pid: String in owed:
		GameBus.attributes_synced.emit(pid, get_attributes(pid))
	return owed.size()

## Phase 118 — the professions this player has unlocked ({ name: true }). Progression,
## so durable like the flags.
func record_professions(player_id: String, professions: Dictionary) -> void:
	var rec := ensure_player(player_id)
	if rec.is_empty():
		return
	rec["professions"] = professions

## Phase 118 — how many burst-capable crafts this player has attempted. It is the
## third input of the deterministic burst roll (world seed, player id, counter), so it
## is durable: a restart must not replay the sequence a player already drew from.
func get_craft_counter(player_id: String) -> int:
	return int(get_record(player_id).get("craft_counter", 0))

func record_craft_counter(player_id: String, counter: int) -> void:
	var rec := ensure_player(player_id)
	if rec.is_empty():
		return
	rec["craft_counter"] = counter

## The instance ids this player has tamed (Phase 35). Instance ids are derived
## from the chunk, creature and spawn index, so they are stable across restarts
## and a restored binding resolves to the same creature.
func record_companions(player_id: String, companion_ids: Array) -> void:
	var rec := ensure_player(player_id)
	if rec.is_empty():
		return
	var out: Array = []
	for iid in companion_ids:
		out.append(str(iid))
	out.sort()
	rec["companions"] = out

## Phase 47 — the worn set ({ slot: item_key }). Durable per-player state, released
## with the rest of the record by `evict_player`. The set is filtered through the
## fabric slot check on the way in, so a record never holds an item that does not fit
## its slot. Returns true when the stored set changed.
func record_equipment(player_id: String, worn: Dictionary) -> bool:
	var rec := ensure_player(player_id)
	if rec.is_empty():
		return false
	var clean := EquipmentRules.sanitize(worn, GameData.ITEMS)
	if clean == rec.get("equipment", {}):
		return false
	rec["equipment"] = clean
	GameBus.equipment_changed.emit(player_id, clean.duplicate())
	return true

func get_equipment(player_id: String) -> Dictionary:
	var eq: Variant = get_record(player_id).get("equipment", {})
	return (eq as Dictionary).duplicate() if eq is Dictionary else {}

## Phase 37 — the per-player interaction cooldowns (instance_id → wall-clock Unix
## deadline), e.g. the GlimmerFox feed. Durable, because a cooldown is a rule about
## the PLAYER, not about this process: keeping it in memory meant a host restart
## handed every player a fresh set of cooldowns, so a fox could be milked in a loop
## by reconnecting. Only LIVE deadlines are stored — an elapsed one bounds nothing
## and would otherwise accumulate forever on the record.
func record_cooldowns(player_id: String, cooldowns: Dictionary) -> void:
	var rec := ensure_player(player_id)
	if rec.is_empty():
		return
	rec["cooldowns"] = live_cooldowns(cooldowns)

## The player's stored cooldowns (instance_id → deadline), already pruned to live
## deadlines. A pre-Phase-37 record has no such key and answers empty.
func get_cooldowns(player_id: String) -> Dictionary:
	return live_cooldowns(get_record(player_id).get("cooldowns", {}))

## Phase 336 — host: when the player last left (unix seconds), for the friends list's "last seen".
func record_last_seen(player_id: String, unix: float) -> void:
	if _players.has(player_id): _players[player_id]["last_seen"] = maxf(0.0, unix)

## Pure: the live entries of a cooldown table (see `RecordSanitize.live_cooldowns`).
static func live_cooldowns(cooldowns: Variant, now: float = -1.0) -> Dictionary:
	return RecordSanitize.live_cooldowns(cooldowns, now)

# ---------------------------------------------------------------------------
# Phase 181 — character creation
# ---------------------------------------------------------------------------

## Every created name on this server, player_id -> name, in the WORLD record: uniqueness covers offline players.
var _names: Dictionary = {}
## The uniqueness index derived from `_names`: skeleton -> player_id.
var _taken: Dictionary = {}
## player_id -> msec of the last creation or skip the host read (the per-player rate limit).
var _creation_tries: Dictionary = {}
## Creation intents refused by the rate limit since boot.
var creation_rate_limited: int = 0
## Most names the world record may restore (a hand-edited record cannot grow the index without bound).
const MAX_NAMES := 100000

## The player's creation state ({ state, ... }, see `CreationRules.sanitize_state`); "none" for a legacy record.
func creation_of(player_id: String) -> Dictionary:
	return CreationRules.sanitize_state(get_record(player_id).get("creation", {}))

## The name a player is shown by: their `character_name`, else their public handle. The friend code stays the handle.
func display_name(player_id: String) -> String:
	var name := character_name(player_id)
	return public_handle(player_id) if name.is_empty() else name

## Phase 344 — the player `typed` names among those this server knows, online or not: an exact handle, or a created name
## in any case. "" for nobody.
func known_player_named(typed: String) -> String:
	var want := typed.to_lower()
	for player_id: String in _names:
		if str(_names[player_id]).to_lower() == want or public_handle(player_id) == want:
			return player_id
	return ""

## Phase 292 — the created name alone (from the record, else the server's name index, so an offline player keeps
## theirs); "" when the player has none (never created, or deleted). What another player is shown, never a handle.
func character_name(player_id: String) -> String:
	if player_id.is_empty():
		return ""
	var state := creation_of(player_id)
	return str(state["name"]) if CreationRules.is_created(state) else str(_names.get(player_id, ""))

## What peers are told about a player's character: see `CreationRules.look`.
func look_of(player_id: String) -> Dictionary:
	return TitleRules.with_title(CreationRules.look(creation_of(player_id), public_handle(player_id)), get_record(player_id))

func _name_free_for(player_id: String, name: String) -> bool:
	return str(_taken.get(CreationRules.skeleton(name), player_id)) == player_id

## Index `name` as `player_id`'s, replacing any name that player held before.
func note_name(player_id: String, name: String) -> void:
	if _names.has(player_id):
		var old_sk := CreationRules.skeleton(str(_names[player_id]))
		if str(_taken.get(old_sk, "")) == player_id:
			_taken.erase(old_sk)
	_names[player_id] = name
	_taken[CreationRules.skeleton(name)] = player_id

## The name index as the world record stores it ({ player_id: name }).
func names_to_data() -> Dictionary:
	return _names.duplicate()

## Restore the name index from a world record; a bad key or name is dropped, the first holder of a skeleton kept.
func names_from_data(raw: Variant) -> void:
	_names.clear()
	_taken.clear()
	if not (raw is Dictionary):
		return
	var ids: Array = (raw as Dictionary).keys()
	ids.sort()
	for pid: Variant in ids:
		if _names.size() >= MAX_NAMES:
			break
		var name := CreationRules.normalize_name(str(raw[pid]))
		if not (pid is String) or not looks_like_player_id(pid) or CreationRules.name_refusal(name, _taken) != "":
			continue
		note_name(pid, name)

## The rate limit: true (and counted) when `player_id` tried less than `CreationRules.RATE_LIMIT_MSEC` ago.
func _creation_too_soon(player_id: String, now_msec: int) -> bool:
	var last: int = int(_creation_tries.get(player_id, -CreationRules.RATE_LIMIT_MSEC))
	if now_msec - last < CreationRules.RATE_LIMIT_MSEC:
		creation_rate_limited += 1
		return true
	_creation_tries[player_id] = now_msec
	return false

## Host: create `player_id`'s character from `c` ({ name, gender, hair, hairColor }); "" or a refusal reason
## (`creation.refuse.<reason>`). On success the name is taken, the starting kit given and `player_look_changed`
## emitted. A skipped player may still create; a created one may not create again.
func create_character(player_id: String, c: Dictionary, now_msec: int = -1) -> String:
	if not is_authoritative or not has_player(player_id):
		return "not_host"
	if _creation_too_soon(player_id, Time.get_ticks_msec() if now_msec < 0 else now_msec):
		return "rate_limited"
	if CreationRules.is_created(creation_of(player_id)):
		return "already_created"
	var clean := CreationRules.intent_fields(c)
	clean["name"] = CreationRules.normalize_name(str(clean["name"]))
	var reason := CreationRules.creation_refusal(clean, _taken)
	if reason != "":
		return reason
	clean["state"] = CreationRules.STATE_CREATED
	get_record(player_id)["creation"] = clean
	note_name(player_id, str(clean["name"]))
	_grant_starting_kit(player_id)
	GameBus.player_look_changed.emit(player_id, look_of(player_id))
	return ""

## Host: `player_id` keeps the default look and their handle, recorded so the screen is not offered on the next
## join (the character sheet still reaches it). Returns "" or a refusal reason.
func skip_creation(player_id: String, now_msec: int = -1) -> String:
	if not is_authoritative or not has_player(player_id):
		return "not_host"
	if _creation_too_soon(player_id, Time.get_ticks_msec() if now_msec < 0 else now_msec):
		return "rate_limited"
	if CreationRules.is_created(creation_of(player_id)):
		return "already_created"
	get_record(player_id)["creation"] = { "state": CreationRules.STATE_SKIPPED }
	return ""

## The fabric's starting kit, once, at creation: into the player's own bag, and worn where the kit says so.
## The forced worn set goes to the owner through `equipment_revoked` (the owner-only "wear exactly this" door).
func _grant_starting_kit(player_id: String) -> void:
	var inv := get_inventory(player_id)
	if inv == null:
		return
	var worn := get_equipment(player_id)
	for k: Variant in CreationRules.starting_kit():
		var item := str((k as Dictionary).get("item", ""))
		if not GameData.ITEMS.has(item) or not inv.add_item(item, maxi(1, int(k.get("quantity", 1)))):
			if GameData.ITEMS.has(item) and _ground_dropper.is_valid():   # Phase 196 — not lost: on the ground
				_ground_dropper.call(player_id, item, maxi(1, int(k.get("quantity", 1))))
			continue
		var slot := EquipmentRules.slot_of(item, GameData.ITEMS)
		if bool(k.get("equip", false)) and slot != "" and not worn.has(slot):
			worn[slot] = item
	if record_equipment(player_id, worn):
		GameBus.equipment_revoked.emit(player_id, get_equipment(player_id))

# ---------------------------------------------------------------------------
# Per-player inventory
# ---------------------------------------------------------------------------

## The inventory owned by `player_id`, creating (and parenting) one on first
## access so every player has their own — never the host's shared instance.
##
## Phase 37 — the created inventory is STAMPED with its owner (`owner_id`), which is
## what stops a bus-wide `inventory_synced` meant for one player from replacing every
## other inventory's contents in the process (see InventorySlice.is_owned_by).
func get_inventory(player_id: String) -> Node:
	if player_id.is_empty():
		return null
	if _inventories.has(player_id):
		return _inventories[player_id]
	if not is_authoritative:
		return null
	var inv := InventorySlice.new()
	inv.name = "Inventory_%s" % player_id
	inv.owner_id = player_id
	add_child(inv)
	_inventories[player_id] = inv
	return inv

## Bind an existing inventory instance to a player (the local player's).
##
## Deliberately does NOT stamp an owner: the local player's inventory IS the game's
## own `_inventory` instance, and the local bucket is what every local sync is
## addressed to (`""` / `"player"` — see InventorySlice.LOCAL_OWNER_LITERALS). An
## inventory the registry CREATES for a peer is stamped in `get_inventory`, because
## that one has to be told apart from this machine's.
func set_inventory(player_id: String, inventory: Node) -> void:
	if player_id.is_empty() or inventory == null:
		return
	_inventories[player_id] = inventory

func has_inventory(player_id: String) -> bool:
	return _inventories.has(player_id)

# ---------------------------------------------------------------------------
# Eviction
# ---------------------------------------------------------------------------

## Release everything this process holds in memory for a player who is no longer
## connected: the record and the registry-owned inventory node.
##
## Without this the registry only ever grew. The record is KEPT on disk and the
## registry holds a loader (`set_record_loader`), so the next claim that presents
## the id pulls it straight back in (`_ensure_record_loaded`) — eviction costs one
## disk read on a reconnect and nothing at all for a player who never returns,
## which is exactly the set the old behaviour leaked. `game_root` writes the
## record before calling this (see `_on_peer_disconnected`), so nothing is lost.
##
## Refused for an ONLINE player and for the local player: the local player is
## online by definition, and its record and inventory are this process's own.
## The inventory NODE is only freed when the registry created it (parent ==
## self); the local player's is the game's own `_inventory` instance, handed in
## by `set_local_player`, and is not this slice's to free.
##
## Returns true when a record was resident and has been dropped.
func evict_player(player_id: String) -> bool:
	if player_id.is_empty() or is_online(player_id):
		return false
	var had_record := _players.erase(player_id)
	# The equip bookkeeping is per live player: nothing may outlive the record it describes.
	_creation_tries.erase(player_id)
	_equip_seq.erase(player_id)
	_equip_refusals.erase(player_id)
	_equip_revoke_pending.erase(player_id)
	var inv: Variant = _inventories.get(player_id, null)
	if inv != null:
		_inventories.erase(player_id)
		var node := inv as Node
		if is_instance_valid(node) and node.get_parent() == self:
			remove_child(node)
			node.queue_free()
	return had_record

# ---------------------------------------------------------------------------
# Serialization
# ---------------------------------------------------------------------------

## One player's full record: identity + state + inventory contents with
## per-instance durability. The inventory's durable-item array IS its stack
## (Phase 25), so durability round-trips per player with no shared state.
##
## Phase 39 — the `hp` in here is RESOLVED (`hp_after_respawn`), not the raw stored
## value, for the same reason `get_hp` resolves: this is the copy the handshake
## snapshot, the disconnect save and the autosave all go through, so a downed peer whose
## deadline has passed has to read back ALIVE here too. Resolving on the live reader
## alone left the reconnect — which reads this copy — replaying the zero, and the
## reconnecting client then sat dead with no countdown (see the phase's deliverable 1).
## The deadline travels with it so the fact survives the round trip.
func get_player_data(player_id: String) -> Dictionary:
	var rec := get_record(player_id)
	var wp := world_pos_of(rec)
	var data := {
		"player_id": player_id,
		"position":  rec.get("position", [0.0, 0.0, 0.0]),
		"chunk":     [wp["chunk"].x, wp["chunk"].y],
		"local":     [wp["local"].x, wp["local"].y, wp["local"].z],
		"hp":        _resolved_hp(rec),
		"respawn_deadline": float(rec.get("respawn_deadline", 0.0)), "respawn_owed_until": float(rec.get("respawn_owed_until", 0.0)),
		"status_effects": get_status_effects(player_id),
		"appearance": rec.get("appearance", {}),
		"technology": rec.get("technology", {}),
		"flags":      rec.get("flags", {}),
		"waystones":  get_waystones(player_id),
		"companions": rec.get("companions", []),
		"professions": rec.get("professions", {}),
		"titles": TitleRules.of_record(rec),
		"craft_counter": int(rec.get("craft_counter", 0)),
		"skills":     rec.get("skills", {}),
		"skill_xp":   rec.get("skill_xp", {}), "dig_remainder": RecordSanitize.sanitize_remainders(rec.get("dig_remainder", {})),
		"skill_focus": SkillFocus.sanitize(rec.get("skill_focus", {})),
		"attributes": get_attributes(player_id),
		"attribute_growth": AttributeRules.sanitize_growth(rec.get("attribute_growth", {})),
		"cooldowns":  live_cooldowns(rec.get("cooldowns", {})),
		"equipment":  get_equipment(player_id),
		"creation":   creation_of(player_id),
		"record_version": RecordSanitize.RECORD_VERSION, "friends": RecordSanitize.sanitize_friends(rec.get("friends", []), player_id), "last_seen": float(rec.get("last_seen", 0.0)),   # Phase 336
		"inventory": {},
		"inventory_durability": {},
	}
	if rec.get("spawn", null) is Dictionary and spawn_from_record(rec) != null:
		data["spawn"] = rec["spawn"]
	BedStore.save(rec, data)   # Phase 185
	var inv = _inventories.get(player_id, null)
	if inv != null and is_instance_valid(inv):
		data["inventory"] = inv.get_contents()
		data["inventory_durability"] = inv.get_durability_data()
	return data

## Restore a player's record and inventory from a saved payload (the inventory is created on demand).
func apply_player_data(player_id: String, data: Dictionary) -> void:
	if player_id.is_empty() or data.is_empty():
		return
	data = RecordSanitize.migrate_record(data)   # Phase 336: a record from before the friends list reads as no friends
	var rec := ensure_player(player_id)
	# Phase 50 — chunk + local is authoritative (and rebuilds `position`); an old `position`-only payload migrates.
	var wp := world_pos_of(data)
	_store_world_pos(rec, wp)
	# `position` derives from the validated chunk + local (doubles, not a float32 Vector3), so they never disagree.
	var chunk: Vector2i = wp["chunk"]
	var local: Vector3 = wp["local"]
	rec["position"] = [chunk.x * WorldPos.CHUNK_METERS + local.x, local.y, chunk.y * WorldPos.CHUNK_METERS + local.z]
	# Phase 66 — the original spawn point; a payload without one (or with a malformed one) leaves
	# the record without, and the respawn falls back to the saved position.
	if spawn_from_record(data) != null:
		rec["spawn"] = (data["spawn"] as Dictionary).duplicate(true)
	else:
		rec.erase("spawn")
	BedStore.load_into(rec, data)   # Phase 185
	var restored_hp := float(data.get("hp", -1.0))
	rec["hp"] = restored_hp
	# Phase 39 — the respawn deadline rides the same record. The saved `hp` above is
	# ALREADY resolved (see get_player_data), so a restored downed peer arrives here as
	# either the zero it is waiting out or the full health its deadline already bought;
	# the deadline is kept so the wait survives a restart that lands mid-countdown. A
	# payload from before this phase carries no key and restores to 0.0 — no deadline,
	# which is the pre-Phase-39 behaviour for a body with no pending respawn.
	#
	# Kept only while the body it belongs to is DOWN — the same `is_downed` the two readers
	# use. Because the saved `hp` is resolved, a body whose deadline has already been spent
	# arrives here ALIVE carrying that spent deadline, and keeping it would leave a standing
	# body wearing a piece of dead history for the rest of the world's life: harmless to
	# read (`hp_after_respawn` returns a standing body unchanged) and never true again, which
	# is exactly the distinction `record_simulated_hp` draws when it clears the key the
	# moment a hit leaves the body up. One rule for "the body is up", so the key cannot mean
	# two things depending on which door the record came through. **Review pass.**
	var deadline := float(data.get("respawn_deadline", 0.0))
	rec["respawn_deadline"] = deadline if is_downed(restored_hp) else 0.0
	# Phase 129 — a legacy payload has no list and restores to none; entries are validated on load.
	var saved_effects: Variant = data.get("status_effects", [])
	rec["status_effects"] = (saved_effects as Array).duplicate(true) if saved_effects is Array else []
	rec["appearance"] = data.get("appearance", {})
	rec["technology"] = data.get("technology", {})
	# Phase 35: taming flags and companion bindings are per-player progression; a payload without them restores empty.
	rec["flags"]      = data.get("flags", {})
	rec["waystones"]  = RecordSanitize.sanitize_waystones(data.get("waystones", []))
	rec["companions"] = data.get("companions", [])
	# Phase 118: unlocked professions and the void-burst craft counter. A payload from
	# before this phase carries neither key and restores to the empty defaults.
	rec["professions"] = data.get("professions", {}) if data.get("professions", {}) is Dictionary else {}
	rec["titles"] = TitleRules.of_record(data)   # Phase 273
	rec["craft_counter"] = maxi(0, int(data.get("craft_counter", 0))); rec["respawn_owed_until"] = float(data.get("respawn_owed_until", 0.0))
	# Phase 36: skill tiers ride the record too; a payload without `skills` restores empty (every skill novice).
	rec["skills"]     = data.get("skills", {})
	# Phase 161: skill XP rides the record; a payload from before it restores to none.
	rec["skill_xp"]   = RecordSanitize.sanitize_skill_xp(data.get("skill_xp", {})); rec["dig_remainder"] = RecordSanitize.sanitize_remainders(data.get("dig_remainder", {})); rec["skill_focus"] = SkillFocus.sanitize(data.get("skill_focus", {}))
	# Phase 178: attributes ride the record; a pre-178 payload carries none and restores to base 10 in everything,
	# which derives today's carry capacity and max HP exactly.
	rec["attributes"] = AttributeRules.sanitize(data.get("attributes", {}))
	rec["attribute_growth"] = AttributeRules.sanitize_growth(data.get("attribute_growth", {}))
	# Phase 37: so are the interaction cooldowns (an expired deadline is dropped on
	# the way in — see live_cooldowns). A pre-Phase-37 payload carries no key.
	rec["cooldowns"]  = live_cooldowns(data.get("cooldowns", {}))
	# Phase 47: the worn set; a pre-Phase-47 payload carries no key (nothing worn).
	rec["equipment"]  = EquipmentRules.sanitize(data.get("equipment", {}), GameData.ITEMS)
	# Phase 181: a pre-181 payload has no creation and restores to "none", so the screen is offered once.
	rec["creation"]   = CreationRules.sanitize_state(data.get("creation", {}))
	rec["friends"] = RecordSanitize.sanitize_friends(data["friends"], player_id); rec["last_seen"] = float(data["last_seen"])   # Phase 336
	# Phase 196 — a (hand-edited) record never takes a name skeleton another player holds.
	if CreationRules.is_created(rec["creation"]) and _name_free_for(player_id, str(rec["creation"]["name"])):
		note_name(player_id, str(rec["creation"]["name"]))
	var contents: Variant = data.get("inventory", {})
	if contents is Dictionary and not contents.is_empty():
		var inv = get_inventory(player_id)
		if inv != null:
			inv.replace_contents(contents, data.get("inventory_durability", {}))

## Every player record, keyed by player_id (host → disk).
func get_players_data() -> Dictionary:
	var out := {}
	for player_id in _players:
		out[player_id] = get_player_data(player_id)
	return out

## Restore every player record in a saved payload (disk → host).
func apply_players_data(players: Dictionary) -> void:
	for player_id in players:
		var data: Variant = players[player_id]
		if data is Dictionary:
			apply_player_data(str(player_id), data)

# ---------------------------------------------------------------------------
# Bus
# ---------------------------------------------------------------------------

## Phase 47 — host: a peer asked to wear `item_key` in `slot`, or to take the slot's item off
## (`item_key` ""). The networking slice re-emits an inbound intent under the identity bound
## to the connection, never a payload's. The host is the only author of the worn set: an
## action changes exactly one slot of the RECORD, so a client cannot leave gear out of a
## report (there is none), and what the host believes is in a peer's hand is what the host
## recorded. A refused action changes nothing and tells the owner the set it must show, so
## its optimistically-updated avatar falls back to the record.
const EQUIP_REFUSE_INTERVAL_MSEC := 1000

## Refused equip actions swallowed by the per-player rate limit since boot.
var equip_refused_suppressed: int = 0
var _equip_refusals: Dictionary = {}  # player_id -> msec of the last reported refusal
var _equip_seq: Dictionary = {}       # player_id -> newest equip sequence number processed
var _equip_revoke_pending: Dictionary = {}  # player_id -> true while a trailing revoke is scheduled

func _on_equip_intent(player_id: String, slot: String, item_key: String) -> void:
	if not is_authoritative or player_id.is_empty():
		return
	var rec := ensure_player(player_id)
	if rec.is_empty():
		return
	var worn: Dictionary = get_equipment(player_id)
	if item_key == "":
		# Taking off: only a real slot can be emptied, and an already-empty one is a no-op.
		if worn.has(slot):
			worn.erase(slot)
			record_equipment(player_id, worn)
		return
	if not equip_allowed(player_id, slot, item_key):
		_refuse_equip(player_id, slot, item_key, worn)
		return
	worn[slot] = item_key
	record_equipment(player_id, worn)

## Phase 70 — a refused equip costs a warn, a revoke and a state send, and a peer can
## refuse as fast as it can send. One of each per player per `EQUIP_REFUSE_INTERVAL_MSEC`;
## the rest are only counted in `equip_refused_suppressed`.
func _refuse_equip(player_id: String, slot: String, item_key: String, worn: Dictionary) -> void:
	var now := Time.get_ticks_msec()
	var last: int = int(_equip_refusals.get(player_id, -EQUIP_REFUSE_INTERVAL_MSEC))
	if now - last < EQUIP_REFUSE_INTERVAL_MSEC:
		equip_refused_suppressed += 1
		_schedule_trailing_revoke(player_id, EQUIP_REFUSE_INTERVAL_MSEC - (now - last))
		return
	_equip_refusals[player_id] = now
	ClientInput.warn("equip", "PlayerRegistry: refused equip of '%s' into '%s' for %s" % [ClientInput.clip(item_key), ClientInput.clip(slot), player_id])
	GameBus.equipment_revoked.emit(player_id, worn)

## Phase 70 — host: the sequence number of the equip action being applied for `player_id`
## (the networking slice calls this just before it emits the intent). A revoke answers the
## newest one the host has processed, so the client can tell a stale correction from a
## current one.
func note_equip_seq(player_id: String, seq: int) -> void:
	# Monotonic: a client replaying a lower number must not rewind what the host answers.
	_equip_seq[player_id] = maxi(seq, equip_seq_of(player_id))

## A refusal the rate limit swallowed would otherwise leave the owner showing an item the
## host refused (the earlier revoke is ignored as stale once a newer action was sent). One
## trailing revoke per player goes out when the interval ends, carrying the record as it
## is THEN, so a burst costs two sends at most.
func _schedule_trailing_revoke(player_id: String, delay_msec: int) -> void:
	if _equip_revoke_pending.has(player_id) or not is_inside_tree():
		return
	_equip_revoke_pending[player_id] = true
	get_tree().create_timer(maxf(delay_msec, 1) / 1000.0).timeout.connect(
		_flush_trailing_revoke.bind(player_id))

func _flush_trailing_revoke(player_id: String) -> void:
	if not _equip_revoke_pending.erase(player_id):
		return
	if not has_player(player_id):
		return
	_equip_refusals[player_id] = Time.get_ticks_msec()
	GameBus.equipment_revoked.emit(player_id, get_equipment(player_id))

func equip_seq_of(player_id: String) -> int:
	return int(_equip_seq.get(player_id, 0))

## Whether `player_id` may wear `item_key` in `slot` right now: the fabric says the item
## fits the slot and the player's own bag holds it. Fails closed on anything unknown.
func equip_allowed(player_id: String, slot: String, item_key: String) -> bool:
	if slot == "" or item_key == "":
		return false
	if EquipmentRules.slot_of(item_key, GameData.ITEMS) != slot:
		return false
	var inv := get_inventory(player_id)
	return inv != null and inv.get_item_count(item_key) > 0

## Phase 48 — host: the bag changed (drop, trade, craft, sale, ...), so any worn item
## the bag no longer holds comes off. Clearing goes through `record_equipment`, the
## same path (and the same `equipment_changed` replication) as an equip.
func revalidate_equipment(player_id: String) -> void:
	# Only a player who is online: an offline record's bag is not being played, and a
	# restored set is checked when its owner binds (`_on_player_join_intent`).
	if not is_authoritative or not _players.has(player_id) or not is_online(player_id):
		return
	# Read the stored set in place: most players wear nothing, and those must cost no
	# copy at all (this runs for every resident player on every inventory event).
	var stored: Variant = get_record(player_id).get("equipment", {})
	if not (stored is Dictionary) or (stored as Dictionary).is_empty():
		return
	var worn: Dictionary = stored
	var inv := get_inventory(player_id)
	if inv == null:
		return
	var kept: Dictionary = {}
	for slot in worn:
		if inv.get_item_count(str(worn[slot])) > 0:
			kept[slot] = worn[slot]
	if kept.size() != worn.size() and record_equipment(player_id, kept):
		# Tell the owner: `equipment_changed` skips the owner, who still wears the item.
		GameBus.equipment_revoked.emit(player_id, get_equipment(player_id))

## `inventory_changed` carries no owner, so every resident player is checked; the
## per-player early-outs in `revalidate_equipment` keep that pass allocation-free for
## anyone with nothing worn. Kept synchronous so a worn item comes off in the same
## frame its bag loses it (before the `equipment_changed` replication).
func _on_inventory_changed_revalidate() -> void:
	for player_id in _players:
		revalidate_equipment(str(player_id))

func _on_player_join_intent(peer_id: int, claimed_id: String) -> void:
	if not is_authoritative:
		return
	# `resolve_identity` revalidates the restored worn set before it announces the join.
	resolve_identity(peer_id, claimed_id)
