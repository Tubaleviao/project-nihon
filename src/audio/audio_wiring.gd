extends "res://src/core/wiring.gd"
## Phase 276 — the first sounds wired into gameplay. Every sound is a fabric event (`fabric/gameplay/sounds.js`)
## played through the `Sound` autoload; this module decides WHEN and WHERE, on the machine that should hear it:
##
## - footsteps (`footstep.<surface>`): the local player, one per `STRIDE_METRES` walked on the ground (not while
##   riding: the body then moves at the mount's speed), at the feet; the surface comes from what is underfoot
##   (`surface_for`: a placed block, else the biome's terrain material, through the fabric's `footsteps` table;
##   Phase 277: natural ground steeper than the table's `slope.maxDegrees` is its `slope.surface`, rock on a cliff).
##   Phase 277 — other players' footsteps too: each `remote_player_state` (a client's view of the others, a listen
##   host's view of its clients) advances that player's own stride by the distance the synced position moved
##   (`remote_step`), so their steps fall at the same cadence at their feet; a jump past `SNAP_METRES` in one
##   update (a teleport, a correction snap) is not walking, and a player beyond the footstep's range is skipped
##   before the ground underfoot is even read.
## - the dig (`world.dig`): every `block_changed` "mine", "dig" or "shape" (Phase 301) the host applies, at the
##   dug block, so whoever stands near (the digger, a listen host, another client) hears it. The local player's
##   own tool strike (`item.<tool>.hit`) plays on its mine completion, at the aimed point.
## - pickups (`world.pickup`): the local inventory's `item_picked_up`, and a loose stone or branch picked by the
##   local player once the host confirms it (`loose_picked`), so a refused pick is silent.
## - creature attacks (`creature.<Type>.attack`): each swing the host resolves (or a client receives as
##   `combat_hit_synced`), at the creature.
## - ambience (`ambience.<Biome>`) for the biome the local player stands in, cross-faded on a biome change and
##   faded out where the biome has none; the music (`MUSIC_EVENT`) once the player is in the world (a music file
##   that does not load is retried with a growing back-off). Phase 277: the fabric's `music` table names the tracks;
##   the main menu plays `music.menu` (`start_menu_music`, from `MenuWiring.open_if_no_boot_args`), the world's
##   track cross-fades over it once the player is in the world, and leaving the world (`unwire`, when the root is
##   freed for the main menu) fades the ambience out and the music back into the menu track, never a cut.
##
## 3D sounds are placed at scene positions (world + the player's scene offset) and skipped when the listener is
## beyond the event's `maxDistance`. A dedicated server or a headless boot plays nothing (`apply_boot_role`, run
## when a booting root wires this module: the one place that sets `Sound.enabled`), and a server root connects
## nothing. UI clicks and window sounds are hooked at the shared UI points instead (`Sound`'s button hook,
## `UiSlice.open_window` / `close_window`, the pause menu).

const GameSettings := preload("res://src/core/game_settings.gd")
const SoundEvents := preload("res://src/audio/sound_events.gd")
const WorkTime := preload("res://src/core/work_time.gd")
const TerrainWeights := preload("res://src/terrain/terrain_weights.gd")
const VoxelRay := preload("res://src/terrain/voxel_ray.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")

## Metres walked per footstep.
const STRIDE_METRES := 1.6
## Below this horizontal speed (m/s) the player is standing, not walking.
const MIN_STEP_SPEED := 0.5
## A run underfoot counts as the ground stood on when its top is at most this far above the feet.
const FEET_SLACK := 0.3
## How often the biome (ambience) and the music are re-checked.
const SURROUND_SECONDS := 1.0
const AMBIENCE_FADE := 2.0
const MUSIC_FADE := 3.0
## The world and menu tracks when the fabric's `music` table names none (`world_music`, `menu_music`).
const MUSIC_EVENT := "music.main_theme"
const MENU_MUSIC_EVENT := "music.menu"
const CHANNEL_AMBIENCE := "ambience"
const CHANNEL_MUSIC := "music"
const DIG_EVENT := "world.dig"
const PICKUP_EVENT := "world.pickup"
## The first wait (s) after the music fails to load, doubled on each failure up to `MUSIC_RETRY_MAX`.
const MUSIC_RETRY_FIRST := 2.0
const MUSIC_RETRY_MAX := 120.0
## How long (ms) a client's loose pick waits for the host's `loose_picked` before it counts as refused.
const LOOSE_CONFIRM_MS := 5000
## Phase 277 — a remote player's position moving more than this (m) in one update is a teleport or a correction
## snap, not a walk: no step, and the stride starts over.
const SNAP_METRES := 4.0
## A remote update that moves less than this (m) is standing still: the stride resets to half, like the local one.
const REMOTE_STILL_METRES := 0.02
## A remote player's feet count as on the ground when at most this far (m) above the support under them.
const REMOTE_GROUND_SLACK := 0.35
## Most remote players tracked for footsteps (a bound on what a stream of peer ids can make this keep), and most
## mounted creatures a client remembers from the host's `mount_changed`.
const REMOTE_TRACK_MAX := 256
## A remote body this close (m, horizontally) to a ridden creature is its rider: no human steps.
const RIDER_NEAR_M := 2.0
## The slope is sampled this many tiles either side of the feet (a 2 m baseline at 0.5 m tiles, so the 0.125 m
## height steps of the voxel grid move it by under 4°).
const SLOPE_SAMPLE_TILES := 2

var _stride := STRIDE_METRES * 0.5
var _surround_t := SURROUND_SECONDS
var _work_action := "mine"
var _ambience_failed := ""      # the ambience event whose last load failed (cleared on a biome change)
var _music_wait := 0.0          # seconds before the music is tried again (after a failed load)
var _music_retry := MUSIC_RETRY_FIRST
var _music_attempts := 0        # loads tried (the suite reads it)
var _loose_pending: Dictionary = {}   # loose item id -> ticks (ms) the local player asked for it
var _loose_confirmed := ["", -1]       # [id, process frame] of the last `loose_picked`
var _remote_steps: Dictionary = {}     # peer id -> { "pos": Vector3 (world), "stride": float }
var _client_mounts: Dictionary = {}    # client: rider handle -> ridden creature instance id (the host's mount_changed)


## Whether this boot plays sound: never on a dedicated server or a headless boot (nobody listens there).
static func sound_allowed(is_server: bool, headless: bool) -> bool:
	return not is_server and not headless


## Set `Sound.enabled` for the boot role.
static func apply_boot_role(is_server: bool, headless: bool) -> void:
	Sound.enabled = sound_allowed(is_server, headless)
	Sound.set_captions(not headless and bool(GameSettings.get_value("captions")))   # Phase 349: never on a server or headless


## A booting root (in the tree; `GameRoot._build_and_boot` wires every module before any role boot runs) sets
## `Sound` for its role first. A suite fixture root is not in the tree and leaves `Sound` alone.
func _connect_all() -> void:
	if root.is_inside_tree():
		apply_boot_role(root._is_server, DisplayServer.get_name() == "headless")
	if root._is_server:
		return   # a dedicated server hears nothing
	connect_bus(GameBus.block_changed, _on_block_changed)
	connect_bus(GameBus.block_mine_requested, _on_mine_requested)
	connect_bus(GameBus.work_started, _on_work_started)
	connect_bus(GameBus.work_strike, _on_work_strike)
	connect_bus(GameBus.item_picked_up, _on_item_picked_up)
	connect_bus(GameBus.loose_pick_requested, _on_loose_pick_requested)
	connect_bus(GameBus.loose_picked, _on_loose_picked)
	connect_bus(GameBus.combat_hit_resolved, _on_combat_hit_resolved)
	connect_bus(GameBus.combat_hit_synced, _on_combat_hit_synced)
	connect_bus(GameBus.fish_resolved, _on_fish_resolved)   # Phase 322
	connect_bus(GameBus.system_message, _on_farm_message)   # Phase 338
	connect_bus(GameBus.items_gathered, _on_items_gathered)   # a client hears its catch from the host's packet
	connect_bus(GameBus.consumable_used, _on_consumable_used)   # Phase 341
	connect_bus(GameBus.remote_player_state, _on_remote_player_state)   # Phase 277 — other players' footsteps
	connect_bus(GameBus.peer_disconnected, _forget_remote)
	connect_bus(GameBus.mount_changed, _on_mount_changed)


## Phase 277 — leaving the world fades the ambience out and the world's music back into the menu track (the menu
## that opens next asks for the same track, so it carries on). A root that played no music starts none here.
func unwire() -> void:
	if connection_count() > 0:
		Sound.stop_channel(CHANNEL_AMBIENCE, AMBIENCE_FADE)
		if Sound.channel_event(CHANNEL_MUSIC) != "":
			start_menu_music()
	_remote_steps.clear()
	_client_mounts.clear()
	super.unwire()


## The track a loaded world plays (the fabric's `music.world`).
static func world_music() -> String:
	return str(SoundEvents.music().get("world", MUSIC_EVENT))


## The track the main menu plays (the fabric's `music.menu`).
static func menu_music() -> String:
	return str(SoundEvents.music().get("menu", MENU_MUSIC_EVENT))


## Phase 277 — the main menu's music: cross-fades from whatever the music channel plays (the world's track when the
## player has just left a world). Silent while `Sound` is off (a headless menu).
func start_menu_music() -> Node:
	return Sound.play_loop(CHANNEL_MUSIC, menu_music(), MUSIC_FADE)


func tick(delta: float) -> void:
	if root._is_server or root._player == null:
		return
	var p = root._player
	if p.is_world_input_frozen() or not p.is_alive():
		return   # the loading screen, or dead: no steps and no change of surroundings
	var v: Vector3 = p.get_velocity()
	# A rider's own body moves at the mount's speed and stays on the floor: no human steps then (the stride resets).
	var due := step_due(_stride, Vector2(v.x, v.z).length(), delta, p.is_grounded() and not local_mounted())
	_stride = float(due[0])
	if bool(due[1]):
		play_footstep()
	_surround_t += delta
	if _surround_t >= SURROUND_SECONDS:
		_surround_t = 0.0
		refresh_surroundings(SURROUND_SECONDS)


# ---------------------------------------------------------------------------
# Pure rules
# ---------------------------------------------------------------------------

## The stride after `delta` seconds at horizontal `speed` (m/s): `[stride, step]`, `step` true when a footstep
## falls in this frame. Off the ground or standing, the stride resets to half a stride, so the first step of a
## walk comes soon.
static func step_due(stride: float, speed: float, delta: float, grounded: bool) -> Array:
	if not grounded or speed < MIN_STEP_SPEED:
		return [STRIDE_METRES * 0.5, false]
	var s := stride + speed * maxf(delta, 0.0)
	if s >= STRIDE_METRES:
		return [fmod(s, STRIDE_METRES), true]
	return [s, false]


## The footstep surface for a placed block `block_material` ("" = natural ground) in `biome`: the fabric's
## `footsteps.block` for a block, else the surface of the terrain material the biome's ground is drawn with.
## Phase 277: natural ground whose `slope_deg` is above the table's `slope.maxDegrees` is `slope.surface`, whatever
## the biome. "" when the table names none.
static func surface_for(block_material: String, biome: String, slope_deg: float = 0.0) -> String:
	var fs := SoundEvents.footsteps()
	if block_material != "":
		return str(fs.get("block", ""))
	var slope: Variant = fs.get("slope", null)
	if slope is Dictionary and slope_deg > float((slope as Dictionary).get("maxDegrees", 90.0)):
		return str((slope as Dictionary).get("surface", ""))
	var t := TerrainWeights.table()
	var layer := TerrainWeights.biome_layer(t, biome)
	for row in t["layers"]:
		if int(row["layer"]) == layer:
			return str((fs.get("terrain", {}) as Dictionary).get(str(row["name"]), ""))
	return ""


## Phase 277 — the slope (degrees) of ground whose heights are `x0`/`x1` one `spacing` either side of the feet
## along x and `z0`/`z1` along z (a central difference).
static func slope_degrees(x0: float, x1: float, z0: float, z1: float, spacing: float) -> float:
	if spacing <= 0.0:
		return 0.0
	var gx := (x1 - x0) / (2.0 * spacing)
	var gz := (z1 - z0) / (2.0 * spacing)
	return rad_to_deg(atan(sqrt(gx * gx + gz * gz)))


## Phase 277 — a remote player's stride after its synced position moved from `from` to `to` (world metres):
## `[stride, step]`. Off the ground, standing (under `REMOTE_STILL_METRES`) or a jump past `SNAP_METRES` resets it
## to half a stride with no step; otherwise the horizontal distance is walked, one step per `STRIDE_METRES`.
static func remote_step(stride: float, from: Vector3, to: Vector3, grounded: bool) -> Array:
	var walked := Vector2(to.x - from.x, to.z - from.z).length()
	if not grounded or walked < REMOTE_STILL_METRES or from.distance_to(to) > SNAP_METRES:
		return [STRIDE_METRES * 0.5, false]
	var s := stride + walked
	if s >= STRIDE_METRES:
		return [fmod(s, STRIDE_METRES), true]
	return [s, false]


## The farthest any footstep event is heard (m): a remote step farther than this from the listener is not looked at.
static func footstep_reach() -> float:
	var out := 0.0
	for id in SoundEvents.ids():
		if str(id).begins_with("footstep."):
			out = maxf(out, float(SoundEvents.event(str(id)).get("maxDistance", 0.0)))
	return out


## The event a footstep on `surface` plays ("" when there is none).
static func footstep_event(surface: String) -> String:
	var id := "footstep." + surface
	return id if surface != "" and SoundEvents.has_event(id) else ""


## The ambience of `biome` ("" when it has none).
static func ambience_for(biome: String) -> String:
	var id := "ambience." + biome
	return id if biome != "" and SoundEvents.has_event(id) else ""


## The material of the run the feet stand on (`runs` bottom → top, each `{bottom, top, material}`): the highest
## run whose top is no more than `FEET_SLACK` above `feet_y`. "" for natural ground or no run.
static func material_underfoot(runs: Array, feet_y: float) -> String:
	var out := ""
	for r in runs:
		if r is Dictionary and float(r.get("top", 0.0)) <= feet_y + FEET_SLACK:
			out = str(r.get("material", ""))
	return out


# ---------------------------------------------------------------------------
# Playing
# ---------------------------------------------------------------------------

## Whether this machine's player rides a mount.
func local_mounted() -> bool:
	var mw = root._mount_wiring
	return mw != null and mw.slice != null and mw.slice.is_local_mounted()


## The local player's scene offset (world + offset = scene); zero with no player.
func _offset() -> Vector3:
	return root._player.scene_offset() if root._player != null else Vector3.ZERO


## The scene position of an exact `{chunk, local}` world position.
func _scene_of_pos(pos: Dictionary) -> Vector3:
	var off := _offset()
	var origin := Vector2i(roundi(-off.x / WorldPos.CHUNK_METERS), roundi(-off.z / WorldPos.CHUNK_METERS))
	return WorldPos.to_scene(pos, origin)


## Play a 3D `event_id` at the scene position `at`, unless the local listener is beyond the event's range.
func play_at(event_id: String, at: Vector3) -> Node:
	if root._player != null:
		var reach := float(SoundEvents.event(event_id).get("maxDistance", 0.0))
		if reach > 0.0 and root._player.get_scene_position().distance_to(at) > reach:
			return null
	return Sound.play(event_id, at)


## One footstep of the local player, on the surface underfoot.
func play_footstep() -> Node:
	var p = root._player
	var ev := footstep_event_at(p.get_scene_position(), p.scene_offset(), p.get_world_pos()["chunk"])
	return Sound.play(ev, p.get_scene_position()) if ev != "" else null


## The footstep event of feet at the scene position `scene` (`off` the scene offset, `chunk` the chunk they stand
## in): a placed block underfoot, else the biome's ground, rock where the natural ground is steeper than the
## fabric's slope threshold. "" when there is none.
func footstep_event_at(scene: Vector3, off: Vector3, chunk: Vector2i) -> String:
	var block := ""
	var slope := 0.0
	if root._voxel != null and root._voxel.has_method("get_runs_at_tile"):
		block = material_underfoot(root._voxel.get_runs_at_tile(VoxelRay.tile_of(scene, off)), scene.y - off.y)
	var tile := VoxelRay.tile_of(scene, off)
	# Only untouched natural ground has a slope here: beside a placed block, a dug pit or under a tunnel roof the column
	# tops are not the ground's, so no tile within the sample's reach may carry an edit.
	if block == "" and root._voxel != null and root._voxel.has_method("get_voxel_height_at") \
			and not root._voxel.has_edit_near(tile, SLOPE_SAMPLE_TILES + 1):
		var w := Vector2(scene.x - off.x, scene.z - off.z)
		var d := VoxelRay.TILE * float(SLOPE_SAMPLE_TILES)
		slope = slope_degrees(float(root._voxel.get_voxel_height_at(w - Vector2(d, 0.0))),
			float(root._voxel.get_voxel_height_at(w + Vector2(d, 0.0))),
			float(root._voxel.get_voxel_height_at(w - Vector2(0.0, d))),
			float(root._voxel.get_voxel_height_at(w + Vector2(0.0, d))), d)
	var biome := ""
	if root._terrain != null:
		biome = str(root._terrain.get_biome_at_chunk(chunk))
	return footstep_event(surface_for(block, biome, slope))


## Phase 277 — another player's synced position (world metres): its stride advances by the distance moved, and a
## step falls at its feet when one is due and the listener is in range. The first update only starts the track.
func _on_remote_player_state(peer_id: int, position: Vector3) -> void:
	if not Sound.enabled or root._player == null or not position.is_finite():
		return
	if root.is_inside_tree() and peer_id == root.multiplayer.get_unique_id():
		return   # never our own body
	var track: Variant = _remote_steps.get(peer_id, null)
	if track == null:
		if _remote_steps.size() >= REMOTE_TRACK_MAX:
			return
		_remote_steps[peer_id] = { "pos": position, "stride": STRIDE_METRES * 0.5 }
		return
	var off := _offset()
	var scene := position + off
	if root._player.get_scene_position().distance_to(scene) > footstep_reach():
		track["pos"] = position   # out of earshot: neither the ground nor the mounts are read
		track["stride"] = STRIDE_METRES * 0.5
		return
	var due := remote_step(float(track["stride"]), track["pos"], position, _remote_grounded(position))
	track["pos"] = position
	track["stride"] = float(due[0])
	if not bool(due[1]):
		return
	var ev := footstep_event_at(scene, off, WorldPos.from_world(position.x, position.y, position.z)["chunk"])
	if ev != "":
		play_at(ev, scene)


## Whether a remote player at world `position` walks on the ground: not riding (its body is not beside a ridden
## creature), and its feet within `REMOTE_GROUND_SLACK` of the support under them or inside solid ground (no voxel
## world: no evidence against it).
func _remote_grounded(position: Vector3) -> bool:
	var scene := position + _offset()
	if root._creature != null:
		for iid in _ridden_instances():
			var at: Dictionary = root._creature.get_instance_pos(str(iid))
			if at.has("chunk") and at.has("local"):
				var m := _scene_of_pos(at)
				if Vector2(m.x - scene.x, m.z - scene.z).length() <= RIDER_NEAR_M:
					return false
	if root._voxel == null or not root._voxel.has_method("sample_support_height_at"):
		return true
	var xz := Vector2(position.x, position.z)
	if position.y - float(root._voxel.sample_support_height_at(xz, position.y)) <= REMOTE_GROUND_SLACK:
		return true
	# Feet inside a solid run: the host's ground there is lower than this machine's copy (an edit not seen here
	# yet), so the body stands on the host's ground, not in the air.
	for r in root._voxel.get_column_runs_at(xz):
		if r is Dictionary and float(r.get("bottom", 0.0)) <= position.y and position.y < float(r.get("top", 0.0)):
			return true
	return false


func _forget_remote(peer_id: int) -> void:
	_remote_steps.erase(peer_id)


## The creature instances someone rides: the host's own mount table, or on a client what the host's
## `mount_changed` said (a client's mount slice does not keep other riders; their ids are redacted handles).
func _ridden_instances() -> Array:
	if not root._is_client:
		var mw = root._mount_wiring
		if mw == null or mw.slice == null:
			return []
		var out: Array = []
		for pid in mw.slice.riders():
			out.append(mw.slice.mounted_instance(str(pid)))
		return out
	return _client_mounts.values()


## Client: the host says `player_id` (a handle) now rides `instance_id` ("" = on foot again).
func _on_mount_changed(player_id: String, instance_id: String) -> void:
	if not root._is_client:
		return
	if instance_id == "":
		_client_mounts.erase(player_id)
	elif _client_mounts.has(player_id) or _client_mounts.size() < REMOTE_TRACK_MAX:
		_client_mounts[player_id] = instance_id


## Re-read the biome underfoot for the ambience, and keep the music going. `elapsed` (s) is the time since the
## last refresh, counted against the music's retry back-off.
func refresh_surroundings(elapsed: float = SURROUND_SECONDS) -> void:
	if not Sound.enabled:
		return   # headless or a server: nothing plays, so nothing is retried
	if root._terrain != null and root._player != null:
		var biome := str(root._terrain.get_biome_at_chunk(root._player.get_world_pos()["chunk"]))
		var amb := ambience_for(biome)
		if amb != Sound.channel_event(CHANNEL_AMBIENCE) and amb != _ambience_failed:
			if Sound.play_loop(CHANNEL_AMBIENCE, amb, AMBIENCE_FADE) == null and amb != "":
				_ambience_failed = amb   # a file that does not load is not retried every second
		elif amb == "" or amb == Sound.channel_event(CHANNEL_AMBIENCE):
			_ambience_failed = ""
	if Sound.channel_event(CHANNEL_MUSIC) != world_music() and Sound.enabled:   # Phase 277: over the menu track too
		_music_wait -= elapsed
		if _music_wait <= 0.0:
			_start_music()


## Start the world's music (cross-fading from the menu track), unless none of its files loads (a bad pack): then
## the menu track fades out and the next try waits, twice as long after each failure. The files are checked first,
## so a failed try neither picks a variant (`Sound.rng`) nor builds a player.
func _start_music() -> void:
	_music_attempts += 1
	var track := world_music()
	var playable := false
	for k in SoundEvents.files(track):
		playable = playable or AssetOverlay.load_sound(str(k)) != null
	if playable and Sound.play_loop(CHANNEL_MUSIC, track, MUSIC_FADE) != null:
		_music_retry = MUSIC_RETRY_FIRST
		_music_wait = 0.0
		return
	if Sound.channel_event(CHANNEL_MUSIC) != "":
		Sound.stop_channel(CHANNEL_MUSIC, MUSIC_FADE)   # the menu's track does not play on in the world
	_music_wait = _music_retry
	_music_retry = minf(_music_retry * 2.0, MUSIC_RETRY_MAX)


## The host applied a dig (any player's, or a worn structure block): heard at the block by whoever is near.
func _on_block_changed(action: String, position: Vector3, _normal: Vector3, _material: String) -> void:
	if action == "mine" or action == "dig" or action == "shape":   # Phase 301: a fill, flatten or smooth digs too
		play_at(DIG_EVENT, position + _offset())


## Phase 259's work answer names the action (dig / mine / chop): the tool the completion strikes with.
func _on_work_started(_key: String, _duration: float, action: String, _material: String) -> void:
	if action == "dig" or action == "mine":
		_work_action = action


## The local player's mine completes: its tool strikes (`item.<tool>.hit`, when the tool has one).
func _on_mine_requested(position: Vector3, _normal: Vector3, player_id: String, exact: Dictionary) -> void:
	if player_id != "" and player_id != "player":
		return   # a remote actor's request, re-run on the host: its own client plays the strike
	var tool := WorkTime.held_tool(root._inventory, _work_action)
	_work_action = "mine"   # the next strike names its own action again
	var ev := "item.%s.hit" % tool
	if tool == "" or not SoundEvents.has_event(ev):
		return
	var at := _scene_of_pos(exact) if exact.has("chunk") and exact.has("local") else position + _offset()
	play_at(ev, at)


## #714 — a work clip reached its impact marker: the strike is heard at the worker's body. The local player's
## strike is its held tool's `item.<tool>.hit` for the work (the completion still strikes at the aimed point); a dig
## with no tool sound, or anyone else's dig, is `world.dig`. Other kinds have no event yet and stay silent.
func _on_work_strike(peer: int, kind: String) -> void:
	var wa: Variant = root._work_anim_wiring
	if wa == null:
		return
	var at: Variant = wa.body_position(peer)
	if not at is Vector3:
		return
	var ev := ""
	if peer == wa._local_peer():
		var tool := WorkTime.held_tool(root._inventory, kind)
		if tool != "" and SoundEvents.has_event("item.%s.hit" % tool):
			ev = "item.%s.hit" % tool
	if ev == "" and kind == "dig":
		ev = DIG_EVENT
	if ev != "":
		play_at(ev, (at as Vector3) + _offset())


func _on_item_picked_up(_item_id: String, _quantity: int) -> void:
	Sound.play(PICKUP_EVENT)


## The local player asks for a loose stone or branch. The pickup plays once the host confirms it with `loose_picked`
## (reach, taken, a full bag can refuse it). On a host the pick resolves inside this same emit, and the slice's
## handler runs first, so the confirmation may already be here; a client waits up to `LOOSE_CONFIRM_MS`.
func _on_loose_pick_requested(id: String, player_id: String) -> void:
	if player_id != "":
		return   # a remote actor's pick, re-run on the host: its own client plays the sound
	if _loose_confirmed[0] == id and int(_loose_confirmed[1]) == Engine.get_process_frames():
		_loose_confirmed = ["", -1]
		Sound.play(PICKUP_EVENT)
		return
	if root._is_client:
		var now := Time.get_ticks_msec()
		for k in _loose_pending.keys():
			if now - int(_loose_pending[k]) > LOOSE_CONFIRM_MS:
				_loose_pending.erase(k)
		_loose_pending[id] = now


## The host took a loose item off the ground: the local player's own pick sounds now.
func _on_loose_picked(id: String, _regrow_at: float) -> void:
	if _loose_pending.has(id):
		var asked := int(_loose_pending[id])
		_loose_pending.erase(id)
		if Time.get_ticks_msec() - asked <= LOOSE_CONFIRM_MS:
			Sound.play(PICKUP_EVENT)
		return
	_loose_confirmed = [id, Engine.get_process_frames()]


## Phase 322 — host: a catch landed for this machine's player.
func _on_fish_resolved(player_id: String, item: String, _qty: int, _reason: String) -> void:
	if item != "" and player_id == root._registry.local_player_id:
		Sound.play("world.fish_catch")

## Phase 338 — this machine's player tilled or planted: the host's notice reaches that player alone, on both sides.
func _on_farm_message(key: String, _args: Array, player_id: String) -> void:
	var event: String = { "farm.tilled": "world.till", "farm.planted": "world.plant" }.get(key, "")
	if event != "" and (root._is_client or player_id == root._registry.local_player_id):
		Sound.play(event)

## Phase 341 — this machine's player ate or drank (a client hears of it from the host's `item_used`).
func _on_consumable_used(use: String, _kind: String, _seconds: float) -> void:
	Sound.play("world.drink" if use == "drink" else "world.eat")

## Client: the host's `gathered` packet is the only catch signal that reaches a remote player.
func _on_items_gathered(_player_id: String, work: String, items: Dictionary, _dropped: Dictionary) -> void:
	if root._is_client and work == "fish" and not items.is_empty():
		Sound.play("world.fish_catch")
	if work == "farm" and not items.is_empty() and (root._is_client or _player_id == root._registry.local_player_id):
		Sound.play(PICKUP_EVENT)   # Phase 338

## Host: a swing resolved here (a client hears the host's copy, `_on_combat_hit_synced`).
func _on_combat_hit_resolved(attacker_id: String, _defender_id: String, _outcome: String, _damage: float) -> void:
	if not root._is_client:
		creature_attack(attacker_id)


## Client: the host's swing, keyed "c:<instance id>" for a creature.
func _on_combat_hit_synced(attacker_key: String, _defender_key: String, _outcome: String) -> void:
	if root._is_client and attacker_key.begins_with("c:"):
		creature_attack(attacker_key.substr(2))


## A creature instance swung: its type's attack, at the creature. Nothing for a player or an unknown instance.
func creature_attack(instance_id: String) -> Node:
	if root._creature == null:
		return null
	var type := str(root._creature.get_instance_creature_id(instance_id))
	var ev := "creature.%s.attack" % type
	if type == "" or not SoundEvents.has_event(ev):
		return null
	var pos: Dictionary = root._creature.get_instance_pos(instance_id)
	if pos.is_empty():
		return null
	return play_at(ev, _scene_of_pos(pos))
