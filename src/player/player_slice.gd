extends Node
## Player slice — CharacterBody3D with a follow camera and keyboard/mouse input.
## Planned split: suggested, no phase yet: movement and mount input to a player_movement.gd.
## Plug contract (GameBus signals consumed / emitted):
##   IN  : (none — input is read directly from Input singleton)
##   OUT : player_state_changed(payload)
##         player_state_sync_requested(payload)   — every N ticks for networking
##
## Public API:
##   get_position()   -> Vector3
##   get_hp()         -> float
##   take_damage(dmg) -> void
const GameSettings := preload("res://src/core/game_settings.gd")
const WindowShortcuts := preload("res://src/ui/window_shortcuts.gd")
const TextFocus := preload("res://src/ui/text_focus.gd")
const InputLabels := preload("res://src/ui/input_labels.gd")
const InteractInput := preload("res://src/player/interact_input.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")
const Diag := preload("res://src/core/diag.gd")
const RemoteMotionRules := preload("res://src/networking/remote_motion_rules.gd")
const I18n := preload("res://src/core/i18n.gd")
const UiIcons := preload("res://src/ui/ui_icons.gd")
const CarcassRules := preload("res://src/loot/carcass_rules.gd")
const CarcassHover := preload("res://src/player/carcass_hover.gd")
const TerrainSlice := preload("res://src/terrain/terrain_slice.gd"); const VehicleRules := preload("res://src/world/vehicle_rules.gd")
const StatusEffects := preload("res://src/battle/status_effects.gd")
const AdminRules := preload("res://src/admin/admin_rules.gd")

const SPEED        := 4.5     # m/s horizontal
const JUMP_FORCE   := 5.0     # m/s vertical
const GRAVITY      := -9.8    # m/s²
const MOUSE_SENS   := 0.002   # radians per pixel
# Orbit camera: the mouse orbits (yaw) + tilts (pitch) around the player, and
# the scroll wheel zooms. Pitch runs from a steep top-down view up to a little
# above level, so the player can look out at the horizon the way one does on
# Earth (a level view puts it mid-screen); the default looks gently down, with
# the horizon in the upper part of the frame rather than past its top edge.
const CAMERA_PITCH_MIN := -75.0   # degrees below horizontal (looking down)
const CAMERA_PITCH_MAX := 10.0    # degrees above horizontal (looking a little up)
const CAMERA_PITCH     := -22.0   # default down-angle
## Vertical field of view (degrees). Godot's 75° default stretches the ground at the frame's edges and,
## with the camera pitched down, pushes the horizon toward the top of the screen.
const CAMERA_FOV := 60.0
## The camera stops this far short of terrain between it and the pivot, so tilting up or backing into a
## slope never puts it under the ground.
const CAMERA_GROUND_CLEARANCE := 0.4
const CAMERA_DISTANCE      := 12.0  # orbit radius behind the pivot
const CAMERA_DISTANCE_MIN  := 4.0
const CAMERA_DISTANCE_MAX  := 24.0
const CAMERA_PIVOT_HEIGHT  := 2.0   # vertical point the camera orbits around
const ZOOM_STEP := 1.5             # world units per scroll tick
## Phase 164 — the camera's far plane reaches this far past the distant ring's outer radius.
const VIEW_FAR_MARGIN := 1.1
## The camera eases toward the body's height instead of riding it rigidly, so a step up or
## down a block glides rather than jolting the whole view. Rate is 1/s (exponential, about
## 95% of a step covered in 3 / rate seconds); a jump bigger than CAMERA_SNAP_DISTANCE
## (a respawn, a teleport) snaps instead of sweeping across the world.
const CAMERA_Y_SMOOTH := 10.0
const CAMERA_SNAP_DISTANCE := 3.0
const ATTACK_RANGE := 3.0     # metres — melee interaction radius
## Metres — how close the player must be to tame (Phase 35). Must match
## TamingSlice.TAME_RANGE, which re-checks it and is the authority.
const TAME_RANGE := 4.0
const PICKUP_RANGE := 60.0    # metres — how far the player can aim-pick (camera sits far back)
## Step-up clearance for a voxel rise, in world units. Terrain is quantised to
## `VoxelSlice.STEP_HEIGHT` (0.125), but the capsule's contact normal on a rise is
## mostly horizontal, so a bare `move_and_slide()` stops the body dead at every
## step. A rise no taller than this is climbed instead (`_move` →
## `resolve_step_up`), and `floor_snap_length` uses the same length so stepping
## DOWN a rise keeps the body glued to the surface instead of dropping it.
const STEP_UP_HEIGHT := 0.3
## Phase 51 — water. Ground deeper than WADE_DEPTH under the surface is swum, not walked: the body
## floats with its feet SWIM_FLOAT below the surface and moves at SWIM_SPEED_FACTOR of walking speed.
const WADE_DEPTH := 1.2
const SWIM_FLOAT := 1.0
const SWIM_SPEED_FACTOR := 0.6
const SWIM_RISE_RATE := 4.0   # 1/s — how hard buoyancy pulls the feet to the float line
const SWIM_MAX_VERTICAL := 3.0 # m/s
const PICKUP_COLLISION_MASK := 4   # layer 3 (bit 2) — matches loot pickup bodies
const BUILD_RANGE := 60.0     # metres — how far the player can reach a block
const TERRAIN_COLLISION_MASK := 2  # layer 2 (bit 1) — terrain, for mine/build ray
const CHOP_RANGE := 60.0      # metres — how far the player can reach a tree trunk
const TREE_COLLISION_MASK := 8 # layer 4 (bit 3) — tree trunks, for the chop ray

## The body's shared rules live in a neutral module (Phase 39 review pass): the
## persistence layer has to agree with this slice about the health ceiling and the respawn
## delay — it simulates a REMOTE peer's body — and reading them off this slice made
## persistence preload presentation. Aliased here so every existing reader
## (`_hp`, the HUD, the suite, the harness) keeps the same name.
const PlayerRules := preload("res://src/core/player_rules.gd")
const AttributeRules := preload("res://src/character/attribute_rules.gd")
const WorldShape := preload("res://src/terrain/world_shape.gd")
const CameraClearance := preload("res://src/player/camera_clearance.gd")
const VoxelSliceScript := preload("res://src/terrain/voxel_slice.gd")
const VoxelRay := preload("res://src/terrain/voxel_ray.gd")
const DiveGuard := preload("res://src/player/dive_guard.gd")
const FlightRules := preload("res://src/player/flight_rules.gd")
const DistantTerrain := preload("res://src/terrain/distant_terrain.gd")
const DistantBands := preload("res://src/terrain/distant_bands.gd")
## Phase 164 — the ring radius (chunks) the camera's first far plane is sized for: the default view
## distance plus prefetch (`ChunkManager.stream_radius`).
const DEFAULT_RING_RADIUS := 4

const MAX_HP := PlayerRules.MAX_HP

## Phase 157 — `(killer_id, position, damage, max_hp) -> Vector3`: the host's death push, set by game_root.
## Unset (or on a client) the body lands where it fell.
var death_landing_fn: Callable = Callable()

var _body:   CharacterBody3D
var _camera: Camera3D
## The zoom distance the scroll wheel sets; the camera sits closer when terrain is in the way.
var _cam_distance: float = CAMERA_DISTANCE
var _cam_arm_len: float = NAN   # the eased arm length, NAN until the first frame
var _cam_kept := {}   # the camera arm length, kept while the arm holds still (`CameraClearance.target_length`)
var _pivot:  Node3D           # horizontal yaw pivot under _body
var _cam_arm: Node3D          # pitch arm under _pivot; its Y carries the camera's height smoothing
var _flight_cam: Dictionary = { "lag": Vector3.ZERO, "boost": 0.0 }   # Phase 237: the eased camera trail and FOV widening
var _flight_top: float = 0.0           # Phase 237: top speed of the last flying step (m/s)
var _cam_follow_y: float = NAN  # the height the camera follows (eased body Y); NAN until the first frame
var _hp:     float = MAX_HP
## Phase 178 — this body's attributes (a display copy: the host owns them) and the Vitality-derived HP ceiling.
## A body with no attributes yet reads as base 10 everywhere, so `max_hp` is `MAX_HP` until the host says otherwise.
var attributes: Dictionary = AttributeRules.defaults()
var max_hp: float = MAX_HP
var _vel:    Vector3 = Vector3.ZERO
var _sync_accum: float = 0.0   # Phase 294 — s since the last movement report (fabric `RemoteMotion.players`)
var _alive: bool = true
## Phase 85 — right button held: the camera orbits and the mouse is captured.
var _looking: bool = false
var look_pointer := preload("res://src/player/look_pointer.gd").new()   ## Phase 291 — the pointer put back after a look
var look_degrees: float = 0.0   ## Phase 186 — degrees the look has turned the camera, for the tutorial

## Aim raycast state + HUD.
var _hud: CanvasLayer = null
var _work_hold: Control = null   # Phase 259 — hold-to-work input and bar
var _aim_label: Label = null
var _aimed_pickup_id: String = ""
var _aimed_item_id: String = ""
var _station_label: Label = null

## Aimed terrain block (mine/build target), updated every frame.
var _aimed_block_hit: bool = false
var _aimed_block_pos: Vector3 = Vector3.ZERO
## Phase 91 — the same aimed point as an exact `{chunk, local}` (`_aimed_block_pos` is a float32
## world position, quantised to metres far from the origin): what the edit resolves its tile from.
var _aimed_block_exact: Dictionary = {}
var _aimed_block_normal: Vector3 = Vector3.UP

## Aimed tree trunk (chop target), updated every frame. Empty when no trunk is
## under the crosshair — the id and species ride as metadata on the trunk body.
var _aimed_tree_id: String = ""
var _aimed_tree_species: String = ""
## The uncarried body in harvest range under the pointer (not behind terrain), updated with the other aims:
## the harvest prompt names it and the harvest/carry keys act on it. "" when none.
var _aimed_carcass_id: String = ""

## HP bar label — updated on every damage/heal event.
var _hp_label: Label = null

## Phase 129 — the status effects on this body, as the host last sent them (the host's own player is
## fed the same way). It holds the local bucket "player" only; the host owns the damage.
var _status_view := StatusEffects.new()
var _status_label: Label = null
## Phase 175 — one icon per active status effect, under the status text (top-right).
var _status_icons: HBoxContainer = null
var _status_icon_signature: String = ""
var _status_refresh: float = 0.0
## Test hook: a fixed clock in seconds in place of the engine's.
var status_clock: Callable = Callable()
const STATUS_REFRESH_SECONDS := 0.2

## Respawn countdown in seconds; -1 when not respawning.
const RESPAWN_DELAY := PlayerRules.RESPAWN_DELAY
var _respawn_timer: float = -1.0

## Remote player ghosts (Phase 18). Keyed by peer_id → { "mi": int, "from":
## Vector3, "to": Vector3, "t": float, "pos": Vector3 }. Each ghost is a
## MultiMesh instance (no per-peer Node3D, no physics) that interpolates from
## the previous snapshot to the latest one, so remote movement renders smoothly
## between host ticks.
const MultimeshPool := preload("res://src/core/multimesh_pool.gd")

var _ghosts: Dictionary = {}
const GHOST_INTERP_TIME := 0.1   # seconds to blend between two snapshots

## Shared MultiMesh pool for remote player ghosts; null when headless.
var _ghost_pool: Node = null
## When false (headless server), no body, camera, or HUD is built — the slice
## tracks no local presentation; remote-player state flows purely as data.
var render_visuals: bool = true

## Set by game_root after all slices are instantiated.
var creature_slice: Node = null
## Phase 161 — the carcass slice (read-only queries: which body is nearest).
var carcass_slice: Node = null
## Phase 161 — set by the host's carry state: a carried body blocks attacking and slows walking.
var carrying: bool = false
var carry_speed_factor: float = 1.0
var mount_speed_factor: float = 1.0   # Phase 216: the riding factor while mounted (MountSlice)
var vehicle_speed: float = 0.0   # Phase 234: the water speed of the boat the body is aboard, 0 on foot (VehicleRules.aboard_speed)
var mounted: bool = false   # Phase 235: riding (MountSlice sets it with `mount_speed_factor`), so a road's mount multiplier applies
var admin_speed_factor: float = 1.0   # Phase 182: the admin moves the host set (`/speed`, `/fly`); see `set_admin_moves`
var flying: bool = false
var voxel_slice: Node = null
## Phase 128 — outdoor walking speed follows the weather under the body (null: no weather).
var weather_slice: Node = null
var station_slice: Node = null
var loose_slice: Node = null   # Phase 311: the loose items E can pick up
var _interact := InteractInput.new()
## The local player's inventory; a station whose fabric rule names a placement item pays from it.
var inventory_slice: Node = null

## Phase 268 — a station item selected in the hotbar: its ghost, rotation and placement request.
const StationPlacer := preload("res://src/player/station_placer.gd")
const CraftCatalog := preload("res://src/crafting/craft_catalog.gd")   # Phase 269
const StepUpGate := preload("res://src/player/step_up_gate.gd")   # Phase 240
var _station_placer: StationPlacer = StationPlacer.new()
## This machine's player id, for the ghost's refusal (the host's structure guard judges a placer by it).
var local_player_id: String = ""
var terrain_slice: Node = null

## Phase 42 — set while the loading screen is up. It is its OWN gate, not a reuse of
## `UIControl.any_window_open()`: that predicate answers only for the panels the UI
## slice holds, and a loading screen is not among them, so nothing would be refused.
## Driven by the `world_input_frozen` bus signal the loading screen emits, and also
## settable directly (see `set_world_input_frozen`) for a caller that holds the slice.
##
## Phase 42 review — it freezes the BODY as well as the input (see `_physics_process`):
## the freeze is what holds a client's body still over ground that is still being built,
## so it cannot be only an input gate.
var _world_input_frozen: bool = false

## Phase 91 — set by the game root after a fold re-streams the window: the body holds still (input
## stays live) until the ground under it has been rebuilt, so it does not fall through the gap.
var ground_hold: bool = false

func _status_now() -> float:
	return float(status_clock.call()) if status_clock.is_valid() else float(Time.get_ticks_msec()) / 1000.0

## Phase 129 — adopt the host's effect list for this body (a client validates each entry).
func apply_status_effects(effects: Array) -> void:
	_status_view.from_data("player", effects, _status_now())
	_status_view.take_dirty()
	_update_status_label()

func _on_status_effects_synced(target_id: String, effects: Array) -> void:
	if _is_local_target(target_id):
		apply_status_effects(effects)

## Phase 129 — the walking speed once a status effect is considered: zero while the body is held.
static func held_speed(speed: float, immobilized: bool) -> float:
	return 0.0 if immobilized else speed

## True while paralysis or stagger holds the body: it neither moves nor attacks.
func is_immobilized() -> bool:
	return _status_view.is_immobilized("player", _status_now())

func status_effects_active() -> Array:
	return _status_view.active("player", _status_now())

## "heat burn 5s, paralysis 2s" — the HUD line; an empty string when nothing is active.
static func status_line(effects: Array) -> String:
	var parts: PackedStringArray = []
	for e in effects:
		var id := str(e.get("effect", ""))
		var label := I18n.t("status." + id) if I18n.has_key("status." + id) else id.replace("_", " ")
		parts.append(I18n.t("hud.status", [label, ceili(float(e.get("remaining", 0.0)))]))
	return ", ".join(parts)

## Phase 131 — re-render the HUD text in the new language.
func _on_locale_changed(_locale: String) -> void:
	_update_hp_bar()
	_update_status_label()
	_refresh_build_hint()

func _update_status_label() -> void:
	var active := status_effects_active()
	if _status_label != null:
		_status_label.text = status_line(active)
	_refresh_status_icons(active)

## Phase 175 — the HUD status row: the icon of each active effect, in the order of the text line.
func _refresh_status_icons(active: Array) -> void:
	if _status_icons == null:
		return
	var ids := status_icon_ids(active)
	var signature := ",".join(ids)
	if signature == _status_icon_signature:
		return
	_status_icon_signature = signature
	for c in _status_icons.get_children():
		_status_icons.remove_child(c)
		c.free()
	for id in ids:
		var rect := TextureRect.new()
		rect.texture = UiIcons.load_icon(UiIcons.hud_key(id))
		rect.custom_minimum_size = Vector2(24.0, 24.0)
		rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		rect.tooltip_text = I18n.t("status." + id) if I18n.has_key("status." + id) else id.replace("_", " ")
		_status_icons.add_child(rect)

## The effect ids to draw an icon for, one per distinct active effect, in list order.
static func status_icon_ids(effects: Array) -> Array:
	var ids: Array = []
	for e in effects:
		var id := str(e.get("effect", ""))
		if id != "" and not ids.has(id):
			ids.append(id)
	return ids

func _ready() -> void:
	GameBus.status_effects_synced.connect(_on_status_effects_synced)
	GameBus.locale_changed.connect(_on_locale_changed)
	if render_visuals:
		_build_body()
		_build_hud()
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	GameBus.block_place_material_changed.connect(_on_place_material_changed)
	GameBus.player_damaged.connect(_on_player_damaged)
	GameBus.remote_player_state.connect(_on_remote_player_state)
	GameBus.world_input_frozen.connect(set_world_input_frozen)
	GameBus.hotbar_station_selected.connect(_on_station_selected)

## Freeze / unfreeze every world action for as long as the loading screen is up.
func set_world_input_frozen(frozen: bool) -> void:
	_world_input_frozen = frozen
	if frozen:
		_end_look()

func is_world_input_frozen() -> bool:
	return _world_input_frozen

## Phase 181 — set while the character creation screen is up: the body takes no keys and no world action resolves.
var creation_hold: bool = false
var pause_hold: bool = false   ## Phase 224 — the Esc menu is up: the same hold as the creation screen's
var window_focus_hold: bool = false   ## Phase 317 — a window has focus (UiSlice sets it); off after a world click or the close

## The ONE predicate a world action consults before it resolves: the world input freeze must be off
## (the loading screen blocks it until the ground the body stands on exists) and no text field may
## hold the keyboard (typing in chat must not mine, tame or equip). The mouse is no longer captured
## between looks, so it says nothing here: a click that lands on a window or the chat box is consumed
## by that control before it reaches `_unhandled_input`, which is what keeps a menu click out of the
## world. Public so the freeze is assertable without a display server.
func world_input_allowed() -> bool:
	if _world_input_frozen or creation_hold or pause_hold or window_focus_hold:
		return false
	return not TextFocus.is_typing()

## Phase 219 — polled keys ignore GUI focus: the body reads them only with no creation screen and no focused field.
func keys_live() -> bool:
	return not creation_hold and not pause_hold and not window_focus_hold and not TextFocus.is_typing()

## W/A/S/D as a wish direction (x right, z back, before the yaw turn), zero while the keys are not live. Keys held
## then are marked consumed, so they stay quiet until released once (no walking off when the field closes).
func wish_direction() -> Vector3:
	if not keys_live():
		for k in [KEY_W, KEY_A, KEY_S, KEY_D]:
			if Input.is_key_pressed(k):
				WindowShortcuts.consume(k)
		return Vector3.ZERO
	var dir := Vector3.ZERO
	if WindowShortcuts.walk_down(KEY_W): dir.z -= 1.0   # Phase 214: walk_down ignores Alt+A / Alt+S (windows)
	if WindowShortcuts.walk_down(KEY_S): dir.z += 1.0
	if WindowShortcuts.walk_down(KEY_A): dir.x -= 1.0
	if WindowShortcuts.walk_down(KEY_D): dir.x += 1.0
	return dir

## True when the `jump` action (Space, never Enter: Phase 220) starts a jump this frame; the body must still be on the floor.
func jump_requested() -> bool:
	return keys_live() and Input.is_action_just_pressed("jump")

## Phase 85 — true while the right button is held: the mouse is captured and moves the camera.
func is_looking() -> bool:
	return _looking

## Capture the mouse and start orbiting. Remembers where the pointer was so `_end_look` can put it back.
func _begin_look() -> void:
	if _looking or _camera == null:
		return
	_looking = true
	look_pointer.remember(get_viewport())
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)

## Release the mouse where it was before the look began.
func _end_look() -> void:
	if not _looking:
		return
	_looking = false
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	look_pointer.restore(get_viewport())

func _physics_process(delta: float) -> void:
	if not _alive:
		if _respawn_timer > 0.0:
			_respawn_timer -= delta
			if _respawn_timer <= 0.0:
				_respawn()
		return
	# Phase 42 review — the loading freeze holds the BODY too, not just `_input`. It used
	# to gate only the input arms above, so while the loading screen was up the body still
	# ran its own physics: on the host it was inert only because it had not been spawned
	# yet, and on a client (which placed the body from the snapshot while its ring built) it
	# fell through ground that did not exist. Frozen means the body holds its position until
	# the ground under it is there.
	if render_visuals and not _world_input_frozen and not ground_hold:
		_move(delta)
	_sync_accum += delta
	var interval := RemoteMotionRules.player_send_interval_s()
	if _sync_accum >= interval:   # the remainder carries, so the rate holds; a hitch sends no burst
		_sync_accum = fmod(_sync_accum, interval) if _sync_accum < 2.0 * interval else 0.0
		_broadcast_state()

func _process(delta: float) -> void:
	_status_refresh += delta
	if _status_refresh >= STATUS_REFRESH_SECONDS:
		_status_refresh = 0.0
		_update_status_label()
	if render_visuals:
		_update_camera_height(delta)
		_update_flight_camera(delta)
		_update_camera_clearance()
		_update_aim()
		_interact.refresh(self, loose_slice, world_input_allowed())
		_update_station_ghost()
		if _work_hold != null: _work_hold.tick(delta, _aimed_tree_id, _block_aim() if _aimed_block_hit else {})
	_tick_ghosts(delta)

## Ease the camera arm toward the body's height (see CAMERA_Y_SMOOTH). The arm is a child of
## the body, so the offset it carries is the eased height minus the body's real height.
func _update_camera_height(delta: float) -> void:
	if _body == null or _cam_arm == null:
		return
	var body_y := _body.global_position.y
	_cam_follow_y = follow_height(_cam_follow_y, body_y, delta)
	_cam_arm.position.y = CAMERA_PIVOT_HEIGHT + (_cam_follow_y - body_y)

## Pull the camera in along its arm when terrain lies between it and the pivot (a spring arm), out again when clear.
func _update_camera_clearance() -> void:
	if _camera == null or _cam_arm == null or not _camera.is_inside_tree():
		return
	var shift := _origin.value
	var target := CameraClearance.target_length(_cam_arm, _cam_distance, voxel_slice, Vector3(shift.x, 0.0, shift.z), CAMERA_GROUND_CLEARANCE, _cam_kept)
	_cam_arm_len = CameraClearance.smooth(_cam_arm_len, target, get_process_delta_time())
	_camera.position.z = _cam_arm_len

## The camera's distance along its arm: the zoom `distance`, or short of terrain `hit_m` along the arm (negative
## when nothing is in the way) by CAMERA_GROUND_CLEARANCE, never closer than a tenth of a metre.
static func camera_arm_length(distance: float, hit_m: float) -> float:
	if hit_m < 0.0 or hit_m >= distance:
		return distance
	return maxf(hit_m - CAMERA_GROUND_CLEARANCE, 0.1)

## One frame of the camera's height smoothing: `current` eased toward `target` over `delta`
## seconds. Snaps when `current` is unset (NAN) or further than CAMERA_SNAP_DISTANCE away.
static func follow_height(current: float, target: float, delta: float) -> float:
	if is_nan(current) or absf(target - current) > CAMERA_SNAP_DISTANCE:
		return target
	return lerpf(current, target, 1.0 - exp(-CAMERA_Y_SMOOTH * delta))

func _input(event: InputEvent) -> void:
	# Phase 259: releasing the gather button anywhere (over a window, with a window open) ends the work.
	if event is InputEventMouseButton and not event.pressed and event.button_index == MOUSE_BUTTON_LEFT and _work_hold != null:
		_work_hold.release()
	# The look is owned here, not in `_unhandled_input`: releasing the button over a window must still
	# end it, and a captured pointer reports motion no control would see.
	if _looking:
		if TextFocus.is_typing() or pause_hold:   # Phase 219: a field that takes the keyboard takes the mouse back too
			_end_look()
			return
		if event is InputEventMouseMotion:
			# Yaw (horizontal) — rotate the body pivot
			var sens := MOUSE_SENS * GameSettings.look_scale()   # Phase 225 — the options' sensitivity
			_pivot.rotate_y(-event.relative.x * sens)
			look_degrees += rad_to_deg(absf(event.relative.x) * sens)
			# Pitch (vertical) — rotate only the camera arm
			var cam_arm: Node3D = _camera.get_parent()
			cam_arm.rotation_degrees.x = clamp(cam_arm.rotation_degrees.x - event.relative.y * rad_to_deg(sens) * GameSettings.look_y_sign(), CAMERA_PITCH_MIN, CAMERA_PITCH_MAX)
		elif event is InputEventMouseButton and not event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
			_end_look()

func _unhandled_input(event: InputEvent) -> void:
	# Only input no control consumed reaches here: a click on a window, the chat box or the minimap
	# never becomes a world action.
	if not world_input_allowed():
		return
	# Right button held → orbit the camera (Phase 85); the cursor is hidden for the duration.
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
		_begin_look()
		return
	# Scroll wheel → zoom the orbit camera in/out.
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom(-ZOOM_STEP)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom(ZOOM_STEP)
	# Left-click what the pointer is on: Shift mines the terrain block; otherwise pick up an
	# item, else chop a tree, otherwise attack.
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		# Phase 268 — with a station item in the selected hotbar box, the click places it (the host decides).
		if not event.shift_pressed and _station_placer.request(inventory_slice, _station_target(), get_position()):
			return
		if event.shift_pressed:
			if _aimed_block_hit:
				_work_press(_block_aim())
		elif _aimed_pickup_id != "":
			_try_pickup_aimed()
		elif _aimed_tree_id != "":
			_work_press({ "kind": "tree", "tree_id": _aimed_tree_id })
		else:
			_try_attack()
	# F key → melee attack the nearest creature in range.
	if event is InputEventKey and event.pressed and event.keycode == KEY_F:
		_try_attack()
	# Middle-click → place a block against the aimed terrain face.
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_MIDDLE:
		if _aimed_block_hit:
			# Both trailing args are "" = this machine's own player and its own
			# material selection; a client's placement travels to the host as a
			# `block_edit_intent` carrying that selection (see `_on_place_requested`).
			GameBus.block_place_requested.emit(_aimed_block_pos, _aimed_block_normal, "", "", _aimed_block_exact)
	# R key → turn the station ghost while a station item is selected (Phase 268), else cycle the build material.
	if event is InputEventKey and event.pressed and not WindowShortcuts.is_window_key(event) and event.keycode == KEY_R:
		if _station_placer.is_armed(inventory_slice):
			_station_placer.rotate()
		else:
			GameBus.block_cycle_material_requested.emit()
	# B key → pick up the nearest placed station in reach (Phase 268; the host checks it is ours and near).
	if event is InputEventKey and event.pressed and not event.echo and not WindowShortcuts.is_window_key(event) and event.keycode == KEY_B:
		StationPlacer.request_pick_up(station_slice, get_position())
	# G key → tame the nearest creature in range (Phase 35). The rules live in
	# TamingSlice (fabric-driven); this is only the player-facing affordance.
	if event is InputEventKey and event.pressed and not WindowShortcuts.is_window_key(event) and event.keycode == KEY_G:
		_try_tame()
	# X key → work the nearest body with the tool in hand; Z key → carry it, or put the carried one down.
	if event is InputEventKey and event.pressed and not event.echo and (event.keycode == KEY_X or event.keycode == KEY_Z):
		_try_carcass(event.keycode == KEY_X)
	if not _interact.handle(event, _alive):   # Phase 311: E picks up, opens a station, a chest or a door (InteractInput)
		_try_cast(event)
	if InputLabels.is_bare_action_press(event, InputLabels.TOGGLE_EQUIPMENT):   # Phase 279: T strips/re-dons all gear
		GameBus.character_equipment_toggle_requested.emit()

## Phase 322 — E with a rod in the hand and nothing else to act on casts it ahead of the player; the host checks the
## water, the reach and the rod (FishingSlice). With no rod held nothing is sent.
func _try_cast(event: InputEvent) -> void:
	if not _alive or inventory_slice == null or not InputLabels.is_bare_action_press(event, InputLabels.INTERACT):
		return
	if not inventory_slice.has_method("held_for_work") or str(inventory_slice.held_for_work("fish")) == "":
		return
	var ahead := get_facing() * preload("res://src/world/fishing_rules.gd").reach()
	GameBus.fish_intent.emit("cast", { "dx": ahead.x, "dz": ahead.y }, "")

## Phase 269 — the placed crafting station the interact input uses here ("" when a chest, door or bed is nearer,
## or no station is in reach).
func interact_station() -> String:
	if station_slice == null or not station_slice.has_method("get_all_stations"):
		return ""
	return CraftCatalog.interact_station(station_slice.get_all_stations(), get_position())

## Where a dropped item lands: a little in front of the body (away from the camera), at the feet.
func drop_point() -> Vector3:
	var forward := Vector3.FORWARD
	if _pivot != null:
		forward = -_pivot.global_transform.basis.z
		forward.y = 0.0
		forward = forward.normalized() if forward.length() > 0.001 else Vector3.FORWARD
	return get_position() + forward * 1.5 + Vector3(0.0, -0.4, 0.0)

## APPROXIMATE far from the origin: a float32 world position is quantised to metres 10,000 km out.
## Fine for callers near the origin (UI, range checks); anything that persists or sends the
## position uses `get_world_pos`.
func get_position() -> Vector3:
	return _body.global_position - _origin.value if _body else Vector3.ZERO

## Phase 78 — the exact world position as `{chunk, local}`: the integer scene-origin chunk plus the
## body's small scene position, so nothing is quantised however far from the origin the player is.
func get_world_pos() -> Dictionary:
	return WorldPos.from_scene(get_scene_position(), _scene_origin_chunk)

## Place the body at an exact `{chunk, local}` world position. The scene origin is not moved here
## (the rebase driver owns that): a caller placing a player far from the current origin rebases to
## `pos["chunk"]` first, or the scene position it lands on is a large float32.
func place_at_world_pos(pos: Dictionary) -> void:
	assert(_origin.value == Vector3(-float(_scene_origin_chunk.x) * WorldPos.CHUNK_METERS, 0.0, -float(_scene_origin_chunk.y) * WorldPos.CHUNK_METERS),
		"place_at_world_pos: the scene offset no longer matches the scene origin chunk")
	if _body:
		_body.global_position = WorldPos.to_scene(pos, _scene_origin_chunk)
		_vel = Vector3.ZERO

## Phase 90 — the scene origin, as an exact integer chunk: the single source of truth. The driver
## passes its `origin_chunk` with every shift (`shift_scene_to_origin`); `_origin.value` is derived.
var _scene_origin_chunk := Vector2i.ZERO
## Phase 63: the scene-origin offset a client rebase has applied. The body sits at world + offset;
## `get_position` and `spawn_at` still speak world coordinates.
## Always `-_scene_origin_chunk * CHUNK_METERS`.
const SceneOffset := preload("res://src/core/scene_offset.gd")
var _origin: SceneOffset = SceneOffset.new()

## The body's raw scene position (what the physics server sees).
func get_scene_position() -> Vector3:
	return _body.global_position if _body else Vector3.ZERO

## Shift the body by `shift` in the same frame the world shifts; its world position is unchanged.
## For a caller that only has the shift (not the driver's origin): the origin is derived from it.
func shift_scene(shift: Vector3) -> void:
	if not is_chunk_multiple_shift(shift):
		Diag.error("PlayerSlice.shift_scene: %s is not a whole number of chunks; refused" % str(shift))
		return
	shift_scene_to_origin(shift, _scene_origin_chunk
		- Vector2i(roundi(shift.x / WorldPos.CHUNK_METERS), roundi(shift.z / WorldPos.CHUNK_METERS)))

## True when `shift` moves the scene by whole chunks on X and Z and not at all on Y (the only kind
## of rebase there is); anything else would put `_origin` off the integer chunk origin.
static func is_chunk_multiple_shift(shift: Vector3) -> bool:
	var cm: float = WorldPos.CHUNK_METERS
	return shift.y == 0.0 and absf(shift.x - roundf(shift.x / cm) * cm) < 0.01 \
		and absf(shift.z - roundf(shift.z / cm) * cm) < 0.01

## Shift the body by `shift` to the scene origin `origin` (the driver's integer `origin_chunk`).
func shift_scene_to_origin(shift: Vector3, origin: Vector2i) -> void:
	_scene_origin_chunk = origin
	_origin.value = Vector3(-float(origin.x) * WorldPos.CHUNK_METERS, 0.0, -float(origin.y) * WorldPos.CHUNK_METERS)
	if _body:
		_body.global_position += shift
	if _ghost_pool != null:
		_ghost_pool.shift_scene(shift)

func scene_offset() -> Vector3:
	return _origin.value

func get_velocity() -> Vector3:
	return _vel

func is_grounded() -> bool:
	return _body.is_on_floor() if _body else false

## The player's horizontal facing direction in world XZ (normalized), derived
## from the yaw pivot's forward axis. Used by the minimap to orient the player
## arrow. Falls back to "north" (-Z) before the body is built.
func get_facing() -> Vector2:
	if _pivot == null:
		return Vector2(0.0, -1.0)
	var b: Basis = _pivot.global_transform.basis
	var f := Vector2(-b.z.x, -b.z.z)
	if f.length_squared() < 0.0001:
		return Vector2(0.0, -1.0)
	return f.normalized()

func spawn_at(pos: Vector3) -> void:
	if _body:
		_body.global_position = pos + _origin.value
		_vel = Vector3.ZERO

## Phase 164 — height of the camera's eye above the body's feet for an orbit `distance` at `pitch_deg`
## (degrees, negative looks down): the pivot height plus the arm's rise.
static func camera_eye_height(distance: float, pitch_deg: float) -> float:
	return CAMERA_PIVOT_HEIGHT + distance * sin(deg_to_rad(-pitch_deg))

## Phase 164 — the far plane for a distant ring of outer radius `ring_radius_m`.
static func view_far_for(ring_radius_m: float) -> float:
	return ring_radius_m * VIEW_FAR_MARGIN

## Phase 164 — keep the far plane past the distant ring's outer circle.
func set_view_far(ring_radius_m: float) -> void:
	if _camera != null:
		_camera.far = view_far_for(ring_radius_m)

## The camera's far plane in metres (0 before the camera exists).
func view_far() -> float:
	return _camera.far if _camera != null else 0.0

## Adjust the orbit camera's distance from the player (scroll-wheel zoom),
## clamped to [CAMERA_DISTANCE_MIN, CAMERA_DISTANCE_MAX].
func _zoom(delta_z: float) -> void:
	if _camera == null:
		return
	_cam_distance = clampf(_cam_distance + delta_z, CAMERA_DISTANCE_MIN, CAMERA_DISTANCE_MAX)
	_camera.position.z = _cam_distance

## Phase 182 — apply the admin moves the host sent (`/speed`, `/fly`); the factor is re-clamped here.
func set_admin_moves(speed_factor: float, fly: bool) -> void:
	admin_speed_factor = AdminRules.sanitize_speed(speed_factor)
	flying = fly

## Phase 182 — a flying body's vertical velocity for Space (`up`) / Ctrl (`down`) held: none while it is
## immobilized, or while a text field (the chat box) holds the keyboard, so sending a line does not climb.
func fly_vertical(up: bool, down: bool) -> float:
	if not world_input_allowed() or is_immobilized():
		return 0.0
	return AdminRules.fly_vertical_velocity(up, down, admin_speed_factor)

## False while the body is down (waiting to respawn).
func is_alive() -> bool:
	return _alive

func get_hp() -> float:
	return _hp

## Phase 178 — adopt the host's attribute table: `max_hp` follows Vitality, and HP is re-clamped under a lowered
## ceiling. The HP value itself is host-simulated and is not raised here.
func set_attributes(table: Dictionary) -> void:
	attributes = AttributeRules.sanitize(table)
	max_hp = AttributeRules.stat("maxHp", attributes)
	if _hp > max_hp:
		_hp = max_hp
	_update_hp_bar()

## Phase 179 — the growth banked toward the next point (a display copy for the character sheet's growth bars; the
## host owns it and sends it with the attribute table).
var attribute_growth: Dictionary = AttributeRules.empty_growth()

func set_attribute_growth(raw: Variant) -> void:
	attribute_growth = AttributeRules.sanitize_growth(raw)

## One derived stat of this body (see `AttributeRules.stat`).
func stat(stat_id: String) -> float:
	return AttributeRules.stat(stat_id, attributes)

## Restore HP from a save (Phase 33). Clamped to [0, MAX_HP]; the position half
## of a restore is `spawn_at()`. Restoring HP is what makes the boot snapshot's
## `player.hp` field actually read back instead of written and forgotten.
##
## Phase 39 — this is the ONE door a body can be handed a zero through (a join
## snapshot, a forwarded hit, a save restore), so it is where the respawn countdown
## starts: a zero applied to a body with NO countdown running sets `_respawn_timer`.
## Without it a body could sit `_alive == false` with `_respawn_timer == -1.0` — dead,
## and `_physics_process` ticking a timer that was never started, so it never came back.
## That is exactly the soft-lock a peer downed by a creature then handed its own zero on
## reconnect ended up in; it also covered the single-player case for free, because
## `persistence_wiring.restore_local_player` and the load snapshot hand their saved zero to this
## same method.
##
## It must START a countdown, not restart one: the guard below is what stops a REPEATED
## zero (a host re-forwarding a hit at a body already at zero, a snapshot re-delivered)
## from pushing the respawn further away on every application, which would leave the
## body dead forever. `_die()` remains the other way in, and it always sets the timer.
##
## Review pass (Phase 39) — two more rules, both about what this door owes the callers
## that were already using it:
##
##   • a body taken from ALIVE to zero here is announced dead THROUGH `_die()`. A zero
##     applied through this method used to skip the death door: the body was dead on this
##     machine with no `player_died` behind it, yet the countdown this method started
##     still announced `player_respawned` when it ran out — a respawn with no death is
##     half a pair, and every listener that pairs them sees the mistake. A zero applied to
##     a body that is ALREADY down announces nothing: that death is not this call's news,
##     and a re-delivered snapshot must not re-announce it;
##   • a value that leaves the body UP clears any countdown parked on it.
##     `_physics_process` ticks the timer only while `_alive` is false, so a leftover
##     countdown would sit frozen on a living body and then be REUSED by the next zero
##     instead of a fresh one — the body would come back early, on the seconds left over
##     from a death it had already recovered from.
func set_hp(hp: float) -> void:
	_hp = clampf(hp, 0.0, max_hp)
	if _hp <= 0.0:
		if _alive:
			_die()   # the death door: arms the countdown AND emits player_died
		elif _respawn_timer < 0.0:
			_respawn_timer = RESPAWN_DELAY
	else:
		_alive = true
		_respawn_timer = -1.0
	_update_hp_bar()
	_broadcast_state()

## Number of remote player ghosts currently tracked.
func get_remote_ghost_count() -> int:
	return _ghosts.size()

## Remote player ghosts — a client renders other players as visual-only bodies
## (no local input, no physics) that interpolate between host snapshots.
const GHOST_COLOR := Color(0.30, 0.55, 0.90)   # blue — distinct from the local player

## Peers a richer body already represents (a CharacterSlice remote avatar): the capsule ghost
## is not built for them, or is released when it already exists, so the same player is not
## drawn twice. See `set_ghost_suppressed`.
var _ghost_suppressed: Dictionary = {}

## Stop (or resume) drawing the capsule ghost for `peer_id`. Suppressing releases an existing
## ghost's pool slot immediately.
func set_ghost_suppressed(peer_id: int, suppressed: bool) -> void:
	if not suppressed:
		_ghost_suppressed.erase(peer_id)
		return
	_ghost_suppressed[peer_id] = true
	if _ghosts.has(peer_id):
		if _ghost_pool != null:
			_ghost_pool.release(int(_ghosts[peer_id]["mi"]))
		_ghosts.erase(peer_id)

func _on_remote_player_state(peer_id: int, position: Vector3) -> void:
	# A headless server renders nothing and has no local player — remote-player
	# ghosts are a client-only concern, so never build a visual pool here.
	if not render_visuals:
		return
	# Never ghost our own local player. The host's relay batch (Phase 163) no
	# longer sends a subject its own position, but a stray packet naming our own
	# peer id must still not spawn a ghost of ourselves.
	if peer_id == multiplayer.get_unique_id():
		return
	if _ghost_suppressed.has(peer_id):
		return
	if not _ghosts.has(peer_id):
		if _ghost_pool == null:
			_build_ghost_pool()
		var mi: int = _ghost_pool.alloc()
		_ghost_pool.set_color(mi, GHOST_COLOR)
		_ghost_pool.set_transform(mi, _ghost_transform(position))
		_ghosts[peer_id] = {
			"mi":   mi,
			"from": position,
			"to":   position,
			"t":    1.0,
			"pos":  position,
		}
		return
	var g: Dictionary = _ghosts[peer_id]
	g["from"] = g["pos"]
	g["to"]   = position
	g["t"]    = 0.0

func _tick_ghosts(delta: float) -> void:
	for peer_id in _ghosts:
		var g: Dictionary = _ghosts[peer_id]
		g["t"] = minf(g["t"] + delta / GHOST_INTERP_TIME, 1.0)
		g["pos"] = g["from"].lerp(g["to"], g["t"])
		if _ghost_pool != null:
			_ghost_pool.set_transform(int(g["mi"]), _ghost_transform(g["pos"]))

func _build_ghost_pool() -> void:
	var cap := CapsuleMesh.new()
	cap.radius = 0.25  # matches the collision capsule (see _build_body)
	cap.height = 1.8
	_ghost_pool = MultimeshPool.new()
	_ghost_pool.name = "GhostPool"
	_ghost_pool.setup(cap, true)
	add_child(_ghost_pool)
	# A pool built after a rebase starts in the shifted frame too.
	if _origin.value != Vector3.ZERO:
		_ghost_pool.shift_scene(_origin.value)

## World position → ghost instance transform (capsule half-height 0.9 offset).
func _ghost_transform(pos: Vector3) -> Transform3D:
	return Transform3D(Basis(), pos + Vector3(0.0, 0.9, 0.0))

func take_damage(dmg: float, killer_id: String = "") -> void:
	_hp = maxf(_hp - dmg, 0.0)
	_update_hp_bar()
	_broadcast_state()
	if _hp <= 0.0 and _alive:
		_die(killer_id, dmg)

# ---------------------------------------------------------------------------
# Private
# ---------------------------------------------------------------------------

func _build_body() -> void:
	# Build the scene tree entirely in code so no .tscn file is needed.
	_body = CharacterBody3D.new()
	_body.name = "PlayerBody"
	add_child(_body)
	# Terrain collision lives on layer 2 (see VoxelSlice.TERRAIN_COLLISION_LAYER);
	# the body must collide with that layer to stand on the ground.
	_body.collision_layer = 1
	_body.collision_mask = 3   # layer 1 (default) + layer 2 (terrain)
	# Snap the body to the floor over more than one quantised voxel step
	# (STEP_HEIGHT 0.125) — the default 0.1 is shorter than the rise the step-up
	# in `_move` climbs, so the body would step UP onto a voxel and then lose the
	# floor, briefly going airborne on every stair.
	_body.floor_snap_length = STEP_UP_HEIGHT
	# Spawn above the terrain origin so the player lands on the voxel surface.
	_body.global_position = TerrainSlice.spawn_point(12.0)
	var col := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	# Radius 0.25 (diameter 0.5) matches TILE_SIZE so the body doesn't sink into
	# the finer 0.5-unit terrain grid (a wider capsule spans multiple columns of
	# slightly different height and "swims" into the ground).
	cap.radius = 0.25
	cap.height = 1.8
	col.shape   = cap
	col.position = Vector3(0, 0.9, 0)
	_body.add_child(col)
	# Yaw pivot (child of body so it inherits position but NOT rotation from physics).
	_pivot = Node3D.new()
	_pivot.name = "YawPivot"
	_body.add_child(_pivot)
	# Camera arm (controls pitch) — pitched down for the isometric view.
	var cam_arm := Node3D.new()
	cam_arm.name = "CamArm"
	cam_arm.position = Vector3(0, CAMERA_PIVOT_HEIGHT, 0)
	cam_arm.rotation_degrees.x = CAMERA_PITCH
	_pivot.add_child(cam_arm)
	_cam_arm = cam_arm
	# Camera sits back along the arm's +Z (behind/above the pivot) so it looks
	# down at the player from an isometric angle. Zoom adjusts this distance.
	_camera = Camera3D.new()
	_camera.name = "PlayerCamera"
	_camera.position = Vector3(0, 0, CAMERA_DISTANCE)
	_camera.fov = CAMERA_FOV
	_camera.current  = true
	# Phase 164 — past the ring's outer circle (Godot's default 4 km would cut the horizon off).
	# The boot path keeps it in step with the ring it builds (`set_view_far`).
	_camera.far = view_far_for(maxf(DistantTerrain.outer_radius_for(DistantTerrain.ring_half_extent(DEFAULT_RING_RADIUS)), DistantBands.outer_radius()))
	cam_arm.add_child(_camera)

## True when the ground under a body is deep enough below the sea surface that it swims.
static func is_swimming(ground_y: float, sea_level: float) -> bool:
	return sea_level - ground_y > WADE_DEPTH

## Vertical velocity of a swimming body: buoyancy pulls its feet to `sea_level - SWIM_FLOAT` (up from the sea floor, down from a jump), capped at SWIM_MAX_VERTICAL.
static func swim_vertical_velocity(feet_y: float, sea_level: float) -> float:
	return clampf((sea_level - SWIM_FLOAT - feet_y) * SWIM_RISE_RATE, -SWIM_MAX_VERTICAL, SWIM_MAX_VERTICAL)

## Phase 128 — metres above the head a roof span still shelters from the weather.
const ROOF_REACH := 4.0
## Head height above the feet, for the roof test.
const HEAD_HEIGHT := 1.8

## Horizontal speed (m/s): swimming is slowed by the water alone, walking by the weather's and (Phase 235) the road's.
static func walking_speed(swimming: bool, weather_factor: float, road_factor: float = 1.0) -> float:
	return SPEED * (SWIM_SPEED_FACTOR if swimming else clampf(weather_factor, 0.0, 1.0) * maxf(road_factor, 1.0))

## True when a solid run of a column (see VoxelSlice.get_column_runs_at) starts above the head and within
## `ROOF_REACH` of it: a placed roof span, not open sky.
static func roof_overhead(runs: Array, feet_y: float) -> bool:
	var head := feet_y + HEAD_HEIGHT
	for run in runs:
		var bottom := float(run["bottom"])
		if bottom >= head and bottom <= head + ROOF_REACH:
			return true
	return false

## The weather's walking factor at the body: 1 under a roof, in a rig with no weather, or when clear.
func _weather_factor_now() -> float:
	if weather_slice == null:
		return 1.0
	var factor := float(weather_slice.move_factor(weather_slice.weather_at(get_world_pos()["chunk"], weather_slice.current_hour())))
	if factor >= 1.0:
		return 1.0
	var p := get_position()
	if voxel_slice != null and voxel_slice.has_method("get_column_runs_at") and roof_overhead(voxel_slice.get_column_runs_at(Vector2(p.x, p.z)), p.y):
		return 1.0
	return factor

## Whether the local body is swimming now (needs a terrain slice to read the ground).
func _swimming_now() -> bool:
	if terrain_slice == null or not terrain_slice.has_method("get_height_at"):
		return false
	var p := get_position()
	var sea := TerrainSlice.Hydrology.level_for(terrain_slice, p.x, p.z)   # Phase 217: lakes and rivers float a body too
	# Only a body at or below the surface swims: one on a platform or falling in from a cliff does not.
	if p.y > sea + WADE_DEPTH:
		return false
	var xz := Vector2(p.x, p.z)
	var natural := float(terrain_slice.get_height_at(xz))
	# Water lies only over ground that is naturally below the sea: a pit dug on land holds none.
	if natural >= sea:
		return false
	return is_swimming(_ground_top_at(xz, natural), sea)

## The ground a body at `xz` stands over: the top of the voxel column (player edits included —
## ground built up out of the sea), or `natural` (the generated height) in a rig with no voxel
## slice wired.
func _ground_top_at(xz: Vector2, natural: float) -> float:
	if voxel_slice != null and voxel_slice.has_method("get_column_runs_at"):
		var runs: Array = voxel_slice.get_column_runs_at(xz)
		return float(runs[-1]["top"]) if not runs.is_empty() else VoxelSliceScript.BEDROCK_DEPTH
	return natural

func _move(delta: float) -> void:
	var swimming := _swimming_now() and not flying
	if flying:
		_move_flying(delta)
		return
	# Apply gravity.
	if swimming:
		_vel.y = swim_vertical_velocity(_body.global_position.y, TerrainSlice.Hydrology.level_for(terrain_slice, _body.global_position.x, _body.global_position.z))
	elif not _body.is_on_floor():
		_vel.y += GRAVITY * delta
	else:
		if _vel.y < 0.0:
			_vel.y = 0.0
	# Jump.
	if not swimming and jump_requested() and _body.is_on_floor():
		_vel.y = JUMP_FORCE
		GameBus.tutorial_event.emit("jumped", {})   # Phase 186 — a local notification, never sent

	# Horizontal movement relative to camera yaw.
	var dir := wish_direction()
	if dir.length_squared() > 0.0:
		dir = dir.normalized()
		# Transform direction by yaw pivot's global basis (XZ plane only).
		var basis := _pivot.global_transform.basis
		dir = (basis.x * dir.x + basis.z * dir.z).normalized()

	var speed := walking_speed(swimming, _weather_factor_now(), preload("res://src/roads/road_rules.gd").road_factor_at(voxel_slice, Vector2(get_position().x, get_position().z), mounted, get_position().y))
	speed = held_speed(speed, is_immobilized()) * clampf(carry_speed_factor, 0.0, 1.0)
	speed *= stat("moveSpeedFactor") * admin_speed_factor * mount_speed_factor
	speed = VehicleRules.aboard_speed(speed, held_speed(vehicle_speed, is_immobilized()) * clampf(carry_speed_factor, 0.0, 1.0), vehicle_speed > 0.0 and VehicleRules.depth_under(terrain_slice, get_position(), _ground_top_at) > 0.0)   # Phase 234
	_vel.x = dir.x * speed
	_vel.z = dir.z * speed

	# Stair step-up. Voxel rises are quantised to STEP_HEIGHT (0.125), but the capsule's contact normal against a
	# rise is mostly horizontal, so a bare `move_and_slide()` leaves the player stuck at the foot of every step.
	# When we are grounded, pushing horizontally, and already touching a wall, ask the three-stage probe in
	# `resolve_step_up` (rise, then forward) whether the step can be cleared; if it can, the body is lifted and
	# advanced onto it and `move_and_slide()` (with `floor_snap_length = STEP_UP_HEIGHT`) settles it back down
	# onto the new surface. Horizontal velocity is untouched and no vertical velocity is added, so the player
	# WALKS up — never jumps.
	if dir.length_squared() > 0.0 and _body.is_on_floor() and _body.is_on_wall() and StepUpGate.allowed(voxel_slice, _body.global_position, dir, _origin.value, _feet_world_y(), STEP_UP_HEIGHT):
		var climbed: Transform3D = resolve_step_up(
			func(xform: Transform3D, motion: Vector3) -> bool: return _body.test_move(xform, motion),
			_body.global_transform,
			Vector3(_vel.x, 0.0, _vel.z) * delta,
			STEP_UP_HEIGHT
		)
		if climbed != _body.global_transform:
			_body.global_position = climbed.origin

	_body.velocity = _vel
	# Phase 193 — dive guard: never let one step carry the feet below the column's ground under them.
	var runs: Variant = _runs_under_body()
	if _vel.y < 0.0 and runs != null and delta > 0.0:
		var feet := _feet_world_y()
		_body.velocity.y = -minf(-_vel.y, DiveGuard.descent_room(feet, runs) / delta)
	_body.move_and_slide()
	# Sync velocity after slide so gravity accumulation is correct.
	_vel = _body.velocity
	# Phase 193 — rescue: feet that still ended inside solid ground (a fast diagonal dive into a hillside whose
	# collision had not landed, a tunnelled step) go back up onto that run's top.
	runs = _runs_under_body()
	if runs != null:
		var feet := _feet_world_y()
		var lift := DiveGuard.buried_lift(feet, runs)
		if lift > feet:
			_body.global_position.y += lift - feet
			_vel.y = maxf(_vel.y, 0.0)
			_body.velocity = _vel

## Phase 237 — one flying step: `FlightRules.step` eases `_vel` toward the keys along the camera's pitched forward;
## `move_and_slide` kills only the velocity into a surface. No step-up, dive guard or buried lift. Leaving flight keeps `_vel`.
func _move_flying(delta: float) -> void:
	_flight_top = held_speed(walking_speed(false, _weather_factor_now()), is_immobilized()) * clampf(carry_speed_factor, 0.0, 1.0)
	_flight_top *= stat("moveSpeedFactor") * admin_speed_factor * mount_speed_factor * AdminRules.FLY_SPEED_FACTOR
	var wish := wish_direction()
	wish.y = signf(fly_vertical(Input.is_action_pressed("jump") and keys_live(), Input.is_key_pressed(KEY_CTRL) and keys_live()))
	var look: Basis = _cam_arm.global_transform.basis if _cam_arm != null else Basis.IDENTITY
	_vel = FlightRules.step(_vel, wish, look, delta, FlightRules.params(_flight_top, AdminRules.FLY_VERTICAL_SPEED * admin_speed_factor))
	_body.velocity = _vel
	_body.move_and_slide()
	_vel = _body.velocity

## Phase 237 — flight camera lag and FOV (`FlightRules.update_camera`).
func _update_flight_camera(delta: float) -> void:
	FlightRules.update_camera(_camera, _cam_arm, _pivot, _flight_cam, _vel, _flight_top if flying else 0.0, delta, CAMERA_FOV)

## Phase 193 — the solid runs of the tile under the body, or null with no voxel slice (a bare rig).
func _runs_under_body() -> Variant:
	if voxel_slice == null or _body == null or not voxel_slice.has_method("get_runs_at_tile"):
		return null
	return voxel_slice.get_runs_at_tile(VoxelRay.tile_of(_body.global_position, _origin.value))

## The body's feet (its origin; the capsule sits 0.9 above it) in world height.
func _feet_world_y() -> float:
	return float(_body.global_position.y) - float(_origin.value.y)

## Phase 91 — a fold over a pole or round the antimeridian (`TerrainSlice.fold_world_pos`), applied by
## the game root once it has rebased the scene to `pos`'s chunk: land on `pos` keeping the motion, and
## after a pole crossing turn the view and the motion half a turn, so the walk carries on down the
## far meridian as it would over the top of a globe.
func fold_to(pos: Dictionary, turned: bool) -> void:
	if _body == null:
		return
	var vel := _vel
	place_at_world_pos(pos)
	if turned:
		vel = Vector3(-vel.x, vel.y, -vel.z)
		if _pivot != null:
			_pivot.rotate_y(PI)
	_vel = vel
	_body.velocity = vel

## Re-send the body's state now (a dead body does not tick, so a move made while down — the death
## push — is otherwise never seen by peers).
func sync_state_now() -> void:
	_broadcast_state()

func _broadcast_state() -> void:
	if not render_visuals:
		return
	var payload := {
		"position": get_position(),
		"world_pos": get_world_pos(),
		"hp":       _hp,
		"max_hp":   max_hp,
	}
	GameBus.player_state_changed.emit(payload)
	GameBus.player_state_sync_requested.emit(payload)

func _die(killer_id: String = "", killing_damage: float = 0.0) -> void:
	_alive = false
	_respawn_timer = RESPAWN_DELAY
	var landing := Vector3.ZERO
	if death_landing_fn.is_valid() and killing_damage > 0.0:
		landing = death_landing_fn.call(killer_id, get_position(), killing_damage, max_hp)
	GameBus.player_died.emit(get_position(), killer_id, landing)

## Phase 53 — where a respawn puts the body: the player's own spawn point (game_root sets it from
## the placement), not a fixed world coordinate that may now be open ocean.
var respawn_point := TerrainSlice.spawn_point(12.0)
## Phase 87 — the same point as an exact `{chunk, local}`, empty until one is set. A respawn lands
## on it with `place_at_world_pos`, so a spawn far from the origin is not quantised to a float32.
var respawn_world_pos: Dictionary = {}

## Set the respawn point from an exact `{chunk, local}`; `respawn_point` keeps the Vector3 view.
func set_respawn_world_pos(wp: Dictionary) -> void:
	respawn_world_pos = WorldPos.normalized(wp)
	var chunk: Vector2i = respawn_world_pos["chunk"]
	var local: Vector3 = respawn_world_pos["local"]
	respawn_point = Vector3(chunk.x * WorldPos.CHUNK_METERS + local.x, local.y, chunk.y * WorldPos.CHUNK_METERS + local.z)

## Phase 185 — the exact `{chunk, local}` a respawn lands on instead of `respawn_world_pos` (the owner's
## bed), or `{}` for the original spawn. Set by the bed wiring.
var respawn_target_fn: Callable = Callable()

func _respawn() -> void:
	_hp = max_hp
	apply_status_effects([])
	_alive = true
	_respawn_timer = -1.0
	# Teleport back to the world spawn point.
	var spawn_pos := respawn_point
	var target: Dictionary = respawn_world_pos
	if respawn_target_fn.is_valid():
		var bed: Variant = respawn_target_fn.call()
		if bed is Dictionary and not (bed as Dictionary).is_empty():
			target = bed
			var bc: Vector2i = target["chunk"]
			var bl: Vector3 = target["local"]
			spawn_pos = Vector3(bc.x * WorldPos.CHUNK_METERS + bl.x, bl.y, bc.y * WorldPos.CHUNK_METERS + bl.z)
	if target.is_empty():
		spawn_at(spawn_pos)
	else:
		place_at_world_pos(target)
	_update_hp_bar()
	_broadcast_state()
	GameBus.player_respawned.emit(spawn_pos)

## Phase 37 — `target_id` names WHICH player took the hit (see the bus signal). This
## body is simulated here, so it takes the damage only when the round was addressed to
## it (see `_is_local_target`); a round aimed at ANOTHER player — a remote peer's id —
## belongs to that peer's own client.
func _on_player_damaged(dmg: float, attacker_id: String, target_id: String = "player") -> void:
	if not _is_local_target(target_id):
		return
	if not _alive:
		return
	take_damage(dmg, attacker_id)

## Whether a player-target id names THIS machine's own body: the local bucket literals
## only — `""` (the `resolve_player` convention) and `"player"` (the id the bus has
## always used for the local body, and the one a client is handed by the wire — see
## NetworkingSlice._route_h2c). A player ID is deliberately NOT accepted here: this
## slice owns exactly one body, and the only ids the host routes to it are those.
func _is_local_target(target_id: String) -> bool:
	return target_id == "" or target_id == "player"

var in_pose: bool = false   # Phase 196 — this body holds a gesture pose (kept by `GestureWiring`)
func _try_attack() -> void:
	if not _alive or is_immobilized() or carrying:
		return
	if creature_slice == null:
		Diag.warn("PlayerSlice: creature_slice not wired — cannot resolve attack target")
		return
	var target_id: String = creature_slice.nearest_creature(get_world_pos(), ATTACK_RANGE)   # exact: metres are float32-coarse far out
	if target_id == "":
		if in_pose:   # Phase 196 — a swing at empty air still stands the body up (its own intent, host-ended)
			GameBus.gesture_intent.emit("", "")
		return   # no creature in range
	GameBus.combat_round_requested.emit("player", target_id)

# ---------------------------------------------------------------------------
# Aim + pickup
# ---------------------------------------------------------------------------

func _build_hud() -> void:
	_hud = CanvasLayer.new()
	_hud.name = "HUD"
	_hud.layer = 10
	# HP bar — top-left corner, updates on every damage/heal event. The window dock sits under it.
	var hp_label := Label.new()
	hp_label.name = "HpLabel"
	hp_label.anchor_left = 0.0
	hp_label.anchor_right = 0.0
	hp_label.anchor_top = 0.0
	hp_label.anchor_bottom = 0.0
	hp_label.offset_left = 40.0
	hp_label.offset_right = 260.0
	hp_label.offset_top = 12.0
	hp_label.offset_bottom = 40.0
	hp_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	hp_label.add_theme_constant_override("outline_size", 5)
	hp_label.add_theme_font_size_override("font_size", 18)
	hp_label.add_theme_color_override("font_color", Color(0.85, 0.20, 0.20))
	_hud.add_child(hp_label)
	_hp_label = hp_label
	var hp_icon := TextureRect.new()
	hp_icon.name = "HpIcon"
	hp_icon.texture = UiIcons.load_icon(UiIcons.hud_key(UiIcons.HP))
	hp_icon.position = Vector2(12.0, 12.0)
	hp_icon.custom_minimum_size = Vector2(24.0, 24.0)
	hp_icon.size = Vector2(24.0, 24.0)
	hp_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	hp_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	hp_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.add_child(hp_icon)
	# Phase 129 — active status effects with their remaining time, top-right.
	_status_label = Label.new()
	_status_label.name = "StatusLabel"
	_status_label.anchor_left = 1.0
	_status_label.anchor_right = 1.0
	_status_label.offset_left = -360.0
	_status_label.offset_right = -12.0
	_status_label.offset_top = 12.0
	_status_label.offset_bottom = 40.0
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status_label.add_theme_font_size_override("font_size", 16)
	_status_label.add_theme_color_override("font_color", Color(1.0, 0.65, 0.25))
	_status_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_status_label.add_theme_constant_override("outline_size", 5)
	_hud.add_child(_status_label)
	_status_icons = HBoxContainer.new()
	_status_icons.name = "StatusIcons"
	_status_icons.anchor_left = 1.0
	_status_icons.anchor_right = 1.0
	_status_icons.offset_left = -360.0
	_status_icons.offset_right = -12.0
	_status_icons.offset_top = 42.0
	_status_icons.offset_bottom = 70.0
	_status_icons.alignment = BoxContainer.ALIGNMENT_END
	_status_icons.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.add_child(_status_icons)
	_update_hp_bar()
	# Aimed item name: a tooltip that follows the pointer (see `_update_aim_hud`).
	var aim_label := Label.new()
	aim_label.name = "AimLabel"
	aim_label.add_theme_font_size_override("font_size", 20)
	aim_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	aim_label.add_theme_constant_override("outline_size", 6)
	aim_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	aim_label.visible = false
	_hud.add_child(aim_label)
	_aim_label = aim_label
	_interact.attach(_hud)
	# Phase 268 — the station item being placed (and why the ghost is refused) shows in the bottom-right corner.
	_station_label = Label.new()
	_station_label.name = "StationLabel"
	_station_label.anchor_left = 1.0
	_station_label.anchor_right = 1.0
	_station_label.anchor_top = 1.0
	_station_label.anchor_bottom = 1.0
	_station_label.offset_left = -360.0
	_station_label.offset_right = -12.0
	_station_label.offset_top = -36.0
	_station_label.offset_bottom = -12.0
	_station_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_station_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_station_label.add_theme_font_size_override("font_size", 14)
	_station_label.add_theme_color_override("font_color", Color(0.6, 0.85, 1.0))
	_station_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_station_label.add_theme_constant_override("outline_size", 5)
	_hud.add_child(_station_label)
	_refresh_build_hint()
	_work_hold = preload("res://src/player/work_hold.gd").new()
	_hud.add_child(_work_hold)
	_work_hold.held_provider = func(action: String) -> String: return preload("res://src/core/work_time.gd").held_tool(inventory_slice, action)
	_work_hold.block_probe = func(t: Dictionary) -> Variant: return null if voxel_slice == null else voxel_slice.work_target(t["position"], t["normal"], t["exact"])
	add_child(_hud)

func _update_hp_bar() -> void:
	if _hp_label == null:
		return
	var bar := ""
	var filled := int((_hp / max_hp) * 10.0)
	for i in range(10):
		bar += "█" if i < filled else "░"
	_hp_label.text = I18n.t("hud.hp", [bar, I18n.number(_hp), I18n.number(max_hp)])

func _update_aim() -> void:
	var pid := ""
	var item_id := ""
	var tid := ""
	var tspecies := ""
	var cid := ""
	_aimed_block_hit = false
	_aimed_block_pos = Vector3.ZERO
	_aimed_block_exact = {}
	_aimed_block_normal = Vector3.UP
	if _camera != null and _alive:
		var viewport := _camera.get_viewport()
		if viewport != null:
			# The pointer is the aim; while the right button holds the camera it is hidden, so the
			# screen centre stands in for it.
			var center := viewport.get_visible_rect().size * 0.5
			var aim_point := center if _looking else viewport.get_mouse_position()
			var from := _camera.project_ray_origin(aim_point)
			var dir := _camera.project_ray_normal(aim_point)
			var space := _camera.get_world_3d().direct_space_state
			var block_dist := INF
			# Pickup ray (layer 3).
			var to := from + dir * PICKUP_RANGE
			var query := PhysicsRayQueryParameters3D.create(from, to, PICKUP_COLLISION_MASK)
			query.collide_with_areas = false
			query.collide_with_bodies = true
			var hit := space.intersect_ray(query)
			if not hit.is_empty():
				var collider = hit.get("collider")
				if collider != null and collider.has_meta("pickup_id"):
					pid = str(collider.get_meta("pickup_id"))
					item_id = str(collider.get_meta("item_id"))
			# Block ray — mine/build target. Phase 193: walked through the voxel columns (`VoxelRay`), not the
			# terrain collision layer, which a walking body keeps only on its own 3×3 chunks.
			var bhit := _terrain_ray(from, dir, BUILD_RANGE)
			if not bhit.is_empty():
				_aimed_block_hit = true
				_aimed_block_pos = (bhit.get("position", Vector3.ZERO) as Vector3) - _origin.value
				_aimed_block_exact = WorldPos.from_scene(bhit.get("position", Vector3.ZERO), _scene_origin_chunk)
				_aimed_block_normal = bhit.get("normal", Vector3.UP)
				block_dist = from.distance_to(_aimed_block_pos + _origin.value)
			# Tree ray (layer 4) — chop target. Trees are not on the terrain
			# layer, so this is its own ray; a trunk is only accepted when it is
			# not behind the terrain the block ray already hit.
			var tto := from + dir * CHOP_RANGE
			var tquery := PhysicsRayQueryParameters3D.create(from, tto, TREE_COLLISION_MASK)
			tquery.collide_with_areas = false
			tquery.collide_with_bodies = true
			var thit := space.intersect_ray(tquery)
			if not thit.is_empty():
				var tpos: Vector3 = thit.get("position", Vector3.ZERO)
				var tcollider = thit.get("collider")
				if tcollider != null and tcollider.has_meta("tree_id") and from.distance_to(tpos) <= block_dist:
					tid = str(tcollider.get_meta("tree_id"))
					tspecies = str(tcollider.get_meta("species", ""))
			# Body under the pointer (harvest / carry target): not behind the terrain the block ray hit.
			if carcass_slice != null and not carrying:
				cid = CarcassHover.hovered(carcass_slice, get_position(), _origin.value, from, dir, block_dist)
	_aimed_pickup_id = pid
	_aimed_carcass_id = cid
	_aimed_item_id = item_id
	_aimed_tree_id = tid
	_aimed_tree_species = tspecies
	_update_aim_hud()

## Phase 193 — the first terrain face along `dir` from the scene position `from` within `range_m`, as
## `{ position (scene), normal, distance }`, or {}. Reads the voxel columns when a voxel slice is wired, else
## (a rig without one) the terrain collision layer.
func _terrain_ray(from: Vector3, dir: Vector3, range_m: float) -> Dictionary:
	if voxel_slice != null and voxel_slice.has_method("column_top_at_tile"):
		return VoxelRay.cast(from, dir, range_m, _origin.value,
			func(t: Vector2i) -> Array: return voxel_slice.get_runs_at_tile(t),
			func(t: Vector2i) -> float: return voxel_slice.column_top_at_tile(t))
	var query := PhysicsRayQueryParameters3D.create(from, from + dir * range_m, TERRAIN_COLLISION_MASK)
	query.collide_with_areas = false
	query.collide_with_bodies = true
	return _camera.get_world_3d().direct_space_state.intersect_ray(query)

## Phase 259 — the aimed terrain face as a work target.
func _block_aim() -> Dictionary:
	return { "kind": "block", "position": _aimed_block_pos, "normal": _aimed_block_normal, "exact": _aimed_block_exact }

## Gather input pressed on `t`: timed work when the bar exists, else (no HUD) the one-click request.
func _work_press(t: Dictionary) -> void:
	if _work_hold != null:
		_work_hold.press(t)
	elif t["kind"] == "tree":
		GameBus.tree_chop_requested.emit(t["tree_id"], "")
	else:
		GameBus.block_mine_requested.emit(t["position"], t["normal"], "", t["exact"])

func _update_aim_hud() -> void:
	if _aim_label == null:
		return
	if _looking or _aim_label.get_viewport() == null:
		_aim_label.visible = false
		return
	_aim_label.position = _aim_label.get_viewport().get_mouse_position() + Vector2(18.0, 22.0)
	var carcass_text := ""
	if _aimed_item_id == "" and _aimed_tree_id == "":
		carcass_text = _carcass_prompt()
	if _aimed_item_id != "":
		_aim_label.text = I18n.t("hud.pickup", [I18n.content("item", _aimed_item_id)])
		_aim_label.visible = true
	elif _aimed_tree_id != "":
		_aim_label.text = I18n.t("hud.chop", [_aimed_tree_species])
		_aim_label.visible = true
	elif carcass_text != "":
		_aim_label.text = carcass_text
		_aim_label.visible = true
	else:
		_aim_label.text = ""
		_aim_label.visible = false

func _refresh_build_hint() -> void:
	if _station_label != null:
		_station_label.text = _station_placer.hint()

## Phase 268 — the hotbar selected `item_id`: a station item arms the ghost, anything else disarms it.
func _on_station_selected(item_id: String) -> void:
	_station_placer.select(item_id)
	_update_station_ghost()

## Keep the ghost on the aimed spot while a station item is selected (hidden under a menu or the loading freeze).
func _update_station_ghost() -> void:
	var before := _station_placer.refusal
	_station_placer.update(station_slice, inventory_slice, _station_target(), local_player_id, world_input_allowed())
	if _station_placer.refusal != before:
		_refresh_build_hint()

## Where a station would go: on top of the aimed terrain block when the aimed
## face points up, else at the player's feet.
func _station_target() -> Vector3:
	if _aimed_block_hit and _aimed_block_normal.y > 0.5:
		return _aimed_block_pos + Vector3(0.0, 0.5, 0.0)
	var pos := get_position()
	pos.y -= 0.4   # feet (-0.9) plus the half-height lift the aimed branch uses
	return pos

## Ask to tame the nearest creature within TAME_RANGE (Phase 35). The request goes
## on the bus and TamingSlice decides: it owns the fabric rules, the offering
## consumed from the tamer's inventory, the granted flag and the companion
## binding. The search range here is only what the player can reach; the slice
## re-checks it against its own TAME_RANGE, which is the authority.
func _try_tame() -> void:
	if creature_slice == null or not creature_slice.has_method("nearest_creature"):
		return
	var iid := str(creature_slice.nearest_creature(get_world_pos(), TAME_RANGE))
	if iid == "":
		return
	GameBus.tame_requested.emit(iid)

## Phase 161 — the prompt for the body under the pointer (or the one being carried), through I18n; "" when none.
func _carcass_prompt() -> String:
	if carrying:
		return I18n.t("hud.carcass.carrying")
	return CarcassHover.prompt(carcass_slice, CarcassHover.live(carcass_slice, _aimed_carcass_id), inventory_slice)

## Phase 161 — ask the host to harvest or carry the body under the pointer (the one the prompt names), or put
## the carried one down. The host re-checks range, tool and capacity; this is only the affordance.
func _try_carcass(harvest: bool) -> void:
	if not _alive:
		return
	if not harvest and carrying:
		GameBus.carcass_drop_intent.emit("")
		return
	var cid := "" if carrying else CarcassHover.live(carcass_slice, _aimed_carcass_id)
	if cid != "":
		(GameBus.harvest_intent if harvest else GameBus.carry_intent).emit(cid, "")

func _on_place_material_changed(_material: String) -> void:
	_refresh_build_hint()

func _try_pickup_aimed() -> void:
	var pid := _aimed_pickup_id
	if pid == "":
		return
	GameBus.pickup_requested.emit(pid)
	_aimed_pickup_id = ""
	_aimed_item_id = ""
	_update_aim_hud()

# ---------------------------------------------------------------------------
# Pure helpers (headless-testable — no physics frame needed)
# ---------------------------------------------------------------------------

## Resolve a stair step-up as a pure motion plan, mirroring the Callable-injection
## shape `SkeletonRig.compute_foot_targets` uses for terrain sampling.
##
## `blocked(xform, motion)` answers "would this motion collide?" — production
## passes `PhysicsBody3D.test_move`, and the headless suite passes a fake, because
## the suite runs synchronously inside `GameRoot._ready()` with no physics frame
## to collide with (a `move_and_slide()` there is a silent no-op). The physics the
## body actually performs stays in `_move`.
##
## Returns the transform the body should occupy after climbing a rise no taller
## than `step_height` — RISEN by that step and ADVANCED by `horizontal` — or the
## SAME transform when there is nothing to climb or the rise cannot be cleared
## (a taller step is a wall, not a stair, and must not be climbed or jumped). Only
## a position is produced; no velocity is involved, which is what keeps the
## step-up a walk rather than a jump.
static func resolve_step_up(
	blocked: Callable,
	xform: Transform3D,
	horizontal: Vector3,
	step_height: float
) -> Transform3D:
	# Nothing in the way: not a step-up, leave the body where it is.
	if not blocked.call(xform, horizontal):
		return xform
	# Stage 1 — is there headroom to rise by one step?
	var rise := Vector3.UP * step_height
	if blocked.call(xform, rise):
		return xform
	var lifted := xform.translated(rise)
	# Stage 2 — from up there, is the horizontal move clear?
	if blocked.call(lifted, horizontal):
		return xform
	# Both casts clear: take the rise AND the advance. Settling back down onto the
	# new surface is the physics step's job (`floor_snap_length`).
	return lifted.translated(horizontal)
