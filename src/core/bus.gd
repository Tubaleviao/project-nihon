extends Node
## Central event bus — add to Project → Autoload as "GameBus".
##
## Each slice registers itself on _ready() and communicates exclusively
## through these signals. Slices never hold direct references to each other,
## so any slice can be replaced or hot-swapped without touching the others.
##
## The signals are emitted by the slices, never by this script, so the
## "declared but never used" check would flag every one of them.
@warning_ignore_start("unused_signal")

# ---------------------------------------------------------------------------
# Terrain
# ---------------------------------------------------------------------------

## Emitted by TerrainSlice when a chunk finishes generating.
## chunk_pos : Vector2i  — grid coordinates of the chunk
## heightmap  : Array    — flat Array[float] of length chunk_size²
signal chunk_ready(chunk_pos: Vector2i, heightmap: Array)

## Emitted by ChunkManager when a chunk enters the loaded set (Phase 17).
## chunk_pos : Vector2i  — grid coordinates of the chunk
signal chunk_loaded(chunk_pos: Vector2i)

## Phase 305 — a ground surface was attached (a chunk built or rebuilt, a level of detail changed): what stands
## on it re-reads the drawn height. `surface` is the `ChunkSurface` node.
signal ground_drawn(surface: Node)

## Emitted by ChunkManager when a chunk leaves the loaded set (Phase 17).
## chunk_pos : Vector2i  — grid coordinates of the chunk
signal chunk_unloaded(chunk_pos: Vector2i)

# ---------------------------------------------------------------------------
# Battle
# ---------------------------------------------------------------------------

## Emitted by BattleSlice to broadcast the outcome of one combat round.
## result : Dictionary  — { attacker, defender, damage, outcome }
signal combat_round_resolved(result: Dictionary)

## Phase 156 — emitted by BattleSlice once per resolved swing, a miss included, so every hit of a round
## animates (`combat_round_resolved` carries one result per round). The ids are the round's own:
## "player", a player id, a creature instance id or a creature type.
## outcome : String — "hit", "critical", "miss" or "kill"
signal combat_hit_resolved(attacker_id: String, defender_id: String, outcome: String, damage: float)

## Phase 281 — a body started (`kind` is a work kind) or stopped (`""`) working; `peer` is 1 for the host's own body.
## The host emits it for every body (and sends it to peers in range); a client emits it from the host's packet.
signal work_anim_changed(peer: int, kind: String)
## Phase 281 — a work strike landed (the clip's impact marker): the moment the tick's chips, sound and bar step.
signal work_strike(peer: int, kind: String)
## Phase 156 — client side: the host's `combat_hit_resolved`, delivered over the wire with its ids turned
## into wire keys ("p:<peer id>" for a player, "c:<id>" for a creature). Animation only.
## outcome : String — as `combat_hit_resolved`, plus "swing" (Phase 287: a player's swing started, no hit yet) and
## "stagger" (a non-lethal "hit" or "critical" that staggers the target; the critical flag is not carried).
## A "swing" is preceded by `combat_swing_clip_synced` when the host named its combo clip (#726).
signal combat_hit_synced(attacker_key: String, defender_key: String, outcome: String)
## Phase 312 — client side: sent just before `combat_hit_synced` with the host's numbers: the damage dealt and the
## defender creature's HP share (0..1) after the hit; -1.0 for either when the host did not send it (a miss has 0
## damage; a player defender has no share).
signal combat_hit_detail_synced(attacker_key: String, defender_key: String, outcome: String, damage: float, hp_share: float)
## #726 — client side: the attack clip (a rig-contract clip name) of the swing the host just announced for
## `attacker_key`, sent just before its "swing" `combat_hit_synced`, so every viewer plays the host's combo step.
signal combat_swing_clip_synced(attacker_key: String, clip: String)

## Request a combat round (any system can fire this).
## attacker_id : String — entity key from GameData.CREATURES or "player"
## defender_id : String — entity key from GameData.CREATURES or "player"
signal combat_round_requested(attacker_id: String, defender_id: String)

## A player's melee swing at a creature, client → host. On a client BattleSlice emits it (with player_id "")
## in place of resolving the round, and NetworkingSlice forwards it; on the host NetworkingSlice re-emits it
## with the identity bound to the sending connection, and CombatWiring checks it (target alive and untamed,
## within reach of the host's own record of the sender, swing rate) before requesting the round.
## instance_id : String — CreatureSlice instance id
## player_id   : String — the attacker; "" on the client's outbound emit
signal attack_intent(instance_id: String, player_id: String)

## Phase 229 — a combat ability at a creature, client → host, the same route as `attack_intent`: a client emits it
## with player_id "" and NetworkingSlice forwards it; the host re-emits it with the connection's player id and
## CombatWiring checks the ability's skill tier and the equipped weapon's tier (`GearTiers.check_ability`) before
## it runs the swing checks. A refused ability deals no damage and the actor is told why (`system_message`).
## ability     : String — a GearTiers ability key (`executePowerStrike`)
## instance_id : String — CreatureSlice instance id
## player_id   : String — the user; "" on the client's outbound emit
signal ability_intent(ability: String, instance_id: String, player_id: String)

## Phase 229 — host: how an ability intent went. result: { ability, instance_id, success, reason, player_id };
## `reason` is a refusal code (`combat.refuse.weapon_tier:<tier>`, `combat.refuse.skill_tier:<skill>:<tier>`,
## `unknown_ability`, or `rejected` when the swing checks refused it).
signal ability_resolved(result: Dictionary)

# ---------------------------------------------------------------------------
# Networking
# ---------------------------------------------------------------------------

## Emitted by NetworkingSlice when a remote peer connects.
signal peer_connected(peer_id: int)
## Phase 297 — client: the host speaks a protocol this client does not (`reason_key` is a `menu.join.*` key).
## #706 — `args` are the key's params: the host's build version, then this client's.
signal join_refused(reason_key: String, args: Array)

## Emitted by NetworkingSlice when a remote peer disconnects.
signal peer_disconnected(peer_id: int)

## Emitted by NetworkingSlice when a packet arrives from a peer.
## peer_id : int   — source peer
## payload : Dictionary — deserialized message
signal packet_received(peer_id: int, payload: Dictionary)

## Request to send a packet to a peer (any system can fire this).
signal packet_send_requested(peer_id: int, payload: Dictionary)

## Authoritative world sync (Phase 18) — host validates and broadcasts world
## state; clients apply it locally instead of simulating.
## ---------------------------------------------------------------------------

## Emitted by the host when a client connects and needs the initial world state.
## peer_id : int — the peer to send the snapshot to.
signal world_snapshot_requested(peer_id: int)

## Emitted on a client when the host's initial world snapshot arrives.
## data : Dictionary — { chunks, edits, creatures, players }
signal world_snapshot_received(data: Dictionary)

## Phase 54 — the host's world clock sample, broadcast every WorldClock.TICK_SECONDS.
## host_days : float — the host's time_days when it sent the tick.
signal world_clock_received(host_days: float)

## Phase 302 — a client's fetch of the host's planet bake ended: `ok` with the verified bytes (hash = what it expected),
## or not ok (refused offer, bad piece, hash mismatch, silent host) and the caller bakes from the seed instead.
signal planet_bake_fetched(ok: bool, bytes: PackedByteArray, expected_hash: String)

## Client → host: a player wants to mine/place a block. The host re-runs the
## edit authoritatively and broadcasts the result via block_changed.
## action : String — "mine" or "place"
## Phase 263 — `seq` is the client's prediction number (`EditPrediction`), 0 when it predicted nothing; the host
## echoes it back in its answer and never trusts it for anything else.
signal block_edit_intent(action: String, position: Vector3, normal: Vector3, material: String, exact: Dictionary, seq: int)

## Phase 263 — host → the editing client: its predicted edit `seq` was applied (just before the `block_changed`
## that carries it) or refused. PR #648 review: an applied one carries the span the host resolved
## (`{ tile: Vector2i, bottom, top }`, `{}` when the host sent none), which the client compares with its own.
## Phase 325: a refused one carries `{ reason }` there (`EditPrediction.ROLLBACK_REASONS`).
signal block_edit_acked(seq: int, accepted: bool, span: Dictionary)

## Phase 303 — a newcomer spawned at `centre` (world XZ): the host lays the fabric minimum of boulders round it.
signal newcomer_boulders_requested(centre: Vector2, player_id: String)

## PR #648 review — host: the span a mine or placement just changed (emitted just before its `block_changed`), so
## the answer to a client's prediction can carry it.
signal block_edit_span(tile: Vector2i, bottom: float, top: float)

## Phase 263 — client: a predicted edit was rolled back (`reason`: "refused" by the host, or "timeout"; Phase 325:
## "changed" / "claimed" when the host's completion check found the target or the land changed during the hold).
signal block_edit_rolled_back(action: String, reason: String)

## Host → clients: authoritative result of a block edit, applied via
## VoxelSlice.apply_block_change().
## Phase 137 — action "settle": a granular span fell onto its support. position = (tile centre x, old
## bottom, tile centre z), normal = (old top, new bottom, 0), material = the span's material.
## Phase 212 — action "fill": a settlement structure's blocks in one column. position = (tile centre x, span
## bottom, tile centre z), normal = (1, span height, 0), material = the block material.
signal block_changed(action: String, position: Vector3, normal: Vector3, material: String)

## Host only (Phase 126): the tile `VoxelSlice._resolve_edit_tile` resolved for an edit that just applied
## (from the exact `{chunk, local}` record when the caller had one) and the edit's height, emitted just
## before `block_changed`. Consumers that clear things round an edit (TreeSlice) use this tile instead of
## re-deriving it from the float position and normal.
signal block_edit_resolved(tile: Vector2i, edit_y: float)

## #913 review — host: the span [`bottom`, `top`] of tile `tile` an edit just changed (a mine, a placement, a dig or
## shaping op, a road, a structure block worn away, a fill run, and both the old and the new span of a settle fall).
## Timed work drops what was kept on a block whose span it overlaps (`WorkSession.forget_tile`).
signal block_span_edited(tile: Vector2i, bottom: float, top: float)

## Phase 338 — host: every tile one brush op (a dig, a flatten, a smooth) changed, as [tile, bottom, top] rows.
## `block_span_edited` names only the op's centre tile; what lies on the ground beside it listens here (FarmingWiring).
signal ground_tiles_edited(rows: Array)

## Host → clients: authoritative creature state delta (position + state enum).
signal creature_state_changed(instance_id: String, creature_id: String, state: String, position: Dictionary)

## Remote player position update for ghost interpolation (host → clients).
signal remote_player_state(peer_id: int, position: Vector3)

## Host → clients: authoritative inventory contents (replace local state), plus
## the per-instance durability map (item_id -> Array) so worn tools don't come
## back pristine after a sync.
##
## Phase 37 — an inventory belongs to ONE player, so the sync NAMES that owner and
## every InventorySlice decides whether it is the addressee (see
## InventorySlice.owner_id). Without it the signal was global: one process can hold
## several inventories at once (the local player's, one per connected peer created
## by the registry, the demo merchant's), and every one of them replaced its
## contents with whatever was synced — a peer's sync clobbered the host's own pack
## and the merchant's stock.
##
## owner_id : String — the player whose inventory this is. "" and the literal
##                     "player" both mean THIS machine's own player (the Phase 34
##                     `resolve_player` convention); any other value is a player id.
signal inventory_synced(owner_id: String, contents: Dictionary, durabilities: Dictionary)

# ---------------------------------------------------------------------------
# Persistence
# ---------------------------------------------------------------------------

## Emitted by PersistenceSlice when a save completes successfully.
signal save_completed(slot: int)

## Emitted by PersistenceSlice when a load completes successfully.
## data : Dictionary — the loaded world state
signal load_completed(slot: int, data: Dictionary)

## Emitted by PersistenceSlice when a load fails (file missing, unreadable, or corrupt).
signal load_failed(slot: int, reason: String)

## Request a save/load (any system can fire these).
signal save_requested(slot: int, data: Dictionary)
signal load_requested(slot: int)

# ---------------------------------------------------------------------------
# Player identity + authoritative records (Phase 33)
# ---------------------------------------------------------------------------

## Client → host: a player joins. Phase 228 — the account is the one bound to the key the connection proved
## (`RegistryAccounts.bind_key`); the network always emits an empty claim. A claim is read only for a peer with no
## key, which only an in-process caller (a test) can be, and only for an account no key is bound to.
## peer_id    : int    — the connection joining (transport only)
## claimed_id : String — "" from the network; an in-process caller's account claim
signal player_join_intent(peer_id: int, claimed_id: String)

## Phase 53 — a NEW player was placed in the world. `source` is "search" (habitable land away from
## colonized regions), "friend" (near the friend whose code they gave) or "friend_unknown" (the
## code matched nobody, so the normal search ran); `message` is shown to the player ("" = none).
signal spawn_placed(player_id: String, position: Vector3, source: String, message: String)
## Phase 53 — client side: the host's note about where we were placed.
signal spawn_notice(message: String)

## Phase 71 — host: the loaded world record was written by a different world generator than
## the one running, so its saved edits sit over a layout they were not made against.
signal worldgen_version_mismatch(recorded: int, running: int)
## Phase 106 — the world record's fabric-parameter fingerprint is not the running one.
signal worldgen_fingerprint_mismatch(saved: int, current: int)

## Host → client: the server-issued player_id for this connection. The client
## caches it so a reconnect can claim the same record.
signal player_identity_assigned(player_id: String)

## Host-side: an identity was bound to a connection (first join or reconnect).
## peer_id     : int    — the connection the id was bound to (transport only)
## player_id   : String — the server-issued id
## reconnected : bool   — true when the connection claimed an existing record
signal player_joined(peer_id: int, player_id: String, reconnected: bool)

## Host-side: a connection dropped and its record was written. The record is
## retained, so the player_id is still valid for a later reconnect.
signal player_left(player_id: String)

## Emitted by PersistenceSlice when the authoritative world record is written.
signal world_saved()

## Emitted by PersistenceSlice when a world save fails.
signal world_save_failed(reason: String)

## Emitted by PersistenceSlice when one player record is written.
signal player_saved(player_id: String)

## Host → one client (Phase 34): the peer's OWN record slice, re-sent when the host
## changed something inside it on that peer's behalf — its inventory after a
## remote repair/craft, or its technology statuses after a remote research. Scope is
## the peer alone: an inventory is private, so this cannot ride a broadcast the way
## an AOI-scoped world delta can. `data` mirrors the like-named keys of the join
## snapshot: { inventory, inventory_durability, technology }.
signal own_state_synced(data: Dictionary)

## Phase 124 — a player's research-point balance changed (earned from a craft or a
## gather, or spent by begin_research). Emitted by TechnologySlice on the host; a
## client emits it locally when the host's own-state snapshot lands, so the technology
## window refreshes. game_root pushes it to the owning peer only.
signal research_points_synced(player_id: String, points: int)

## Phase 178 — a player's attributes changed (growth from skill XP). `attributes` is the complete
## { attribute: int } table. Host → the owner's peer alone, never broadcast; on a client it arrives with the local
## bucket id "" and replaces the client's displayed copy. Peers get nothing: no remote avatar draws an attribute.
signal attributes_synced(player_id: String, attributes: Dictionary)

## Phase 125 — a waystone travel intent: `player_id` asks to travel from waystone station `from_id` to
## `to_id`. A client emits it with an empty player_id ("me"); networking forwards it and the host
## re-emits it with the identity bound to that connection. "" on the host means the local player.
signal waystone_travel_intent(from_id: String, to_id: String, player_id: String)

## Phase 125 — the host resolved a travel intent for `player_id`. `reason` is "" on success, else a
## short refusal code (see WaystoneSlice.REASONS). Delivered to the owner alone.
signal waystone_travel_resolved(player_id: String, ok: bool, reason: String)

## Phase 125 — the waystones `player_id` is attuned to changed (a sorted array of station ids). The
## host pushes it to the owner's peer alone; a client emits it locally when it lands.
signal waystones_synced(player_id: String, station_ids: Array)

## Phase 185 — a peer asks to place its bed `offset` metres from its body (the host binds `player_id`).
signal bed_place_intent(offset: Vector3, player_id: String)
## Phase 185 — the host decided a bed placement or lost a bed: `key` is a catalog key (`bed.placed`, `bed.lost`,
## `bed.refuse_*`), rendered in the owner's locale.
signal bed_resolved(player_id: String, ok: bool, key: String)
## Phase 185 — `player_id`'s bed changed: its exact `{chunk, local}`, or `{}` when it is gone. Owner-only.
signal bed_synced(player_id: String, bed: Dictionary)
## Phase 185 — a placed station was removed (not a world reload).
signal station_removed(station_id: String)

## Phase 186 — something the first-steps tutorial may count (kind from the fabric's trigger kinds, params as in
## `TutorialRules.event_completes`). A local notification; it is never sent to the host.
signal tutorial_event(kind: String, params: Dictionary)
## Phase 186 — the tutorial's state changed (a step done or dismissed, the toggle, a restart): the card redraws.
signal tutorial_changed()

## Phase 140 — a settlement intent: `action` is one of SettlementSlice.ACTIONS (found, invite, join, role,
## leave, deposit, withdraw, uninvite; Phase 198 project_start, project_give; Phase 207 removed project_work) and `args` its
## parameters (the wire keeps 16 characters of an action). A client forwards it; the host binds the identity.
signal settlement_intent(action: String, args: Dictionary, player_id: String)

## Phase 140 — the host resolved a settlement intent. `reason` is "" on success, else a refusal code (see
## SettlementSlice.REASONS). Delivered to the actor alone.
signal settlement_resolved(player_id: String, action: String, ok: bool, reason: String)

## Phase 208 — a chest or door intent: `action` is one of use, close, mode, put, take, pick, cancel, hit, place
## (ChestSlice.resolve) and `args` its parameters (item, qty, mode; place: the offset ox, oy, oz and the station
## type). A client forwards it; the host binds the identity and finds the chest or door from the player's position.
signal chest_intent(action: String, args: Dictionary, player_id: String)

## Phase 208 — the host resolved a chest intent. `reason` is "" on success, else a ChestSlice.REASONS code.
signal chest_resolved(player_id: String, action: String, ok: bool, reason: String)

## Phase 209 — a writing intent: `action` is "write" (make `item_id`, a book or blueprint about something the
## writer knows, at the writing's station for its cost) or "read" (learn what `item_id` in the pack teaches; it
## is kept). A client forwards it; the host binds the identity (WritingSlice.resolve).
signal writing_intent(action: String, item_id: String, player_id: String)

## Phase 209 — the host resolved a writing intent. `reason` is "" on success, else a WritingSlice.REASONS code.
signal writing_resolved(player_id: String, action: String, item_id: String, ok: bool, reason: String)

## Phase 236 — a barber intent: `kind` is "style" (`value` is a hair style id) or "color" (`value` is a palette index).
## A client forwards it; the host binds the identity (BarberSlice.resolve).
signal barber_intent(kind: String, value: Variant, player_id: String)

## Phase 236 — the host resolved a barber intent. `reason` is "" on success, else a BarberRules.REASONS code.
signal barber_resolved(player_id: String, kind: String, value: Variant, ok: bool, reason: String)

## Phase 208 — host: a lock pick began (`seconds` long) / ended. `reason` is "" when the lock opened, else why the
## pick failed ("moved", "cancelled"); `broke` when the failure broke the tool.
signal lock_pick_started(player_id: String, station_id: String, seconds: float)
signal lock_pick_resolved(player_id: String, station_id: String, reason: String, broke: bool)

## Phase 341 — eat or drink one `item_id`. A client forwards it; the host binds the identity and checks the pack, the
## cooldown and the rate (ConsumableSlice). `hotbar_use_requested` is the interact key with nothing else to act on.
signal use_item_intent(item_id: String, player_id: String)
signal hotbar_use_requested()
## Phase 341 — this machine's player ate or drank (`use` "eat" or "drink"); `kind` runs for `seconds` (0 for at once).
signal consumable_used(use: String, kind: String, seconds: float)

## Phase 338 — a farming intent: `action` is "till", "plant" or "harvest", `args` { sx, sz } the spot (a whole cell of
## `Crops.spotMetres`). A client forwards it; the host binds the identity and FarmingSlice checks the rest.
signal farm_intent(action: String, args: Dictionary, player_id: String)
## Phase 338 — host: how it ended (`reason` "" or a FarmingSlice.REASONS code; a till answers when its time is up).
signal farm_resolved(player_id: String, action: String, reason: String)
## Phase 338 — client: the host's change to the spots this player sees (`FarmingSlice.apply_view`).
signal crops_synced(data: Dictionary)

## Phase 322 — a fishing intent: `action` is "cast" (`args` { dx, dz }: the metres from the angler to the water, which
## the host checks against its own record of where they stand, the rod in their hand, the reach and the rate). A client
## forwards it; the host binds the identity (FishingSlice).
signal fish_intent(action: String, args: Dictionary, player_id: String)
## Phase 322 — host: a cast began (`seconds` of wait over `kind` water), and how it ended. `item` is the catch ("" for
## none), `reason` "" on a catch, else a FishingSlice.REASONS code or "moved".
signal fish_cast_started(player_id: String, kind: String, seconds: float)
signal fish_resolved(player_id: String, item: String, qty: int, reason: String)

## Phase 208 — host: the clan `clan_id` disbanded; `heir` is its last member ("" for none). Its chests and doors
## become theirs (`ChestSlice.clan_disbanded`).
signal clan_disbanded(clan_id: String, heir: String)

## Phase 140 — any settlement changed on the host (members, claim, tier, stockpile). The wiring pushes each
## peer its view on the next tick.
signal settlements_changed()

## Phase 198 — a settlement project moved on the host: `what` is "started", "contributed" or "completed";
## `player_id` is the member who did it ("" for completion). Host-local; members see it through their view.
signal settlement_project_changed(settlement_id: String, project: String, what: String, player_id: String)

## Phase 199 — the host recomputed a player's settlement specialty from its own skill and attribute records and it
## changed (`specialty` "" = none). Emitted once per change.
signal specialty_changed(player_id: String, specialty: String)

## Phase 199 — the host recorded a new tier for a player's skill. Feeds the specialty recompute.
signal skill_tier_recorded(player_id: String, skill: String, tier: String)

## Phase 272 — a remote client's own skill XP reached a higher tier than the last sync showed (the host's
## `skill_tier_recorded` never leaves the host); the UI toasts and opens the page.
signal own_skill_tier_gained(skill: String, tier: String)

## Phase 373 — this machine's own player's XP in `skill` rose by `delta` since the last view of it (`SkillPage.take_xp`),
## on the listen host as on a client.
signal own_skill_xp_gained(skill: String, delta: int)

## Phase 204 — a clan intent: `action` is one of ClanSlice.ACTIONS (found, invite, uninvite, join, decline, leave,
## kick, role) and `args` its parameters (name, target, id, role). A client forwards it; the host binds the identity.
signal clan_intent(action: String, args: Dictionary, player_id: String)

## Phase 204 — the host resolved a clan intent. `reason` is "" on success, else a refusal code (see
## ClanSlice.REASONS). Delivered to the actor alone.
signal clan_resolved(player_id: String, action: String, ok: bool, reason: String)

## Phase 205 — a structure intent: "build_as" {mode: "private"|"clan"} (the owner of the structures the player
## starts from now on) or "repair" (the nearest structure they own, paid from their pack). The host binds the
## identity and resolves owner, clan and durability from its own records.
signal structure_intent(action: String, args: Dictionary, player_id: String)

## Phase 205 — the host resolved a structure intent. `reason` is "" on success, else a StructureSlice.REASONS code.
signal structure_resolved(player_id: String, action: String, ok: bool, reason: String)

## Phase 204 — a clan changed on the host (members, roles, invites, a member's skills). The wiring pushes the
## affected players their views on the next tick.
signal clans_changed()

## Phase 210 — host: the score of clan `clan_id` from the structure index (every block its structures hold,
## by durability and rarity) moved. The clan slice sets its tier from it (`ClanSlice.set_score`).
signal clan_score_changed(clan_id: String, score: float)

## Phase 128 — the host's override table changed (`WeatherSlice.to_data()` form). game_root broadcasts
## it to every client; a client never emits it.
signal weather_overrides_synced(overrides: Array)

## Phase 128 — the weather under the local player changed to `state`. Local only, never networked.
signal weather_changed(state: String)

## Phase 129 — the status effects on `target_id` changed. `effects` is `[{ effect, remaining }]`.
## Host → the target's own peer only; on a client it arrives with the local bucket id "player".
signal status_effects_synced(target_id: String, effects: Array)
## Phase 129 — a landed hit pushes `target_id` away from the attacker by `tiles` tiles. Host only.
signal knockback_requested(target_id: String, attacker_id: String, tiles: int)

## Phase 124 — the host resolved a gather (a mined resource) for `player_id` ("" is the
## local player). The host grants the fabric's `gather` research points on it. `slabs` is the ground worked, in slabs
## (Phase 370: not the items banked, since an item of soil is many slabs).
signal resource_gathered(player_id: String, material: String, slabs: int)

## Phase 370 — the whole slabs `owner_id` can still place out of items already broken into, `{ material: slabs }`.
## The host emits it when the dig remainder changes and sends it to the owner's peer alone, which re-emits it as "".
signal dig_credit_synced(owner_id: String, slabs: Dictionary)

# ---------------------------------------------------------------------------
# Battle — death signals
# ---------------------------------------------------------------------------

## Emitted by BattleSlice when a combatant's HP reaches zero.
## entity_id   : String   — creature key or "player"
## position    : Vector3  — world position of the death
## killer_id   : String   — entity_id of the killer ("" if environmental)
## landing     : Vector3  — Phase 157: where the death push leaves the body, decided by the host
##               (Vector3.ZERO when no push applies)
signal creature_died(entity_id: String, position: Vector3, killer_id: String, landing: Vector3)

## Emitted by CreatureSlice when a new creature instance enters the world.
## instance_id : String   — unique runtime identifier for this instance
## creature_id : String   — fabric key (e.g. "ForestBoar")
## position    : Vector3  — spawn world position
signal creature_spawned(instance_id: String, creature_id: String, position: Vector3)

## Emitted by CreatureSlice when a dead creature instance respawns.
## instance_id : String   — unique runtime identifier for this instance
## creature_id : String   — fabric key (e.g. "ForestBoar")
signal creature_respawned(instance_id: String, creature_id: String)

## Phase 321 — emitted by CreatureSlice when an instance leaves the world (its chunk unloaded, or it was removed
## outright), so the combat bookkeeping kept for it (BattleSlice's HP records) goes with it.
signal creature_despawned(instance_id: String)

## Phase 321 — a client aims at a creature (the one it would hit), client → host, the same route as `attack_intent`:
## the client emits it with player_id "" on a change of aim and NetworkingSlice forwards it; the host re-emits it with
## the connection's player id and CombatWiring answers that peer only with the creature's HP share.
signal aim_target_intent(instance_id: String, player_id: String)

## Phase 321 — the host's answer to an `aim_target_intent` on a client: the aimed creature's wire key and HP share.
signal aim_share_synced(creature_key: String, share: float)

## Request to attack the nearest creature (emitted by PlayerSlice on attack input).
## attacker_id : String — "player" or creature instance_id
signal attack_requested(attacker_id: String)

# ---------------------------------------------------------------------------
# Loot
# ---------------------------------------------------------------------------

## Emitted by LootSlice when a pickup appears in the world.
## pickup_id : String     — unique identifier for this loot instance
## item_id   : String     — GameData item key
## position  : Vector3    — world position of the pickup
## quantity  : int
signal loot_dropped(pickup_id: String, item_id: String, position: Vector3, quantity: int)

## Emitted by LootSlice when a pickup despawns without being collected.
signal loot_expired(pickup_id: String)

## Request to pick up a world pickup (emitted by PlayerSlice when the player
## aims at a pickup and clicks). Carries the LootSlice pickup id.
signal pickup_requested(pickup_id: String)

## A ground pickup was taken (LootSlice, host). LootWiring tells the clients that could see it.
signal loot_removed(pickup_id: String)

## Client → host: take the ground pickup `pickup_id`. A client's InventorySlice emits it (player_id "") in place
## of taking the pickup; NetworkingSlice re-emits it on the host with the connection's player, and LootWiring
## checks reach and room in that player's bag.
signal pickup_intent(pickup_id: String, player_id: String)

## Client → host: drop `quantity` of `item_id`. Outbound (player_id "") `at` is the client's scene drop point
## (ZERO: at the feet); LootWiring sends it as an offset from the body, and on the host (player_id bound to the
## connection) `at` is that offset, which the host clamps before adding it to its own record of the dropper.
signal drop_intent(item_id: String, quantity: int, at: Vector3, player_id: String)

## Host → client: a ground pickup in this client's area of interest: { id, item_id, quantity, position }.
signal peer_pickup_synced(record: Dictionary)

## Host → client: that pickup is gone, or left this client's area of interest.
signal peer_pickup_removed(pickup_id: String)

## The local player drags `quantity` of `item_id` out of the inventory onto the ground at `position`.
## InventorySlice (authoritative machines only) removes it and LootSlice spawns a pickup that keeps
## the items' exact wear, so dropping and picking up can never repair a tool.
signal item_drop_requested(item_id: String, quantity: int, position: Vector3)

# ---------------------------------------------------------------------------
# Inventory
# ---------------------------------------------------------------------------

## Emitted by InventorySlice when a player picks up a world item.
## item_id  : String — GameData item key
## quantity : int
signal item_picked_up(item_id: String, quantity: int)

## Phase 372 — one gathering `work` (`Gathered.WORKS`) gave `player_id` ("" = this machine's own player) `items`
## ({ id: units banked }); `dropped` did not fit. The host emits it; a client gets its own through the `gathered` packet.
signal items_gathered(player_id: String, work: String, items: Dictionary, dropped: Dictionary)

## Emitted by InventorySlice when the inventory reaches capacity.
signal inventory_full()

## Emitted by InventorySlice whenever contents change (add/drop/consume/pickup).
## The UI slice listens to refresh the inventory window.
signal inventory_changed()

## Emitted by InventorySlice when a durable item's condition reaches broken
## (durability hits 0) and its action is blocked.
## item_id : String — GameData item key (e.g. "FerritePick")
signal item_broke(item_id: String)

# ---------------------------------------------------------------------------
# Crafting
# ---------------------------------------------------------------------------

## Request to craft a recipe (emitted by the player/UI or any system).
## recipe_id : String — key from GameData.RECIPES (e.g. "RecipeFerritePick")
signal craft_requested(recipe_id: String)

## Phase 33 — a craft intent carrying WHO is crafting, so crafting is per-player.
## A client emits it with an empty player_id ("me"); the networking slice forwards
## it to the host, which re-emits it with the identity it resolved for that
## connection, and CraftingSlice resolves the recipe against that player's own
## inventory. Host-local crafting stays on `craft_requested`.
## recipe_id : String — key from GameData.RECIPES
## player_id : String — the crafter; "" means "the local player"
signal craft_intent(recipe_id: String, player_id: String)

## Emitted by CraftingSlice with the outcome of a craft attempt.
## result : Dictionary — { recipe_id, success, outputs: [{ item, quantity }], reason }
signal craft_resolved(result: Dictionary)

## Phase 118 — a refining craft ended in a void burst. Emitted by CraftingSlice on the
## host, after the input is consumed and the damage is dealt. The networking slice
## sends it to the crafter's peer ALONE, and re-emits it there.
## result : Dictionary — { recipe_id, player_id, damage, survived, flag }
##          `flag` is the granted flag ("" when the crafter did not survive)
signal void_burst_resolved(result: Dictionary)

## Phase 118 — a profession unlocked for a player (ProfessionSlice). Owner-scoped on
## the wire like `void_burst_resolved`; a client receives its own and nobody else's.
signal profession_unlocked(player_id: String, profession: String)

## Phase 273 — a title unlocked for a player (host). Owner-scoped on the wire like `profession_unlocked`;
## a client receives its own with an empty player id.
signal title_unlocked(player_id: String, title: String)

## Phase 273 — a player asks to wear `title` ("" for none). A client's goes to the host, which refuses a title
## the player has not unlocked; the local player's has an empty `player_id`.
signal title_choose_intent(title: String, player_id: String)

## Request to repair a held durable item (emitted by the player/UI or any system).
## item_id : String — key from GameData.ITEMS (e.g. "FerritePick")
signal repair_requested(item_id: String)

## Phase 34 — a repair intent carrying WHO is repairing, so repair is per-player
## like crafting. A client emits it with an empty player_id ("me"); the networking
## slice forwards it to the host, which re-emits it with the identity it resolved
## for that connection, and CraftingSlice consumes the materials from and restores
## the durability of that player's own inventory. Host-local repair stays on
## `repair_requested`.
## item_id   : String — key from GameData.ITEMS
## player_id : String — the repairing player; "" means "the local player"
signal repair_intent(item_id: String, player_id: String)

## Emitted by CraftingSlice with the outcome of a repair attempt.
## result : Dictionary — { item_id, success, reason, player_id }
signal repair_resolved(result: Dictionary)

# ---------------------------------------------------------------------------
# Stations
# ---------------------------------------------------------------------------

## Emitted by StationSlice when a crafting station is placed in the world.
## station_id : String  — unique runtime identifier
## type       : String  — station type (e.g. "forge", "alchemy bench")
## position   : Vector3 — world position
signal station_placed(station_id: String, type: String, position: Vector3)

## Phase 268 — a station intent: "place" {item, ox, oy, oz, rot} (the station item, the offset from the body, the
## quarter turns) or "pick_up" {id}. A client forwards it; the host binds the identity (StationWiring.resolve).
signal station_intent(action: String, args: Dictionary, player_id: String)
## Phase 268 — the host resolved a station intent: `reason` "" on success, else a StationWiring.REASONS code.
signal station_resolved(player_id: String, action: String, ok: bool, reason: String)
## Phase 268 — client: the host stood up ("add", a wire entry) or took down ("remove", {id}) a station.
signal station_synced(action: String, entry: Dictionary)
## Phase 268 — this machine's player placed `station_id` (the host's own player, or a client told by its host).
## Local; the tutorial counts it.
signal station_placed_by_me(station_id: String, type: String)
## Phase 268 — the hotbar selection is `item_id` (a station item arms the placement ghost). Local.
signal hotbar_station_selected(item_id: String)
## Phase 269 — this machine's player used (the interact input) the placed crafting station `station_id`: its
## window opens, listing that station's recipes. Local; the host's station check is unchanged.
signal station_window_requested(station_id: String)
## Phase 351 — write `text` on the sign `station_id` (`player_id` "" for this machine's player) / an admin's
## `/clearsign`.
## Phase 343 — bows. `action` is "draw", "fire" or "cancel"; a client sends no position.
signal bow_intent(action: String, direction: Vector3, player_id: String)
## Phase 343 — host: an arrow left ({ id, by, origin, velocity, gravity, range }) or stopped ({ id, origin, at, hit }).
signal projectile_spawned(data: Dictionary)
signal projectile_ended(data: Dictionary)
signal sign_intent(station_id: String, text: String, player_id: String)
signal sign_clear_requested(player_id: String)

# ---------------------------------------------------------------------------
# Mining / building
# ---------------------------------------------------------------------------

## Request to mine the voxel block under the given world position (PlayerSlice
## on right-click). normal is the hit face normal, used to disambiguate which
## column to mine when the ray strikes a side face. VoxelSlice lowers the
## column and yields a material.
##
## Phase 42 review — `player_id` names WHO is swinging the pick: `""` is this
## machine's own player (the `resolve_player` convention, so the local emitter
## passes it), and the host re-emits a client's intent with the identity bound to
## that connection. The pick's wear and the yield resolve against THAT player's
## inventory, which is what stops a client's mine from crediting the host's pack
## (see `VoxelSlice.inventory_for`).
## position  : Vector3 — the aimed world position
## normal    : Vector3 — the hit face normal
## player_id : String  — the acting player; "" means the local player
## Phase 91 — the local player emits a fourth argument, the aimed point as an exact
## `{chunk, local}` record (far from the origin `position` is quantised to metres); handlers
## take it as `exact: Dictionary` (empty for a remote actor's request, whose point is the position).
## Phase 119 — the declared arity is the emitters' arity.
signal block_mine_requested(position: Vector3, normal: Vector3, player_id: String, exact: Dictionary)

## Phase 301 — a fill, flatten or smooth hold completed (`kind`), aimed like `block_mine_requested`: the host shapes
## the ground from its own tool, skill and runs (`VoxelEdit.shape_ground`), a client predicts it and sends the intent.
signal ground_shape_requested(kind: String, position: Vector3, normal: Vector3, player_id: String, exact: Dictionary)

## Request to place a voxel block against the hit face (PlayerSlice on
## middle-click). normal is the face normal used to pick the target column.
##
## Phase 42 review — `player_id` is the same acting identity as
## `block_mine_requested`, and `material` is the material the actor selected: a
## remote client's choice, which the host validates against the fabric's material
## table and spends out of that actor's own pack. `""` means "the receiving
## slice's own selection" (`VoxelSlice._place_material`), which is what the local
## emitter passes.
## position  : Vector3 — the aimed world position
## normal    : Vector3 — the hit face normal
## player_id : String  — the acting player; "" means the local player
## material  : String  — the material to place; "" means the slice's own selection
## Phase 91 — like `block_mine_requested`, the local player adds the exact aimed point.
signal block_place_requested(position: Vector3, normal: Vector3, player_id: String, material: String, exact: Dictionary)

## Request to advance the build material selection (PlayerSlice on R).
signal block_cycle_material_requested()

## Emitted by VoxelSlice when a block is mined and its material enters the inventory.
signal block_mined(material: String, quantity: int, position: Vector3)

## Emitted by VoxelSlice when a block is placed.
signal block_placed(material: String, position: Vector3)

## #714 — host: the answer to one `block_place_requested`, emitted by VoxelSlice right after it tried the placement.
## player_id : String — the request's actor, as the request named it ("" = the local player)
## placed    : bool   — whether the block went in (false: refused — no hammer, no block, out of reach, a claim)
signal block_place_resolved(player_id: String, placed: bool)

## Phase 205 — the host: a hit on someone else's structure block left it standing at `fraction` of its base
## durability. Networking carries it to the peers in range of `position`.
signal block_damaged(position: Vector3, fraction: float)

## Emitted by VoxelSlice when the build material selection changes.
signal block_place_material_changed(material: String)

## Emitted by the skill bar when a number key (or a click) fires a skill box. `slot` is the
## zero-based box, `skill` the fabric skill key in it. The slice that implements the skill's
## behaviors subscribes; the bar itself only reports the press.
signal skill_slot_triggered(slot: int, skill: String)

# ---------------------------------------------------------------------------
# Technology / research
# ---------------------------------------------------------------------------

## Request to begin researching a technology (emitted by the player/UI or any
## system). tech_id : String — key from GameData.TECHNOLOGIES (e.g. "TechBasicSmithing").
signal research_requested(tech_id: String)

## Phase 34 — a research intent carrying WHO is researching. The technology tree is
## per-player state now (one status set per player), so a client cannot resolve a
## research locally: it emits this with an empty player_id ("me"), networking
## forwards it, and the host re-emits it with the identity bound to that connection
## so the materials come off that player's own inventory and only that player's
## status moves. Host-local research stays on `research_requested`.
## tech_id   : String — key from GameData.TECHNOLOGIES
## player_id : String — the researcher; "" means "the local player"
signal research_intent(tech_id: String, player_id: String)

## Emitted by TechnologySlice with the outcome of a research attempt.
## result : Dictionary — { tech_id, success, reason, status, player_id }
signal research_resolved(result: Dictionary)

## Emitted by TechnologySlice when research completes and a technology unlocks.
## The player matters: a host research that unlocks for ONE player must not read as
## a world-wide unlock. `player_id` is "" when no player registry is wired.
## tech_id   : String — key from GameData.TECHNOLOGIES
## player_id : String — whose tree gained the technology
signal technology_unlocked(tech_id: String, player_id: String)
## Phase 260 — a pack gained an item (`owner_id` as `InventorySlice.owner_id`: "" is this machine's player).
## The host's technology slice remembers discovery inputs from it.
signal item_obtained(owner_id: String, item_id: String)
## Phase 260 — a player's technology record changed without a research result (a discovery input first held):
## the host folds it into the record and pushes it to the owner.
signal technology_record_changed(player_id: String)

# ---------------------------------------------------------------------------
# Trees (Phase 31)
# ---------------------------------------------------------------------------

## Request to fell a standing tree (emitted by PlayerSlice on a chop input, or
## forwarded by a client to the host). Handled by TreeSlice.
##
## Phase 42 review — `player_id` names WHO is chopping: `""` is this machine's own
## player, and the host re-emits a client's intent with the identity bound to that
## connection. The axe's wear and the wood resolve against THAT player's
## inventory, which is what stops a client's chop from filling the host's pack
## (see `TreeSlice.inventory_for`).
## tree_id   : String — TreeSlice tree id (carried as metadata on the trunk body)
## player_id : String — the acting player; "" means the local player
signal tree_chop_requested(tree_id: String, player_id: String)

## Phase 259 — timed work. The player starts work on a target (`kind` "tree" with `tree_id`, or "block" with the
## aimed point); the host computes the duration itself and answers with `work_started`. A release, retarget or
## leaving reach sends `work_cancel_requested`. The completion is the existing chop / mine request.
signal work_start_requested(kind: String, tree_id: String, position: Vector3, normal: Vector3, exact: Dictionary, player_id: String)
signal work_cancel_requested(player_id: String)
## Host -> the worker alone: the duration the host will wait, the action (`dig` / `mine` / `chop`) and the material.
signal work_started(key: String, duration: float, action: String, material: String)
## Phase 325 — host -> the worker alone: its dig cannot be done, said at the start instead of after the hold
## (`reason`: a `VoxelEdit.dig_refusal` reason, `out_of_reach`, or "" with nothing to tell). No bar fills. `at` is
## `{ tile: Vector2i }`, the tile of the start it answers (`{}` = the current start, as the host's own player's is).
signal work_refused(reason: String, at: Dictionary)
## #629 — host: `player_id`'s work on target `key` (a `WorkHost` key) began, lasting `duration` seconds, or ended
## (`duration` 0). Drives the crack / shake mark every player in range sees (`WorkMarkWiring`).
## Phase 357 — `done` is the fraction of the job already done when it resumes (0 for a fresh job).
signal work_mark_changed(player_id: String, key: String, duration: float, done: float)
## #629 — client: the host's work mark for target `key` (`duration` 0 = stop). Not yet validated: the wiring is.
signal work_mark_synced(key: String, duration: float, done: float)

## Emitted by TreeSlice with the authoritative result of a chop. A client applies
## this instead of chopping locally.
## tree_id    : String — TreeSlice tree id
## wood       : String — the wood material felled (e.g. "Thornwood")
## state      : String — the tree's state after the chop ("stump")
## respawn_at : float  — wall-clock Unix seconds the stump regrows
signal tree_chopped(tree_id: String, wood: String, state: String, respawn_at: float, fall_yaw: float)

## Emitted by TreeSlice when a stump regrows into a standing tree.
## tree_id : String — TreeSlice tree id
signal tree_respawned(tree_id: String)

## Phase 261 — loose stones and branches on the ground. A player picks one up (`id` is its tile, "tx:tz");
## the host answers with `loose_picked` (and the regrow deadline, wall-clock unix seconds) and later
## `loose_regrown`, so every peer sees it gone and back.
signal loose_pick_requested(id: String, player_id: String)
signal loose_picked(id: String, regrow_at: float)
## Phase 318: the host's regrowth generation of a loose-item tile (sent before `loose_regrown`).
signal loose_gen_synced(id: String, gen: int)
signal loose_regrown(id: String)

## Phase 261 — host: a client's pick-up intent arrived from `peer` (the loose-item slice checks reach and binds the actor).
signal loose_pick_intent(peer: int, id: String)

## Phase 110 — emitted by TreeSlice (host) when building cleared a tree for good: the tree is
## removed (collision and MultiMesh slot) and never regrows. A client frees it on receipt.
## tree_id : String — TreeSlice tree id
signal tree_cleared(tree_id: String)

# ---------------------------------------------------------------------------
# Player
# ---------------------------------------------------------------------------

## Emitted by BattleSlice when a creature's attack lands on a player.
## damage      : float   — amount of damage dealt this round
## attacker_id : String  — creature instance_id that attacked
## target_id   : String  — WHICH player took the hit: the literal "player" for this
##                         machine's own body, or a remote peer's player id (Phase
##                         37 — upstream, `combat_round_requested` names the player
##                         the creature actually engaged, so the round is routed by
##                         that target instead of being opened for the local body
##                         only). The host forwards a remote target's damage over
##                         the wire; the machine that simulates that body applies it.
signal player_damaged(damage: float, attacker_id: String, target_id: String)

## Emitted by PlayerSlice when the player's HP reaches zero.
## position  : Vector3 — world position at time of death
## killer_id : String  — attacker entity_id ("" if environmental)
## landing   : Vector3 — Phase 157: where the death push leaves the body (host value; ZERO = none)
signal player_died(position: Vector3, killer_id: String, landing: Vector3)

## Emitted by PlayerSlice when the player dies and then respawns.
signal player_respawned(position: Vector3)

## Emitted by CreatureAI when it detects the player (idle→alert transition).
## instance_id : String — which creature instance entered alert state
signal creature_alert(instance_id: String)

## Emitted by CreatureAI when a creature switches to aggressive state.
signal creature_aggressive(instance_id: String)

## Emitted by CreatureAI when a creature flees (HP < flee threshold).
signal creature_fleeing(instance_id: String)

## Emitted by PlayerSlice every physics tick with authoritative position/health.
## payload : Dictionary — { "position": Vector3, "hp": float, "max_hp": float }
signal player_state_changed(payload: Dictionary)

## Networking: broadcast our player state to peers.
## payload : Dictionary — same schema as player_state_changed payload
signal player_state_sync_requested(payload: Dictionary)

## Phase 42 — the loading screen's OWN world-input freeze hook.
## frozen : bool — true while the first ring of chunks is still being built.
##
## This exists because the gate a world action actually consults is the mouse-capture
## state (PlayerSlice._input), and `UIControl.any_window_open()` answers only for the
## panels the UI slice holds — a loading screen is not one of them, so no existing
## predicate covers it. The loading screen owns this hook and PlayerSlice is its
## single listener; while it is true EVERY world action route (attack, mine, chop,
## place, tame, station) is refused before it can emit.
signal world_input_frozen(frozen: bool)

# ---------------------------------------------------------------------------
# Character
# ---------------------------------------------------------------------------

## Emitted by CharacterSlice when a character instance is assembled in the world.
## instance_id : String   — unique runtime identifier
## skeleton_id : String   — skeleton key (e.g. "humanoid_01", "quadruped_01")
## position    : Vector3  — world position
signal character_spawned(instance_id: String, skeleton_id: String, position: Vector3)

## Emitted by CharacterSlice when an instance's appearance recipe is replaced.
## instance_id : String
## appearance  : Dictionary — the normalized appearance recipe
signal character_appearance_changed(instance_id: String, appearance: Dictionary)

## Request the attack animation on a character instance (ROADMAP Phase 20).
## Wired from game_root when the player attacks (combat_round_requested with
## attacker == "player").
signal character_attack_requested(instance_id: String)

## Request the death animation on a character instance (ROADMAP Phase 20).
## Wired from game_root on player death. `clip` is the death variant to play ("" plays the default
## `death` clip; Phase 157 picks a push variant from the killing blow's direction).
signal character_death_requested(instance_id: String, clip: String)

## Request to toggle all equipment slots on/off at once (vanity/debug — inspect
## the "naked" body under the gear). Wired from PlayerSlice on a hotkey; the
## player's own character is resolved by CharacterSlice.
signal character_equipment_toggle_requested()

## Emitted by CharacterSlice when a character instance's locomotion state
## changes (ROADMAP Phase 20). state is the Locomotion.State name string
## ("IDLE", "WALK", "RUN", "FALL", "LAND", "ATTACK", "DEATH").
signal character_state_changed(instance_id: String, state: String)

# ---------------------------------------------------------------------------
# Trade (Phase 24)
# ---------------------------------------------------------------------------

## Emitted by TradeSlice when a two-party trade resolves (both accepted and the
## exchange committed). trade is the full trade record.
signal trade_completed(trade: Dictionary)

## Client → host (Phase 24 authority): a non-authoritative slice wants to open
## a trade between two parties.
signal trade_start_intent(party_a: String, party_b: String)

## Phase 330 — friend requests from the player menu. Client → host: ask `to` (a party id or "@peer:<id>") / answer a request.
signal friend_request_intent(from: String, to: String)
signal friend_answer_intent(request_id: String, party: String, accept: bool)
## A request addressed to the LOCAL body (the host itself, or a client once the host's packet lands): the UI shows Accept / Decline.
signal friend_request_received(request_id: String, from_name: String)
## Host: a request addressed to a REMOTE player — networking sends it to that peer.
signal friend_request_notify(request_id: String, to_party: String, from_name: String)
## Phase 336 — the friends list. Client → host: stop being friends with the friend whose public handle is `handle` /
## send me my list again.
signal friend_remove_intent(party: String, handle: String)
signal friends_list_intent(party: String)
## Host: a REMOTE party's list / a friend's presence — networking sends it to that party's peer alone.
signal friends_list_notify(to_party: String, rows: Array)
signal friend_presence_notify(to_party: String, friend_name: String, online: bool)
## The LOCAL body's list ({ handle, name, online, last_seen } rows) / a friend of the local body came online or left.
signal friends_list_synced(rows: Array)
signal friend_presence_changed(friend_name: String, online: bool)
## Phase 345 — blocking and letters. Client → host: block (`blocked`) or unblock `target` ("@peer:<id>" or a handle).
signal social_block_intent(party: String, target: String, blocked: bool)
## Host → one party's peer: its own block list ({ handle, name, peer }) / its waiting letters ({ name, text, at }).
signal blocked_list_notify(to_party: String, rows: Array)
signal letters_notify(to_party: String, rows: Array)
## The LOCAL body's block list / the letters that just arrived for it.
signal blocked_list_synced(rows: Array)
signal letters_delivered(rows: Array)

## Client → host: a non-authoritative slice wants to set or replace an offer
## (covers both propose and counter-offer).
signal trade_propose_intent(trade_id: String, party: String, give: Dictionary, want: Dictionary)

## Client → host: a non-authoritative slice wants to accept a trade. `seen_rev` is the revision of the partner's offer
## it was looking at (Phase 382): the host refuses an accept of an offer that has changed since.
signal trade_accept_intent(trade_id: String, party: String, seen_rev: int)

## Client → host: a non-authoritative slice wants to reject a trade.
signal trade_reject_intent(trade_id: String, party: String)

## Host → clients: authoritative trade state (all active trade sessions).
signal trade_synced(data: Dictionary)

# ---------------------------------------------------------------------------
# Market (Phase 24)
# ---------------------------------------------------------------------------

## Emitted by MarketSlice when a listing is created.
signal market_listing_created(listing_id: String, seller: String, item_id: String, quantity: int, price: float)

## Emitted by MarketSlice when a listing is purchased.
signal market_listing_purchased(listing_id: String, buyer: String, item_id: String, quantity: int)

## Emitted by MarketSlice when a listing expires without a buyer.
signal market_listing_expired(listing_id: String)

## Client → host (Phase 24 authority): a non-authoritative slice wants to list.
signal market_list_intent(seller: String, item_id: String, quantity: int, price: float)

## Client → host: a non-authoritative slice wants to buy a listing.
signal market_buy_intent(listing_id: String, buyer: String)

## Host → clients: authoritative market state (full listing data).
signal market_synced(data: Dictionary)

# ---------------------------------------------------------------------------
# Governance / proposals (Phase 24)
# ---------------------------------------------------------------------------

## Emitted by ProposalSlice when a proposal is submitted for community vote.
signal proposal_submitted(proposal_id: String)

## Emitted by ProposalSlice when a proposal reaches ratification threshold.
signal proposal_ratified(proposal_id: String, title: String)

## Client → host (Phase 24 authority): a non-authoritative slice wants to submit.
signal proposal_submit_intent(author: String, title: String, body: String)

## Client → host: a non-authoritative slice wants to cast a vote.
signal proposal_vote_intent(proposal_id: String, voter: String, verdict: String)

## Client → host: a non-authoritative slice wants to supersede a proposal with
## a ratified replacement.
signal proposal_supersede_intent(proposal_id: String, replacement_id: String)

## Host → clients: authoritative governance state (proposals + decisions log).
signal governance_synced(data: Dictionary)

# ---------------------------------------------------------------------------
# Taming (Phase 35)
# ---------------------------------------------------------------------------

## Request to tame a creature instance (emitted by PlayerSlice on a tame input,
## or any host-side system). The interaction is resolved against the creature's
## structured `tame` field in the fabric (fabric/world/creatures/*.js) — the
## requirements, the granted flag, the shed items and the cooldown all come from
## there, never from a table in GDScript.
## instance_id : String — CreatureSlice instance id
signal tame_requested(instance_id: String)

## Client → host (Phase 34/35 identity rule): a non-authoritative slice cannot
## resolve a tame, because the companion binding, the granted player flag and the
## consumed offering all belong to a player record the host owns. The client emits
## this with an empty player_id ("me"); networking forwards it, and the host
## re-emits it with the identity bound to that connection, so the offering comes
## off that player's own inventory and only that player's flags move. Host-local
## taming stays on `tame_requested`.
##
## The signal carries no claim about the tamer's hands: the host evaluates the fabric's
## `requiresUnarmed` rule against its own record of the tamer's worn set (Phase 47/review),
## so there is nothing a client could say about its own hands that the host would read.
## instance_id : String — CreatureSlice instance id
## player_id   : String — the tamer; "" means "the local player"
signal tame_intent(instance_id: String, player_id: String)

## Phase 47/Review — one equip or unequip ACTION on a player's avatar: `item_key` is the
## fabric item to wear in `slot`, or "" to take that slot's item off. CLIENT → host: emitted
## with an empty player_id and forwarded; the host re-emits it under the identity bound to
## that connection and PlayerRegistry validates it (the slot exists, the item fits it, the
## bag holds it) before changing its own record. The client never reports a whole worn
## set, so there is no way to leave gear out of one: the host is what decides what is in
## the hand. Never a statement about another player.
signal equip_intent(player_id: String, slot: String, item_key: String)

## Phase 47 — host: a player's recorded worn set changed. Networking scopes it to the
## peers whose area of interest contains that player.
signal equipment_changed(player_id: String, worn: Dictionary)

## Phase 48 — host: the host FORCED a player's worn set (an item left the bag, so its
## slot was cleared). Unlike `equipment_changed` this goes to the OWNER alone (never
## broadcast): the owner's avatar still wears the item and would otherwise stay
## desynced from the record. `worn` is the set the owner must now show.
signal equipment_revoked(player_id: String, worn: Dictionary)

## Phase 47 — client: another peer's worn set arrived from the host. `peer_id`
## names the OWNER (the signal is never ownerless).
signal peer_equipment_synced(peer_id: int, worn: Dictionary)
## Phase 48 — host → client: that peer left our AOI; forget its stored worn set.
signal peer_equipment_evicted(peer_id: int)

## Phase 159 — one gesture ACTION from a player: `gesture_id` is a fabric Gesture id, or "" to stand up
## out of a held pose. CLIENT -> host: emitted with an empty player_id and forwarded; the host re-emits it
## under the identity bound to that connection, so a client can only ever start or end its OWN gesture.
signal gesture_intent(gesture_id: String, player_id: String)

## Phase 159 — host: a player's gesture started (`gesture_id` set) or ended (""). Networking scopes it to
## the peers whose area of interest holds that player.
signal gesture_synced(player_id: String, gesture_id: String)

## Phase 159 — client: the host says peer `peer_id` (this machine's own id included) now plays
## `gesture_id`, or stood up (""). Animation only. `lift` (Phase 196): the seat rise the host resolved for a
## Sit, -1 when none.
signal peer_gesture_synced(peer_id: int, gesture_id: String, lift: float)

## Phase 280 — the hotbar's selected item is held in the hand: `item_id`, or "" for an empty or skill box.
## CLIENT -> host: emitted with an empty player_id and forwarded; the host re-emits nothing under a name,
## it binds the connection's own player, checks the pack and syncs the result.
signal held_item_intent(item_id: String, player_id: String)

## Phase 280 — host: a player's held item changed (`item_id`, "" for none). Networking scopes it to the
## peers whose area of interest holds that player.
signal held_item_synced(player_id: String, item_id: String)

## Phase 280 — client: the host says peer `peer_id` (this machine's own id included) holds `item_id` ("" none).
signal peer_held_item_synced(peer_id: int, item_id: String)

## Phase 314 — client: the host says THIS machine's own player holds `item_id` ("" none). Sent to the holder's own
## connection only (never through the AOI); the client's `hand_resolver` reads it, never the avatar's mesh.
signal own_held_item_synced(item_id: String)

## Phase 196 — client: the host's restRegen healed our own resting body by `amount` HP.
signal player_rest_healed(amount: float)

## Client: the host's HP for our own body just before a hit it is about to report.
signal player_hp_synced(hp: float)

## Emitted by TamingSlice with the outcome of a tame attempt.
## result : Dictionary — { instance_id, creature_id, success, reason, result,
##          player_id, flag, yields }
signal tame_resolved(result: Dictionary)

## Emitted by TamingSlice when an instance becomes a player's companion.
## instance_id : String — CreatureSlice instance id
## creature_id : String — fabric key (e.g. "GraywolfPack")
## player_id   : String — the companion's owner
signal creature_tamed(instance_id: String, creature_id: String, player_id: String)

## Phase 216 — a player asks to ride one of their tamed companions (client → host with "" as the player; the
## host re-emits with the identity bound to the connection), or to get off.
signal mount_intent(instance_id: String, player_id: String)
signal dismount_intent(player_id: String)
## The host's answer: `action` is "mount" or "dismount"; `reason` a `MountSlice.REASONS` key when refused.
signal mount_resolved(player_id: String, action: String, ok: bool, reason: String)
## `instance_id` is the creature the player now rides, or "" once they are on foot.
signal mount_changed(player_id: String, instance_id: String)

## Phase 234 — boats. action "place" {item, ox, oz, heading} | "board" {id} | "disembark" {} | "pick_up" {id}; client emits with "", host re-emits with the bound id.
signal vehicle_intent(action: String, args: Dictionary, player_id: String)
## Host's answer; reason "" or a VehicleSlice code.
signal vehicle_resolved(player_id: String, action: String, ok: bool, reason: String)
## Host: a vehicle was placed/moved/seats changed (entry = VehicleSlice.entry) or removed (entry {}).
signal vehicle_changed(vehicle_id: String, entry: Dictionary)
## Client: host said "add" | "move" | "remove" ({id}).
signal vehicle_synced(action: String, entry: Dictionary)
## Local: the hotbar selected a vehicle item ("" disarms).
signal hotbar_vehicle_selected(item_id: String)

# ---------------------------------------------------------------------------
# Chat and admin commands (Phase 85)
# ---------------------------------------------------------------------------

## A line the local player submitted in the chat box. `player_id` is "" for this machine's own player.
## A client forwards it to the host as a `chat_intent` packet (the host binds the sender to the
## connection and ignores any identity in the payload); the host's ChatSlice acts on it.
signal chat_intent(text: String, player_id: String)

## A chat line or command reply to show. `channel` is "chat" | "announce" | "system". `target_id` is ""
## for everyone, else the one player it is for. The host emits it; networking carries it to the
## clients (broadcast, or to the target's peer alone), where it is re-emitted with `target_id` "".
signal chat_posted(channel: String, sender: String, text: String, target_id: String)

## Phase 204 — open the local chat box with `prefill` typed (the clan roster's "Message" button: `/msg <handle> `).
signal chat_compose_requested(prefill: String)

## Phase 131 — a host system line as key + args (never rendered text), so each client renders it in its
## own locale. `target_id` as for `chat_posted`. Networking carries it; a client validates the key and
## args (`I18n.sanitize_msg`) and re-emits it with `target_id` "".
signal system_message(key: String, args: Array, target_id: String)

## Phase 131 — the player switched language (or it was set at boot); open UI re-renders its text.
signal locale_changed(locale: String)

## Phase 224 — the Esc menu opened or closed on THIS machine (local presentation; world input holds while open).
signal pause_menu_toggled(open: bool)

## Phase 224 — the Esc menu's "Exit to main menu": a listen host saves first, a client disconnects, then
## `MenuWiring` asks `main.gd` for a fresh root on the main menu. Local only, never sent over the network.
signal exit_to_menu_requested()

## Phase 224 — the Esc menu's "Quit game": the same save-then-quit as closing the window.
signal quit_game_requested()

## Move THIS machine's own player to a world position (an admin teleport). The host emits it for
## itself and sends a `teleport` packet to a remote player's client, which re-emits it here.
signal player_teleport(position: Dictionary)

## Phase 182 — the host set THIS machine's own player's admin moves (`/speed`, `/fly`). The host emits
## it for itself and sends an `admin_moves` packet to a remote player's client, which re-emits it here.
signal admin_moves_synced(speed_factor: float, flying: bool)

## Phase 182 — the host healed THIS machine's own player to full (`/heal`); same doors as above.
signal admin_healed()

## Phase 182 — whether THIS machine's player is an admin: true on a host or offline (its own player is
## one), and on a client what the host's `identity_assigned` said. Only the Admin window reads it; the
## host still checks every command.
signal admin_status_synced(is_admin: bool)

## Phase 182 — host: an admin asked to regenerate the world's terrain (`/regen world confirm`).
## AdminWiring runs it; `player_id` is the admin, told how it went.
signal world_regen_requested(player_id: String)

## Phase 347 — host: an admin asked for a world snapshot now (`/backup`). PersistenceWiring takes it (rate-limited)
## and tells `player_id` how it went with a `chat.backup_*` key.
signal backup_requested(player_id: String)

## Phase 182 — client: the host regenerated the world. Drop every record, edit and clear held, and
## restream; the host's next snapshot brings the new scope.
signal world_regen_received()

# ---------------------------------------------------------------------------
# Carcasses (Phase 161)
# ---------------------------------------------------------------------------

## One carcass ACTION from a player. CLIENT -> host: emitted with an empty player_id and forwarded; the host
## re-emits it under the identity bound to that connection, so a client can only act for its OWN body.
signal harvest_intent(carcass_id: String, player_id: String)
signal carry_intent(carcass_id: String, player_id: String)
## Put the carried body down where the player stands.
signal carcass_drop_intent(player_id: String)

## Host: a carcass was created or changed (entries worked, picked up, put down) / is gone.
signal carcass_changed(carcass_id: String)
signal carcass_removed(carcass_id: String)
## Host: a body vanished (decay, region cap) while `player_id` carried it, so their carry state is stale.
signal carcass_carrier_lost(player_id: String)

## Host: a timed harvest began (`seconds` long) / ended. `reason` is "" on success, else a refusal or
## cancel key ("out_of_range", "moved", "damaged", ...); `items` is [{ item, quantity, quality }].
signal harvest_started(player_id: String, carcass_id: String, seconds: float)
signal harvest_resolved(player_id: String, carcass_id: String, reason: String, items: Array)

## Client: the host sent a carcass record (Vector3 position) / says it is gone.
signal peer_carcass_synced(record: Dictionary)
signal peer_carcass_removed(carcass_id: String)
## Client: the host set this machine's carry state (`speed_factor` 1.0 = free; `carrying` blocks attack).
signal carry_state_synced(carrying: bool, speed_factor: float)

# ---------------------------------------------------------------------------
# Character creation (Phase 181)
# ---------------------------------------------------------------------------

## One creation ACTION from a player: `action` is "create" (with `creation` = { name, gender, hair, hairColor, skinColor, eyeColor, eyes })
## or "skip" (keep the default look and the handle). CLIENT -> host: emitted with an empty player_id and
## forwarded; the host re-emits it under the identity bound to that connection, so a client can only create
## its OWN character. The host validates every field and the rate.
signal character_creation_intent(action: String, creation: Dictionary, player_id: String)

## Host -> this machine's UI: a creation or skip for `player_id` was resolved. `reason` is "" on success, else a
## refusal (`creation.refuse.<reason>`); `state` is the player's creation state after it.
signal character_creation_resolved(player_id: String, action: String, reason: String, state: Dictionary)

## Phase 293 — host: `subject` was relayed to `viewer` for the first time (new to the viewer's AOI, or back after
## the relay pair expired). The subject's look has just been sent; per-pair state such as the hand item follows.
signal aoi_pair_entered(viewer: int, subject: int)

## Phase 226 — one character-list action from a player (the account), before it enters the world: `op` is
## "list", "create" (a fresh character, filled in on the creation screen once entered) or "delete" (with
## `args` = { id, confirm }: the character and its name as typed). `peer_id` is 0 for this machine's own player
## (a listen host or offline game); a client's intent is forwarded and re-emitted by the host under the
## connection it arrived on; the account is the connection's key's (Phase 228), never a claim from the wire.
signal character_roster_intent(op: String, args: Dictionary, peer_id: int)

## Phase 226 — the host's answer to a character-list action: `roster` = { account, characters: [{ id, name,
## look, last_played, created }], last, limit, result: { op, reason, id } }. `peer_id` 0 is this machine's own
## list (a host's local player, or a client's list as the host sent it); a host sends any other peer's on the wire.
signal character_roster_synced(peer_id: int, roster: Dictionary)

## Phase 226 — this machine's player chose a character on the list (a new one is chosen by the id the host's
## "create" answer carried). The boot (local host) or the join (client) goes on with it.
signal character_chosen(character_id: String)

## Host: a player's name or creation look changed. Networking scopes it to the peers whose AOI holds the player.
signal player_look_changed(player_id: String, look: Dictionary)

## Client: the host sent another peer's look ({ name } or { name, gender, hair, hairColor, skinColor, eyeColor, eyes }), named by its owner's
## peer id. The avatar is rebuilt from it and its nameplate shows the name.
signal peer_look_synced(peer_id: int, look: Dictionary)
