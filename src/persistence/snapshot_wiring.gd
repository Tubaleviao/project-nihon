extends "res://src/core/wiring.gd"
## Snapshot wiring (Phase 132) — World snapshot: host build and client apply.
## Moved out of game_root.gd; `root` is the GameRoot that owns the slices.

const WorldPos := preload("res://src/terrain/world_pos.gd")
const Diag := preload("res://src/core/diag.gd")
const WorldShape       := preload("res://src/terrain/world_shape.gd")
const TerrainSlice     := preload("res://src/terrain/terrain_slice.gd")
const ChunkManager     := preload("res://src/terrain/chunk_manager.gd")
const ChunkRecordSync  := preload("res://src/terrain/chunk_record_sync.gd")
const ChunkRecords     := preload("res://src/terrain/chunk_records.gd")
const CreatureSlice    := preload("res://src/creature/creature_slice.gd")
const NetworkingSlice  := preload("res://src/networking/networking_slice.gd")
const PersistenceSlice := preload("res://src/persistence/persistence_slice.gd")
const VoxelDig         := preload("res://src/terrain/voxel_dig.gd")
const RecordSanitize   := preload("res://src/persistence/record_sanitize.gd")
const TechnologySlice  := preload("res://src/technology/technology_slice.gd")
const PlayerRegistry   := preload("res://src/persistence/player_registry.gd")
const PlayerSlice      := preload("res://src/player/player_slice.gd")
const TreeSlice        := preload("res://src/world/tree_slice.gd")

func _connect_all() -> void:
	connect_bus(GameBus.world_snapshot_received, on_world_snapshot_received)
	connect_bus(GameBus.planet_bake_fetched, _on_planet_bake_fetched)
	connect_bus(GameBus.inventory_synced, _on_inventory_synced)
	connect_bus(GameBus.dig_credit_synced, func(_pid: String, slabs: Dictionary) -> void: note_own_state({ "dig_credit": slabs }))
	connect_bus(GameBus.player_hp_synced, func(hp: float) -> void: _hp_before_hit = hp)
	connect_bus(GameBus.player_damaged, _on_player_damaged)
	# Phase 302 — a host serves the bake it holds (read when the first client asks).
	if root._networking != null and root._terrain != null:
		root._networking._m3.bake.bytes_provider = Callable(root._terrain, "planet_bake_file_bytes")

## Host-side: serialize authoritative world state for a connecting client,
## AOI-scoped (Phase 29) — only entities within the peer's area of interest are
## sent, so the initial payload scales with local density, not world population.
##
## Phase 33 — the inventory half is the CONNECTING PEER's own record, not the
## host's: inventory is per-player now, and shipping the host's contents would
## hand every client the host's items.
##
## `include_own_record` is TRUE only for the join/reconnect snapshot. The record is
## a durability artifact, not a live feed (see
## PersistenceSlice.snapshot_carries_own_record), and the client applies whatever
## it receives as authoritative — so carrying a stale record on an AOI re-scope
## would teleport the client to its last-saved position and roll its inventory and
## technology back to that instant.
func build_snapshot(peer_id: int, include_own_record: bool = true,
		aoi_center_override: Variant = null, full_edits_override: Variant = null) -> Dictionary:
	# Every AOI test below reads the SAME centre: the override when a re-scope names the
	# crossing position (the networking slice may not have recorded it yet), else the peer's
	# last known one.
	var aoi_center: Vector3 = root._networking.get_aoi_center(peer_id)
	var aoi_exact: Dictionary
	if aoi_center_override is Vector3:
		aoi_center = aoi_center_override
		aoi_exact = WorldPos.from_world(aoi_center.x, aoi_center.y, aoi_center.z)
	elif root._networking.has_last_known_state(peer_id):
		aoi_exact = root._peer_wiring.peer_exact_pos(peer_id)
	else:
		aoi_exact = WorldPos.from_world(aoi_center.x, aoi_center.y, aoi_center.z)
	var players := {}
	# Phase 122 — scoped on exact positions, so a far-from-origin peer sees who is really near.
	if NetworkingSlice.within_aoi_exact(aoi_exact, root._player.get_world_pos()):
		players[str(root.multiplayer.get_unique_id())] = WorldPos.pos_to_wire(root._player.get_world_pos())
	# Phase 19 — include last-known remote player states so a rejoining client
	# resumes from its last authoritative position after a disconnect.
	var last_known := root._networking.get_last_known_states()
	for pid in last_known:
		var last_pos: Vector3 = last_known[pid]
		var last_exact := root._peer_wiring.peer_exact_pos(int(pid))
		if NetworkingSlice.within_aoi_exact(aoi_exact, last_exact):
			players[str(pid)] = WorldPos.pos_to_wire(last_exact) if root._networking.get_last_known_exact(int(pid)) == last_exact else WorldPos.to_wire(last_pos)
	var player_id := root._registry.get_player_id(peer_id)
	# A join/reconnect snapshot (own record included) carries the full edit manifest: the
	# peer's real position may be unknown (AOI centre defaults to spawn). Re-scopes send
	# only the edits within EDITS_SCOPE_RADIUS and name that scope. The two are separate
	# decisions that happen to coincide today, so the manifest scope has its own parameter.
	var full_edits: bool = include_own_record if not (full_edits_override is bool) else full_edits_override
	var snapshot := {
		# Phase 41 — the world's SEED, not its heightmaps: the client regenerates
		# the host's terrain from the same noise field instead of receiving every
		# column of every loaded chunk. It is the world's identity, so it is small,
		# exact, and the only thing that has to travel.
		"seed":      root._terrain.get_world_seed(),
		"circumferenceKm": TerrainSlice.circumference_km(),   # Phase 238
		"continentMask":   WorldShape.mask_enabled(),
		"planetBakeHash":  root._terrain.planet_bake_hash(),
		"planetBake":      root._terrain.has_planet_bake(),   # Phase 245: whether the host's rivers are the baked ones
		"planetBakeMacro": root._terrain.has_bake_macro(),   # Phase 302: whether the host's macro height is the bake's
		"worldgenVersion": root._worldgen_stamp,   # Phase 232: the world's recorded version picks its bake version
		# Phase 54 — the host's clock, so the client starts in step and only slews afterwards.
		"clock":     root._clock.to_data(),
		# Phase 128 — the host's weather overrides; the weather itself is computed from the seed.
		"weather":   root._weather.to_data(),
		# Phase 49 — only the edits of chunks inside the peer's AOI, with the scope named so
		# the client keeps what it holds outside it.
		"edits":     (root._voxel.get_chunk_manifest() if full_edits
				else root._voxel.get_chunk_manifest_in_radius(aoi_center, NetworkingSlice.EDITS_SCOPE_RADIUS)),
		"creatures": _scoped_creatures(aoi_center),
		"stations":  root._station.get_station_data(false),   # Phase 268 — no owner ids to a client
		"loose":     root._loose.taken_data(),
		"looseGen":  root._loose.gens_data(),   # Phase 318 — each regrown tile's generation
		"players":   players,
	}
	# Phase 36/38 — the social/economy state the snapshot carries is redacted the same
	# way the deltas are (the listings' sellers, the trades' parties and the proposals'
	# authors/voters reach a client as public handles, never as the player ids those
	# records are claimed by), and it travels under exactly the keys the receiving side
	# walks to adopt its OWN handle — `NetworkingSlice.IDENTIFIED_STATE_KEYS`. Iterating
	# that one list is what keeps the two halves from drifting: three literals here and
	# the constant there were two places to update, and the failure mode was a blob a
	# client would adopt but nobody would redact.
	snapshot.merge(root._networking.redact_social_state(_social_state(peer_id)))
	add_generation_records(snapshot, peer_id, aoi_center, not include_own_record)
	if not full_edits:
		snapshot["edits_aoi"] = [aoi_center.x, aoi_center.z, NetworkingSlice.EDITS_SCOPE_RADIUS]
	# The peer's own record exists only once the host resolved its identity, and it
	# is shipped only on the handshake snapshot — an AOI re-scope omits the keys
	# entirely, so the client keeps the state it already holds.
	if PersistenceSlice.snapshot_carries_own_record(include_own_record, player_id):
		var own := snapshot_own_record(player_id)
		snapshot.merge(own)
		if WorldPos.is_wire(own["player"]["position"]):   # Phase 385: the peer's first report is judged from here
			root._networking._m2.motion.note_joined(peer_id, WorldPos.from_wire(own["player"]["position"]), player_id)
	return snapshot

## The peer's own record as the handshake snapshot carries it (`inventory`, `technology`, `flags`,
## `companions`, `equipment`, `player` and, when one is recorded, the original `spawn`).
func snapshot_own_record(player_id: String) -> Dictionary:
	var own := root._registry.get_player_data(player_id)
	var snapshot := {}
	snapshot["inventory"] = own.get("inventory", {})
	snapshot["inventory_durability"] = own.get("inventory_durability", {})
	# Phase 370: the slabs left of broken items travel with the pack, so a rejoining bar keeps their boxes.
	snapshot["dig_credit"] = VoxelDig.credit_slabs(RecordSanitize.sanitize_remainders(own.get("dig_remainder", {})))
	snapshot["technology"] = TechnologySlice.wire_statuses(own.get("technology", {}))
	# Phase 35 — taming flags (`wolfBondHolder`) and the companion bindings are
	# part of the peer's own record, so they ride the same own-record payload.
	snapshot["flags"] = own.get("flags", {})
	snapshot["companions"] = own.get("companions", [])
	snapshot["professions"] = own.get("professions", {})
	snapshot["attributes"] = own.get("attributes", {})
	# Phase 179: the growth banked toward the next point, for the character sheet's bars.
	snapshot["attribute_growth"] = own.get("attribute_growth", {})
	snapshot["waystones"] = own.get("waystones", [])
	# Phase 47 — the worn set rides the own-record payload too.
	snapshot["equipment"] = own.get("equipment", {})
	# Phase 181 — the creation state: the client offers the screen while it is "none".
	snapshot["creation"] = own.get("creation", {})
	# Phase 364 — why the join's profile could not create this character here (the screen opens prefilled with it).
	snapshot["creation_refusal"] = root._registry.accounts.profile_refusal(player_id)
	# The stored exact {chunk, local} goes out as stored, no float round trip (Phase 78); a legacy
	# float-array record is re-encoded, and a record with no position stays empty so the client
	# leaves its spawn alone.
	var own_pos = PlayerRegistry.snapshot_position(own)
	snapshot["player"] = { "position": own_pos, "hp": own.get("hp", -1.0) }
	# Phase 66 — the original spawn point, so a reconnecting client respawns there and not
	# where it happened to be standing when it rejoined.
	if own.has("spawn"):
		snapshot["player"]["spawn"] = own["spawn"]
	# Phase 185 — the bed goes to its owner alone (a snapshot is built per peer); absent means none.
	snapshot["bed"] = own.get("bed", {})
	return snapshot

## Phase 163 — host: peer id -> { record key -> hash }, the generation records that peer holds.
var records_sent: Dictionary = {}
## Phase 195 — peer id -> the table `records_sent` becomes once the snapshot built last for that peer is
## sent whole. Building a snapshot no longer advances `records_sent` itself (#444, #493).
var _staged_records: Dictionary = {}

## Send a snapshot built by `build_snapshot`. Phase 195 — only a snapshot that went out whole advances
## `records_sent` to the scope it carries; one that did not never reaches the client, so the table is left
## as it was and the next delta carries the records this one held (#444, #493). A re-scope that was dropped is
## retried by `PeerWiring.flush_rescopes`, which forgets the crossing (#531).
func send_snapshot(peer_id: int, snapshot: Dictionary) -> bool:
	var sent: bool = root._networking.send_snapshot(peer_id, snapshot)
	if sent:
		commit_staged_records(peer_id)
	else:
		_staged_records.erase(peer_id)
	return sent

## The peer now holds the records its last-built snapshot carried (called once that snapshot is sent).
func commit_staged_records(peer_id: int) -> void:
	if _staged_records.has(peer_id):
		records_sent[peer_id] = _staged_records[peer_id]
		_staged_records.erase(peer_id)

## Forget what a peer holds (a leave, or a resend from scratch).
func forget_records(peer_id: int) -> void:
	records_sent.erase(peer_id)
	_staged_records.erase(peer_id)

## Phase 109 — the generation records of the chunks in the peer's streamed window plus its first ring.
## The scope is named (`gen_scope`) so the client knows which part of its table the packet speaks for.
## Re-scopes are rate-limited by `_on_remote_player_state`, which defers the whole crossing rather than
## sending it without records.
##
## Phase 163 — a re-scope (`delta`) carries only the records this peer was not sent at its last scope, or
## that changed since: the client keeps every record inside the new scope, so resending them was the bulk
## of `snapshot_chunk` bytes on every AOI crossing. `records_sent` mirrors what the client
## holds (key -> record hash, pruned to the scope like the client's table); a join starts it afresh.
func add_generation_records(snapshot: Dictionary, peer_id: int, aoi_center: Vector3, delta: bool = false) -> void:
	if root._chunk_manager == null:
		return
	var now := Time.get_ticks_msec()
	var center: Vector2i = root._chunk_manager.world_to_chunk(Vector2(aoi_center.x, aoi_center.z))
	var radius: int = root._chunk_manager.stream_radius() + ChunkManager.FIRST_RING_RADIUS
	var found := ChunkRecordSync.records_in_window(center, radius)
	if bool(found["truncated"]):
		Diag.warn("GameRoot: generation records for peer %d truncated at the %d-record packet cap" % [peer_id, ChunkRecordSync.PACKET_CAP])
	snapshot["gen_scope"] = [center.x, center.y, radius]   # always named: a client prunes to it
	root._peer_records_msec[peer_id] = now   # the window was served, records or not: the re-scope interval counts from here
	var held: Dictionary = records_sent.get(peer_id, {}) if delta else {}
	var records: Dictionary = found["records"]
	var sent := {}
	var out := {}
	for key in records:
		var h := hash(records[key])
		sent[key] = h
		if held.get(key) != h:
			out[key] = records[key]
	_staged_records[peer_id] = sent   # committed by `send_snapshot` once it goes out whole
	if out.is_empty():
		return   # no records to attach
	snapshot["gen_records"] = out

## Phase 38 — the replicated social/economy state, keyed by the names the wire uses
## (`NetworkingSlice.IDENTIFIED_STATE_KEYS`).
##
## One mapping, so the snapshot needs no literals of its own: a fourth social slice is
## added HERE and its key added to that constant, and both the redaction the snapshot
## does and the identity walk the receiving client does pick it up. The three keys are
## still named in exactly one place each — this table says where the data lives, the
## constant says which blobs carry identities.
## Phase 390 — the trades are only those the joining peer is a party to.
func _social_state(peer_id: int) -> Dictionary:
	return {
		"market":     root._market.get_market_data(),
		"governance": root._proposal.get_governance_data(),
		"trade":      root._networking._m3.trades_of(root._trade.get_trade_data(), root._networking.get_player_id(peer_id)),
	}

## Phase 29 — the creature subset of the snapshot, filtered to the joining
## peer's AOI so a client seeds only the population it can actually see.
func _scoped_creatures(aoi_center: Vector3) -> Array:
	var out: Array = []
	for c in root._creature.get_snapshot_creatures():
		if not c.has("position"):
			continue   # a held death with no position (Phase 195): nothing for a client to place
		var pos := WorldPos.from_wire(c.get("position", []))
		if NetworkingSlice.within_aoi(aoi_center, pos):
			out.append(c)
	return out

## Client: put the body where the snapshot's `player` record says (exactly, via a rebase, when the
## position is a `{chunk, local}` record) and restore its HP. Anything but a dictionary is ignored.
func place_from_snapshot(own: Variant) -> void:
	if own is Dictionary:
		var arr = own.get("position", [])
		if WorldPos.is_wire(arr):
			if arr is Dictionary and root._rebase != null:
				# Exact placement: rebase to the target chunk, then land on its small local offset.
				var l: Array = arr["local"]
				var exact := WorldPos.normalized({"chunk": WorldPos.wire_chunk(arr),
					"local": Vector3(float(l[0]), float(l[1]), float(l[2]))})
				exact = PlayerRegistry.canonical_world_pos(exact)   # Phase 122 — a row past the pole folds first
				root._rebase.rebase_to(exact["chunk"])
				root._player.place_at_world_pos(exact)
			else:
				root._player.spawn_at(WorldPos.from_wire(arr))
			if not root._client_respawn_point_set:
				# Only the first snapshot carries the placement; later AOI re-scoped snapshots
				# carry wherever the player has since walked, which is not a spawn point.
				root._player.set_respawn_world_pos(client_respawn_point(own, root._player.get_world_pos()))
				root._client_respawn_point_set = true
		elif (arr is Array and not (arr as Array).is_empty()) or arr is Dictionary:
			# Phase 122 — a position that is not a valid wire position (forged, corrupt or from a newer
			# build) spawns the body at the spawn point instead of leaving it wherever it booted.
			Diag.warn("GameRoot: snapshot position refused; spawning at the spawn point")
			if root._rebase != null:
				root._rebase.rebase_to(Vector2i.ZERO)
			root._player.place_at_world_pos(WorldPos.from_world(WorldShape.SPAWN_CENTER.x, root._terrain.get_height_at(WorldShape.SPAWN_CENTER) + 1.0, WorldShape.SPAWN_CENTER.y))
		var hp := float(own.get("hp", -1.0))
		if hp >= 0.0:
			root._player.set_hp(hp)

## Phase 302 — the snapshot held while this client fetches the host's bake, and the bake file's plan.
var _held_snapshot: Dictionary = {}
var _held_plan: Dictionary = {}
## Bumped at the top of every `on_world_snapshot_received` call; a held snapshot remembers the serial it was held at,
## so an older waiter that resumes after a newer snapshot arrived drops itself instead of overwriting the world.
var _snapshot_serial := 0
var _held_serial := 0
## #844: the bake hash the held snapshot fetches. A fetch callback for another hash (an older snapshot's fetch that ends
## after a newer snapshot replaced the held one) must not apply the newer snapshot on the older bake.
var _held_hash := ""

## Phase 302 — true when the host's bake is one this client does not hold (so the world must not start on its own
## bake, which would then be swapped under the chunk workers).
static func needs_bake_fetch(host_bakes: bool, host_hash: String, local_hash: String) -> bool:
	return host_bakes and host_hash != "" and local_hash != host_hash

## Hold `data` and fetch the host's bake first; false (nothing held, the join goes on as before) when this client
## already has the host's bake, the host has none, or there is nothing to ask through.
func _hold_for_bake_fetch(data: Dictionary) -> bool:
	if root._networking == null or root._terrain == null:
		return false
	var plan: Dictionary = root._terrain.plan_for_world(int(data["seed"]), bool(data.get("planetBakeMacro", false)), TerrainSlice.sanitize_world_version(data.get("worldgenVersion", null)))
	var host_hash := str(data.get("planetBakeHash", ""))
	if plan.is_empty() or not needs_bake_fetch(bool(data.get("planetBake", false)), host_hash, root._terrain.local_bake_hash(plan)):
		return false
	_held_snapshot = data
	_held_plan = plan
	_held_serial = _snapshot_serial
	_held_hash = host_hash
	root._networking._m3.bake.start_fetch(host_hash, int(plan.w), int(plan.h))
	return true

## Phase 302 — the fetch ended: a verified bake is saved where `set_world_seed` reads it, a failed one is logged and
## this client bakes from the seed instead; either way the held snapshot then starts the world (the only place the
## bake is chosen, before any chunk is streamed).
func _on_planet_bake_fetched(ok: bool, bytes: PackedByteArray, expected_hash: String) -> void:
	if not root._is_client or _held_snapshot.is_empty():
		return
	if expected_hash != _held_hash:
		return   # #844: another snapshot's fetch; the held one waits for its own
	var data := _held_snapshot
	var plan := _held_plan
	var superseded := _held_serial != _snapshot_serial
	_held_snapshot = {}
	_held_plan = {}
	_held_hash = ""
	if ok and root._terrain != null and root._terrain.store_fetched_bake(plan, bytes, expected_hash):
		print("[World] planet bake %s (host's copy)" % expected_hash.substr(0, 12))
	else:
		Diag.warn("Snapshot: the host's planet bake could not be fetched or did not verify; baking from the seed")
	# The bake wait may outlast the connection or the terrain: re-check both before the held snapshot is used.
	if not root._is_client or root._terrain == null or root._networking == null:
		return
	# A newer snapshot arrived during the wait and was applied: this older one must not overwrite it.
	if superseded:
		return
	on_world_snapshot_received(data, true)

## Phase 362 — the snapshot's research state is applied as it ARRIVES, before any bake wait, and dropped from the
## data that may be held: its seconds left count from now, and a completion the host pushes during the wait must not
## be overwritten by this older state.
func _adopt_snapshot_technology(data: Dictionary) -> Dictionary:
	if not (data.get("technology", null) is Dictionary):
		return data
	# A client has no registry identity: its own tree is the only one it holds,
	# which is the "" bucket resolve_player() falls back to.
	root._technology.apply_statuses(data["technology"], root._registry.local_player_id)
	var rest := data.duplicate()
	rest.erase("technology")
	return rest

## #976 — the join snapshot that waits for a planet bake (held for a fetch, or for the worker), {} when none does. The host
## goes on sending this player's own state during the wait, and the snapshot is older than all of it.
var _waiting: Dictionary = {}
var _hp_before_hit := -1.0

## A newer value of own-record keys arrived: the waiting snapshot takes them, so applying it later puts nothing back. Only
## keys it carries, which have one shape in both packets.
func note_own_state(data: Dictionary) -> void:
	if not root._is_client:
		return
	for key: String in OWN_RECORD_KEYS:
		if _waiting.has(key) and data.has(key):
			_waiting[key] = data[key]

## The keys of `snapshot_own_record` that are also pushed alone. `technology` is not one: it never waits
## (`_adopt_snapshot_technology`). `player` holds the health, which hits change (`_on_player_damaged`).
const OWN_RECORD_KEYS := ["inventory", "inventory_durability", "dig_credit", "flags", "companions", "professions",
	"attributes", "attribute_growth", "waystones", "equipment", "creation", "creation_refusal", "bed"]

func _on_inventory_synced(owner_id: String, contents: Dictionary, durabilities: Dictionary) -> void:
	if owner_id == "" or owner_id == "player":
		note_own_state({ "inventory": contents, "inventory_durability": durabilities })

## The host's number after a hit on this player's body (`player_hp_synced` carries the one before it).
func _on_player_damaged(damage: float, _attacker_id: String, target_id: String) -> void:
	if root._is_client and target_id == "player" and _hp_before_hit >= 0.0 and _waiting.get("player") is Dictionary:
		_waiting["player"]["hp"] = maxf(0.0, _hp_before_hit - damage)
	_hp_before_hit = -1.0

## Client-side: apply the host's world snapshot and begin rendering.
func on_world_snapshot_received(data: Dictionary, bake_settled: bool = false) -> void:
	_snapshot_serial += 1
	if not root._is_client:
		return
	data = _adopt_snapshot_technology(data)
	if data.has("seed"):
		TerrainSlice.adopt_record_circumference(data)   # Phase 238: before any chunk is streamed
		data = data.duplicate()   # its own-record keys may change while it waits; the packet stays as it was
		if data.get("player") is Dictionary:
			data["player"] = (data["player"] as Dictionary).duplicate()
		_waiting = data
		# Phase 302 — a host bake this client lacks is fetched BEFORE the world starts (the snapshot waits, up to the
		# fetch's stall limit); a client that has it, or a host without one, joins as before.
		if not bake_settled and _hold_for_bake_fetch(data):
			return
		# Phase 41 — adopt the host's world seed BEFORE anything is streamed (a
		# chunk built from this machine's own random seed would be a different
		# world, and every voxel edit the host sends would land elsewhere).
		# Phase 245: a host without a bake draws its rivers from the local trace, so this client skips the bake.
		var host_hash := str(data.get("planetBakeHash", ""))
		# Phase 302: a host that sends no macro flag (worldgen 14) keeps the noise macro height under its baked rivers.
		root._terrain.set_world_seed(int(data["seed"]), bool(data.get("planetBake", false)), bool(data.get("planetBakeMacro", false)), TerrainSlice.sanitize_world_version(data.get("worldgenVersion", null)), true)
		_snapshot_serial += 1
		var serial := _snapshot_serial
		while root._terrain != null and root._terrain.bake_pending:   # Phase 319 (#761): the bake runs on a worker; nothing is built from this seed until it lands
			await root._terrain.bake_adopted
		# The bake wait may outlast the connection or the terrain (as in `_on_planet_bake_fetched`).
		if not root._is_client or root._terrain == null or root._networking == null:
			return
		if serial != _snapshot_serial:
			return   # a newer snapshot arrived while this one waited; it applies the whole state, this stale call must not run over it
		if host_hash != "" and root._terrain.planet_bake_hash() != host_hash:
			Diag.warn("Snapshot: this client's planet bake (%s) differs from the host's (%s): rivers may differ" % [
				root._terrain.planet_bake_hash().substr(0, 12), host_hash.substr(0, 12)])
		_waiting = {}

	if data.has("clock"):
		root._clock.from_data(data["clock"])
	if data.has("weather"):
		root._weather.apply_view(data["weather"])
	# Phase 109 — the host's generation records, BEFORE `_chunk_manager.start()` below builds from them;
	# a malformed one is dropped, anything past the packet cap is refused.
	if data.has("gen_records") or data.has("gen_scope"):
		var rev_before := ChunkRecords.content_revision()
		# Phase 114 — the table is pruned to the host's scope first, so it never outgrows one window.
		var pruned: Array = []
		if data.has("gen_scope"):
			ChunkRecordSync.prune_to_scope(data["gen_scope"], pruned)
			root._tree.set_clear_scope(data["gen_scope"])   # Phase 126 — the clear range is the scope's radius
		var gen_result := ChunkRecordSync.apply(data.get("gen_records", {}))
		if ChunkRecords.content_revision() != rev_before:
			root._tree.resync_recorded_chunks()   # Phase 110 — a record may carry a budget or cleared trees
		# A record that arrives after its chunk was built, or while it builds (a re-scope), changes the ground: rebuild it.
		# A pruned record means its loaded chunk now draws from the generator: rebuild that too.
		if root._chunk_manager != null:
			root._chunk_manager._m1.on_records_synced(gen_result["changed"], pruned)
		if int(gen_result["dropped"]) > 0 or int(gen_result["refused"]) > 0:
			Diag.warn("GameRoot: generation records: %d applied, %d dropped, %d refused" % [
				int(gen_result["applied"]), int(gen_result["dropped"]), int(gen_result["refused"])])
	if data.has("edits") and data["edits"] is Dictionary:
		var scope: Variant = data.get("edits_aoi", null)
		if scope is Array and scope.size() >= 3:
			root._voxel.apply_scoped_chunk_manifest(data["edits"],
				Vector3(float(scope[0]), 0.0, float(scope[1])), float(scope[2]))
		else:
			root._voxel.apply_chunk_manifest(data["edits"])
	# Phase 33 — stations and the client's OWN record (position / HP /
	# technologies). Stations are world data, so a client mirrors the host's set.
	if data.has("stations") and data["stations"] is Array:
		root._station.apply_station_data(data["stations"])
	if data.has("looseGen"):
		root._loose.load_gens(data["looseGen"])   # Phase 318, before the taken list
	if data.has("loose"):
		root._loose.apply_taken(data["loose"])   # Phase 261
	if data.has("flags") or data.has("companions"):
		# Phase 35 — the peer's own taming record, same "" bucket rule as above.
		root._taming.apply_record({
			"flags":      data.get("flags", {}),
			"companions": data.get("companions", []),
		}, root._registry.local_player_id)
	if data.has("professions"):
		root._professions.apply_record({ "professions": data["professions"] }, root._registry.local_player_id)
	if data.get("attributes", null) is Dictionary:
		root._peer_wiring.apply_own_attributes(data["attributes"])
	if data.get("attribute_growth", null) is Dictionary and root._player != null:
		root._player.set_attribute_growth(data["attribute_growth"])
	root._waystone_wiring.apply_own_view(data)
	root._bed_wiring.apply_own_view(data)
	if data.has("equipment") and data["equipment"] is Dictionary:
		# A client builds no avatar at boot, so the first snapshot creates it; without
		# one there is nothing to wear the set, to show in the Character window, or to
		# forward equipment intents from.
		if root._character.get_player_character() == "":
			# Phase 181 — a created character starts in its look; anyone else in the default traveller.
			# Phase 293 — through the same builder as every remote player.
			var client_char: String = root._character.build_player_body(root._creation_wiring.boot_look(data.get("creation", {})), root._player.get_position())
			root._character.set_player_character(client_char)
		root._character_wiring.apply_local_equipment(data["equipment"])
	place_from_snapshot(data.get("player", {}))
	root._creation_wiring.apply_own(data)
	if data.has("creatures") and data["creatures"] is Array:
		root._creature.apply_snapshot_creatures(data["creatures"])
	if data.get("dig_credit", null) is Dictionary:
		root._voxel._edit._dig.set_client_credit(data["dig_credit"])
	if data.has("inventory") and data["inventory"] is Dictionary:
		root._inventory.replace_contents(data["inventory"], data.get("inventory_durability", {}))
	if data.has("market") and data["market"] is Dictionary:
		root._market.apply_market_data(data["market"])
	if data.has("governance") and data["governance"] is Dictionary:
		root._proposal.apply_governance_data(data["governance"])
	if data.has("trade") and data["trade"] is Dictionary:
		root._trade.apply_trade_data(data["trade"])
	if data.has("players") and data["players"] is Dictionary:
		for pid in data["players"]:
			var pos = data["players"][pid]
			if WorldPos.is_wire(pos):
				GameBus.remote_player_state.emit(int(pid), WorldPos.from_wire(pos))
	# Phase 41 — the client streams its OWN chunks now, from the seed above and
	# around the position the snapshot just restored, because the snapshot no
	# longer carries heightmaps to build them from. TREES need no placement payload
	# for it: `TreeSlice.spawn_for_chunk` derives every tree from the chunk
	# coordinate on either side, and only a tree's chopped/standing STATE is
	# replicated. CREATURES are the host's to place — the snapshot still carries
	# them (`apply_snapshot_creatures`, above), because `CreatureSlice.spawn_for_chunk`
	# refuses to run on a non-authoritative slice.
	root._chunk_manager.start()
	# Phase 42 review — the CLIENT arms the same first-ring gate the host does, instead of
	# placing the body from the snapshot into a world whose ground is still being built on
	# a worker. The body is spawned from the snapshot ABOVE (so `player_chunk()` names the
	# ground it will stand on and the streaming window centres on it), and it is held still
	# by the loading screen's freeze until the ring is built (see `PlayerSlice`).
	root._chunk_manager.build_first_ring(root._chunk_manager.player_chunk())
	root._chunk_manager.refresh()
	root._snapshot_pending = false
	# Phase 42 review pass 11 — a re-scope snapshot (the join is already released, or its
	# wait is still running) keeps the ring's head start above but never (re)starts the
	# wait: that popped the loading screen mid-game and reset a running wait's timeout.
	if root._client_boot_done or root._pending_client_boot:
		return
	if root._chunk_manager.is_first_ring_ready():
		root._finish_client_boot()
		return
	root._loading_screen.begin()
	root._client_boot_wait_elapsed = 0.0
	root._pending_client_boot = true

# ---------------------------------------------------------------------------
# Phase 33 — authoritative persistence lifecycle
# ---------------------------------------------------------------------------

## Phase 66 — the respawn point of a client from its handshake `player` block, as an exact
## `{chunk, local}`: the host's recorded spawn when it sent a valid one, else where the body stands.
static func client_respawn_point(own: Dictionary, standing: Dictionary) -> Dictionary:
	var sp: Variant = own.get("spawn", null)
	if sp is Dictionary and WorldPos.is_wire(sp):
		return PlayerRegistry.canonical_world_pos(WorldPos.pos_from_wire(sp))
	if sp is Array and WorldPos.is_wire(sp):
		# A legacy `[x, y, z]` spawn: no exact chunk to keep.
		var v: Vector3 = WorldPos.from_wire(sp, Vector3.ZERO)
		return PlayerRegistry.canonical_world_pos(WorldPos.from_world(v.x, v.y, v.z))
	return standing
