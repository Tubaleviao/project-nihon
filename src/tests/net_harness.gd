extends Node
## Phase 39 — the two-client network harness.
## Every guarantee Phases 34–38 landed was proven at the ROUTING level: a test called
## `NetworkingSlice._route_c2h(sender, payload)` with the sender handed in as an argument and read the bus. Not one byte
## ever crossed a socket. This runner is the missing half: it drives a REAL ENet session between two processes — the
## same `NetworkingSlice.host()` / `join()` the game itself ships with, the same `--server` / `--client` boot roles,
## real peer-id assignment — and asserts on what the transport actually carried.
##
## It cannot live in `TestSuite`. `TestSuite._run_tests()` is called synchronously from `GameRoot._ready()` and has not
## a single `await` in its ~7,900 lines, deliberately, so that its bus emissions cannot leak into production world
## state. An `ENetMultiplayerPeer` only delivers when the tree ticks, so a socket-driven scenario needs frames — which
## means its own boot mode and its own `await`-driven pump loop. The parts of it that are PURE (the step table, the line
## format, the convergence verdict) ARE registered in the synchronous suite, so they are still covered on every boot.
##
## Design notes, all four load-bearing:
##
##   • TWO PROCESSES, not two `MultiplayerAPI`s in one. Running both peers in one process
##     is possible in Godot 4 (a second API bound to a second subtree), and the driver
##     could then read both sides' state directly. It is the wrong default: it bypasses
##     the production boot path, so an edit that only works in-process would pass here and
##     fail in the wild. Two processes over loopback drive the shipped roles unmodified.
##   • THE COMPARISON CHANNEL IS A LOG LINE, because there is no shared memory between the
##     processes. Each side prints one structured line per step
##     (`HARNESS <step> <ok|refused|fail> <detail>`) and `tools/net_harness.sh` asserts the
##     two streams agree. A text channel is what lets the same scenario run under either
##     role, and the only one that survives a role flip.
##   • TARGETS ARE DERIVED, NOT TRANSMITTED. Both sides select their scenario trees from
##     their OWN table with the same rule: sort by tree id. Tree ids and positions are
##     deterministic per chunk (`TreeSlice._deterministic_chunk_position`), so the two
##     tables hold the same entries and the two processes agree on `tree_0_0_1` without a
##     side channel. A side that cannot find the tree the other side named fails loudly
##     (`fail`) instead of quietly asserting nothing.
##   • CONVERGENCE, NOT FRAME COUNTS. Every step waits on a predicate with a bounded
##     number of frames and a wall-clock deadline, and reports `fail` when the deadline
##     passes. A wire test that flaps is worse than no wire test, so nothing here asserts
##     "after N frames".
##
## The runner quits its own process when the scenario ends, which is what makes the
## driver's "did this process exit cleanly" check meaningful.
##
## Public API:
##   run(root, role) -> void                       — drive the scenario, then quit
##   steps() -> Array                              — the step table (static, pure)
##   format_line(step, verdict, detail) -> String  — one log line (static, pure)
##   parse_line(line) -> Dictionary                — the inverse (static, pure)
##   verdict(seen, expect_seen) -> String          — the convergence verdict (static, pure)
##   unawaited_waits(lines) -> PackedStringArray   — the bare-coroutine audit (static, pure)
##
## `run()` audits its OWN source for a bare `_await_…` call before it boots either peer
## (see `unawaited_waits`): that mistake compiles, runs, and turns this scenario's waits
## into no-ops, and the synchronous suite cannot see it because it cannot host a pump.
const BedStore := preload("res://src/world/bed_store.gd")
const LateSteps := preload("res://src/tests/net_harness_steps.gd")
const I18n := preload("res://src/core/i18n.gd")
const PlayerSlice := preload("res://src/player/player_slice.gd")
const AttributeRules := preload("res://src/character/attribute_rules.gd")
const EquipmentRules := preload("res://src/character/equipment_rules.gd")
const NetworkingSlice := preload("res://src/networking/networking_slice.gd")
const CreatureSlice := preload("res://src/creature/creature_slice.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")
const VoxelSlice := preload("res://src/terrain/voxel_slice.gd")
const TerrainSlice := preload("res://src/terrain/terrain_slice.gd")
const ChunkRecords := preload("res://src/terrain/chunk_records.gd")
const Frontier := preload("res://src/terrain/frontier.gd")
const RegionStore := preload("res://src/persistence/region_store.gd")
const WorldShape := preload("res://src/terrain/world_shape.gd")

## The id the client presents on its FIRST join, well-formed but owned by nobody: the
## shape `PlayerRegistry.looks_like_player_id` accepts, minted by no registry. The
## host must ignore the claim and bind the connection to its own freshly minted id.
## A literal, not a minted value, so BOTH processes know what was claimed.
const SPOOFED_ID := "player_1_1_00000000000000000000000000000000"

## Where the client tells the host it is standing, so the reach guard has evidence to
## measure against and both sides select the same trees. The world spawn point, a value
## both processes already agree on (see NetworkingSlice.DEFAULT_AOI_CENTER).
const RENDEZVOUS := Vector3(16.0, 12.0, 16.0)

## How far from RENDEZVOUS (measured on the XZ plane, where trees are placed) a tree has
## to be to count as an in-reach target. Comfortably inside
## `NetworkingSlice.MAX_EDIT_REACH` (60) even after the client's body settles, so the
## in-reach steps exercise a pass rather than the guard's boundary.
const TARGET_REACH := 24.0

## How far out an out-of-reach target must be. Beyond `MAX_EDIT_REACH` by a wide margin
## — the point of the step is that the guard refuses, and a target merely near the
## boundary would make the assertion about arithmetic rather than about the guard.
const TARGET_BEYOND := 70.0

## How many in-reach trees the scenario needs, in sorted-tree-id order.
const TARGETS_NEEDED := 3

## Wall-clock budget for one step's convergence predicate.
const STEP_TIMEOUT_SECS := 25.0

## Settle window for the steps that assert an ABSENCE (the out-of-reach chop, the
## oversized packet). Long enough that a packet in flight has landed, short enough that
## the harness stays well inside its deadline.
const ABSENCE_WINDOW_SECS := 3.0

## How long the client stays disconnected in the reconnect step. Has to exceed
## `PlayerRegistry.RESPAWN_DELAY` so the host's deadline has passed by the time it
## reconnects — the whole point of deliverable 1 is that the wait is observably over.
const RECONNECT_WAIT_SECS := 6.0

## An item id the fabric defines, used by the owner-scoped inventory step.
const PROBE_ITEM := "Ferrite"

var _root: Node = null
## Phase 135 — how many times longer than loopback this run's waits are: one plus the profile's round
## trip over 250 ms (1.0 on loopback). A predicate still returns the moment it holds; this only moves
## the deadline a delayed link would otherwise trip.
var _time_scale: float = 1.0
var _role: String = ""
var _lines: Array = []

## True once any step of this side has reported `fail` — the run's verdict, which `_finish`
## turns into the process exit code (see there).
var _failed: bool = false
## Phase 150 — creature deltas this process saw on the bus (a client counts the ones the host sent it).
var _creature_deltas: int = 0

## The peer id this process handshook with (0 until step 1 resolves it, and always 1 on the
## client side — the host is ENet peer 1 to its peers). Note that ENet REASSIGNS peer ids,
## so after the reconnect step this id belongs to a connection that no longer exists; see
## `_bound_player_id` and `_rediscover_peer()`.
var _bound_peer: int = 0

## The PLAYER id the handshake bound the peer to — the stable identity behind the
## connection, which is exactly what survives a reconnect. Every step that means "the peer
## the scenario is about" uses THIS, not a peer id: a peer id is transport, and the
## reconnect step replaces it.
var _bound_player_id: String = ""

## Host-side observation of routed chop intents: the guard under test is the reach check
## inside `_route_c2h`, and its pass/fail decision is exactly "did GameBus.tree_chop_requested
## fire". Counted over the whole run (see `_chop_count`).
var _chops: Array = []
var _work_dur: float = 0.0

# ---------------------------------------------------------------------------
# Pure helpers (registered in TestSuite)
# ---------------------------------------------------------------------------

## The scenario, in order. `compare` marks the steps whose `detail` both processes must
## agree on: it is the driver's oracle, and a step that can only be observed from one
## side says so here rather than claiming an agreement it cannot check. The one
## non-comparing step is `chop_out_of_reach`, and the reason is structural rather than a
## shortcut: the two sides' tree TABLES are not identical — the host streams chunks on a
## per-frame budget (`ChunkManager.DEFAULT_LOADS_PER_FRAME`), so by the time a peer joins
## it holds the chunks loaded SO FAR, and the client seeds its trees from that snapshot —
## so the two processes can disagree about which tree is the farthest. They cannot
## disagree about chunk (0,0), which both always have, and that is why every target the
## scenario must agree on is drawn from there.
static func steps() -> Array:
	return [
		{ "name": "handshake",         "compare": true },
		{ "name": "snapshot_complete", "compare": true },
		{ "name": "lan_discovery",     "compare": true },
		{ "name": "chop_in_reach",     "compare": true },
		{ "name": "chop_out_of_reach", "compare": false },
		{ "name": "tree_cleared",      "compare": true },
		{ "name": "sand_settles",      "compare": true },
		{ "name": "packet_cap",        "compare": true },
		{ "name": "rate_bucket",       "compare": true },
		{ "name": "clock_synced",      "compare": true },
		{ "name": "weather_override",  "compare": true },
		{ "name": "status_effect",     "compare": true },
		{ "name": "paralysis_holds",   "compare": true },
		{ "name": "station_needs_item", "compare": true },
		{ "name": "inventory_owner",   "compare": true },
		{ "name": "research_points_owner", "compare": true },
		{ "name": "chat_relayed",      "compare": true },
		{ "name": "join_line_localized", "compare": true },
		{ "name": "admin_teleport",    "compare": true },
		{ "name": "waystone_travel",   "compare": true },
		{ "name": "bed_spawn",         "compare": true },
		{ "name": "settlement",        "compare": true },
		{ "name": "settlement_project", "compare": true },
		{ "name": "clan_roster",       "compare": true },
		{ "name": "private_message",   "compare": true },
		{ "name": "non_admin_refused", "compare": true },
		{ "name": "equipment_recorded", "compare": true },
		{ "name": "equipment_delivered", "compare": true },
		{ "name": "peer_damage_floor", "compare": true },
		{ "name": "reconnect_alive",   "compare": true },
		{ "name": "disconnect_evicts", "compare": true },
		{ "name": "far_peers_simulated", "compare": true },
		{ "name": "spawn_near_friend", "compare": true },
		{ "name": "chunk_record_synced", "compare": true },
		{ "name": "frontier_record_synced", "compare": true },
		{ "name": "fold_carries_creatures", "compare": true },
		{ "name": "creature_far_delta", "compare": true },
		{ "name": "peer_attack_animated", "compare": true }, { "name": "work_anim_synced", "compare": true },
		{ "name": "death_landing_synced", "compare": true },
		{ "name": "gesture_synced", "compare": true },
		{ "name": "carcass_synced", "compare": true },
		{ "name": "admin_moves_synced", "compare": true },
		{ "name": "attributes_synced", "compare": true },
		{ "name": "creation_skip_button", "compare": true },
		{ "name": "create_character", "compare": true }, { "name": "remote_player_body", "compare": true }, { "name": "remote_walk_smooth", "compare": true },
		{ "name": "title_choice", "compare": true },
		{ "name": "creation_button_synced", "compare": true },
		{ "name": "world_regen_synced", "compare": true },
		{ "name": "structure_damage", "compare": true },
		{ "name": "chest_take_refused", "compare": true },
		{ "name": "book_teaches_client", "compare": true },
		{ "name": "mount_dismount", "compare": true },
		{ "name": "self_respawn", "compare": true },
		{ "name": "loose_pick_synced", "compare": true }, { "name": "station_from_hotbar", "compare": true }, { "name": "station_craft", "compare": true }, { "name": "predicted_edit", "compare": true }, { "name": "dig_brush_synced", "compare": true }, { "name": "ground_flatten_synced", "compare": true }, { "name": "ground_flatten_host", "compare": true }, { "name": "road_walk_synced", "compare": true }, { "name": "client_attack_lands", "compare": true }, { "name": "client_loot_synced", "compare": true }, { "name": "market_names_seller", "compare": true }, { "name": "character_roster", "compare": true }, { "name": "planet_bake_fetch", "compare": true }, { "name": "menu_join", "compare": true }, { "name": "version_refused", "compare": true },
	]

## The step names, comma-joined — the payload of the `plan` line the runner prints
## before the scenario. The driver reads the plan out of BOTH logs and derives its
## expectations from it, so the step list lives in ONE place: a step added here is
## expected by the driver automatically, and a step one side stops reporting is caught
## instead of quietly passing on the other side's line.
##
## A step whose details must NOT be compared carries a `*` suffix, so the protocol is
## self-describing: the driver only has to read the plan rather than keep a second list
## of which steps compare.
static func plan_detail() -> String:
	var names: Array = []
	for s in steps():
		names.append(str(s.get("name", "")) + ("" if bool(s.get("compare", true)) else "*"))
	return ",".join(names)

## One structured line per step: the ONLY channel between the two processes, so the
## format is fixed and the driver can parse it with awk. `detail` never contains a space
## (ids and short verdict tokens only), which is what keeps the line three fields wide.
static func format_line(step: String, verdict_text: String, detail: String) -> String:
	return "HARNESS %s %s %s" % [step, verdict_text, detail]

## The inverse of `format_line`. Returns {} for anything that is not a harness line, so
## the driver's parser can be asserted against noise.
static func parse_line(line: String) -> Dictionary:
	var parts: PackedStringArray = line.strip_edges().split(" ", false)
	if parts.size() != 4 or parts[0] != "HARNESS":
		return {}
	return { "step": str(parts[1]), "verdict": str(parts[2]), "detail": str(parts[3]) }

## The convergence verdict for one step: `seen` is whether the event the step is about
## was observed before its deadline, `expect_seen` is what the scenario says should
## happen. A step whose subject is a REFUSAL passes by NOT observing — so "refused" is a
## pass, and treating it as a failure is how a security test quietly stops testing.
static func verdict(seen: bool, expect_seen: bool) -> String:
	if seen == expect_seen:
		return "ok" if expect_seen else "refused"
	return "fail"

## True when a reported verdict counts as a pass for the driver.
static func passed(verdict_text: String) -> bool:
	return verdict_text == "ok" or verdict_text == "refused"

## The one mistake in this file that no wire test can see, and that a bare coroutine turns
## into a FALSE scenario failure: GDScript lets a coroutine be called without `await`, and
## that call then returns immediately — the step runs with no wait at all. Not hypothetical:
## every `_await_settle` call site in this runner was originally bare, so the post-burst
## chops of the rate-limit step left in the SAME frame as the burst that had just emptied
## the peer's token bucket, and the step blamed the limiter for its own missing wait (see
## ROADMAP.md Phase 39, criterion 10, and `_step_rate_bucket`).
##
## Static and pure, and it takes the source as LINES, for one reason: the synchronous suite
## cannot host this runner (it has no frames to yield), but it CAN assert this rule on
## synthetic input — and the runner points the same function at its OWN source at start-up
## (`_self_audit`), so the rule is enforced on every harness boot rather than only in review.
## A line whose stripped form begins with `_await_` is a bare call; the function's own
## `func _await_…` definition cannot match, because it begins with `func`.
static func unawaited_waits(lines: PackedStringArray) -> PackedStringArray:
	var offenders: PackedStringArray = PackedStringArray()
	for i in lines.size():
		var line := lines[i].strip_edges()
		if line.begins_with("_await_") or line.begins_with("h._await_"):
			offenders.append("%d" % (i + 1))
	return offenders

## Deterministic in-reach targets: every tree within `reach` of `origin` (XZ distance,
## which is where trees actually move in the world), sorted by tree id. `origin` is
## RENDEZVOUS and the tree table is deterministic, so a host and a client with no side
## channel pick the same ids.
static func in_reach_targets(trees: Array, origin: Vector3, reach: float, count: int) -> Array:
	var ids: Array = []
	for t in trees:
		if not (t is Dictionary):
			continue
		var pos: Variant = t.get("position", Vector3.ZERO)
		if pos is Vector3 and _xz_distance(pos as Vector3, origin) <= reach:
			ids.append(str(t.get("tree_id", "")))
	ids.sort()
	while ids.size() > count:
		ids.pop_back()
	return ids

## #429 — true once `trees` holds the full in-reach set. `_step_chop_in_reach` waits on this, so a side whose
## origin-chunk trees land after the step starts waits for them rather than reporting no target.
static func targets_ready(trees: Array, origin: Vector3, reach: float, count: int) -> bool:
	return in_reach_targets(trees, origin, reach, count).size() >= count

## The first tree beyond `beyond` on the XZ plane — the out-of-reach target. Sorted by
## tree id, so both processes agree without a side channel, and id-sorted rather than
## "farthest" so a few units of difference between the two sides' view of the world
## cannot change the answer.
static func beyond_reach_target(trees: Array, origin: Vector3, beyond: float) -> String:
	var ids: Array = []
	for t in trees:
		if not (t is Dictionary):
			continue
		var pos: Variant = t.get("position", Vector3.ZERO)
		if pos is Vector3 and _xz_distance(pos as Vector3, origin) > beyond:
			ids.append(str(t.get("tree_id", "")))
	ids.sort()
	return str(ids[0]) if ids.size() > 0 else ""

## Horizontal distance — the reach guard measures the full 3D distance, so this is
## deliberately the SMALLER number: a target selected here is inside reach whichever way
## the client's body ends up standing.
static func _xz_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x, a.z).distance_to(Vector2(b.x, b.z))

# ---------------------------------------------------------------------------
# Runner
# ---------------------------------------------------------------------------

## Drive the scenario for `role` ("host" or "client"), then quit this process. `root` is
## the GameRoot: the harness runs from `GameRoot._ready()` with every slice built and
## wired, and boots the ONE boot half its role needs (see the call site) so the
## production boot path is what is under test rather than a harness-only arrangement.
## Phase 129 — latched when this process is sent a heat-burn (the effect lasts 8 s; a slow client may come
## to the step after it ran out).
var _burn_seen: bool = false
var _paralysis_seen: bool = false

func _on_status_seen(_target: String, effects: Array) -> void:
	for e in effects:
		if e is Dictionary and e.get("effect", "") == "heat_burn":
			_burn_seen = true
		if e is Dictionary and e.get("effect", "") == "paralysis":
			_paralysis_seen = true

func run(root: Node, role: String) -> void:
	GameBus.status_effects_synced.connect(_on_status_seen)
	_root = root
	_role = role
	# The chop guard's decision IS the bus signal, so observing it is how this side sees
	# an intent the reach check let through. Connected (not watching a payload) so the
	# observation cannot be faked by the other side: only the host's own router emits it.
	GameBus.tree_chop_requested.connect(_on_chop_requested)
	GameBus.work_started.connect(func(_key: String, duration: float, _action: String, _material: String) -> void: _work_dur = duration)
	# Deaths are observed the same way, and for the same reason (see `_deaths`).
	GameBus.player_died.connect(_on_player_died)
	# `/heal` landings are counted over the whole run too (see `_admin_heals`).
	GameBus.admin_healed.connect(_on_admin_healed)
	# Chat lines and teleports are observed over the whole run, like deaths (see `_chat_seen`).
	GameBus.chat_posted.connect(_on_chat_posted)
	GameBus.system_message.connect(_on_system_message)
	# Phase 204 — every clan view this side receives, as it came off the wire (see `_clan_views`).
	GameBus.own_state_synced.connect(_on_own_state_clan)
	# Phase 131 — the two processes read different languages, so a keyed host line is checked by key
	# and by what it renders to in THIS process's locale.
	TranslationServer.set_locale("pt_BR" if role == "client" else "en")
	GameBus.player_teleport.connect(_on_player_teleport)
	# Phase 181 — the scenario creates characters through the intent, not the screen: a screen up from the
	# first frame would hold the client's body for every step before the creation one.
	_root._creation_wiring.offered = true
	GameBus.character_creation_resolved.connect(_on_creation_resolved)
	print(format_line("ready", "ok", role))
	var profile: String = _root._networking.net_profile
	_time_scale = _root._networking.link_time_scale()
	print(format_line("profile", "ok", profile if profile != "" else "loopback"))
	if _root._networking.emulator_bandwidth_kbps > 0.0:
		_root._creature.delta_interval = CreatureSlice.THROTTLED_SYNC_INTERVAL
	GameBus.creature_state_changed.connect(func(_i: String, _c: String, _s: String, _p: Dictionary) -> void: _creature_deltas += 1)
	print(format_line("plan", "ok", plan_detail()))
	if not _self_audit():
		return
	if _role == "host":
		_fresh_save_dir()
		# Phase 238: the scenario's geometry (RENDEZVOUS on a ~2 m spawn plain, the far peer 100 km east on
		# creature land, a half-lap creature probe) is the 40,000 km planet's, so the host plays a pre-238
		# world, as the suite does (`pin_legacy_world`). The client adopts it from the join snapshot.
		TerrainSlice.set_world_circumference(40000.0, false)
		_pin_world_seed()
		if _failed:
			return
		_root._boot_server()
		# Every scenario step stands its peer at RENDEZVOUS (the pinned seed's tree chunk), so a
		# join WITHOUT a friend code is placed there; the friend-code step uses the real placer.
		_root._registry.set_spawn_placer(func(player_id: String, code: String) -> Dictionary:
			if code == "":
				return { "position": RENDEZVOUS, "source": "search", "message": "" }
			return _root._peer_wiring.place_new_player(player_id, code))
		# Booting adopts the seed of any world record on disk, which silently replaces the
		# pinned one; a run on the wrong seed would fail for an unrelated reason.
		if int(_root._terrain.get_world_seed()) != _pinned_seed:
			push_error("net-harness: the pinned world seed %d was replaced by a world record (%d)"
					% [_pinned_seed, int(_root._terrain.get_world_seed())])
			_failed = true
			_finish()
			return
	else:
		# The client's own `_broadcast_state()` is switched OFF for the run: it emits
		# `player_state_sync_requested` every 30 physics ticks with wherever the local
		# body happens to be standing, which would fight the ONE position report the
		# scenario needs the host to hold (see `_report_position`). This is the same
		# switch a headless boot uses, and it touches presentation only — the body's
		# liveness and its respawn countdown, which the reconnect step asserts on, are
		# unaffected.
		_root._player.render_visuals = false
		# Mirror `game_root._boot_client()`, with the SPOOFED id in place of the cached
		# one. Deliberately not `_boot_client()`: that reads the persisted identity, and
		# the first join is the one the identity claim is about.
		_root._networking.claimed_player_id = SPOOFED_ID
		var err: Error = LateSteps.join_host(self)
		_root._snapshot_pending = true
		if err != OK:
			_report("handshake", "fail", "join_failed")
			_finish()
			return
	await _step_handshake()
	await _step_snapshot_complete(); await LateSteps.new().lan_discovery(self)   # Phase 297
	await _capture_spare_target()
	await _step_chop_in_reach()
	await _step_chop_out_of_reach()
	await _step_tree_cleared()
	await _step_sand_settles()
	await _step_packet_cap()
	await _step_rate_bucket()
	await _step_clock_synced()
	await _step_weather_override()
	await _step_status_effect()
	await _step_paralysis_holds()
	await _step_station_needs_item()
	await _step_inventory_owner(); await LateSteps.new().held_item_synced(self)
	await _step_research_points_owner()
	await _step_chat_relayed()
	await _step_join_line_localized()
	await _step_admin_teleport()
	await _step_waystone_travel()
	await _step_bed_spawn()
	await _step_settlement()
	await _step_settlement_project()
	await _step_clan_roster()
	await _step_private_message()
	await _step_non_admin_refused()
	await _step_equipment_recorded()
	await _step_equipment_delivered()
	await _step_peer_damage_floor()
	await _step_reconnect_alive()
	await _step_disconnect_evicts()
	await _step_far_peers_simulated()
	await _step_spawn_near_friend()
	await _step_chunk_record_synced()
	await _step_frontier_record_synced()
	await _step_fold_carries_creatures()
	await _step_creature_far_delta()
	await _step_peer_attack_animated()
	await LateSteps.new().work_anim_synced(self)
	await _step_death_landing_synced()
	await _step_gesture_synced()
	await _step_carcass_synced()
	await _step_admin_moves_synced()
	await _step_attributes_synced()
	await LateSteps.new().creation_skip_button(self)
	await _step_create_character(); await LateSteps.new().remote_player_body(self); await LateSteps.new().remote_walk_smooth(self)
	await LateSteps.new().title_choice(self)
	await LateSteps.new().creation_button_synced(self)
	await _step_world_regen_synced()
	await _step_structure_damage()
	await LateSteps.new().chest_take_refused(self)
	await LateSteps.new().book_teaches_client(self)
	await LateSteps.new().mount_dismount(self)
	await _step_self_respawn()
	await LateSteps.new().loose_pick_synced(self); await LateSteps.new().station_from_hotbar(self); await LateSteps.new().station_craft(self); await LateSteps.new().predicted_edit(self); await LateSteps.new().dig_brush_synced(self); await LateSteps.new().ground_flatten_synced(self); await LateSteps.new().ground_flatten_host(self); await LateSteps.new().road_walk_synced(self); await LateSteps.new().client_attack_lands(self); await LateSteps.new().client_loot_synced(self); await LateSteps.new().market_names_seller(self); await LateSteps.new().character_roster(self); await LateSteps.new().planet_bake_fetch(self); await LateSteps.new().menu_join(self); await LateSteps.new().version_refused(self)
	_finish()

## End this process, with the run's own verdict carried in the exit code.
##
## The harness quits itself (the driver deliberately passes no `--quit`), so the exit code
## is the one thing the driver's process check can read, and it used to mean only "did not
## crash": a scenario whose step reported `fail` still exited 0. The driver also reads the
## `fail` line, so this is a second statement of the same fact rather than the only one —
## but a CI wrapper (or a human) reaches for the exit code FIRST, and a failing scenario
## that reports success there is the wrong answer to give the cheapest question.
func _finish() -> void:
	var capped: bool = _root._networking.emulator_bandwidth_kbps > 0.0
	# Phase 150 — a throttled creature sync still has to run on a capped link: no delta at all fails.
	# The host counts the deltas its broadcast emitted (sent), the client the ones it applied
	# (received), so each side's number means something and either side can starve the run.
	var starved: bool = capped and _creature_deltas == 0
	if starved:
		_failed = true
	var deltas_kind := "received" if _role == "client" else "sent"
	print(format_line("link", "fail" if starved else "ok", "retransmits-%d dropped-%d creature_deltas_%s-%d" % [
		int(_root._networking.emulator_retransmits), int(_root._networking.emulator_dropped), deltas_kind, _creature_deltas]))
	print(format_line("done", "ok", _role))
	get_tree().quit(1 if _failed else 0)

## Audit this file's own source before either peer boots: no `_await_…` call may be bare
## (see `unawaited_waits`). Returns false — and ends the run with a non-zero exit — when the
## audit fails, because a scenario whose waits are no-ops reports on a run that did not
## happen. Source that is not on disk (an exported build ships bytecode) reports `skipped`:
## an audit that could not run is not a pass, and saying which of the two happened is the
## whole value of running it here rather than trusting the file to stay correct.
func _self_audit() -> bool:
	var src := _own_source_lines()
	if src.is_empty():
		print(format_line("self_audit", "ok", "source-not-on-disk-skipped"))
		return true
	var offenders := unawaited_waits(src)
	if offenders.is_empty():
		print(format_line("self_audit", "ok", "awaits-present"))
		return true
	_report("self_audit", "fail", "bare-await-call-at-" + "-".join(offenders))
	_finish()
	return false

## This runner's own source as lines (each file that is readable off disk), or an empty array when neither is.
func _own_source_lines() -> PackedStringArray:
	var text := ""
	for path in ["res://src/tests/net_harness.gd", "res://src/tests/net_harness_steps.gd"]:
		var f := FileAccess.open(path, FileAccess.READ)
		if f != null:
			text += f.get_as_text() + "\n"
	return PackedStringArray() if text == "" else text.split("\n")

# ---------------------------------------------------------------------------
# Steps
# ---------------------------------------------------------------------------

## Step 1 — the handshake, and the identity rule with it.
##
## Client: presents an id it does not own; asserts the host bound it to something else.
## Host: binds the connection, and asserts the bound id is NOT the claimed one — the
## acting identity comes from the CONNECTION, never from the payload's claim.
func _step_handshake() -> void:
	if _role == "host":
		var ok: bool = await _await_until(func(): return _discover_peer() != 0, _step_timeout())
		if not ok:
			_report("handshake", "fail", "no_peer_bound")
			return
		var bound := _bound_id()
		_bound_player_id = bound
		_report("handshake", verdict(bound != SPOOFED_ID, true),
			"identity-from-connection" if bound != SPOOFED_ID else bound)
		return
	# The client's counterpart is the host, which is ENet peer 1 to every peer it serves.
	_bound_peer = 1
	# The predicate has to wait for the answer, not merely for a non-empty value: the
	# harness itself wrote SPOOFED_ID into `claimed_player_id` before joining, so
	# "non-empty" was already true and the step would report the CLAIM as though it were
	# the host's answer.
	var assigned_ok: bool = await _await_until(
		func(): return str(_root._networking.claimed_player_id) not in ["", SPOOFED_ID],
		_step_timeout())
	if not assigned_ok:
		_report("handshake", "fail", "no_identity_assigned")
		return
	var assigned := str(_root._networking.claimed_player_id)
	_report("handshake", verdict(assigned != SPOOFED_ID, true),
		"identity-from-connection" if assigned != SPOOFED_ID else assigned)

## Step 2 — the chunked snapshot completes across real packets.
##
## The world snapshot is far larger than `SNAPSHOT_CHUNK_SIZE`, so it genuinely arrives
## as several reliable packets that the CLIENT has to reassemble in order. The host
## proves it sent them; the client proves it consumed them (buffer drained, world
## applied), which is reassembly working with the transport's own ordering rather than a
## test's.
func _step_snapshot_complete() -> void:
	if _role == "host":
		var snap_ok: bool = await _await_until(func(): return _root._networking._next_snapshot_id >= 1, _step_timeout())
		_report("snapshot_complete", verdict(snap_ok, true), "reassembled" if snap_ok else "no_snapshot_sent")
		return
	var ok: bool = await _await_until(
		func(): return not _root._snapshot_pending and _root._networking._snapshot_buffer.is_empty() and not _root._voxel.get_heightmaps().is_empty(),
		_step_timeout())
	_report("snapshot_complete", verdict(ok, true), "reassembled" if ok else "incomplete")

## Step 3 — the reach guard, passing half.
##
## The client reports a position and names a tree inside reach. The tree's position is
## resolved on the HOST, from the host's own TreeSlice — the intent carries an id and
## nothing else — so a pass here means the host measured against its own evidence.
##
## #429 — the origin chunk's trees can land on either side after the step starts (the client's
## tree table is seeded from the snapshot, the host's when its chunk build attaches), and reading
## `_targets()` at that instant failed the step as `no_in_reach_target` on the client and
## `not_consumed` on the host. Both sides now wait, bounded by `_step_timeout()`, for the full
## target set, and a miss reports what the side saw. The host's wait for the chop covers the
## client's own target wait on top of the chop itself.
func _step_chop_in_reach() -> void:
	var have: bool = await _await_until(func(): return targets_ready(_shared_trees(), RENDEZVOUS, TARGET_REACH, TARGETS_NEEDED), _step_timeout())
	var targets := _targets()
	if not have:
		_report("chop_in_reach", "fail", "no_in_reach_target-origin%d-reach%d" % [_shared_trees().size(), targets.size()])
		return
	var t := str(targets[0])
	if _role == "host":
		var ok: bool = await _await_until(func(): return _chop_count(t) >= 1 and _yaw.has(t), _step_timeout() * 2.0)
		await _await_settle(1.0)
		# The gate is proven here; later steps probe the wire with bare chop intents, so the host stops gating.
		_root._networking.get_meta("work_host").enforce = false
		_report("chop_in_reach", verdict(ok and _chop_count(t) == 1, true), (t + "-" + _yaw.token(t)) if ok and _chop_count(t) == 1 else ("not_consumed" if not ok else "early_claim_accepted"))
		return
	_report_position()
	await _await_settle(1.0)
	_work_dur = 0.0
	GameBus.work_start_requested.emit("tree", t, Vector3.ZERO, Vector3.UP, {}, "")
	if not await _await_until(func(): return _work_dur > 0.0, _step_timeout()):
		_report("chop_in_reach", "fail", "no_work_started")
		return
	GameBus.tree_chop_requested.emit(t, "")   # forged early completion
	await _await_settle(_work_dur + 1.0)
	GameBus.tree_chop_requested.emit(t, "")
	await _await_until(func(): return _yaw.has(t), 3.0)
	_report("chop_in_reach", "ok" if _yaw.token(t) != "noyaw" else "fail", t + "-" + _yaw.token(t))

## Step 4 — the reach guard, refusing half: a chop of a tree the peer cannot reach is
## dropped, and nothing else about the peer changes.
func _step_chop_out_of_reach() -> void:
	# Phase 42 review — wait (bounded) for this side's own table to carry a distant tree before judging the guard.
	var found: bool = await _await_until(
		func(): return beyond_reach_target(_trees(), RENDEZVOUS, TARGET_BEYOND) != "",
		_step_timeout())
	var t := beyond_reach_target(_trees(), RENDEZVOUS, TARGET_BEYOND)
	if not found or t == "":
		_report("chop_out_of_reach", "fail", "no_distant_tree")
		return
	if _role == "host":
		await _await_settle(_absence_window())
		# A chop that DID land here means the guard let an out-of-reach intent through —
		# so the tree's position is the evidence, and this side reads it from its own
		# TreeSlice rather than from anything the peer said.
		var leaked := _any_beyond_consumed()
		_report("chop_out_of_reach", verdict(leaked, false),
			"none_seen" if not leaked else "consumed_out_of_reach")
		return
	_report_position()
	await _await_settle(0.5)
	GameBus.tree_chop_requested.emit(t, "")
	await _await_settle(1.5)
	_report("chop_out_of_reach", "refused", t)

## Step 5 — the inbound size cap.
##
## The same intent is sent twice, naming two DIFFERENT trees: once padded far past
## `MAX_CLIENT_PACKET_BYTES` (the host must refuse it WITHOUT disconnecting the peer) and
## once at normal size (which must be consumed). Asserting both halves is what separates
## "the cap works" from "everything from this peer is being dropped", and the two trees are
## dedicated to this step so the absence half is exact — `targets[1]` is never named
## anywhere else, so if it was ever consumed the cap leaked.
func _step_packet_cap() -> void:
	var targets := _targets()
	if targets.size() < 3:
		_report("packet_cap", "fail", "no_targets")
		return
	var oversized := str(targets[1])
	var normal := str(targets[2])
	if _role == "host":
		var ok: bool = await _await_until(func(): return _chop_count(normal) >= 1, _step_timeout())
		var over_seen := _chop_count(oversized) > 0
		var alive := _live_bound_id() != ""
		_report("packet_cap", verdict(ok and not over_seen and alive, true),
			normal if (ok and not over_seen and alive) else "oversized_leaked")
		return
	_report_position()
	await _await_settle(1.0)
	# 9000 chars of padding on top of the intent's own JSON: unambiguously over the 8192 cap.
	GameBus.packet_send_requested.emit(1, {
		"type": "tree_chop_intent", "tree_id": oversized, "pad": "x".repeat(9000),
	})
	await _await_settle(1.0)
	GameBus.tree_chop_requested.emit(normal, "")
	await _await_settle(1.5)
	_report("packet_cap", "ok", normal)

## Step 6 — the per-peer token bucket.
##
## A burst of 300 packets in one frame must be throttled (the bucket empties, so most of
## the burst is dropped) and the steady stream that follows must still get through. The host
## reads its OWN bucket for the peer, which is the authoritative statement of what it did
## with the burst; the same tree is chopped AGAIN after the burst, so the second consumption
## is the proof that the peer was neither disconnected nor starved by it.
func _step_rate_bucket() -> void:
	var targets := _targets()
	if targets.size() < 3:
		_report("rate_bucket", "fail", "no_targets")
		return
	var t := str(targets[2])
	if _role == "host":
		_min_tokens = 1.0e9
		var ok: bool = await _await_until(func(): return _steady_check(t), _step_timeout())
		var throttled: bool = _min_tokens < _root._networking.RATE_BUCKET_CAPACITY
		# The live token count is reported alongside the minimum: the minimum says the burst
		# emptied the bucket, and this one says whether the limiter was still the reason the
		# steady stream was missing when the deadline ran out (see the client half).
		var live_tokens: int = int(float(
			_root._networking._rate_buckets.get(_peer_id(), {}).get("tokens", -1.0)))
		_report("rate_bucket", verdict(ok and throttled, true),
			t if (ok and throttled) else "burst_not_throttled_or_steady_lost-steady%d-min%d-now%d" % [
				_chop_count(t), int(_min_tokens), live_tokens])
		return
	_report_position()
	await _await_settle(1.0)
	# The burst rides `player_moved`, NOT an unknown type: the point is the token bucket,
	# which polices the CHANNEL before the payload is parsed (`_allow_packet` runs ahead of
	# `_parse` in `_rpc_c2h`), and an unknown type would have the host emit 300 warnings
	# with stack traces — a log storm that stalls the host's main loop for seconds and
	# gets the peer dropped by ENet's own silence timeout, so the subject of the step would
	# look broken while it was working. RENDEZVOUS in each packet keeps the position the
	# reach guard measures against pinned while the burst is drained.
	#
	# Sent in BATCHES across frames rather than 200 RPCs in one frame: the bucket is what
	# must overflow, and pushing that much through ENet's reliable channel in a single poll
	# killed the connection outright (observed: the host's transport map emptied and every
	# later step reported no bound peer). What is under test is the rate limiter, not
	# ENet's send path, so the burst is spread over frames and still empties the bucket
	# (200 packets against a 120-token capacity).
	for _batch in range(10):
		for _i in range(20):
			GameBus.packet_send_requested.emit(1, {
				"type": "player_moved",
				"position": [RENDEZVOUS.x, RENDEZVOUS.y, RENDEZVOUS.z],
			})
		await get_tree().process_frame
	# Long enough for the burst to clear and the bucket to refill: the step is about the
	# steady stream NOT being starved, so the chop has to arrive after the burst rather
	# than inside it. Sent three times, spaced, and the host needs only ONE of them — the
	# host's frame can still be draining the burst while the first arrives, and the claim
	# under test is "the stream that follows is not starved", not "the very next packet
	# counts".
	await _await_settle(3.0)
	for _i in range(3):
		GameBus.tree_chop_requested.emit(t, "")
		await _await_settle(1.5)
	_report("rate_bucket", "ok", t)

## Step 7 — an owner-scoped inventory sync reaches the owner alone.
##
## The host emits the sync the way its own slices do, naming the peer's player id. It
## must arrive at that peer's client (whose pack is the local bucket there) and must NOT
## touch the host's own bucket — one process holds many per-player inventories on the
## same global bus, which is exactly the Phase 37 clobber this pins.
func _step_inventory_owner() -> void:
	if _role == "host":
		var owner_pid := _bound_id()
		if owner_pid == "":
			# The peer id and the size of the live transport map are in the detail on
			# purpose: "no owner" alone cannot distinguish a scenario bug (asking the wrong
			# peer) from a dead connection (the mapping this peer id belonged to is gone).
			_report("inventory_owner", "fail", "no_owner-peer%d-live%d" % [
				_bound_peer, _root._networking._player_ids.size()])
			return
		# The host's own pack is compared BEFORE and AFTER rather than against zero: a
		# dedicated server boots with the local player's SAVED record restored, so its
		# inventory is not empty and "the item is absent" would fail for reasons that have
		# nothing to do with the sync under test. What the step has to show is that the
		# sync changed the OWNER's pack and left this one alone.
		var before: int = int(_root._inventory.get_contents().get(PROBE_ITEM, 0))
		GameBus.inventory_synced.emit(owner_pid, { PROBE_ITEM: 3 }, {})
		var settled: bool = await _await_until(func(): return true, 1.0)
		var after: int = int(_root._inventory.get_contents().get(PROBE_ITEM, 0))
		_report("inventory_owner", verdict(settled and after == before, true),
			"owner-only" if after == before else "host_bucket_clobbered-%d-to-%d" % [before, after])
		return
	var ok: bool = await _await_until(func(): return _root._inventory.get_contents().has(PROBE_ITEM), _step_timeout())
	_report("inventory_owner", verdict(ok, true), "owner-only" if ok else "sync_never_arrived")

## Phase 124 — research points reach the owning client alone. The host pays the bound
## peer's player a craft through the same hook a resolved craft uses (`note_craft`: the
## fabric's craft points plus the first-craft bonus); the balance must arrive at that
## peer's client through `research_points_synced`, and the host's own balance must not move.
func _step_research_points_owner() -> void:
	var want: int = int(_root._technology.points_for("craft")) + int(_root._technology.points_for("firstCraftOfRecipe"))
	if _role == "host":
		var owner_pid := _bound_id()
		if owner_pid == "":
			_report("research_points_owner", "fail", "no_owner-peer%d" % _bound_peer)
			return
		var before: int = int(_root._technology.get_points())
		var granted: int = int(_root._technology.note_craft("RecipeFerriteIngot", owner_pid))
		var ok: bool = await _await_until(func(): return true, 1.0)
		var after: int = int(_root._technology.get_points())
		_report("research_points_owner", verdict(ok and granted == want and after == before, true),
			"owner-only" if (granted == want and after == before) else "host_balance_moved-%d-to-%d-granted%d" % [before, after, granted])
		return
	var got: bool = await _await_until(func(): return int(_root._technology.get_points()) == want, _step_timeout())
	_report("research_points_owner", verdict(got, true),
		"owner-only" if got else "sync_never_arrived-%d" % int(_root._technology.get_points()))

## Every chat line this side saw, whole run: `{ channel, sender, text, target }`.
var _chat_seen: Array = []
## Every teleport this side was handed, whole run: `{ chunk, local }`.
var _teleports_seen: Array = []

func _on_chat_posted(channel: String, sender: String, text: String, target: String) -> void:
	_chat_seen.append({ "channel": channel, "sender": sender, "text": text, "target": target })

## Phase 131 — a keyed host line, kept with the text it renders to in this process's locale.
func _on_system_message(key: String, args: Array, target: String) -> void:
	_chat_seen.append({ "channel": "system", "sender": "", "text": I18n.render(I18n.msg(key, args)), "key": key, "target": target })

func _on_player_teleport(pos: Dictionary) -> void:
	_teleports_seen.append(pos)

func _chat_line(channel: String, needle: String, target: String) -> Dictionary:
	for m in _chat_seen:
		var hit: bool = str(m.get("key", "")) == needle.trim_prefix("key:") if needle.begins_with("key:") else str(m["text"]).contains(needle)
		if m["channel"] == channel and m["target"] == target and hit:
			return m
	return {}

const CHAT_PROBE := "hello from the harness"

## Step 7c — Phase 101: the client's plain line reaches both roles with the same sanitised text, said
## by the client's handle. The packet carries only text, so no name it claimed can be the sender.
func _step_chat_relayed() -> void:
	if _role == "client":
		_root._chat.submit(CHAT_PROBE + "\u0001!")
	var ok: bool = await _await_until(func(): return not _chat_line("chat", CHAT_PROBE, "").is_empty(), _step_timeout())
	var line := _chat_line("chat", CHAT_PROBE, "")
	var sender := str(line.get("sender", ""))
	var named := sender != "" and sender != SPOOFED_ID and not sender.begins_with("player_")
	if _role == "host":
		named = named and sender == _root._registry.public_handle(_bound_id())
	var same := str(line.get("text", "")) == CHAT_PROBE + "!"
	_report("chat_relayed", verdict(ok and named and same, true),
		"relayed-by-handle" if (ok and named and same) else "not_relayed-ok%d-named%d-same%d" % [int(ok), int(named), int(same)])

## Step 7c2 — Phase 131: the host announces the joined player as a keyed line; the host (`en`) and the
## client (`pt_BR`) each render it in their own language from the same key + args.
func _step_join_line_localized() -> void:
	var want := "entrou no mundo." if _role == "client" else "joined the world."
	if _role == "host":
		_root._chat._last_join_announce.clear()   # the handshake already announced it; the throttle would swallow this one
		_root._chat.announce_joined(_bound_id())
	var ok: bool = await _await_until(func(): return str(_chat_line("system", "key:chat.player_joined", "").get("text", "")).ends_with(want), _step_timeout())
	_report("join_line_localized", verdict(ok, true), "rendered-in-own-locale" if ok else "not_localized")

## Step 7d — Phase 101: the host runs `/bring <client handle>`; the client's body lands within 1 m of
## the host's, and the host then sees the client's next position report from there.
func _step_admin_teleport() -> void:
	if _role == "host":
		# Let the client count the teleports it has already seen first, so this /bring is never one it counts as old.
		await _await_settle(1.0 * _time_scale)
		var target := _bound_id()
		var peer := _peer_id()
		var handle: String = _root._registry.public_handle(target)
		var here: Dictionary = _root._player.get_world_pos()
		_root._chat.handle_intent("/bring " + handle, "")
		var ok: bool = await _await_until(func():
			var seen: Dictionary = _root._networking.get_last_known_exact(peer)
			return not seen.is_empty() and seen["chunk"] == here["chunk"] \
				and (seen["local"] as Vector3).distance_to(here["local"]) < 1.0, _step_timeout() * 3.0 + 3.0)   # the client waits for its home chunk, the landing chunk and a 2.5 s settle one after another, each up to a step timeout
		_report("admin_teleport", verdict(ok, true), "landed-within-1m" if ok else "no_landing")
		return
	# Phase 125 — home is recorded once the body stands on loaded ground, not at the instant the step starts.
	# Only a teleport during this step is the /bring: on wan_bad, out-of-order reports make the host pull the body
	# back earlier, so the list may already hold an old pull-back when the step starts.
	var before := _teleports_seen.size()
	var home_loaded: bool = await _await_until(func(): return _root._chunk_manager.is_chunk_built(_root._player.get_world_pos()["chunk"]), _step_timeout())
	var home: Dictionary = _root._player.get_world_pos()
	var got: bool = await _await_until(func(): return _teleports_seen.size() > before, _step_timeout())
	var near := false
	_report_actual = true
	# The teleport taken can still be a pull-back the host's speed check sent before the /bring (wan_bad delivers it
	# late, after this step started), with the /bring itself still in flight: the body then reported from the wrong
	# spot and went home before the /bring landed, and the host waited out its timeout while every later step failed.
	# So a teleport that arrives while the body settles is the newer word: land on it and settle again.
	var taken := before
	for attempt in 4:
		if _teleports_seen.size() <= taken:
			break
		taken = _teleports_seen.size()
		var want: Dictionary = _teleports_seen.back()
		# The landing is only meaningful once the destination chunk is loaded under the body, so `near`
		# is judged after that wait and never latched from the pre-load position.
		var loaded: bool = await _await_until(func(): return _root._chunk_manager.is_chunk_built(want["chunk"]), _step_timeout())
		var at: Dictionary = _root._player.get_world_pos()
		near = loaded and at["chunk"] == want["chunk"] and (at["local"] as Vector3).distance_to(want["local"]) < 1.0
		_report_position()
		await _await_settle(2.5 * _time_scale)
	if not got:
		_report_position()
		await _await_settle(2.5)
	_report_actual = false
	_report_position()
	# Send the client back to where it was, so the steps after this one start from the usual place, and
	# check it got there.
	GameBus.player_teleport.emit(home)
	var back: bool = await _await_until(func():
		var now_at: Dictionary = _root._player.get_world_pos()
		return now_at["chunk"] == home["chunk"] and (now_at["local"] as Vector3).distance_to(home["local"]) < 1.0, _step_timeout())
	var all_ok: bool = home_loaded and got and near and back
	_report("admin_teleport", verdict(all_ok, true),
		"landed-within-1m" if all_ok else "no_landing-home%d-got%d-near%d-back%d" % [int(home_loaded), int(got), int(near), int(back)])
	await _await_settle(1.0)

## Step 7d2 — Phase 125: the host puts two waystones 80 m apart, the first under the client, attunes the
## client to both and stocks the fare; the client asks to travel from the first to the second over the
## socket. The client lands at the second stone and the host sees its next report from there.
const WAYSTONE_GAP_M := 80.0
## Host: where the client stood before the waystone step sent it 80 m away (it teleports home after).
var _client_home_exact: Dictionary = {}

func _step_waystone_travel() -> void:
	# The client was just sent home by the step before: let its reports settle so the stone sits where it stands.
	# Scaled with the link: on a slow link the host's last known position lags the teleport by seconds, and a
	# stone placed at the stale spot is out of reach of the client forever.
	await _await_settle(3.0 * _time_scale)
	# The client reports RENDEZVOUS while its body stood elsewhere (the /bring's landing, then home), so the host's
	# speed check walks the body back to it in pull-backs a second apart. A stone placed mid-walk is left behind by
	# the next pull-back (wan_bad: every run). Both sides wait for the walk to end with the body at RENDEZVOUS.
	var rendezvous: Dictionary = WorldPos.from_world(RENDEZVOUS.x, RENDEZVOUS.y, RENDEZVOUS.z)
	if _role == "host":
		var target := _bound_id()
		var peer := _peer_id()
		await _await_until(func():
			var at: Dictionary = _root._networking.get_last_known_exact(peer)
			return not at.is_empty() and at["chunk"] == rendezvous["chunk"] and (at["local"] as Vector3).distance_to(rendezvous["local"]) < 1.0, _step_timeout())
		var got_exact: bool = await _await_until(func(): return not _root._networking.get_last_known_exact(peer).is_empty(), _step_timeout())
		var seen: Dictionary = _root._networking.get_last_known_exact(peer)
		if not got_exact or seen.is_empty():
			_report("waystone_travel", "fail", "no_client_position")
			return
		_client_home_exact = seen
		var base: Vector3 = WorldPos.to_scene(seen, seen["chunk"])
		var a: String = _root._station.place_station("waystone", base)
		var b: String = _root._station.place_station("waystone", base + Vector3(WAYSTONE_GAP_M, 0.0, 0.0))
		_root._waystones.note_exact(a, seen)
		var dest := { "chunk": seen["chunk"], "local": (seen["local"] as Vector3) + Vector3(WAYSTONE_GAP_M, 0.0, 0.0) }
		_root._waystones.note_exact(b, WorldPos.normalized(dest))
		_root._registry.record_waystones(target, [a, b])
		# Push the list to the client as an attune would: it names the stones from this sync.
		GameBus.waystones_synced.emit(target, _root._registry.get_waystones(target))
		_root._registry.get_inventory(target).add_item(_root._waystones.rules()["costItem"], 5)
		var want: Dictionary = WorldPos.normalized(dest)
		var ok: bool = await _await_until(func():
			var now_at: Dictionary = _root._networking.get_last_known_exact(peer)
			return not now_at.is_empty() and now_at["chunk"] == want["chunk"] \
				and (now_at["local"] as Vector3).distance_to(want["local"]) < 2.0, _step_timeout())
		_report("waystone_travel", verdict(ok, true), "travelled-to-second-stone" if ok else "no_travel")
		return
	# No pull-back for a second: the walk is over. The body then stands where it reports (RENDEZVOUS), on the stone.
	var quiet := { "seen": _teleports_seen.size(), "ms": Time.get_ticks_msec() }   # a lambda captures locals by value
	await _await_until(func():
		if _teleports_seen.size() != int(quiet["seen"]):
			quiet["seen"] = _teleports_seen.size()
			quiet["ms"] = Time.get_ticks_msec()
		return Time.get_ticks_msec() - int(quiet["ms"]) >= int(1500.0 * _time_scale), _step_timeout())
	GameBus.player_teleport.emit(rendezvous)
	var home: Dictionary = _root._player.get_world_pos()
	# The two stones are the ones the host attuned this client to, read from the synced attunement list
	# rather than assuming the host's station counter started at zero. The list is sorted as text, so the
	# order of placement (first stone at the client, second 80 m on) comes from the id's number.
	if not await _await_until(func(): return _root._waystones._view.size() >= 2, _step_timeout()):
		_report("waystone_travel", "fail", "no_attunements_synced")
		return
	var ids: Array = (_root._waystones._view as Array).duplicate()
	ids.sort_custom(func(x, y): return int(str(x).get_slice("_", 1)) < int(str(y).get_slice("_", 1)))
	var from_id := str(ids[ids.size() - 2])
	var to_id := str(ids[ids.size() - 1])
	var before := _teleports_seen.size()
	var tries := 0
	var got: bool = false
	while tries < int(_step_timeout()) and not got:
		GameBus.waystone_travel_intent.emit(from_id, to_id, "")
		tries += 1
		got = await _await_until(func(): return _teleports_seen.size() > before, 1.0)
	# The host checks the 80 m gap from its own record of the client; here the body must stand on the
	# exact landing the host sent.
	var near := false
	if got:
		var want: Dictionary = _teleports_seen.back()
		await _await_until(func(): return _root._chunk_manager.is_chunk_built(want["chunk"]), _step_timeout())
		var at: Dictionary = _root._player.get_world_pos()
		near = at["chunk"] == want["chunk"] and (at["local"] as Vector3).distance_to(want["local"]) < 1.0
	_report_actual = true
	_report_position()
	await _await_settle(2.5)
	_report_actual = false
	_report_position()
	_report("waystone_travel", verdict(got and near, true), "travelled-to-second-stone" if (got and near) else "no_travel-got%d-near%d" % [int(got), int(near)])
	GameBus.player_teleport.emit(home)
	await _await_settle(1.0)

## Phase 185 — the bed is the spawn point, host-owned and owner-only. The host hands the client a Bed; the
## client places it over the socket (an intent, not a local placement); the host records it and syncs it to
## that client alone (the host's own bed state must stay empty); the client's respawn then lands at the bed.
func _step_bed_spawn() -> void:
	await _await_settle(1.0 * _time_scale)
	if _role == "host":
		var target := _bound_id()
		if target == "":
			_report("bed_spawn", "fail", "no_owner")
			return
		var pack: Node = _root._registry.get_inventory(target)
		pack.add_item("Bed", 1)
		GameBus.inventory_synced.emit(target, pack.get_contents(), {})   # the client's pack, as a grant would
		var placed: bool = await _await_until(func(): return BedStore.of(_root._registry, target) != null, _step_timeout())
		var own_clean: bool = _root._bed_wiring._bed.is_empty() and BedStore.of(_root._registry, _root._registry.local_player_id) == null
		var item_gone: bool = _root._registry.get_inventory(target).get_item_count("Bed") == 0
		_report("bed_spawn", verdict(placed and own_clean and item_gone, true),
			"bed-spawn" if (placed and own_clean and item_gone) else "placed%d-owner_only%d-consumed%d" % [int(placed), int(own_clean), int(item_gone)])
		return
	if not await _await_until(func(): return _root._inventory.get_item_count("Bed") >= 1, _step_timeout()):
		_report("bed_spawn", "fail", "no_bed_item")
		return
	var tries := 0
	while tries < int(_step_timeout()) and _root._bed_wiring._bed.is_empty():
		# Feet height (the body's origin is 0.9 m above them), 1.5 m beside the body.
		GameBus.bed_place_intent.emit(Vector3(1.5, -0.9, 0.0), "")
		tries += 1
		await _await_until(func(): return not _root._bed_wiring._bed.is_empty(), 1.0)
	var bed: Dictionary = _root._bed_wiring._bed
	if bed.is_empty():
		_report("bed_spawn", "fail", "bed_never_synced")
		return
	var home: Dictionary = _root._player.get_world_pos()
	_root._player._respawn()
	var at: Dictionary = _root._player.get_world_pos()
	var near: bool = WorldPos.offset_between(at, bed).length() < 3.5
	_report("bed_spawn", verdict(near, true), "bed-spawn" if near else "respawn_missed_bed")
	GameBus.player_teleport.emit(home)
	await _await_settle(1.0)

## Phase 204 — the clan roster over the socket, checked on the wire. The host gives its own player Tailoring XP
## and founds a clan while the client is an outsider; the client must receive no view that shows it. The host
## invites the client, the client joins and must then receive the host's XP in its roster; the host raises it
## once more while the client is a member, and again after the client leaves, which the client must never see.
const CLAN_NAME := "Harness Clan"
const CLAN_SKILL := "Tailoring"
const CLAN_XP_OUTSIDER := 77
const CLAN_XP_MEMBER := 88
const CLAN_XP_LEFT := 99
## Client: every `clan_view` payload received, in order (raw `own_state_synced` data, not the slice's copy).
var _clan_views: Array = []

func _on_own_state_clan(data: Dictionary) -> void:
	if data.get("clan_view", null) is Dictionary:
		_clan_views.append((data["clan_view"] as Dictionary).duplicate(true))

## The roster row in `view` whose `CLAN_SKILL` XP is `xp` ({} when none): the host's, in this scenario.
static func _clan_row_with(view: Dictionary, xp: int) -> Dictionary:
	var mine: Variant = view.get("mine", {})
	if not (mine is Dictionary):
		return {}
	for row: Variant in ((mine as Dictionary).get("roster", []) as Array):
		if row is Dictionary and int(((row.get("skills", {}) as Dictionary).get(CLAN_SKILL, {}) as Dictionary).get("xp", -1)) == xp:
			return row
	return {}

func _clan_views_with(xp: int, from: int = 0) -> int:
	var n := 0
	for i in range(from, _clan_views.size()):
		if not _clan_row_with(_clan_views[i], xp).is_empty():
			n += 1
	return n

func _set_clan_xp(pid: String, xp: int) -> void:
	_root._registry.add_skill_xp(pid, CLAN_SKILL, xp - int(_root._registry.get_skill_xp(pid, CLAN_SKILL)))
	_root._clans.note_skills_changed(pid)

func _step_clan_roster() -> void:
	var clans: Node = _root._clans
	await _await_settle(1.0 * _time_scale)
	if _role == "host":
		var local: String = _root._registry.local_player_id
		var bound := _bound_id()
		_set_clan_xp(local, CLAN_XP_OUTSIDER)
		var found_why: String = clans.found(local, CLAN_NAME)
		await _await_settle(2.0 * _time_scale)   # four view ticks while the client is an outsider
		var invite_why: String = clans.invite(local, bound)
		var joined: bool = await _await_until(func(): return clans.clan_of(bound) != "", _step_timeout())
		_set_clan_xp(local, CLAN_XP_MEMBER)
		var left: bool = await _await_until(func(): return joined and clans.clan_of(bound) == "", _step_timeout())
		_set_clan_xp(local, CLAN_XP_LEFT)
		await _await_settle(2.0 * _time_scale)   # the client watches these ticks for a view it must not get
		var ok := found_why == "" and invite_why == "" and joined and left
		_report("clan_roster", verdict(ok, true), "member-sees-skills-outsider-never" if ok else "found_%s-invite_%s-joined%d-left%d" % [found_why, invite_why, int(joined), int(left)])
		return
	var invited: bool = await _await_until(func(): return not _clan_views.is_empty() and ((_clan_views.back() as Dictionary).get("invites", []) as Array).size() > 0, _step_timeout())
	var outsider_saw := _clan_views_with(CLAN_XP_OUTSIDER)
	if invited:
		GameBus.clan_intent.emit("join", { "id": str(((_clan_views.back() as Dictionary)["invites"] as Array)[0].get("id", "")) }, "")
	var member_saw: bool = await _await_until(func(): return _clan_views_with(CLAN_XP_MEMBER) > 0, _step_timeout())
	await _await_settle(0.6)   # past the host's per-player intent interval after the join
	var before_leave := _clan_views.size()
	GameBus.clan_intent.emit("leave", {}, "")
	var left: bool = await _await_until(func():
		return _clan_views.size() > before_leave and ((_clan_views.back() as Dictionary).get("mine", {}) as Dictionary).is_empty(), _step_timeout())
	var left_at := _clan_views.size()
	await _await_settle(3.0 * _time_scale)
	# After the view that dropped the roster, no view may carry one: not the new XP, not any roster.
	var after_left := 0
	for i in range(left_at, _clan_views.size()):
		if not ((_clan_views[i] as Dictionary).get("mine", {}) as Dictionary).is_empty():
			after_left += 1
	# A player id is a bearer token: no view on the wire may carry one (the client's own included).
	var ids_seen := 0
	for v: Dictionary in _clan_views:
		if JSON.stringify(v).contains(_root._registry.local_player_id):
			ids_seen += 1
		for word: String in JSON.stringify(v).split("\""):
			if _root._registry.looks_like_player_id(word):
				ids_seen += 1
	var ok := invited and outsider_saw == 0 and member_saw and left and after_left == 0 and _clan_views_with(CLAN_XP_LEFT) == 0 and ids_seen == 0
	_report("clan_roster", verdict(ok, true), "member-sees-skills-outsider-never" if ok else "invited%d-outsiderSaw%d-memberSaw%d-left%d-afterLeft%d-ids%d" % [int(invited), outsider_saw, int(member_saw), int(left), after_left, ids_seen])

## Phase 204 — a private message each way. The client sends `/msg <host handle>` (the handle from the roster
## it received in the step before) and the host `/msg <client handle>`. Each side's chat box must show the
## line meant for it and its own echo, and never the line it sent as if it were for it; the host also checks
## that its line went out addressed to the client's player alone.
const PM_TO_HOST := "harness-pm-to-host"
const PM_TO_CLIENT := "harness-pm-to-client"

func _box_has(channel: String, text: String) -> bool:
	for line: Dictionary in _root._chat.lines():
		if str(line.get("channel", "")) == channel and str(line.get("text", "")) == text:
			return true
	return false

func _step_private_message() -> void:
	await _await_settle(1.0 * _time_scale)
	if _role == "host":
		var bound := _bound_id()
		var got: bool = await _await_until(func(): return _box_has("whisper", PM_TO_HOST), _step_timeout())
		_root._chat.handle_intent("/msg %s %s" % [_root._registry.public_handle(bound), PM_TO_CLIENT], "")
		await _await_settle(2.0 * _time_scale)
		var addressed := 0
		var elsewhere := 0
		for m: Dictionary in _chat_seen:
			if str(m["channel"]) == "whisper" and str(m["text"]) == PM_TO_CLIENT:
				if str(m["target"]) == bound:
					addressed += 1
				else:
					elsewhere += 1
		var own_echo := _box_has("whisper_to", PM_TO_CLIENT)
		var leaked := _box_has("whisper", PM_TO_CLIENT) or _box_has("whisper_to", PM_TO_HOST)
		var ok := got and addressed == 1 and elsewhere == 0 and own_echo and not leaked
		_report("private_message", verdict(ok, true), "reached-only-its-recipient" if ok else "got%d-addressed%d-elsewhere%d-echo%d-leaked%d" % [int(got), addressed, elsewhere, int(own_echo), int(leaked)])
		return
	var host_handle := ""
	for v: Dictionary in _clan_views:
		var row := _clan_row_with(v, CLAN_XP_MEMBER)
		if not row.is_empty():
			host_handle = str(row.get("handle", ""))
	if host_handle != "":
		_root._chat.submit("/msg %s %s" % [host_handle, PM_TO_HOST])
	var got: bool = await _await_until(func(): return _box_has("whisper", PM_TO_CLIENT), _step_timeout())
	var own_echo: bool = await _await_until(func(): return _box_has("whisper_to", PM_TO_HOST), _step_timeout())
	await _await_settle(2.0 * _time_scale)
	var leaked := _box_has("whisper", PM_TO_HOST) or _box_has("whisper_to", PM_TO_CLIENT)
	var ok := host_handle != "" and got and own_echo and not leaked
	_report("private_message", verdict(ok, true), "reached-only-its-recipient" if ok else "handle%d-got%d-echo%d-leaked%d" % [int(host_handle != ""), int(got), int(own_echo), int(leaked)])

## Step 7e — Phase 101: a non-admin's `/give` is refused to that client alone and creates nothing.
func _step_non_admin_refused() -> void:
	if _role == "host":
		var target := _bound_id()
		var inv: Node = _root._registry.get_inventory(target)
		var count_before: int = inv.get_item_count(PROBE_ITEM) if inv != null else 0
		var refused: bool = await _await_until(func(): return not _chat_line("system", "key:chat.admin_only", target).is_empty(), _step_timeout())
		await _await_settle(1.0)
		var count_after: int = inv.get_item_count(PROBE_ITEM) if inv != null else 0
		_report("non_admin_refused", verdict(refused and count_before == count_after, true),
			"refused-nothing-created" if (refused and count_before == count_after) else "not_refused-ok%d-before%d-after%d" % [int(refused), count_before, count_after])
		return
	var before: int = int(_root._inventory.get_contents().get(PROBE_ITEM, 0))
	_root._chat.submit("/give %s 5" % PROBE_ITEM)
	var ok: bool = await _await_until(func(): return not _chat_line("system", "key:chat.admin_only", "").is_empty(), _step_timeout())
	await _await_settle(1.0)
	var after: int = int(_root._inventory.get_contents().get(PROBE_ITEM, 0))
	_report("non_admin_refused", verdict(ok and before == after, true),
		"refused-nothing-created" if (ok and before == after) else "not_refused-ok%d-before%d-after%d" % [int(ok), before, after])

## The client re-sends its equipment claim this many times, this far apart, while the host
## grants the item and records the set: 6 x 0.5 s covers a host that is a few seconds slower
## than the client reaches this step.
const EQUIPMENT_RESENDS := 6
const EQUIPMENT_RESEND_GAP := 0.5

## Equippable item the equipment steps use (a fabric key; see `_step_equipment_recorded`).
const EQUIPMENT_FIXTURE_ITEM := "FerriteHelmet"

## Step 7b — a peer's worn set crosses the socket and is recorded by the host, filtered.
##
## The host first puts the item in the peer's bag and syncs it (ownership is the first filter).
## The client sends equip ACTIONS the way the shipped client does (the `equip_intent` bus
## signal, which the networking slice forwards as a packet). Alongside one legitimate action
## it asks for an unknown slot and an unknown item in a real slot: the host must record only
## the legitimate one, under the connection's own player id.
func _step_equipment_recorded() -> void:
	var slot := ""
	var item := ""
	# A pinned fixture keeps the step stable when GameData.ITEMS grows; the sorted scan is
	# only the fallback if the fixture is ever renamed out of the fabric.
	var keys: Array = [EQUIPMENT_FIXTURE_ITEM] + GameData.ITEMS.keys()
	if not GameData.ITEMS.has(EQUIPMENT_FIXTURE_ITEM):
		keys = GameData.ITEMS.keys()
		keys.sort()
	for k in keys:
		var sl := EquipmentRules.slot_of(str(k), GameData.ITEMS)
		if sl != "":
			slot = sl
			item = str(k)
			break
	if item == "":
		_report("equipment_recorded", "fail", "no_equippable_item")
		return
	if _role == "host":
		var owner_pid := _bound_id()
		# A peer can only wear what its own bag holds: grant the item, then tell the owner
		# (the client waits on that sync before it claims the set).
		var bag: Node = _root._registry.get_inventory(owner_pid)
		if bag == null or not bag.add_item(item, 1):
			_report("equipment_recorded", "fail", "grant_failed")
			return
		GameBus.inventory_synced.emit(owner_pid, bag.get_contents(), {})
		var ok: bool = await _await_until(
			func(): return _root._registry.get_equipment(owner_pid) == { slot: item }, _step_timeout())
		_report("equipment_recorded", verdict(ok, true),
			"filtered" if ok else "not_recorded-%s" % str(_root._registry.get_equipment(owner_pid)))
		return
	# The client cannot tell the host's grant from gear its own bag already held (a restored
	# record), so waiting on its own pack is no barrier: a claim sent before the host grants
	# is filtered as unowned. The intent is idempotent, so it is re-sent while the host
	# grants and records, and the host's record is the verdict.
	# Beside the real action: an item in an unknown slot, and an unknown item in a REAL slot
	# (a different one, so it cannot overwrite the claimed slot's key).
	var bad_slot := ""
	for other_slot in EquipmentRules.slots(GameData.ITEMS):
		if other_slot != slot:
			bad_slot = str(other_slot)
			break
	# The client's verdict is that every action actually went out: a counter on the intent
	# signal, not an assumption (the host's record is still the real check). "not_sent" is
	# reachable if the signal is ever rewired or a send is skipped.
	if not GameBus.peer_equipment_synced.is_connected(_note_peer_equipment):
		GameBus.peer_equipment_synced.connect(_note_peer_equipment)
	var sent := [0]
	var count := func(_player: String, _slot: String, _item: String): sent[0] += 1
	GameBus.equip_intent.connect(count)
	for i in EQUIPMENT_RESENDS:
		GameBus.equip_intent.emit("", slot, item)
		GameBus.equip_intent.emit("", "nonexistent_slot", item)
		if bad_slot != "":
			GameBus.equip_intent.emit("", bad_slot, "no_such_item")
		await _await_settle(EQUIPMENT_RESEND_GAP)
	GameBus.equip_intent.disconnect(count)
	var expected_sent: int = EQUIPMENT_RESENDS * (3 if bad_slot != "" else 2)
	var all_sent: bool = sent[0] == expected_sent
	_report("equipment_recorded", verdict(all_sent, true), "filtered" if all_sent else "not_sent-%d" % sent[0])

## Step 7c — the host's own worn set is delivered to a peer inside its AOI.
##
## The listen host has no peer id, so its gear used to be the one set that never left the
## host. The host records a worn set for its own player (holding the item); the
## networking slice must fan it out to the client as `peer_equipment` for the server peer,
## and the client's character slice must hold it. The host's verdict is the delivery
## bookkeeping (the pair was sent), the client's is the set it now holds for peer 1; the
## detail is the same string on both sides.
func _step_equipment_delivered() -> void:
	var slot := ""
	var item := EQUIPMENT_FIXTURE_ITEM
	if GameData.ITEMS.has(item):
		slot = EquipmentRules.slot_of(item, GameData.ITEMS)
	if slot == "":
		_report("equipment_delivered", "fail", "no_equippable_item")
		return
	var want: Dictionary = { slot: item }
	var host_id: int = _root._networking.HOST_PEER_ID
	if _role == "host":
		var local_id: String = _root._registry.local_player_id
		if local_id == "":
			_report("equipment_delivered", "fail", "no_local_player")
			return
		# The host records its own worn set the way its avatar does. It has to HOLD the item:
		# a worn item the bag does not hold is cleared again on the next inventory event, which
		# is how an unowned set would vanish from under this step.
		if not _root._inventory.add_item(item, 1):
			_report("equipment_delivered", "fail", "grant_failed")
			return
		_root._registry.record_equipment(local_id, want)
		var key: String = _root._networking._pair_key(_bound_peer, host_id)
		var ok: bool = await _await_until(
			func(): return _root._networking._equipment_sent.has(key), _step_timeout())
		_report("equipment_delivered", verdict(ok, true), "delivered" if ok else "not_sent-%s" % key)
		return
	# Judged on what ARRIVED, not on what the character slice still holds: the host runs ahead
	# and may drop this connection (the reconnect step) while this side is still finishing the
	# previous step, and a dropped connection forgets the peer's stored set.
	var got: bool = await _await_until(
		func(): return _seen_peer_equipment.get(host_id, {}) == want, _step_timeout())
	# Phase 153: the worn item draws as its model on this client's copy of the host's avatar.
	var model_ok: bool = got and await _await_until(
		func(): return _root._character.peer_model_item(host_id, slot) == item, _step_timeout())
	_report("equipment_delivered", verdict(got and model_ok, true),
		"delivered" if got and model_ok else ("no_model-%s" % _root._character.peer_model_item(host_id, slot) if got else "not_delivered-%s" % str(_seen_peer_equipment.get(host_id, {}))))

## Worn sets this client has been sent for other peers ({ peer_id: set }), noted as they arrive
## (connected at the start of `_step_equipment_recorded`, the step before the delivery one).
var _seen_peer_equipment: Dictionary = {}

func _note_peer_equipment(peer_id: int, worn: Dictionary) -> void:
	_seen_peer_equipment[peer_id] = worn.duplicate()

## Step 8 — a creature's round against the peer, resolved and floored on the HOST.
##
## The host emits the round the way its own combat path does. It must apply the hit to
## its OWN durable simulation of that peer (which reaches zero and parks a respawn
## deadline) and forward it, so the peer's own body starts its countdown instead of
## sitting dead with no timer — the soft-lock deliverable 1 closes.
func _step_peer_damage_floor() -> void:
	if _role == "host":
		var peer := _peer_id()
		var target := _bound_id()
		if peer == 0 or target == "":
			_report("peer_damage_floor", "fail", "no_peer")
			return
		GameBus.player_damaged.emit(PlayerSlice.MAX_HP * 2.0, "creature_harness", target)
		var ok: bool = await _await_until(func(): return _root._registry.get_hp(target) == 0.0, _step_timeout())
		var parked: bool = float(_root._registry.get_record(target).get("respawn_deadline", 0.0)) > 0.0
		_report("peer_damage_floor", verdict(ok and parked, true),
			"floor-applied" if (ok and parked) else "no_floor_or_deadline")
		return
	# The "it went down" half is observed over the WHOLE run, not from a window opened here,
	# and the difference is the whole step: the host emits the hit as soon as ITS timeline
	# reaches this step, which can be several of this side's steps early — this peer's own
	# countdown is only `PlayerRules.RESPAWN_DELAY` long, so a body that took the hit can
	# already be back up by the time this step runs. What the step has to rule out is the
	# soft-lock deliverable 1 closes: a body down here with NO countdown behind it. So: a
	# death was announced (only ever emitted through the door that arms the timer), and the
	# body is EITHER still waiting the timer out OR already back at full health — never down
	# with nothing running. Asserting the transient itself would fail for a body that
	# recovered, which is the outcome the fix exists to produce.
	var died: bool = await _await_until(func(): return _deaths > 0, _step_timeout())
	# On a delayed link the body can be back up a moment before its full-health sync lands, so the
	# either-or is awaited rather than sampled once.
	var settled: bool = await _await_until(func():
		var down_waiting: bool = not _root._player._alive and _root._player._respawn_timer > 0.0
		var back_up: bool = _root._player._alive and _root._player.get_hp() == PlayerSlice.MAX_HP
		return down_waiting or back_up, _step_timeout())
	var waiting: bool = not _root._player._alive and _root._player._respawn_timer > 0.0
	var recovered: bool = _root._player._alive and _root._player.get_hp() == PlayerSlice.MAX_HP
	var good: bool = died and settled and (waiting or recovered)
	_report("peer_damage_floor", verdict(good, true),
		"floor-applied" if good else "no_floor-died%d-down%d-timer%.1f" % [
			int(died), int(not _root._player._alive), _root._player._respawn_timer])

## Step 9 — a peer killed before it disconnects reconnects ALIVE.
##
## The client drops its connection mid-death, waits past the host's respawn deadline, and
## reconnects with the identity it was assigned (a genuine reconnect). The host's
## handshake snapshot reads the SAVED copy of the peer's record — `get_player_data()` —
## so the deadline has to be resolved on THAT reader for the client to come back with a
## working body; the client also proves its own countdown ran.
func _step_reconnect_alive() -> void:
	if _role == "host":
		var target := _bound_id()
		var ok: bool = await _await_until(
			func(): return _root._registry.is_online(target) if target != "" else false,
			_step_timeout())
		var resolved_ok: bool = await _await_until(
			func(): return _root._registry.get_hp(target) == PlayerSlice.MAX_HP, _step_timeout())
		var snapshot_resolved: float = float(_root._registry.get_player_data(target).get("hp", -1.0))
		var peer_back := ok and resolved_ok and snapshot_resolved == PlayerSlice.MAX_HP
		# The failure token says WHICH half of "the peer came back" was missing, because
		# "still_down" alone cannot distinguish the three ways it can be false: the peer
		# never rejoined (`live0`), it rejoined as a DIFFERENT player (`same0`), or it
		# rejoined but its deadline did not resolve on the reader this step reads.
		_report("reconnect_alive", verdict(peer_back, true),
			"alive-after-reconnect" if peer_back else "still_down-live%d-same%d-online%d-buf%d" % [
				int(_live_bound_id() != ""), int(_live_bound_id() == target),
				int(_root._registry.is_online(target)), _root._networking._snapshot_buffer.size()])
		return
	# The "it was down" half is the same whole-run observation as step 8's, for the same
	# reason: the hit is forwarded on the HOST's timeline while this side's own countdown runs
	# on ITS own, so the death can be over before this step opens (see `_deaths`). A counted
	# death is the evidence that the body was handed a zero with a timer; what this step
	# asserts is the state AFTER the reconnect, below.
	var was_down: bool = await _await_until(func(): return _deaths > 0, _step_timeout())
	_root._networking.disconnect_all()
	# Phase 37/38 — the transport state dies with the connection, and the reassembly
	# buffer is the part that leaks: a snapshot that lost a chunk can never complete.
	var buffer_cleared: bool = _root._networking._snapshot_buffer.is_empty()
	await _await_settle(RECONNECT_WAIT_SECS * _time_scale)
	var err: Error = LateSteps.join_host(self)
	if err != OK:
		_report("reconnect_alive", "fail", "rejoin_failed")
		return
	# Mirror `game_root._boot_client()` exactly, which the first join in `run()` already did:
	# a client that has just joined is WAITING for its world snapshot, and that flag is what
	# arms the client's own handshake retry (`PeerWiring.tick_client_handshake`). Without it the rejoin
	# got exactly ONE join intent, sent before the new socket was up — the RPC then errors
	# out ("multiplayer peer which is not connected") and there is no second attempt, which is
	# a harness that does not drive the shipped client's boot path after all.
	_root._snapshot_pending = true
	_root._handshake_elapsed = 0.0
	_root._handshake_retries = 0
	_root._networking.request_handshake()
	# The client's own countdown is the half that makes the body CONTROLLABLE again: it
	# must have run out (or be about to) and left the body up, not dead with no timer.
	var alive_ok: bool = await _await_until(
		func(): return _root._player._alive and _root._player.get_hp() == PlayerSlice.MAX_HP,
		_step_timeout())
	var controlling: bool = _root._player._respawn_timer <= 0.0
	var good := was_down and buffer_cleared and alive_ok and controlling
	# The failure token names the TRANSPORT state as well as the body's: `conn` is the
	# MultiplayerPeer's own connection status (2 == CONNECTED, and 0 when there is no peer at
	# all) and `claim` is whether a player id is present, so "the client thinks it is fine but
	# the host never bound it" is distinguishable from "the client never got its socket back
	# at all" — which is the difference between a harness race and a transport one.
	var mp: MultiplayerAPI = _root._networking.multiplayer
	var conn: int = 0
	if mp != null and mp.multiplayer_peer != null:
		conn = int(mp.multiplayer_peer.get_connection_status())
	_report("reconnect_alive", verdict(good, true),
		"alive-after-reconnect" if good else "not_recovered-down%d-buf%d-alive%d-timer%.1f-conn%d-claim%d" % [
			int(was_down), int(buffer_cleared), int(alive_ok), _root._player._respawn_timer,
			conn, int(str(_root._networking.claimed_player_id) != "")])

## Step 10 — a disconnect evicts transport state, and a reconnect is re-answered.
##
## Host side of the same event: the reconnecting peer's record is resident again under
## the SAME player id (a genuine reconnect, not a fresh player), the transport state of
## the connection that died is gone, and the reassembly buffer went with it.
func _step_disconnect_evicts() -> void:
	if _role == "host":
		var target := _bound_id()
		# ENet reassigns peer ids on reconnect, so the connection that died has to be
		# resolved again — but the PLAYER id must NOT move, and a reconnect that came back
		# as a new player is exactly the failure this step exists to catch.
		_rediscover_peer()
		var live := _live_bound_id()
		var online: bool = await _await_until(
			func(): return _root._registry.is_online(target) and _root._registry.get_record(target).size() > 0,
			_step_timeout())
		var buffer_empty: bool = _root._networking._snapshot_buffer.is_empty()
		var same_identity: bool = live == target
		# The dead connection's peer id must not still be bound: a stale mapping points at a
		# body that no longer exists.
		var ghosts := 0
		for pid in _root._networking._player_ids:
			if int(pid) != _peer_id():
				ghosts += 1
		var good := online and buffer_empty and same_identity and ghosts == 0
		_report("disconnect_evicts", verdict(good, true),
			"evicted" if good else "stale-transport_state-online%d-buffer%d-same%d-ghosts%d" % [
				int(online), int(buffer_empty), int(same_identity), ghosts])
		return
	var resumed := str(_root._networking.claimed_player_id)
	var ok: bool = await _await_until(
		func(): return _root._networking.claimed_player_id != "" and _root._snapshot_pending == false,
		_step_timeout())
	_report("disconnect_evicts", verdict(ok and resumed != "", true),
		"evicted" if (ok and resumed != "") else "no_identity")

## Phase 52 — the chunk 100 km from the origin (3,125 chunks of 32 m, east) that the far peer
## stands in, with its Z walked until the biome is land (an ocean chunk spawns no land table).
## Both sides derive it from the same seed, so they agree without a message.
func _far_chunk() -> Vector2i:
	for cx in range(3125, 9000, 25):
		for cz in range(-200, 200, 25):
			var c := Vector2i(cx, cz)
			if str(_root._terrain.get_biome_at_chunk(c)) != "Ocean":
				return c
	return Vector2i(3125, 0)   # all ocean: the step then checks the window, not creatures

## Step 13 (Phase 52) — a peer 100 km from the origin has a live world around it.
##
## The client reports a position 100 km away; the host's per-peer streaming window opens
## around it, loads the chunks there, and the creature simulation spawns into them. The
## client's half is the report (it keeps sending it, because the host re-centres the peer's
## window on the last position it heard); the host's half is the assertion.
func _step_far_peers_simulated() -> void:
	var chunk := _far_chunk()
	var pos := Vector3(float(chunk.x) * 32.0 + 16.0, 40.0, float(chunk.y) * 32.0 + 16.0)
	if _role == "host":
		# Phase 62 — a client's claimed position can no longer teleport its window 100 km (the
		# re-centre is rate-limited and capped per move). A peer only gets there when the HOST
		# places it, as a spawn placement does: the host records where it put the peer and opens
		# the window there, then the client's own reports agree with it.
		# The placement is repeated until the window is there: the client may still be mid-
		# reconnect (new peer id) or sending its earlier near-origin reports when this step starts.
		var place := func() -> void:
			var placed: int = _root._registry.get_peer_id(_bound_id())
			if placed <= 0:
				return
			_root._networking.remember_player_state(placed, pos)
			_root._chunk_manager.set_peer_center(placed, chunk, true)
		var simulated := func() -> bool:
			place.call()
			if not _root._chunk_manager._built.has("%d,%d" % [chunk.x, chunk.y]):
				return false
			# An ocean window has no land creatures to spawn (Phase 51): there the proof is
			# that the window's chunk was loaded and built at all, 100 km from the origin.
			if str(_root._terrain.get_biome_at_chunk(chunk)) == "Ocean":
				return true
			for dx in range(-1, 2):
				for dz in range(-1, 2):
					if (_root._creature._by_chunk.get(chunk + Vector2i(dx, dz), []) as Array).size() > 0:
						return true
			return false
		var ok: bool = await _await_until(simulated, 60.0)
		# Phase 136 — a creature stands on the host's voxel surface, not on a generator height.
		var off_surface := _creatures_off_surface(chunk)
		ok = ok and off_surface == 0
		_report("far_peers_simulated", verdict(ok, true), "far-window-simulated" if ok else "far_window_empty-chunk%s-refs%d-built%d-loaded%d-peers%d-biome%s-online%s-lk%d" % [
			str(chunk), _root._chunk_manager.chunk_ref_count(chunk), int(_root._chunk_manager._built.has("%d,%d" % [chunk.x, chunk.y])),
			int(_root._chunk_manager._loaded.has("%d,%d" % [chunk.x, chunk.y])), _root._chunk_manager.peer_window_count(),
			str(_root._terrain.get_biome_at_chunk(chunk)), str(_root._registry.get_online_player_ids()).replace(" ", ""),
			int(_root._networking.has_last_known_state(_peer_id()))])
		return
	# Re-sent for as long as the host needs to stream the window in (a build per chunk on
	# a worker): the client has no view of the host's verdict, so it sends for a fixed time.
	for _i in range(45):
		GameBus.packet_send_requested.emit(1, {
			"type": "player_moved",
			"position": [pos.x, pos.y, pos.z],
		})
		await _await_settle(1.0)
	_report("far_peers_simulated", "ok", "far-window-simulated")

## Phase 136/149 — how many creatures around `chunk` are stored more than a centimetre off the host's voxel
## surface (plus their fabric hover band for flyers). The stored position is measured as it is: it is not
## re-set first, so a placement that skipped the surface snap is caught.
func _creatures_off_surface(chunk: Vector2i) -> int:
	var off := 0
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			for iid in (_root._creature._by_chunk.get(chunk + Vector2i(dx, dz), []) as Array):
				var placed: Vector3 = _root._creature.get_instance_position(iid)
				var surface: float = _root._voxel.get_voxel_height_at(Vector2(placed.x, placed.z)) + _root._creature.hover_of(iid)
				if absf(placed.y - surface) > 0.01:
					off += 1
	return off

## A player id bound to some connection that is not `old_id` ("" when none): the identity the
## rejoining client was minted.
func _new_identity(old_id: String) -> String:
	for pid in _root._networking._player_ids:
		var bound := str(_root._networking._player_ids[pid])
		if bound != "" and bound != old_id:
			return bound
	return ""

## Step (Phase 54) — the client's world clock tracks the host's.
##
## The host shortens its tick to 0.5 s (for the rest of the run) and reports once it has sent
## six. The client skews its own clock by 0.5 s, waits for six host samples, and then judges
## its clock against the LAST sample (aged by the real time since it arrived): within a second
## is agreed. The 10-minute drift bound is the suite's simulated `clock: client stays within
## 1 s over 10 minutes`; this step proves the same correction over the real socket.
func _step_clock_synced() -> void:
	const TICKS := 6
	if _role == "host":
		_root.clock_tick_seconds = 0.5
		var base: int = _root.clock_ticks_sent
		var ok: bool = await _await_until(func(): return _root.clock_ticks_sent >= base + TICKS, _step_timeout())
		_report("clock_synced", verdict(ok, true), "synced" if ok else "host_sent_%d" % (_root.clock_ticks_sent - base))
		return
	var clock: RefCounted = _root._clock
	var last := { "days": -1.0, "at": 0 }
	var on_tick := func(days: float) -> void:
		last["days"] = days
		last["at"] = Time.get_ticks_msec()
	GameBus.world_clock_received.connect(on_tick)
	clock.time_days += 0.5 / clock.day_seconds()
	var base_rx: int = _root.clock_ticks_received
	var got: bool = await _await_until(func(): return _root.clock_ticks_received >= base_rx + TICKS, _step_timeout())
	GameBus.world_clock_received.disconnect(on_tick)
	var err_s: float = 1.0e9
	if got and float(last["days"]) >= 0.0:
		var aged: float = float(last["days"]) + float(Time.get_ticks_msec() - int(last["at"])) / 1000.0 / clock.day_seconds()
		err_s = absf(clock.time_days - aged) * clock.day_seconds()
	var good: bool = got and err_s <= 1.0
	_report("clock_synced", verdict(good, true), "synced" if good else "got%d-err%.2fs" % [int(got), err_s])

## Step 7c2 — Phase 128: the host overrides the weather of a fixed chunk's cell to a state that cell is not
## rolling, and the client's own weather table reports the override (not the rolled state) once it lands.
const WEATHER_CHUNK := Vector2i(5, 5)
func _step_weather_override() -> void:
	var weather: Node = _root._weather
	var chunk: Vector2i = WEATHER_CHUNK
	if _role == "host":
		var rolled: String = weather.rolled_state(weather.cell_of(chunk), weather.current_hour())
		var pick := ""
		for id in weather.state_ids():
			if id != rolled:
				pick = id
				break
		var why: String = weather.set_override(weather.cell_of(chunk), pick, 10)
		var held: bool = why == "" and weather.weather_at(chunk, weather.current_hour()) == pick
		_report("weather_override", verdict(held, true), "overridden" if held else "refused-%s" % why)
		return
	var got: bool = await _await_until(func():
		return weather.override_count() >= 1 \
			and weather.weather_at(chunk, weather.current_hour()) != weather.rolled_state(weather.cell_of(chunk), weather.current_hour()), _step_timeout())
	_report("weather_override", verdict(got, true), "overridden" if got else "no_override")

## Phase 129 — a burn put on the bound peer reaches that peer's client alone, and its damage over time lowers
## the host's SIMULATED hit points for that peer. The host's own body must carry no effect. The host drives
## a fixed clock (so the two ticks are exactly 2 s apart: 10 damage) and restores the engine clock after.
func _step_status_effect() -> void:
	if _role == "host":
		var owner_pid := _bound_id()
		if owner_pid == "":
			_report("status_effect", "fail", "no_owner-peer%d" % _bound_peer)
			return
		# An earlier step may have downed this peer; start from a known full body (the host's own record).
		var base: float = float(PlayerSlice.MAX_HP)
		_root._registry.record_simulated_hp(owner_pid, base)
		var t0: float = float(Time.get_ticks_msec()) / 1000.0
		_root.status_clock = func() -> float: return t0
		_root._status.apply(owner_pid, "heat_burn", t0)
		_root._combat_wiring.tick_status_effects()
		_root.status_clock = func() -> float: return t0 + 2.0
		_root._combat_wiring.tick_status_effects()
		_root.status_clock = Callable()
		var _ok: bool = await _await_until(func(): return true, 1.0)
		var hp_after: float = _root._registry.get_hp(owner_pid)
		var lowered: bool = absf(hp_after - (base - 10.0)) < 0.01
		var host_clean: bool = _root._player.status_effects_active().is_empty()
		_report("status_effect", verdict(lowered and host_clean, true),
			"owner-only" if (lowered and host_clean) else "hp%.1f-to-%.1f-hostclean%s" % [base, hp_after, str(host_clean)])
		return
	# The effect list is what the packet carries; the damage rides the (already proven) player_damaged path.
	var got: bool = await _await_until(func(): return _burn_seen, _step_timeout())
	_report("status_effect", verdict(got, true), "owner-only" if got else "effect_never_arrived-hp%.0f" % _root._player.get_hp())

## Phase 130 — the host decides immobilization itself. It paralyzes the bound peer; that peer's client
## (which would normally be held by `PlayerSlice.held_speed`) keeps REPORTING a position 50 m away anyway,
## and the host's recorded position for the peer does not move.
const PARALYSIS_WALK := Vector3(50.0, 0.0, 0.0)
func _step_paralysis_holds() -> void:
	var net: Node = _root._networking
	if _role == "host":
		var owner_pid := _bound_id()
		if owner_pid == "" or not net.has_last_known_state(_bound_peer):
			_report("paralysis_holds", "fail", "no_owner_or_state-peer%d" % _bound_peer)
			return
		var base: Vector3 = net.get_last_known_state(_bound_peer)
		_root._status.apply(owner_pid, "paralysis", _root._combat_wiring.status_now())
		_root._combat_wiring.tick_status_effects()
		await _await_until(func(): return false, 1.5)
		var held: bool = net.get_last_known_state(_bound_peer).distance_to(base) < 0.5
		_root._status.clear(owner_pid)
		_root._combat_wiring.tick_status_effects()
		_report("paralysis_holds", verdict(held, true), "held" if held else "moved-%.1fm" % net.get_last_known_state(_bound_peer).distance_to(base))
		return
	var seen: bool = await _await_until(func(): return _paralysis_seen, _step_timeout())
	if not seen:
		_report("paralysis_holds", "fail", "paralysis_never_arrived")
		return
	var start: Vector3 = _root._player.get_position()
	for i in 6:
		var far := start + PARALYSIS_WALK * float(i + 1)
		GameBus.player_state_sync_requested.emit({ "position": far, "world_pos": WorldPos.from_world(far.x, far.y, far.z),
			"hp": float(PlayerSlice.MAX_HP), "max_hp": float(PlayerSlice.MAX_HP) })
		await _await_until(func(): return false, 0.1)
	_report("paralysis_holds", verdict(true, true), "held")

## Phase 147 — the host decides what a station costs: placing a waystone or a hearth from a pack that
## does not hold the item is refused and creates no station, whatever the placer's client believes.
## The client has nothing to send (a station is only ever placed by the host's rules), so it reports
## the same token once the host has judged.
func _step_station_needs_item() -> void:
	if _role == "host":
		var owner_pid := _bound_id()
		var inv: Node = _root._registry.get_inventory(owner_pid) if owner_pid != "" else null
		if inv == null:
			_report("station_needs_item", "fail", "no_owner_inventory")
			return
		var before: int = _root._station.get_all_stations().size()
		var spot: Vector3 = _root._player.get_position() + Vector3(40.0, 0.0, 40.0)
		var refused := true
		for type: String in [_root._waystones.station_type(), str(_root._settlements.rules()["hearthStation"])]:
			if inv.get_item_count(_root._station.placement_item(type)) > 0:
				continue   # the fixture never holds one; a holder would make this step meaningless
			if _root._station.try_place_station(type, spot, inv, owner_pid) != "":
				refused = false
		var unchanged: bool = _root._station.get_all_stations().size() == before
		_report("station_needs_item", verdict(refused and unchanged, true), "refused" if (refused and unchanged) else "placed_without_item")
		return
	await _await_settle(1.0)
	_report("station_needs_item", verdict(true, true), "refused")

## Step 14 (Phase 53) — a new player given a friend code spawns beside that friend.
##
## The client drops its connection and rejoins as a NEW player (no claimed id) carrying the
## handle of the identity it just had, which is OFFLINE by now and whose record on disk still
## holds the RENDEZVOUS it was placed at — so the host finds the friend through the disk and
## places the newcomer within the fabric's radius of it. The client's own body arrives within
## the same radius of RENDEZVOUS. Both sides report the same token.
func _step_spawn_near_friend() -> void:
	var friend_pos := Vector2(RENDEZVOUS.x, RENDEZVOUS.z)
	var radius: float = float(_root.SpawnFinder.rule()["friend_radius"]) + 1.0
	if _role == "host":
		var old_id := _bound_player_id
		var ok: bool = await _await_until(func(): return _new_identity(old_id) != "", (61.0 + _root._networking._m2.RELOCATE_MIN_MSEC / 1000.0) * _time_scale)
		if not ok:
			_report("spawn_near_friend", "fail", "no_new_identity")
			return
		var fresh := _new_identity(old_id)
		var arr: Variant = _root._registry.get_record(fresh).get("position", [])
		var dist: float = 1.0e12
		if arr is Array and (arr as Array).size() >= 3:
			dist = Vector2(float(arr[0]), float(arr[2])).distance_to(friend_pos)
		# The joiner's world snapshot is still queued behind the emulated link: drain it before the next
		# steps, or a short host timeline quits the process under a client that is mid-snapshot.
		await _await_link_drained()
		await _await_settle(2.0 * _time_scale)
		_report("spawn_near_friend", verdict(dist <= radius, true),
			"near-friend" if dist <= radius else "placed_%dm_away" % int(dist))
		return
	var old_handle := str(_root._networking.claimed_handle)
	await _await_settle(1.0 + _root._networking._m2.RELOCATE_MIN_MSEC / 1000.0)   # Phase 235: the far step's jump used the relocation window
	# Re-pin the friend's position and let it reach the host before leaving (a delayed link may still hold an earlier one).
	_report_position()
	await _await_settle(2.0 * _time_scale)
	_root._networking.disconnect_all()
	await _await_settle(RECONNECT_WAIT_SECS * _time_scale)
	_root._networking.claimed_player_id = ""
	_root._networking.friend_code = old_handle
	if LateSteps.join_host(self) != OK:
		_report("spawn_near_friend", "fail", "rejoin_failed")
		return
	_root._snapshot_pending = true
	_root._handshake_elapsed = 0.0
	_root._handshake_retries = 0
	_root._networking.request_handshake()
	var arrived: bool = await _await_until(
		func(): return str(_root._networking.claimed_handle) not in ["", old_handle] and not _root._snapshot_pending,
		_step_timeout() * 2.0)
	var body: Vector3 = _root._player.get_position()
	var d: float = Vector2(body.x, body.z).distance_to(friend_pos)
	var good: bool = arrived and d <= radius
	_report("spawn_near_friend", verdict(good, true),
		"near-friend" if good else "not_near-arrived%d-%dm" % [int(arrived), int(d)])

## Final step (Phase 109) — a generation record reaches the client.
##
## The host rewrites the record of the chunk the rendezvous stands in with another biome and shifted
## corner heights (what a later generator version would leave behind), then re-scopes the peer. The
## client holds no record there until the snapshot lands; both sides then report the biome and the
## rounded heights, and the driver's comparison of the two lines is the assertion.
func _step_chunk_record_synced() -> void:
	var chunk: Vector2i = _root._chunk_manager.world_to_chunk(Vector2(RENDEZVOUS.x, RENDEZVOUS.z))
	if _role == "host":
		var seed_value := int(_root._terrain.get_world_seed())
		var generated := TerrainSlice.generated_biome_for_chunk(chunk, seed_value)
		var other := "Desert" if generated != "Desert" else "Tundra"
		var rec: Dictionary = TerrainSlice.generation_record(chunk, seed_value)
		var shifted: Array = []
		for h in rec["h"]:
			shifted.append(minf(float(h) + 3.0, WorldShape.max_height() - 1.0))
		rec["h"] = shifted
		rec["b"] = other
		rec = RegionStore.normalize_gen(rec)
		if rec.is_empty() or not ChunkRecords.set_record(chunk, rec):
			_report("chunk_record_synced", "fail", "host_record_not_set")
			return
		var peer := _rediscover_peer()
		if peer == 0:
			_report("chunk_record_synced", "fail", "no_peer")
			return
		_root._peer_records_msec.erase(peer)
		_root._snapshot_wiring.send_snapshot(peer, _root._snapshot_wiring.build_snapshot(peer, false, RENDEZVOUS, false))
		await _await_link_drained()
		_report("chunk_record_synced", verdict(true, true), _record_detail(rec))
		return
	# The client may already hold the record its own terrain generated for this chunk, so presence is
	# not proof of delivery: wait for one that differs from the generated biome (the host picks another).
	var generated_b := TerrainSlice.generated_biome_for_chunk(chunk, int(_root._terrain.get_world_seed()))
	var ok: bool = await _await_until(func():
		return ChunkRecords.has_record(chunk) and str(ChunkRecords.get_record(chunk)["b"]) != generated_b,
		_step_timeout())
	if not ok:
		_report("chunk_record_synced", "fail", "no_record_received")
		return
	_report("chunk_record_synced", "ok", _record_detail(ChunkRecords.get_record(chunk)))

## Phase 116 — a cleared tree leaves the client's table. Both sides derive the same target (the last
## in-reach tree by id, so it is not one an earlier step chopped); the host clears it as a building
## would, the client waits for it to vanish and both report the id.
func _step_tree_cleared() -> void:
	# The target was captured before any chop step ran (`_capture_spare_target`), so a side that reaches this
	# step late names the same tree as the other one.
	var t := _spare_target
	if t == "":
		_report("tree_cleared", "fail", "no_spare_tree")
		return
	if _role == "host":
		if _root._tree.get_tree_record(t).is_empty():
			_report("tree_cleared", "fail", "host_has_no_tree")
			return
		# Phase 126 — wait for the client's ack (its trees are loaded and the lag has passed) instead of a
		# fixed window: a clear for a chunk it has not streamed yet is left to the scoped records.
		var acked: bool = await _await_until(func(): return not _chat_line("chat", TREE_ACK_PROBE + t, "").is_empty(), _step_timeout() + CLIENT_LAG_SECS)
		if not acked:
			_report("tree_cleared", "fail", "client_never_acked")
			return
		_root._tree._clear_tree(t)
		await _await_settle(2.0)
		_report("tree_cleared", verdict(_root._tree.get_tree_record(t).is_empty(), true), t)
		return
	# An injected lag: this client reaches the clear seconds after the host is ready for it.
	await _await_settle(CLIENT_LAG_SECS)
	var loaded: bool = await _await_until(func(): return not _root._tree.get_tree_record(t).is_empty(), _step_timeout())
	if not loaded:
		_report("tree_cleared", "fail", "client_never_loaded_target")
		return
	_root._chat.submit(TREE_ACK_PROBE + t)
	var gone: bool = await _await_until(func(): return _root._tree.get_tree_record(t).is_empty(), _step_timeout())
	_report("tree_cleared", verdict(gone, true), t if gone else "still_standing")

## Phase 137 — the host stacks a block of sand on a column near the rendezvous, mines the stone under it
## from the side, and the sand settles onto the new support through the host's settle pass. The client's
## column must match the host's after the sync: both report the column's runs.
const SAND_TILE := Vector2i(42, 42)
func _sand_column(voxel: VoxelSlice) -> String:
	var parts: Array = []
	for run in voxel.get_runs_at_tile(SAND_TILE):
		parts.append("%.3f-%.3f:%s" % [float(run["bottom"]), float(run["top"]), str(run["material"])])
	return "|".join(parts)

func _sand_landed(voxel: VoxelSlice, base: float) -> bool:
	var runs: Array = voxel.get_runs_at_tile(SAND_TILE)
	return not runs.is_empty() and str(runs[-1]["material"]) == "Sand" \
		and is_equal_approx(float(runs[-1]["bottom"]), base - VoxelSlice.STEP_HEIGHT)

func _step_sand_settles() -> void:
	var voxel: VoxelSlice = _root._voxel
	var centre := Vector2((SAND_TILE.x + 0.5) * VoxelSlice.TILE_SIZE, (SAND_TILE.y + 0.5) * VoxelSlice.TILE_SIZE)
	var loaded: bool = await _await_until(func(): return voxel.get_heightmaps().has(VoxelSlice._chunk_key(VoxelSlice._tile_to_chunk(SAND_TILE))), _step_timeout())
	if not loaded:
		_report("sand_settles", "fail", "chunk_not_loaded")
		return
	var base: float = voxel.get_voxel_height_at(centre)
	if _role == "host":
		_root._inventory.add_item("Sand", 1)
		_root._inventory.add_item("StoneHammer", 1)   # Phase 260: building needs a hammer in hand
		var placed: bool = voxel.place_block(Vector3(centre.x, base, centre.y), Vector3.UP, "Sand")
		var mined: Dictionary = LateSteps.slab_mine(voxel, Vector3((SAND_TILE.x + 1) * VoxelSlice.TILE_SIZE, base - VoxelSlice.STEP_HEIGHT * 0.5, centre.y), Vector3(1, 0, 0))
		if not placed or not bool(mined.get("success", false)):
			_report("sand_settles", "fail", "edit_refused-place%d-mine%d" % [int(placed), int(bool(mined.get("success", false)))])
			return
		var landed: bool = await _await_until(func(): return voxel.settle_pending() == 0 and _sand_landed(voxel, base), _step_timeout())
		await _await_settle(2.0)
		_report("sand_settles", verdict(landed, true), _sand_column(voxel) if landed else "never_settled-%s" % _sand_column(voxel))
		return
	var got: bool = await _await_until(func(): return _sand_landed(voxel, base), _step_timeout())
	_report("sand_settles", verdict(got, true), _sand_column(voxel) if got else "client_column_%s" % _sand_column(voxel))

## Phase 140 — a settlement: the host founds one on the client's spot, the client joins, deposits into the
## stockpile and then edits. Phase 205 — nothing is claimed: the client sees no edit before the host's own mine.
const SETTLEMENT_ITEM := "AethermiteDust"
const SETTLEMENT_QTY := 10
var _settlement_edits: int = 0

var _settlement_reasons: Array = []

func _on_settlement_resolved(_pid: String, action: String, _ok: bool, reason: String) -> void:
	_settlement_reasons.append("%s:%s" % [action, reason])

func _on_settlement_edit(_action: String, _pos: Vector3, _normal: Vector3, _material: String) -> void:
	_settlement_edits += 1

func _step_settlement() -> void:
	var settlements: Node = _root._settlements
	GameBus.block_changed.connect(_on_settlement_edit)
	GameBus.settlement_resolved.connect(_on_settlement_resolved)
	# The client was just sent home by the step before: let the host's record of where it stands settle.
	# Scaled with the link, and the host waits for the record to be back home: on a slow link it lags the
	# teleport by seconds, and a claim founded at the stale spot leaves the client outside it.
	await _await_settle(3.0 * _time_scale)
	if _role == "host":
		var peer := _peer_id()
		if not _client_home_exact.is_empty():
			await _await_until(func():
				var now_at: Dictionary = _root._networking.get_last_known_exact(peer)
				return not now_at.is_empty() and now_at["chunk"] == _client_home_exact["chunk"] \
					and (now_at["local"] as Vector3).distance_to(_client_home_exact["local"]) < 2.0, _step_timeout())
		var bound := _live_bound_id()
		var local: String = _root._registry.local_player_id
		var voxel: VoxelSlice = _root._voxel
		var got_pos: bool = await _await_until(func(): return not _root._networking.get_last_known_exact(peer).is_empty(), _step_timeout())
		if not got_pos:
			_report("settlement", "fail", "no_client_position")
			return
		var xz: Vector2 = settlements.xz_of_exact(_root._networking.get_last_known_exact(peer))
		var target := Vector2(xz.x + 1.0, xz.y)
		var tile := Vector2i(floori(target.x / VoxelSlice.TILE_SIZE), floori(target.y / VoxelSlice.TILE_SIZE))
		var loaded: bool = await _await_until(func(): return voxel.get_heightmaps().has(VoxelSlice._chunk_key(VoxelSlice._tile_to_chunk(tile))), _step_timeout())
		if not loaded:
			_report("settlement", "fail", "chunk_not_loaded")
			return
		var why: String = settlements.found(local, "Harness", xz)
		if why != "":
			_report("settlement", "fail", "found_" + why)
			return
		var pos := Vector3(target.x, voxel.get_voxel_height_at(target), target.y)
		var invite_why: String = settlements.invite(local, bound)
		var joined: bool = await _await_until(func(): return settlements.settlement_of(bound) != "", _step_timeout())
		var inv: Node = _root._registry.get_inventory(bound)
		inv.add_item(SETTLEMENT_ITEM, SETTLEMENT_QTY)
		GameBus.inventory_synced.emit(bound, inv.get_contents(), inv.get_durability_data())
		var sid: String = settlements.settlement_of(local)
		var deposited: bool = await _await_until(func(): return int(settlements.stock_of(sid).get(SETTLEMENT_ITEM, 0)) == SETTLEMENT_QTY, _step_timeout())
		await _await_settle(1.5 * _time_scale)   # the host's view push runs on a half-second tick: let the client see the stock
		var edited: bool = bool(voxel.mine_block(pos, Vector3.UP, bound).get("success", false))
		await _await_settle(1.5 * _time_scale)
		var ok: bool = joined and deposited and edited
		_report("settlement", verdict(ok, true), "member-deposited" if ok else "invite_%s-%s-joined%d-deposited%d-edited%d" % [invite_why, "_".join(_settlement_reasons), int(joined), int(deposited), int(edited)])
		return
	var seen_claim: bool = await _await_until(func(): return (settlements.view().get("claims", []) as Array).size() > 0, _step_timeout())
	var invited: bool = await _await_until(func(): return (settlements.view().get("invites", []) as Array).size() > 0, _step_timeout())
	var refused_edits := _settlement_edits
	if invited:
		GameBus.settlement_intent.emit("join", { "id": str(settlements.view()["invites"][0]["id"]) }, "")
	var joined: bool = await _await_until(func(): return not (settlements.view().get("mine", {}) as Dictionary).is_empty(), _step_timeout())
	var has_item: bool = await _await_until(func(): return _root._inventory.get_item_count(SETTLEMENT_ITEM) >= SETTLEMENT_QTY, _step_timeout())
	await _await_settle(0.6)   # past the per-player intent interval after the join
	if has_item:
		GameBus.settlement_intent.emit("deposit", { "item": SETTLEMENT_ITEM, "qty": SETTLEMENT_QTY }, "")
	var deposited: bool = await _await_until(func(): return int(((settlements.view().get("mine", {}) as Dictionary).get("stock", {}) as Dictionary).get(SETTLEMENT_ITEM, 0)) == SETTLEMENT_QTY, _step_timeout())
	var edited: bool = await _await_until(func(): return _settlement_edits > refused_edits, _step_timeout())
	await _await_settle(1.5 * _time_scale)   # the host's closing settle: stay level so the next step's resends overlap its grant
	var ok: bool = seen_claim and refused_edits == 0 and joined and deposited and edited
	_report("settlement", verdict(ok, true), "member-deposited" if ok else "claim%d-invited%d-refusedEdits%d-joined%d-deposited%d-edited%d" % [int(seen_claim), int(invited), refused_edits, int(joined), int(deposited), int(edited)])

## Phase 198 — a settlement project over the socket. The host starts a palisade on the client's spot (the
## client is a member since the step before) and fills it to a few planks short; the client brings the planks the
## host gives it, and that contribution completes it (Phase 207: no labour stage). The
## host checks completion and that an outsider's contribution is refused; the client checks it saw the
## project done in its view and the palisade's blocks arrive as world edits.
const PROJECT_KEY := "palisade"
const PROJECT_PLANKS := 4
var _project_edits: int = 0

func _on_project_edit(action: String, _pos: Vector3, normal: Vector3, _material: String) -> void:
	# Phase 212 review — a "fill" is a column span of the project's blocks: count its blocks.
	_project_edits += maxi(1, roundi(normal.y / 0.125)) if action == "fill" else 1

func _project_view(settlements: Node) -> Dictionary:
	for p: Variant in ((settlements.view().get("mine", {}) as Dictionary).get("projects", []) as Array):
		if p is Dictionary and str(p.get("key", "")) == PROJECT_KEY:
			return p
	return {}

func _step_settlement_project() -> void:
	var settlements: Node = _root._settlements
	var ProjectRules: GDScript = load("res://src/settlement/project_rules.gd")
	if _role == "host":
		var bound := _live_bound_id()
		var local: String = _root._registry.local_player_id
		var sid: String = settlements.settlement_of(local)
		var xz: Variant = settlements._player_xz(bound)
		if sid == "" or settlements.settlement_of(bound) != sid or not (xz is Vector2):
			_report("settlement_project", "fail", "no_village_%s_%s" % [sid, settlements.settlement_of(bound)])
			return
		# Phase 209 — starting a project needs it known: the host's player has read its blueprint.
		_root._technology.learn("project", PROJECT_KEY, local)
		var why: String = settlements.start_project(local, PROJECT_KEY, xz)
		if why != "":
			_report("settlement_project", "fail", "start_" + why)
			return
		# Most of the palisade is already in: the client's share is the last few planks, which complete it (Phase 207).
		var def: Dictionary = ProjectRules.def_of(PROJECT_KEY)
		var state: Dictionary = settlements._settlements[sid]["projects"][PROJECT_KEY]
		var need: Dictionary = ProjectRules.needed_materials(def)
		for item: String in need:
			state["given"][item] = int(need[item]) - (PROJECT_PLANKS if item == "ThornwoodPlank" else 0)
		GameBus.settlements_changed.emit()
		var inv: Node = _root._registry.get_inventory(bound)
		inv.add_item("ThornwoodPlank", PROJECT_PLANKS)
		GameBus.inventory_synced.emit(bound, inv.get_contents(), inv.get_durability_data())
		var done: bool = await _await_until(func(): return str(settlements.projects_of(sid).get(PROJECT_KEY, {}).get("status", "")) == "done", _step_timeout() * 2.0)
		var helped: Dictionary = settlements.projects_of(sid).get(PROJECT_KEY, {}).get("contributors", {}).get(bound, {})
		var outsider: Array = []
		var on_res := func(pid: String, action: String, _ok: bool, reason: String) -> void:
			if pid == "harness_outsider" and action == "project_give":
				outsider.append(reason)
		GameBus.settlement_resolved.connect(on_res)
		GameBus.settlement_intent.emit("project_give", { "project": PROJECT_KEY, "item": "ThornwoodPlank", "qty": 1 }, "harness_outsider")
		GameBus.settlement_resolved.disconnect(on_res)
		await _await_settle(2.0 * _time_scale)   # the closing view push reaches the client
		var ok: bool = done and int(helped.get("items", 0)) == PROJECT_PLANKS and outsider == ["not_member"]
		_report("settlement_project", verdict(ok, true), "client-built-outsider-refused" if ok else "done%d-items%d-outsider_%s-%s" % [int(done), int(helped.get("items", 0)), "_".join(outsider), "_".join(_settlement_reasons)])
		return
	GameBus.block_changed.connect(_on_project_edit)
	var seen: bool = await _await_until(func(): return not _project_view(settlements).is_empty(), _step_timeout())
	var armed: bool = await _await_until(func(): return _root._inventory.get_item_count("ThornwoodPlank") >= PROJECT_PLANKS, _step_timeout())
	await _await_settle(0.6)
	GameBus.settlement_intent.emit("project_give", { "project": PROJECT_KEY, "item": "ThornwoodPlank", "qty": PROJECT_PLANKS, "from": "bag" }, "")
	var given: bool = await _await_until(func(): return int((_project_view(settlements).get("given", {}) as Dictionary).get("ThornwoodPlank", 0)) >= 40, _step_timeout())
	# Phase 207 — the last planks complete it: no labour stage.
	var built: bool = await _await_until(func(): return str(_project_view(settlements).get("status", "")) == "done", _step_timeout())
	var pl: Dictionary = ProjectRules.def_of(PROJECT_KEY)["places"]
	var blocks: int = ProjectRules.layout_cells(str(pl["layout"]), int(pl["floors"])).size()
	var placed: bool = await _await_until(func(): return _project_edits >= blocks, _step_timeout())
	GameBus.block_changed.disconnect(_on_project_edit)
	await _await_settle(1.5 * _time_scale)
	var ok: bool = seen and armed and given and built and placed
	_report("settlement_project", verdict(ok, true), "client-built-outsider-refused" if ok else "seen%d-armed%d-given%d-built%d-edits%d" % [int(seen), int(armed), int(given), int(built), _project_edits])

## Phase 126 — seconds the client lags before it acks the `tree_cleared` target; the host waits on the ack.
const CLIENT_LAG_SECS := 5.0
const TREE_ACK_PROBE := "tree-ready:"

## The `tree_cleared` target, named once from the trees loaded at the start and kept (see `_spare_tree`).
var _spare_target := ""

## Phase 138 — the host names the target once and announces it in chat; the client adopts that id instead
## of picking its own, so a client that has loaded a different set of trees cannot choose another tree.
const TREE_TARGET_PROBE := "tree-target:"

func _capture_spare_target() -> void:
	if _role == "host":
		var found: bool = await _await_until(func(): return _spare_tree().length() > 0, _step_timeout())
		if found:
			_spare_target = _spare_tree()
		_root._chat.submit(TREE_TARGET_PROBE + (_spare_target if found else "none"))
		return
	# The host only names the target once its own trees have loaded, which under CPU load can take most of a
	# step timeout; wait a second round (scaled with the link) before giving up.
	var probe_heard := func(): return not _chat_line("chat", TREE_TARGET_PROBE, "").is_empty()
	var heard: bool = await _await_until(probe_heard, _step_timeout() + CLIENT_LAG_SECS * _time_scale)
	if not heard:
		print("net-harness: tree target probe not heard yet, waiting one more round")
		heard = await _await_until(probe_heard, _step_timeout() + CLIENT_LAG_SECS * _time_scale)
	if not heard:
		push_error("net-harness: tree_cleared target not received (no '%s' chat line from the host)" % TREE_TARGET_PROBE)
		return
	var text := str(_chat_line("chat", TREE_TARGET_PROBE, "")["text"])
	var named := text.substr(text.find(TREE_TARGET_PROBE) + TREE_TARGET_PROBE.length()).strip_edges()
	if named == "none":
		return
	if not named.begins_with("tree_") or named.contains(" "):
		push_error("net-harness: tree_cleared target not received: the host's probe named '%s'" % named.left(80))
		return
	_spare_target = named

## The in-reach tree with the greatest id, or "" when there are no more than `TARGETS_NEEDED` in reach.
func _spare_tree() -> String:
	var all := in_reach_targets(_shared_trees(), RENDEZVOUS, TARGET_REACH, 1000)
	if all.size() <= TARGETS_NEEDED:
		return ""
	return str(all[all.size() - 1])

## Phase 113 — a frontier record reaches the client.
##
## The previous step left a recorded chunk with shifted corner heights. The host now computes the record
## of the chunk east of it with `Frontier`, which must reuse the recorded corners it shares with its
## recorded neighbours (the plain generator knows nothing of the shift), records it and re-scopes the
## peer. Phase 114: no recorded chunk is edited here; each side reads the expected shared corners off
## the records it already holds (`_frontier_expected`, the neighbours only, in `Frontier`'s own order).
## The client waits for a record carrying them, and both report biome and heights.
func _frontier_expected(chunk: Vector2i) -> Array:
	var recs := Frontier.gather(chunk)
	recs.erase(chunk)
	var nw := Frontier._recorded_corner(chunk, recs)
	var sw := Frontier._recorded_corner(chunk + Vector2i(0, 1), recs)
	return [nw, sw]

func _step_frontier_record_synced() -> void:
	var base: Vector2i = _root._chunk_manager.world_to_chunk(Vector2(RENDEZVOUS.x, RENDEZVOUS.z))
	var chunk := base + Vector2i(1, 0)
	var shared := _frontier_expected(chunk)
	if _role == "host":
		if is_nan(shared[0]) or is_nan(shared[1]):
			_report("frontier_record_synced", "fail", "no_neighbour_record")
			return
		var seed_value := int(_root._terrain.get_world_seed())
		var rec := RegionStore.normalize_gen(Frontier.record_for(chunk, seed_value))
		if rec.is_empty() or absf(float(rec["h"][0]) - float(shared[0])) > 0.001 or absf(float(rec["h"][2]) - float(shared[1])) > 0.001:
			_report("frontier_record_synced", "fail", "host_frontier_not_shared")
			return
		ChunkRecords.set_record(chunk, rec)
		var peer := _rediscover_peer()
		if peer == 0:
			_report("frontier_record_synced", "fail", "no_peer")
			return
		_root._peer_records_msec.erase(peer)
		_root._snapshot_wiring.send_snapshot(peer, _root._snapshot_wiring.build_snapshot(peer, false, RENDEZVOUS, false))
		await _await_link_drained()
		_report("frontier_record_synced", verdict(true, true), _record_detail(rec))
		return
	if is_nan(shared[0]) or is_nan(shared[1]):
		_report("frontier_record_synced", "fail", "no_neighbour_record")
		return
	# The client's own join snapshot may already hold the plain record here: wait for the frontier one.
	var ok: bool = await _await_until(func():
		if not ChunkRecords.has_record(chunk):
			return false
		var h: Array = ChunkRecords.get_record(chunk)["h"]
		return absf(float(h[0]) - float(shared[0])) <= 0.001 and absf(float(h[2]) - float(shared[1])) <= 0.001,
		_step_timeout())
	if not ok:
		_report("frontier_record_synced", "fail", "no_frontier_record_received")
		return
	_report("frontier_record_synced", "ok", _record_detail(ChunkRecords.get_record(chunk)))

## Phase 145 — a fold is local to the peer that crosses. The client crosses a pole with a creature in its
## window: the creature keeps its id and lands at the fold's image, and a later host position for it (in the
## host's frame) is replayed into the client's. The host, which did not cross, keeps its own creatures
## where they are and never learns of the probe.
func _step_fold_carries_creatures() -> void:
	var iid := "creature_harness_fold_probe"
	if _role == "host":
		await _await_settle(2.0)
		var ok: bool = not _root._creature._instances.has(iid)
		_report("fold_carries_creatures", verdict(ok, true), "kept-and-host-unmoved" if ok else "host_saw_probe")
		return
	var pole_m := float(TerrainSlice.pole_chunks()) * TerrainSlice.CHUNK_METERS
	var start := Vector3(100.5, 5.0, pole_m + 40.0)
	_root._creature.apply_creature_state(iid, "ForestBoar", "idle", start)
	_root._creature.fold_contents(true, 1)
	var want := TerrainSlice.fold_world_vec_like(start, true, 1)
	var pos: Vector3 = _root._creature.get_instance_position(iid)
	var ok: bool = _root._creature._instances.has(iid) and pos.distance_to(want) < 0.01
	var next := start + Vector3(2.0, 0.0, 0.0)
	_root._creature.apply_creature_state(iid, "ForestBoar", "idle", next)
	ok = ok and _root._creature.get_instance_position(iid).distance_to(TerrainSlice.fold_world_vec_like(next, true, 1)) < 0.01
	_root._creature.prune_carried(func(_c): return false)
	_report("fold_carries_creatures", verdict(ok, true), "kept-and-host-unmoved" if ok else "probe_not_carried")

## Phase 171 — a creature delta for a creature half a lap from the origin lands on the client within 1 cm; the
## client's record must follow a 0.1 m step, not the float32 grid (about 2 m there).
## Phase 195 — the host sends both deltas as a creature does (`creature_state_changed`, relayed through the AOI
## broadcast, #464). The peer's AOI entry stands at the probe for the two emits and is put back.
func _step_creature_far_delta() -> void:
	var iid := "creature_harness_far_probe"
	var far := { "chunk": Vector2i(625000, 3), "local": Vector3(5.0, 2.0, 5.0) }
	var next := { "chunk": Vector2i(625000, 3), "local": Vector3(5.1, 2.0, 5.0) }
	if _role == "host":
		var peers: PackedInt32Array = _root.multiplayer.get_peers()
		if peers.is_empty():
			_report("creature_far_delta", "fail", "no_connected_peer")
			return
		await _await_settle(1.0)
		var sent: int = await LateSteps.new().far_delta_sent(self, peers[0], iid, [far, next])
		_report("creature_far_delta", verdict(sent == 2, true), "within_1cm" if sent == 2 else "far_delta_not_relayed")
		return
	# The fold step left this client in a folded frame, which would replay onto the host's positions: set it
	# aside for the probe and put it back.
	var folds: Array = _root._creature._fold_log
	_root._creature._fold_log = []
	var ok: bool = await _await_until(func():
		var got: Dictionary = _root._creature.get_instance_pos(iid)
		return not got.is_empty() and WorldPos.offset_between(next, got).length() < 0.01, _step_timeout())
	_root._creature._fold_log = folds
	_root._creature.despawn_instance(iid)
	_report("creature_far_delta", verdict(ok, true), "within_1cm" if ok else "far_delta_lost")

## Phase 156 — a swing the host resolved for the bound peer reaches that peer's client as the synced combat
## hit and plays an attack on the avatar that client draws for it (its own body, here). The host sends the
## round's attacker as a player id; only the wire key ("p:<peer>") crosses.
func _step_peer_attack_animated() -> void:
	if _role == "host":
		# The peer connected NOW: earlier steps reconnect, and the friend-code step joins a new identity.
		var peers: PackedInt32Array = _root.multiplayer.get_peers()
		var pid: String = _root._networking.get_player_id(peers[0]) if peers.size() > 0 else ""
		if pid == "":
			_report("peer_attack_animated", "fail", "no_connected_peer")
			return
		# Let the client read its baseline before the swing lands.
		await _await_settle(1.0)
		_root._combat_wiring._on_swing_started(pid, "harness_dummy"); GameBus.combat_hit_resolved.emit(pid, "harness_dummy", "hit", 0.0)   # Phase 287: the swing is announced at the click
		await _await_settle(1.0)
		_report("peer_attack_animated", verdict(true, true), "synced")
		return
	var ch: Node = _root._character
	var iid: String = ch.get_player_character()
	if iid == "":
		_report("peer_attack_animated", "fail", "client_has_no_avatar")
		return
	var loco = ch._instances[iid]["locomotion"]
	var base: int = loco.swing_serial
	var got: bool = await _await_until(func(): return loco.swing_serial > base, _step_timeout())
	_report("peer_attack_animated", verdict(got, true), "synced" if got else "no_swing")

## Phase 159 — a gesture the host accepts for the bound peer is seen seated on that peer's client, and a
## pose the host's own body holds reaches the peer as it (re)joins: the host re-runs its join handler,
## which tells the joiner the poses held inside its AOI. SitGround stands in for `/sit` (no seat to read).
## Phase 196: the peer sits on a seat the host's probe reports (0.4 m): the host decides Sit and its lift once,
## and the client's own avatar and the host's avatar of it show that same lift. The peer starts hurt, and the
## host's restRegen reaches its own client (its HP rises).
const HARNESS_SEAT_LIFT := 0.4
## The prefix of the id a client's harvest intent carries to tell the host it reached a step (`_announce_ready`).
const READY_ID_PREFIX := "harness_ready:"

func _step_gesture_synced() -> void:
	if _role == "host":
		var peers: PackedInt32Array = _root.multiplayer.get_peers()
		var pid: String = _root._networking.get_player_id(peers[0]) if peers.size() > 0 else ""
		if pid == "":
			_report("gesture_synced", "fail", "no_connected_peer")
			return
		# A client that reaches this step after the rest heal has already topped the peer up sees no heal.
		if not await _await_client_ready("gesture", pid):
			_report("gesture_synced", "fail", "client_never_arrived")
			return
		await _await_settle(1.0)
		# The host checks `requiresGround` against the terrain under the peer's last report; the harness
		# client reports from a fixed height, so stand its recorded position on the ground first.
		var seen: Vector3 = _root._networking.get_last_known_state(peers[0])
		var floor_y: float = _root._voxel.get_voxel_height_at(Vector2(seen.x, seen.z))
		_root._networking._last_known_states[peers[0]] = Vector3(seen.x, floor_y, seen.z)
		_root._registry.record_simulated_hp(pid, _root._registry.max_hp_of(pid) * 0.5)   # the client starts hurt too
		_root._gesture_wiring.seat_probe = func(_iid: String) -> float: return HARNESS_SEAT_LIFT
		GameBus.gesture_intent.emit("Sit", pid)
		var peer_seated: bool = _root._gesture.held_id(pid) == "Sit"   # decided on the spot, by the host
		# Phase 196 — a pose now ends on a vertical move too, and the client keeps reporting from RENDEZVOUS'
		# height (out of the creatures' reach): anchor the pose there, not on the floor the check stood it on.
		if peer_seated:
			_root._gesture._held[pid]["origin"] = seen
		await _await_settle(2.0)
		# The listen host's own avatar of the peer wears the same lift (when this host draws one).
		var view: String = _root._character.get_peer_character(peers[0])
		var host_lift: float = float(_root._character._instances.get(view, {}).get("seat_lift", HARNESS_SEAT_LIFT))
		var lift_ok: bool = absf(host_lift - HARNESS_SEAT_LIFT) < 0.001
		# The host sits too, then the client "joins afterwards": the join handler hands it the host's pose.
		# The host's body has no floor under it in the harness, so its own ground check cannot be the subject here.
		_root._gesture.request(_root._gesture_wiring._local_id(), "SitGround", true, true, _root._player.get_position())
		await _await_settle(0.5)
		_root._gesture_wiring._on_player_joined(peers[0], pid, true)
		await _await_settle(6.0)   # the client reads both poses before this process (the last step) exits
		_report("gesture_synced", verdict(peer_seated and lift_ok, true),
			"seated" if peer_seated and lift_ok else ("host_refused" if not peer_seated else "host_view_lift_%.2f" % host_lift))
		return
	var ch: Node = _root._character
	var iid: String = ch.get_player_character()
	if iid == "":
		_report("gesture_synced", "fail", "client_has_no_avatar")
		return
	_root._player.set_hp(_root._player.max_hp * 0.5)   # hurt, so the host's rest heal has room
	var hp0: float = _root._player.get_hp()
	var loco = ch._instances[iid]["locomotion"]
	var announced := {}
	var own: bool = await _await_until(func():
		_announce_ready("gesture", announced)   # the host seats this peer only after this
		return loco.is_gesture_held() and loco.gesture_clip == "sit", _step_timeout() * 4.0)
	var lift: float = float(ch._instances[iid].get("seat_lift", -1.0))
	var same_lift: bool = absf(lift - HARNESS_SEAT_LIFT) < 0.001
	var healed: bool = await _await_until(func(): return _root._player.get_hp() > hp0, _step_timeout() * 4.0)   # the rest heal ticks on the host; a slow wan_bad runner needs the same slack as the seat wait
	var late: bool = await _await_until(func(): return _root._gesture_wiring._remote_poses.get(1, "") == "SitGround", _step_timeout())
	var ok := own and same_lift and healed and late
	_report("gesture_synced", verdict(ok, true), "seated" if ok else ("own_missing" if not own else (
		"lift_%.2f" % lift if not same_lift else ("not_healed" if not healed else "late_join_missing"))))

## Phase 161 — a carcass the host works loses those entries on the client, and a carcass the peer carries
## follows it. The host plants a body beside the peer, takes its knife entries, then hands it to the peer
## to carry and walks the peer's reported position; the client reads both through the carcass view.
func _step_carcass_synced() -> void:
	if _role == "host":
		var peer := _peer_id()
		if peer == 0 or not _root._networking.has_last_known_state(peer):
			_report("carcass_synced", "fail", "no_peer_position")
			return
		var pid: String = _root._networking.get_player_id(peer)
		# Under wan_bad the client ran this step 25 s behind the host: the whole carry was over before it looked.
		if not await _await_client_ready("carcass", pid):
			_report("carcass_synced", "fail", "client_never_arrived")
			return
		var at: Vector3 = _root._networking.get_last_known_state(peer) + Vector3(2.0, 0.0, 0.0)
		var cid: String = _root._carcass.create_for_death("ForestBoar", at, "harness")
		await _await_settle(2.0)
		var pool: Array = _root._carcass.workable_entries(cid, "knife")
		var rolls := RandomNumberGenerator.new()
		_root._carcass.resolve_harvest(cid, "knife", 1.0, 10, rolls)
		await _await_settle(2.0)
		# Read the carry at once: the intent resolves synchronously, and a client that has already seen the
		# follow may finish and disconnect (which drops the body) during any wait after this.
		GameBus.carry_intent.emit(cid, pid)
		var carried: bool = _root._carcass.carried_by(pid) == cid
		# The peer walks 6 m; the body follows it on the host (the wiring tick reads the reported position).
		var walked: Vector3 = _root._networking.get_last_known_state(peer) + Vector3(6.0, 0.0, 0.0)
		_root._carcass_wiring.position_probe = func(who: String) -> Vector3: return walked if who == pid else Vector3.ZERO
		# Read the follow as soon as it lands: the client, once it has seen it, finishes and disconnects, and a
		# disconnect drops the body where the host has it at that moment (possibly short of `walked`).
		var followed: bool = carried and await _await_until(func() -> bool:
			return _root._carcass.has_carcass(cid) and _root._carcass.position_of(cid).distance_to(walked) < 0.5, 4.0)
		# The peer stays "walked" while the client watches the body arrive. Scaled with the link like every
		# other wait: once the probe resets, the carrier is back past the leash and lets go of the body, so a
		# fixed 4 s was the client's whole window to see it carried, too short under a lossy link.
		await _await_settle(6.0 * _time_scale)
		_root._carcass_wiring.position_probe = Callable()
		_report("carcass_synced", verdict(carried and followed and not pool.is_empty(), true), "worked-and-carried" if carried and followed else ("carry_refused" if not carried else "did_not_follow"))
		return
	var slice: Node = _root._carcass
	# Every position seen per body (a new one when it moved 0.25 m), not only the first: under a lossy link
	# the first sighting can arrive mid-carry, and the walk then leaves it short of the bar from there.
	var seen_at := {}
	var note := func(id: String) -> void:
		var at: Vector3 = slice.get_carcass(id)["position"]
		var list: Array = seen_at.get(id, [])
		if (list.is_empty() or (list[-1] as Vector3).distance_to(at) > 0.25) and list.size() < 64:
			list.append(at)
		seen_at[id] = list
	var announced := {}
	var saw_worked: bool = await _await_until(func():
		_announce_ready("carcass", announced)   # until the worked body shows: the host plants it only after this
		for id in slice.ids():
			note.call(id)
			var left: Array = slice.get_carcass(id)["entries"]
			if not left.is_empty() and left.all(func(e): return e["tool"] != "knife"):
				return true
		return false, _step_timeout())
	# The host planted the body 2 m beside this peer (+x), so a carry pulls it 2 m back onto the peer and the
	# host's 6 m walk leaves it 4 m past where it first appeared. Measured from any position this client saw it
	# at (`seen_at`), so a late first sighting still counts the whole walk; this client's own
	# position need not match the host's last report of it. The bar is the host's own (within 0.5 m of the
	# walk's end): finishing earlier disconnects this peer while the body is still on its way, and the host
	# then drops it short of where its check looks.
	var saw_follow: bool = saw_worked and await _await_until(func():
		for id in slice.ids():
			note.call(id)
			var c: Dictionary = slice.get_carcass(id)
			if str(c["carrier"]) == "":
				continue
			for at: Vector3 in seen_at.get(id, []):
				if (c["position"] as Vector3).distance_to(at) > 3.5:
					return true
		return false, _step_timeout())
	_report("carcass_synced", verdict(saw_worked and saw_follow, true), "worked-and-carried" if saw_worked and saw_follow else ("entries_not_synced" if not saw_worked else "carry_not_followed"))

## Phase 157 — a creature the host kills lands where the HOST decided, and the client sees the same spot.
## The host announces the death with its own landing (the value `BattleSlice` computes in play); the client
## reads the creature dead at that position, never one it chose.
const DEATH_PROBE_ID := "creature_harness_death_probe"
## The host's push, east of where the probe stood. The harness peers stand ~2e7 m out, where float32 steps are 2 m, so the
## probe is thrown a whole number of steps: the landing is then exact on both sides (play pushes 0.5..1.5 m).
const DEATH_PROBE_PUSH := Vector3(8.0, 0.0, 0.0)

func _step_death_landing_synced() -> void:
	if _role == "host":
		var peer := _peer_id()
		if peer == 0 or not _root._networking.has_last_known_state(peer):
			_report("death_landing_synced", "fail", "no_peer_position")
			return
		# Beside the peer, so the creature is inside its area of interest.
		var from: Vector3 = _root._networking.get_last_known_state(peer) + Vector3(3.0, 0.0, 0.0)
		_root._creature.apply_creature_state(DEATH_PROBE_ID, "ForestBoar", "idle", from)
		await _await_client_ready("death_landing", _root._networking.get_player_id(peer))   # a lagging wan_bad client has not reached the step: let it learn the creature standing before it dies
		await _await_settle(2.0)
		GameBus.creature_died.emit(DEATH_PROBE_ID, from, "harness", from + DEATH_PROBE_PUSH)
		await _await_settle(2.0)
		# Flat distance: the slice sets the body's height from the surface under the landing spot.
		var at: Vector3 = _root._creature.get_instance_position(DEATH_PROBE_ID)
		var landed: bool = Vector2(at.x - from.x - DEATH_PROBE_PUSH.x, at.z - from.z - DEATH_PROBE_PUSH.z).length() < 0.01
		_report("death_landing_synced", verdict(landed, true), "host-landed" if landed else "host_not_moved")
		return
	# The client saw the probe standing at `stood`, then dead exactly one push away from it.
	var seen := {}; var ann := {}
	var got: bool = await _await_until(func():
		_announce_ready("death_landing", ann); var inst: Dictionary = _root._creature._instances.get(DEATH_PROBE_ID, {})
		if inst.is_empty():
			return false
		if str(inst["state"]) != "dead":
			seen["stood"] = inst["position"]
			return false
		if not seen.has("stood"):
			return false
		var moved: Vector3 = (inst["position"] as Vector3) - (seen["stood"] as Vector3)
		return Vector2(moved.x - DEATH_PROBE_PUSH.x, moved.z - DEATH_PROBE_PUSH.z).length() < 0.02, _step_timeout())
	var last: Dictionary = _root._creature._instances.get(DEATH_PROBE_ID, {})
	_report("death_landing_synced", verdict(got, true), "host-landed" if got else "landing_not_synced-%s-%s" % [
		str(last.get("state", "absent")), str(seen.get("stood", "never_stood"))])

func _record_detail(rec: Dictionary) -> String:
	var hs: Array = []
	for h in rec["h"]:
		hs.append("%.2f" % float(h))
	return "%s:%s" % [str(rec["b"]), "/".join(hs)]

# ---------------------------------------------------------------------------
# Plumbing
# ---------------------------------------------------------------------------
var _yaw := preload("res://src/tests/harness_yaw.gd").new()   # Phase 282 — the fall yaws this side was sent
func _on_chop_requested(tree_id: String, _player_id: String) -> void:
	_chops.append(tree_id)

## Deaths this side has announced over the whole run.
##
## The sibling of `_chops`, and it exists for the same class of reason. A step that means
## "the peer took the hit" cannot open a window HERE and wait for the body to be DOWN: the two
## processes are not synchronized (see the class docstring), the host forwards the hit as soon
## as ITS timeline reaches that step — which can be several of this side's steps early — and a
## countdown is only `PlayerRules.RESPAWN_DELAY` long, so the body can be back up, at full
## health, before this side ever looks. Observed over the whole run, the transient is seen
## wherever it happened.
##
## It is also the right evidence for "the countdown ran": `player_died` is emitted ONLY
## through the door that arms it (`PlayerSlice.set_hp` / `_die`), so a counted death is proof
## the body was handed a zero and a timer with it — which is what makes "still waiting, or
## already back" an honest assertion rather than a race with the clock.
var _deaths: int = 0

func _on_player_died(_position: Vector3, _killer_id: String, _landing: Vector3) -> void:
	_deaths += 1

## `/heal` landings on THIS machine, counted over the whole run like deaths. Steps have no barrier, so
## under a lossy link the client can reach the admin step after the host's heal already landed; hurting
## itself then would overwrite the heal, and no second heal ever comes.
var _admin_heals: int = 0

func _on_admin_healed() -> void:
	_admin_heals += 1

## The lowest token level seen for the peer while the rate-limit step waits. Sampled
## inside the convergence predicate rather than once at the end: the bucket refills at
## `RATE_BUCKET_REFILL_PER_SEC`, so a reading taken after the step has converged says
## nothing about what the burst did — the burst's evidence is the MINIMUM, not the final
## value.
var _min_tokens: float = 1.0e9

func _sample_tokens() -> void:
	var bucket: Dictionary = _root._networking._rate_buckets.get(_peer_id(), {})
	_min_tokens = minf(_min_tokens, float(bucket.get("tokens", _min_tokens)))

## The rate-limit step's convergence predicate: sample the bucket, then ask whether the
## steady chop after the burst got through. Two statements, so it cannot be a lambda body
## (GDScript lambdas are single-expression here).
func _steady_check(tree_id: String) -> bool:
	_sample_tokens()
	return _chop_count(tree_id) >= 2

## How many times a tree chop was CONSUMED over the whole run — the pass/fail decision of
## the reach guard, which is "did GameBus.tree_chop_requested fire".
##
## Counted over the whole run rather than inside a per-step window, because the two
## processes are NOT synchronized: one side's steps mostly send and move on, so its traffic
## can arrive while the other side is still waiting on a 25 s convergence deadline. A
## window that opened at the start of the observing step therefore MISSED traffic that had
## already arrived — the harness reported a guard failure for a guard that had worked.
## Every target is named by exactly one step (see the step bodies), so a whole-run count is
## exact, and the count is what lets one tree prove two different things (a first
## consumption and, after the burst, a second one that was not starved).
func _chop_count(tree_id: String) -> int:
	var n := 0
	for id in _chops:
		if str(id) == tree_id:
			n += 1
	return n

## True when any tree beyond the refusal radius was consumed. Used by the out-of-reach step,
## which cannot compare tree ids across processes but CAN check the host's own far set: an
## intent naming a tree that far away must never be consumed.
func _any_beyond_consumed() -> bool:
	for id in _chops:
		var rec: Dictionary = _root._tree.get_tree_record(str(id))
		if rec.is_empty():
			continue
		var pos: Variant = rec.get("position", Vector3.ZERO)
		if pos is Vector3 and Vector2((pos as Vector3).x, (pos as Vector3).z).distance_to(
				Vector2(RENDEZVOUS.x, RENDEZVOUS.z)) > TARGET_BEYOND:
			return true
	return false

## `await`-driven wait for a predicate, bounded by a wall-clock deadline. Yields real
## frames, which is the ONLY reason this runner exists: an ENet peer delivers nothing
## without them.
## Wait until the host's emulated link has delivered everything queued (a snapshot is many packets behind a
## bandwidth cap), so the host's short remaining timeline does not quit under a client mid-delivery.
func _await_link_drained() -> void:
	await _await_settle(1.0)
	await _await_until(func(): return _root._networking._pending.is_empty(), _step_timeout() * 2.0)

func _step_timeout() -> float:
	return STEP_TIMEOUT_SECS * _time_scale

func _absence_window() -> float:
	return ABSENCE_WINDOW_SECS * _time_scale

func _await_until(predicate: Callable, timeout: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(timeout * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if bool(predicate.call()):
			return true
		_keepalive()
		await get_tree().process_frame
	return bool(predicate.call())

## Host: wait until the client `pid` announces it reached step `tag` (`_announce_ready`). Steps have no
## barrier, so on a slow link the client can run a step well after the host; a step whose host side acts
## once and moves on waits here first. False when the client never came.
func _await_client_ready(tag: String, pid: String) -> bool:
	var ready := { "seen": false }
	var on_intent := func(id: String, who: String) -> void:
		if id == READY_ID_PREFIX + tag and who == pid:
			ready["seen"] = true
	GameBus.harvest_intent.connect(on_intent)
	var came: bool = await _await_until(func() -> bool: return bool(ready["seen"]), _step_timeout() * 4.0)
	GameBus.harvest_intent.disconnect(on_intent)
	return came

## Client: tell the host this peer reached step `tag`, at most once a second (`state` keeps the clock; call it
## from the step's wait predicate). It rides the client's own harvest intent, bound to its connection by the
## host, which refuses the unknown carcass id and changes nothing.
func _announce_ready(tag: String, state: Dictionary) -> void:
	var now := Time.get_ticks_msec()
	if state.has("at") and now - int(state["at"]) < 1000:
		return
	state["at"] = now
	GameBus.harvest_intent.emit(READY_ID_PREFIX + tag, "")

## Burn real frames (delivery, not wall-clock-only) for `secs`.
##
## A coroutine, so EVERY call site must `await` it: called bare it returns at the first
## yielded frame and the step runs with no wait at all, which is how this runner's steps
## once reported on a scenario that never waited (see `unawaited_waits`, which audits the
## source for exactly this, and `_self_audit`, which runs the audit on every boot).
func _await_settle(secs: float) -> void:
	var deadline := Time.get_ticks_msec() + int(secs * 1000.0)
	while Time.get_ticks_msec() < deadline:
		_keepalive()
		await get_tree().process_frame

## Keep the connection alive while this side waits, and re-pin the position the reach guard
## measures against while doing it.
##
## ENet drops a peer that goes quiet (`ENET_PEER_TIMEOUT_LIMIT`), and this scenario is full
## of deliberate waits: a step that asserts an ABSENCE waits seconds for something not to
## happen, and a step whose counterpart is still busy waits on a 25 s convergence deadline.
## Without this the client was disconnected mid-scenario — the run where it happened showed
## `[Networking] disconnected from host` on the client and every later host step reporting
## no bound peer, which looked like a broken guard rather than a dead socket.
##
## Deliberately a REAL game packet (`player_state_sync_requested`, the same signal
## `PlayerSlice._broadcast_state` uses) rather than a harness-only no-op: it needs no
## handshake, it is cheap, it is routed harmlessly, and it re-reports RENDEZVOUS — so the
## reach evidence the guard measures against stays pinned for the whole scenario.
const KEEPALIVE_INTERVAL_SECS := 1.0
var _last_keepalive_ms: float = 0.0

func _keepalive() -> void:
	if _role != "client":
		return
	var now := float(Time.get_ticks_msec())
	if now - _last_keepalive_ms < KEEPALIVE_INTERVAL_SECS * 1000.0:
		return
	_last_keepalive_ms = now
	_report_position()

func _report(step: String, verdict_text: String, detail: String) -> void:
	# A `fail` line is this side's assertion NOT holding, so it also decides the process's
	# exit code (see `_finish`): the log is the cross-process channel, but the exit code is
	# what a process check reads without parsing anything.
	if verdict_text == "fail":
		_failed = true
	var line := format_line(step, verdict_text, str(detail).replace(" ", "_"))
	_lines.append(line)
	print(line)

## The client's position, reported the way the shipped client reports it (the same bus
## signal `PlayerSlice._broadcast_state()` uses), so the host's reach guard measures
## against a real movement packet rather than a harness-only path.
func _report_position() -> void:
	if _report_actual:
		var wp: Dictionary = _root._player.get_world_pos()
		GameBus.player_state_sync_requested.emit({
			"position": WorldPos.to_scene(wp, Vector2i.ZERO), "world_pos": wp,
			"hp": PlayerSlice.MAX_HP, "max_hp": PlayerSlice.MAX_HP,
		})
		return
	GameBus.player_state_sync_requested.emit({
		"position": RENDEZVOUS, "hp": PlayerSlice.MAX_HP, "max_hp": PlayerSlice.MAX_HP,
	})

## True while the client reports where its body REALLY is rather than RENDEZVOUS (the admin
## teleport step, which has to show the host the body at its new spot).
var _report_actual: bool = false

## The host saves into its own directory, emptied before the boot: a world record left by
## any earlier run (or by the dev server) would be adopted by `_boot_server` and replace
## the seed `_pin_world_seed` chose, and a stale player record would leak into the scenario.
const HARNESS_SAVE_DIR := "user://net_harness/server/"

func _fresh_save_dir() -> void:
	# This empties a directory, so refuse anything that is not the harness's own scratch dir
	# under user:// (a future edit pointing the constant at a real save folder must fail loudly).
	if not HARNESS_SAVE_DIR.begins_with("user://net_harness/") or ".." in HARNESS_SAVE_DIR:
		push_error("net-harness: refusing to clear '%s' (not under user://net_harness/)" % HARNESS_SAVE_DIR)
		_failed = true
		return
	_root._persistence.server_save_dir = HARNESS_SAVE_DIR
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(HARNESS_SAVE_DIR))
	_clear_dir(HARNESS_SAVE_DIR)

## Remove every file under `path`, subdirectories included: the region store writes into
## `regions/`, and a region left by an earlier run (a felled tree, a chunk record) leaks into this one.
func _clear_dir(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for sub in dir.get_directories():
		_clear_dir(path.path_join(sub))
		dir.remove(sub)
	for file in dir.get_files():
		dir.remove(file)

## Trees chunk (0,0) must grow for the scenario to draw its targets from it, with margin
## over `TARGETS_NEEDED` (Phase 44: tree count is a seeded roll, and a clearing has none).
const MIN_ORIGIN_TREES := 5

## The seed `_pin_world_seed` chose; checked again once the world record has been loaded.
var _pinned_seed := 0

## Host side: replace the fresh world's random seed with the first seed whose origin chunk
## is a tree biome with at least `MIN_ORIGIN_TREES` trees. Every target the driver compares
## comes from chunk (0,0), so an unlucky random seed (a clearing, a treeless biome) would
## fail the run for a reason unrelated to the guards under test. The client adopts the
## host's seed from the snapshot, so only the host pins it.
func _pin_world_seed() -> void:
	var terrain: Variant = _root._terrain
	var origin := Vector2i(0, 0)
	for candidate in range(1, 1000):
		terrain.set_world_seed(candidate)
		var biome: String = str(terrain.get_biome_at_chunk(origin))
		if _root._tree.tree_count_for(origin, biome) < MIN_ORIGIN_TREES:
			continue
		# Count alone is not enough: the scenario needs `TARGETS_NEEDED` trees within reach
		# of the rendezvous, so trial-spawn the chunk and look at where the trees stand.
		_root._tree.spawn_for_chunk(origin)
		var usable := _targets().size() >= TARGETS_NEEDED
		_root._tree.despawn_for_chunk(origin)
		if usable:
			_pinned_seed = candidate
			return
	push_error("net-harness: no seed gives chunk (0,0) enough trees")
	_failed = true
	_finish()

func _trees() -> Array:
	var t: Variant = _root._tree
	return t.get_all_trees() if t != null and t.has_method("get_all_trees") else []

## The trees of chunk (0,0) — the ONE chunk both processes are guaranteed to hold. The
## host streams chunks on a per-frame budget, so a joining peer's snapshot carries the
## chunks loaded by then and the client seeds exactly those; the two tables therefore
## agree on the origin chunk and can differ elsewhere (see `steps()`). Every target the
## driver compares is drawn from here.
func _shared_trees() -> Array:
	var out: Array = []
	for t in _trees():
		if t is Dictionary and t.get("chunk", null) == Vector2i(0, 0):
			out.append(t)
	return out

func _targets() -> Array:
	return in_reach_targets(_shared_trees(), RENDEZVOUS, TARGET_REACH, TARGETS_NEEDED)

## The one peer this process is talking to: the host's first bound peer, or the host
## (peer 1) from the client's side.
##
## Learned ONCE, in the handshake, and remembered — rather than re-derived from
## `NetworkingSlice._player_ids` at every step. Re-deriving it asked "who is connected
## right now" on each call, which is a different question from "who did this scenario
## handshake with" and answered it differently the moment anything about the live
## mapping changed.
func _peer_id() -> int:
	return _bound_peer

## The scenario's player id — the identity the handshake bound, which is what every step
## means by "the peer". Stable across the reconnect; see `_bound_player_id`.
func _bound_id() -> String:
	return _bound_player_id if _bound_player_id != "" else _root._networking.get_player_id(_peer_id())

## The identity currently bound to THIS peer id — the transport mapping, "" when that
## connection is gone. Distinct from `_bound_id()` on purpose: "is this peer still
## connected" and "which player is this scenario about" stopped having the same answer the
## moment ENet reassigned the peer id on reconnect.
func _live_bound_id() -> String:
	return _root._networking.get_player_id(_peer_id())

## Host side: find the connection this scenario is about — the one the host has BOUND an
## identity to — and remember it. Discovery happens once, here, so every later step asks
## the same question about the same peer rather than "who is connected right now".
func _discover_peer() -> int:
	if _bound_peer != 0:
		return _bound_peer
	for pid in _root._networking._player_ids:
		if str(_root._networking._player_ids[pid]) != "":
			_bound_peer = int(pid)
			return _bound_peer
	return 0

## Forget the transport id and resolve it again — the reconnect step's replacement for the
## connection that died. The PLAYER id is untouched: a genuine reconnect comes back under
## the same one, and this scenario asserts that it does.
func _rediscover_peer() -> int:
	_bound_peer = 0
	return _discover_peer()

## Phase 182 — the host's admin `/speed`, `/fly` and `/heal` on the peer reach the peer's own body, and
## the peer (not an admin) is told it is none. The client hurts itself first so the heal has a gap to fill.
func _step_admin_moves_synced() -> void:
	if _role == "host":
		var peers: PackedInt32Array = _root.multiplayer.get_peers()
		var pid: String = _root._networking.get_player_id(peers[0]) if peers.size() > 0 else ""
		if pid == "":
			_report("admin_moves_synced", "fail", "no_connected_peer")
			return
		await _await_settle(2.0)
		var handle: String = _root._registry.public_handle(pid)
		_root._chat.handle_intent("/speed 2 %s" % handle, "")
		_root._chat.handle_intent("/fly %s" % handle, "")
		_root._chat.handle_intent("/heal %s" % handle, "")
		var moves: Dictionary = _root._chat.admin_moves_of(pid)
		var ok: bool = is_equal_approx(float(moves["speed"]), 2.0) and bool(moves["fly"])
		await _await_settle(2.0)
		_report("admin_moves_synced", verdict(ok, true), "sent" if ok else "host_refused")
		return
	# The client hurts itself first so the heal has a gap to fill, unless the heal already landed (see
	# `_admin_heals`): then the gap would never be filled.
	if _admin_heals == 0:
		_root._player.set_hp(40.0)
	var admin_flag: bool = _root._ui != null and _root._ui.is_admin
	var moved: bool = await _await_until(func(): return is_equal_approx(_root._player.admin_speed_factor, 2.0) and _root._player.flying, _step_timeout())
	var healed: bool = await _await_until(func(): return _admin_heals > 0 and _root._player.get_hp() >= PlayerSlice.MAX_HP, _step_timeout())
	var ok := moved and healed and not admin_flag
	_report("admin_moves_synced", verdict(ok, true), "sent" if ok else ("not_moved" if not moved else ("not_healed" if not healed else "client_thinks_admin")))

## Phase 178 — the host grows the peer's attributes from skill XP and `attributes_synced` reaches that owner over
## the socket (the host's own body is untouched); then the client sends a packet that claims attribute values,
## and the host refuses and counts it, leaving the record as it was.
func _step_attributes_synced() -> void:
	const DETAIL := "owner-synced-claim-refused"
	if _role == "host":
		var peers: PackedInt32Array = _root.multiplayer.get_peers()
		var pid: String = _root._networking.get_player_id(peers[0]) if peers.size() > 0 else ""
		if pid == "":
			_report("attributes_synced", "fail", "no_connected_peer")
			return
		var own_before: Dictionary = _root._player.attributes.duplicate()
		var gained: Array = _root._registry.grant_skill_xp(pid, "Skinning", 20000)
		var refused: bool = await _await_until(func(): return _root._networking.attributes_refused >= 1, _step_timeout() * 2.0)
		var rec: Dictionary = _root._registry.get_attributes(pid)
		var held := int(rec["strength"]) == 10 and int(rec["vitality"]) > 10
		var untouched: bool = _root._player.attributes == own_before
		var ok := not gained.is_empty() and refused and held and untouched
		_report("attributes_synced", verdict(ok, true), DETAIL if ok else ("no_growth" if gained.is_empty() else ("claim_not_refused" if not refused else ("claim_applied" if not held else "host_body_moved"))))
		return
	var got: bool = await _await_until(func(): return int(_root._player.attributes.get("vitality", 10)) > 10, _step_timeout())
	var max_hp_ok: bool = got and is_equal_approx(_root._player.max_hp, AttributeRules.stat("maxHp", _root._player.attributes))
	GameBus.packet_send_requested.emit(1, { "type": "attributes_intent", "attributes": { "strength": 30, "vitality": 30 } })
	await _await_settle(1.0)
	var strength_ok := int(_root._player.attributes.get("strength", 10)) == 10
	var ok := got and max_hp_ok and strength_ok
	_report("attributes_synced", verdict(ok, true), DETAIL if ok else ("not_received" if not got else ("max_hp_stale" if not max_hp_ok else "claim_applied")))

## Phase 181 — the names and the look the creation step uses. The host's own player takes HOST_NAME; the client
## then asks for the same name case-folded (refused as taken) and takes CLIENT_NAME.
const HOST_NAME := "Akira"
const HOST_LOOK := { "gender": "feminine", "hair": "hair_f_bob", "hairColor": 129 }
const CLIENT_NAME := "Renée"

## Creation answers this process saw for its own player, in order: [action, reason].
var _creations_seen: Array = []

func _on_creation_resolved(_player_id: String, action: String, reason: String, _state: Dictionary) -> void:
	_creations_seen.append([action, reason])

## Phase 181 — `create_character` over the socket. The host's own player creates a character first; the client
## sees that player's look (the gender preset and hair colour on its avatar) and nameplate, asks for the same
## name case-folded and is refused with `name_taken`, then creates its own, which the host records.
func _step_create_character() -> void:
	const DETAIL := "taken-refused-look-and-nameplate-seen"
	var host_id: int = _root._networking.HOST_PEER_ID
	if _role == "host":
		var peers: PackedInt32Array = _root.multiplayer.get_peers()
		var pid: String = _root._networking.get_player_id(peers[0]) if peers.size() > 0 else ""
		if pid == "":
			_report("create_character", "fail", "no_connected_peer")
			return
		var mine: Dictionary = HOST_LOOK.duplicate()
		mine["name"] = HOST_NAME
		GameBus.character_creation_intent.emit("create", mine, "")
		var host_ok: bool = _root._registry.display_name(_root._registry.local_player_id) == HOST_NAME
		# The client draws this player only while the host relays its body (a dedicated host's own body does not
		# broadcast): report it a few times, the way the shipped body does, so the client builds the avatar it dresses.
		for i in 8:
			var here: Vector3 = _root._player.get_position()
			GameBus.player_state_sync_requested.emit({ "position": here, "world_pos": WorldPos.from_world(here.x, here.y, here.z),
				"hp": float(PlayerSlice.MAX_HP), "max_hp": float(PlayerSlice.MAX_HP) })
			await _await_settle(0.25)
		var created: bool = await _await_until(func(): return _root._registry.display_name(pid) == CLIENT_NAME, _step_timeout() * 2.0)
		_report("create_character", verdict(host_ok and created, true), DETAIL if host_ok and created else ("host_not_created" if not host_ok else "peer_not_created-%s" % _root._registry.display_name(pid)))
		return
	var look_ok: bool = await _await_until(func(): return str(_root._character.get_peer_look(host_id).get("name", "")) == HOST_NAME, _step_timeout())
	var avatar: String = _root._character.get_peer_character(host_id)
	var plate_ok: bool = look_ok and await _await_until(func(): return _root._character.get_nameplate(_root._character.get_peer_character(host_id)) == preload("res://src/character/title_rules.gd").nameplate(HOST_NAME, "Newcomer"), _step_timeout())   # Phase 273: Newcomer under the name
	avatar = _root._character.get_peer_character(host_id)
	var app: Dictionary = _root._character.get_appearance(avatar) if avatar != "" else {}
	var body_ok: bool = int(app.get("hairColor", -1)) == int(HOST_LOOK["hairColor"]) and str(app.get("hair", "")) == str(HOST_LOOK["hair"])
	_creations_seen.clear()
	var dup: Dictionary = HOST_LOOK.duplicate()
	dup["name"] = HOST_NAME.to_upper()
	GameBus.character_creation_intent.emit("create", dup, "")
	var refused: bool = await _await_until(func(): return not _creations_seen.is_empty(), _step_timeout())
	var taken: bool = refused and str(_creations_seen[0][1]) == "name_taken"
	await _await_settle(1.0)   # past the host's per-player creation rate limit
	var own := { "name": CLIENT_NAME, "gender": "masculine", "hair": "hair_m_spiky", "hairColor": 41 }
	GameBus.character_creation_intent.emit("create", own, "")
	var created: bool = await _await_until(func(): return _creations_seen.size() >= 2 and str(_creations_seen[1][1]) == "", _step_timeout())
	var ok := look_ok and plate_ok and body_ok and taken and created
	_report("create_character", verdict(ok, true), DETAIL if ok else ("look_not_seen" if not look_ok else ("no_nameplate-avatar_%s" % str(avatar != "") if not plate_ok \
		else ("body_not_dressed-%s" % str(app.get("hair", "")) if not body_ok else ("duplicate_not_refused-%s" % str(_creations_seen) if not taken else "not_created-%s" % str(_creations_seen))))))

## Phase 182 — `/regen world` on the host reaches the client: it drops its records and edits, restreams
## and is sent its scope again.
func _step_world_regen_synced() -> void:
	if _role == "host":
		await _await_settle(1.0)
		var why: String = _root._admin_wiring.regen_world()
		await _await_settle(5.0)   # the client applies it before this process (the last step) exits
		_report("world_regen_synced", verdict(why == "", true), "regenerated" if why == "" else why)
		return
	var got: bool = await _await_until(func(): return _root._admin_wiring.regens_applied >= 1, _step_timeout())
	var clean: bool = got and _root._voxel.get_edits().is_empty()
	_report("world_regen_synced", verdict(clean, true), "regenerated" if clean else ("not_received" if not got else "edits_left"))

## Phase 205 — the host builds a Ferrite block (its own structure) a metre from the client. The client hits it
## over the socket: the hit is damage, never a removal, and `block_damaged` reaches both peers. The client then
## tries to build on it with Ashite the host gave it: the host refuses, the client's pack keeps the block and
## no placement reaches either side.
const STRUCTURE_MAT := "Ferrite"
const STRUCTURE_TRY_MAT := "Ashite"
var _structure_places: Array = []
var _structure_place_requests: int = 0
## Host: the client's own id and where it stood during `structure_damage` (the next step judges its move from it).
var _structure_actor: String = ""
var _structure_home: Dictionary = {}
## Client: teleports seen before `self_respawn` (counted in the step before, so a quick teleport is not missed).
var _teleports_before_wall: int = 0

func _on_structure_edit(action: String, pos: Vector3, _normal: Vector3, material: String) -> void:
	if action == "place":
		_structure_places.append([pos, material])

func _on_structure_place_requested(_pos: Vector3, _normal: Vector3, player_id: String, _material: String, _exact: Dictionary) -> void:
	if player_id != "" and player_id == _structure_actor:
		_structure_place_requests += 1

## Ground metres between two `{chunk, local}` records (x and z only).
func _ground_dist(a: Dictionary, b: Dictionary) -> float:
	var d: Vector3 = Vector3((a["chunk"] as Vector2i).x - (b["chunk"] as Vector2i).x, 0.0, (a["chunk"] as Vector2i).y - (b["chunk"] as Vector2i).y) * WorldPos.CHUNK_METERS \
		+ ((a["local"] as Vector3) - (b["local"] as Vector3))
	return Vector2(d.x, d.z).length()

func _step_structure_damage() -> void:
	var st: Node = _root._structures
	var voxel: VoxelSlice = _root._voxel
	_structure_places.clear()
	GameBus.block_changed.connect(_on_structure_edit)
	await _await_settle(2.0 * _time_scale)
	if _role == "host":
		GameBus.block_place_requested.connect(_on_structure_place_requested)
		var peer := _peer_id()
		var bound := _live_bound_id()
		_structure_actor = bound
		var got_pos: bool = await _await_until(func(): return not _root._networking.get_last_known_exact(peer).is_empty(), _step_timeout())
		_structure_home = _root._networking.get_last_known_exact(peer)
		var xz: Vector2 = _root._settlements.xz_of_exact(_root._networking.get_last_known_exact(peer)) if got_pos else Vector2.ZERO
		var target := Vector2(xz.x + 1.0, xz.y)
		var tile := Vector2i(floori(target.x / VoxelSlice.TILE_SIZE), floori(target.y / VoxelSlice.TILE_SIZE))
		var loaded := false
		if got_pos:
			loaded = await _await_until(func(): return voxel.get_heightmaps().has(VoxelSlice._chunk_key(VoxelSlice._tile_to_chunk(tile))), _step_timeout())
		if not loaded:
			GameBus.block_place_requested.disconnect(_on_structure_place_requested)
			GameBus.block_changed.disconnect(_on_structure_edit)
			_report("structure_damage", "fail", "no_client_position" if not got_pos else "chunk_not_loaded")
			return
		_root._registry.get_inventory(bound).add_item(STRUCTURE_TRY_MAT, 1)
		GameBus.inventory_synced.emit(bound, _root._registry.get_inventory(bound).get_contents(), _root._registry.get_inventory(bound).get_durability_data())
		_root._inventory.add_item(STRUCTURE_MAT, 1)
		var ground: float = voxel.get_voxel_height_at(target)
		var placed: bool = voxel.place_block(Vector3(target.x, ground, target.y), Vector3.UP, STRUCTURE_MAT)
		var sid: int = st.structure_at(tile, ground + 0.0625)
		var damaged := false
		if placed and sid != 0:
			damaged = await _await_until(func(): return int(st.damage_seen) > 0, _step_timeout())
		var tried: bool = await _await_until(func(): return _structure_place_requests > 0, _step_timeout())
		await _await_settle(1.0 * _time_scale)
		var standing: bool = st.structure_at(tile, ground + 0.0625) == sid
		var left: Dictionary = st.block_durability(tile, ground + 0.0625)
		var worn: bool = not left.is_empty() and float(left["fraction"]) < 1.0
		var refused: bool = tried and st.structure_at(tile, ground + 0.1875) == 0 and _root._registry.get_inventory(bound).get_item_count(STRUCTURE_TRY_MAT) == 1
		await _await_settle(1.5 * _time_scale)
		GameBus.block_place_requested.disconnect(_on_structure_place_requested)
		GameBus.block_changed.disconnect(_on_structure_edit)
		var ok: bool = placed and damaged and standing and worn and refused
		_report("structure_damage", verdict(ok, true), "damage-seen-place-refused" if ok else "placed%d-damaged%d-standing%d-worn%d-tried%d-refused%d" % [int(placed), int(damaged), int(standing), int(worn), int(tried), int(refused)])
		return
	_teleports_before_wall = _teleports_seen.size()
	var built: bool = await _await_until(func():
		for e: Array in _structure_places:
			if str(e[1]) == STRUCTURE_MAT:
				return true
		return false, _step_timeout())
	var has_try: bool = await _await_until(func(): return _root._inventory.get_item_count(STRUCTURE_TRY_MAT) >= 1, _step_timeout())
	var hit_seen := false
	var refused := false
	if built:
		var at: Vector3 = Vector3.ZERO
		for e: Array in _structure_places:
			if str(e[1]) == STRUCTURE_MAT:
				at = e[0]
		var top := at + Vector3(0.0, VoxelSlice.STEP_HEIGHT, 0.0)
		GameBus.block_mine_requested.emit(top, Vector3.UP, "", {})
		hit_seen = await _await_until(func(): return int(_root._structures.damage_seen) > 0, _step_timeout())
		await _await_settle(0.6)   # past the edit rate limit
		var before := _structure_places.size()
		if has_try:
			GameBus.block_place_requested.emit(top, Vector3.UP, "", STRUCTURE_TRY_MAT, {})
		await _await_settle(2.0 * _time_scale)
		refused = has_try and _structure_places.size() == before
	GameBus.block_changed.disconnect(_on_structure_edit)
	var ok: bool = built and hit_seen and refused
	_report("structure_damage", verdict(ok, true), "damage-seen-place-refused" if ok else "built%d-try%d-hit%d-refused%d" % [int(built), int(has_try), int(hit_seen), int(refused)])

## Phase 205 — the host sends the client 24 m east of where it stood; the host walls that spot in with its own
## structure (a ring of Ashite columns two tiles out). The client sends `/respawn`: it dies by its own hand and
## respawns at its bed or spawn, outside the walls. Both check it ended up more than the ring away.
const WALL_RADIUS_TILES := 2
const WALL_STEPS := 12
const WALL_STEP_AWAY_M := 24.0
var _wall_blocks_seen: int = 0

func _on_wall_edit(action: String, _pos: Vector3, _normal: Vector3, material: String) -> void:
	if action == "place" and material == STRUCTURE_TRY_MAT:
		_wall_blocks_seen += 1

func _wall_ring() -> Array:
	var out: Array = []
	for dx in range(-WALL_RADIUS_TILES, WALL_RADIUS_TILES + 1):
		for dz in range(-WALL_RADIUS_TILES, WALL_RADIUS_TILES + 1):
			if maxi(absi(dx), absi(dz)) == WALL_RADIUS_TILES:
				out.append(Vector2i(dx, dz))
	return out

func _step_self_respawn() -> void:
	var wall_blocks := _wall_ring().size() * WALL_STEPS
	_wall_blocks_seen = 0
	GameBus.block_changed.connect(_on_wall_edit)
	if _role == "host":
		var peer := _peer_id()
		var start: Dictionary = _structure_home
		var walled: Dictionary = {}
		var moved := false
		if not start.is_empty():
			walled = WorldPos.normalized({ "chunk": start["chunk"], "local": (start["local"] as Vector3) + Vector3(WALL_STEP_AWAY_M, 0.0, 0.0) })
			_root._networking.send_teleport(peer, walled)
			moved = await _await_until(func():
				var now_at: Dictionary = _root._networking.get_last_known_exact(peer)
				return not now_at.is_empty() and _ground_dist(now_at, start) > WALL_STEP_AWAY_M * 0.25, _step_timeout())
		# Wall in where the client REPORTS standing once it holds still (the landing can differ from the target).
		var still := false
		var tries := 0
		while moved and not still and tries < 20:
			var a: Dictionary = _root._networking.get_last_known_exact(peer)
			await _await_settle(0.5 * _time_scale)
			var b: Dictionary = _root._networking.get_last_known_exact(peer)
			still = not a.is_empty() and not b.is_empty() and _ground_dist(a, b) < 0.25
			walled = b
			tries += 1
		moved = moved and still
		var voxel: VoxelSlice = _root._voxel
		var xz: Vector2 = _root._settlements.xz_of_exact(walled) if not walled.is_empty() else Vector2.ZERO
		var centre := Vector2i(floori(xz.x / VoxelSlice.TILE_SIZE), floori(xz.y / VoxelSlice.TILE_SIZE))
		var loaded := false
		if moved:
			loaded = await _await_until(func(): return voxel.get_heightmaps().has(VoxelSlice._chunk_key(VoxelSlice._tile_to_chunk(centre))), _step_timeout())
		var built := 0
		if loaded:
			for off: Vector2i in _wall_ring():
				var at := Vector2((float(centre.x + off.x) + 0.5) * VoxelSlice.TILE_SIZE, (float(centre.y + off.y) + 0.5) * VoxelSlice.TILE_SIZE)
				for i in WALL_STEPS:
					_root._inventory.add_item(STRUCTURE_TRY_MAT, 1)   # one at a time: a whole wall is past the pack's carry limit
					if voxel.place_block(Vector3(at.x, voxel.get_voxel_height_at(at), at.y), Vector3.UP, STRUCTURE_TRY_MAT):
						built += 1
		var ring_m := float(WALL_RADIUS_TILES + 1) * VoxelSlice.TILE_SIZE
		var out := false
		if built == wall_blocks:
			out = await _await_until(func():
				var now_at: Dictionary = _root._networking.get_last_known_exact(peer)
				return not now_at.is_empty() and _ground_dist(now_at, walled) > ring_m + 1.0, _step_timeout() * 2.0)
		GameBus.block_changed.disconnect(_on_wall_edit)
		var last: Dictionary = _root._networking.get_last_known_exact(peer)
		var seen_m: float = _ground_dist(last, walled) if not last.is_empty() and not walled.is_empty() else -1.0
		_report("self_respawn", verdict(out, true), "respawned-outside" if out else "moved%d-loaded%d-built%d-out%d-home%d-last%.1fm" % [int(moved), int(loaded), built, int(out), int(not start.is_empty()), seen_m])
		return
	# The host judges where the body REALLY is in this step, not the rendezvous every report carries otherwise.
	_report_actual = true
	var sent: bool = await _await_until(func(): return _teleports_seen.size() > _teleports_before_wall, _step_timeout())
	var arrived := false
	if sent:
		var away: Dictionary = _teleports_seen.back()
		arrived = await _await_until(func():
			return _root._chunk_manager.is_chunk_built(away["chunk"]) and _ground_dist(_root._player.get_world_pos(), away) < 1.0, _step_timeout())
		_report_position()
	var walled_in := false
	if arrived:
		walled_in = await _await_until(func(): return _wall_blocks_seen >= wall_blocks, _step_timeout() * 2.0)
	var spot: Dictionary = _root._player.get_world_pos()
	if walled_in:
		await _await_settle(0.6)
		GameBus.chat_intent.emit("/respawn", "")
	var died := false
	if walled_in:
		died = await _await_until(func(): return not _root._player._alive, _step_timeout())
	var back := false
	if died:
		back = await _await_until(func(): return _root._player._alive, _step_timeout() * 2.0)
	var ring_m := float(WALL_RADIUS_TILES + 1) * VoxelSlice.TILE_SIZE
	var outside: bool = back and _ground_dist(_root._player.get_world_pos(), spot) > ring_m + 1.0
	_report_position()
	await _await_settle(2.0 * _time_scale)   # the host's last-known position catches up with the respawn
	_report_position()
	_report_actual = false
	GameBus.block_changed.disconnect(_on_wall_edit)
	_report("self_respawn", verdict(outside, true), "respawned-outside" if outside else "arrived%d-walled%d-died%d-back%d-outside%d" % [int(arrived), int(walled_in), int(died), int(back), int(outside)])
