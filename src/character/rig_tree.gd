extends RefCounted
## AnimationTree wiring for a real rig (ROADMAP Phase 45).
##
## `node_for_state` is the single, pure enum -> tree-node table; the suite
## asserts it covers every `Locomotion.State` so a new state cannot silently
## animate as idle. `build_tree` turns it into an AnimationNodeStateMachine
## whose IDLE/WALK/RUN share one BlendSpace1D driven by
## `Locomotion.get_blend_weight()`. Exercised in game only (no frames in the suite).

const Locomotion := preload("res://src/character/locomotion.gd")
const Diag := preload("res://src/core/diag.gd")
const GameDataReader := preload("res://src/core/game_data_reader.gd")
const EquipmentRules := preload("res://src/character/equipment_rules.gd")
const BodyLayer := preload("res://src/character/body_layer.gd")

## Tree node name per state. IDLE/WALK/RUN all live in the "Locomotion" blend
## space; the rest are single clips named after the state.
const NODE_LOCOMOTION := "Locomotion"
const BLEND_PARAM := "parameters/Locomotion/Space/blend_position"
const PLAYBACK_PARAM := "parameters/playback"
## The locomotion node is a blend tree: the idle/walk/run blend space, then a time scale.
const BLEND_NODE := "Space"
const SCALE_NODE := "Scale"
const SCALE_PARAM := "parameters/Locomotion/Scale/scale"
const RUN_SCALE_PARAM := "parameters/Locomotion/Space/run/Scale/scale"

## Clips that loop, and clips that play once and hold their last key. The runtime glTF import
## leaves every clip at LOOP_NONE, so `prepare_library` applies this table; a new clip must be
## listed in one of the two (the suite asserts the table covers every clip a rig ships).
const LOOPING_CLIPS := ["idle", "idle_combat", "walk", "run", "fall"]
const ONE_SHOT_CLIPS := ["jump", "land", "attack", "attack_unarmed", "attack_1h", "attack_unarmed_2", "attack_1h_2", "attack_1h_3", "attack_2h", "attack_2h_2", "attack_tool", "death", "hit",
	"stagger", "death_back", "death_forward", "death_side", "death_side_left", "death_side_right", "idle_look", "idle_stretch", "sit", "sit_ground", "lie_down", "wave", "point", "bow", "cheer", "shrug", "clap", "kneel",
	"chop", "mine", "dig", "build", "dissect", "bow_draw", "bow_release"]

## The swing a body plays by what its main hand holds; a rig missing one plays `attack`.
const ATTACK_DEFAULT := "attack"
const ATTACK_UNARMED := "attack_unarmed"
const ATTACK_ONE_HAND := "attack_1h"
const ATTACK_TOOL := "attack_tool"
## Phase 281 — one clip per kind of work (fabric `WorkClips`); played through the Attack node like a swing.
const WORK_CLIPS := ["chop", "mine", "dig", "build", "dissect"]

## OneShot nodes inside the locomotion blend tree: the flinch (additive) and the idle variant
## (replaces the pose; aborted once the body moves).
## Phase 405 — the standing pose: the relaxed idle blended with the ready one by `Locomotion.stance`. A rig without the
## clip keeps the plain idle.
const COMBAT_IDLE := "idle_combat"
const STANCE_NODE := "Stance"
const STANCE_PARAM := "parameters/Locomotion/Space/idle/Stance/blend_amount"
const HIT_NODE := "Hit"
const HIT_CLIP_NODE := "HitClip"
const IDLE_NODE := "IdleVariant"
const IDLE_CLIP_NODE := "IdleVariantClip"
## Phase 287 — a swing while moving plays on the upper body over the walk or run: a one-shot filtered to the
## bones from the spine up, so the feet keep moving.
const UPPER_NODE := "UpperAttack"
const UPPER_CLIP_NODE := "UpperAttackClip"
## Phase 406 — the point of the clip an upper-body swing starts at, for a swing handed over from the Attack state.
const UPPER_SEEK_NODE := "UpperAttackSeek"
const UPPER_SEEK_PARAM := "parameters/Locomotion/UpperAttackSeek/seek_request"
const UPPER_REQUEST_PARAM := "parameters/Locomotion/UpperAttack/request"
const UPPER_BONES := ["Spine", "Chest", "Neck", "Head", "Shoulder_L", "Shoulder_R", "Arm_L", "Arm_R",
	"Forearm_L", "Forearm_R", "Hand_L", "Hand_R"]
## Ground speed (m/s) above which a swing is played over the locomotion instead of in its own state.
const UPPER_ATTACK_MIN_SPEED := 0.3
const HIT_REQUEST_PARAM := "parameters/Locomotion/Hit/request"
const IDLE_REQUEST_PARAM := "parameters/Locomotion/IdleVariant/request"

## Stride length (metres of ground per cycle) and cycle length (seconds) of the walk and run
## clips. `clip_ground_speeds` is the speed the clips cover at time scale 1; the locomotion node
## plays at `ground_speed / clip speed` so feet do not slide. The cycles are as long on every rig, the strides are the
## rig's own: `stride_m` in the extras of its glTF clips, which `AssetOverlay` puts in metadata on the AnimationPlayer
## (`walk_stride_m`, `run_stride_m`). These two are for a rig that names none.
const WALK_STRIDE_M := 1.4
const RUN_STRIDE_M := 3.0
const WALK_CYCLE_S := 1.0
const RUN_CYCLE_S := 0.6
## Time scale bounds, so a stray speed never freezes or blurs the legs.
const MIN_TIME_SCALE := 0.25
const MAX_TIME_SCALE := 3.0

## Cross-fade seconds of a state machine transition.
const XFADE_LOCOMOTION := 0.12
const XFADE_ATTACK := 0.05
const XFADE_DEATH := 0.08
const XFADE_FROM_LAND := 0.1
## Phase 159 — the stand-up out of a gesture is a 0.3 s transition, not a pop.
const XFADE_STAND_UP := 0.3
## Phase 406 — seconds an upper-body swing takes to give the arms back to the stride.
const UPPER_FADE_OUT := 0.18
## Seconds the change of pose is spread over (`BodyLayer.cut`) on a way into each node; the rest take the layer's own.
const CUTS := { "Attack": 0.14, "Jump": 0.10, "Land": 0.09, "Death": 0.12, "Fall": 0.22, "Gesture": 0.25 }
## A tool lifted over the head, or put down from there, takes longer than a swing: work is not a reflex.
const WORK_CUT := 0.24


## The attack clip for a main-hand item (`""` for empty hands): unarmed, the work swing for a category whose
## Phase 287 chain is `tool` (axe, pick, shovel, hammer: `Equipment.categories[..].clipFamily`, Phase 296) or a
## one-handed swing. `items` is the item table (`GameData.ITEMS`).
static func attack_clip_for(item_key: String, items: Dictionary) -> String:
	if item_key == "":
		return ATTACK_UNARMED
	if EquipmentRules.clip_family(item_key, items) == "tool":
		return ATTACK_TOOL
	return ATTACK_ONE_HAND


static func node_for_state(state: int) -> String:
	match state:
		Locomotion.State.IDLE, Locomotion.State.WALK, Locomotion.State.RUN:
			return NODE_LOCOMOTION
		Locomotion.State.FALL: return "Fall"
		Locomotion.State.LAND: return "Land"
		Locomotion.State.ATTACK: return "Attack"
		Locomotion.State.DEATH: return "Death"
		Locomotion.State.GESTURE: return "Gesture"
		Locomotion.State.JUMP: return "Jump"
	return ""


## Clip names already reported missing, so a rig that lacks one warns once per name
## for the whole run instead of on every character built from it.
static var _warned_missing: Dictionary = {}


## The clip a tree node should play: `clip` when the player has it, else "idle" (when
## the player has that), else `clip` unchanged. A missing clip warns once.
static func _resolve_clip(player: AnimationPlayer, clip: String) -> String:
	if player.has_animation(clip):
		return clip
	if clip == "jump" and player.has_animation("fall"):
		return "fall"   # Phase 406: a rig from before the jump clip
	if not _warned_missing.has(clip):
		_warned_missing[clip] = true
		Diag.warn("[RigTree] rig has no '%s' clip; falling back to idle" % clip)
	return "idle" if player.has_animation("idle") else clip


## Set the loop mode of every clip in the player's libraries from the table above. The one place
## that does so, for the player rig and every creature model. Clips the table does not name are
## left as imported.
static func prepare_library(player: AnimationPlayer) -> void:
	for lib_name in player.get_animation_library_list():
		var lib := player.get_animation_library(lib_name)
		for clip_name in lib.get_animation_list():
			var anim := lib.get_animation(clip_name)
			if clip_name in LOOPING_CLIPS:
				anim.loop_mode = Animation.LOOP_LINEAR
			elif clip_name in ONE_SHOT_CLIPS:
				anim.loop_mode = Animation.LOOP_NONE


## Length in seconds of every attack clip of `player`, by name.
static func swing_lengths(player: AnimationPlayer) -> Dictionary:
	var out := {}
	for clip_name in player.get_animation_list():
		if str(clip_name).begins_with("attack") or str(clip_name) in WORK_CLIPS:
			out[str(clip_name)] = player.get_animation(clip_name).length
	return out


## Phase 159 — length in seconds of every clip of `player`, by name (a one-shot gesture lasts its clip).
static func clip_lengths(player: AnimationPlayer) -> Dictionary:
	var out := {}
	for clip_name in player.get_animation_list():
		out[str(clip_name)] = player.get_animation(clip_name).length
	return out


## Metres of ground per second of clip time for the walk and run clips of `player`'s rig.
static func clip_ground_speeds(player: AnimationPlayer) -> Vector2:
	var walk_m := float(player.get_meta("walk_stride_m", WALK_STRIDE_M))
	var run_m := float(player.get_meta("run_stride_m", RUN_STRIDE_M))
	return Vector2(walk_m / WALK_CYCLE_S, run_m / RUN_CYCLE_S)


## Time scale for the locomotion node: `speed` (m/s on the ground) over the ground speed the
## clip pair covers at scale 1 at blend position `blend` (walk clip at 0.5, run at 1.0).
## 1.0 while standing (the idle clip is not a stride).
static func time_scale(speed: float, blend: float, clip_speeds: Vector2) -> float:
	if speed < Locomotion.walk_speed():
		return 1.0
	# Half way from the walk to the run a foot covers the mean of the two strides, in the mean of the two cycles.
	var stride := lerpf(clip_speeds.x * WALK_CYCLE_S, clip_speeds.y * RUN_CYCLE_S, clampf((blend - 0.5) * 2.0, 0.0, 1.0))
	var covered := stride / cycle_seconds(blend, speed)
	return clampf(speed / covered, MIN_TIME_SCALE, MAX_TIME_SCALE)


## Seconds one stride takes at time scale 1 at blend position `blend`: the walk's up to the walk, then on to the run's. A
## standing body keeps its idle at its own tempo.
static func cycle_seconds(blend: float, speed: float) -> float:
	if speed < Locomotion.walk_speed():
		return 1.0
	return lerpf(WALK_CYCLE_S, RUN_CYCLE_S, clampf((blend - 0.5) * 2.0, 0.0, 1.0))


## Cross-fade seconds for the transition from tree node `from` to `to`.
static func xfade_for(from: String, to: String) -> float:
	if to == "Attack":
		return XFADE_ATTACK
	if to == "Death":
		return XFADE_DEATH
	if from == "Gesture":
		return XFADE_STAND_UP
	if from == "Land":
		return XFADE_FROM_LAND
	return XFADE_LOCOMOTION


## Build the tree. Clips are looked up by lowercase state name ("idle", "walk",
## "run", "fall", ...) in the player's library; one the rig lacks plays "idle" instead
## (and warns once) rather than leaving the engine to log "Animation not found" every
## frame. The caller sets `anim_player` once the tree is inside the scene.
static func build_tree(player: AnimationPlayer) -> AnimationTree:
	var tree := AnimationTree.new()
	var sm := AnimationNodeStateMachine.new()
	var space := AnimationNodeBlendSpace1D.new()
	for pair in [["idle", 0.0], ["walk", 0.5], ["run", 1.0]]:
		var clip := AnimationNodeAnimation.new()
		clip.animation = _resolve_clip(player, pair[0])
		var point: AnimationRootNode = clip
		if pair[0] == "idle" and player.has_animation(COMBAT_IDLE):
			point = _standing(clip)
		elif pair[0] == "run":
			point = _in_step(clip)
		space.add_blend_point(point, pair[1], -1, StringName(pair[0]))
	space.sync = true   # a clip at no weight keeps time, so the walk and the run stay on the same foot
	space.min_space = 0.0
	space.max_space = 1.0
	var loco_tree := AnimationNodeBlendTree.new()
	var scale_node := AnimationNodeTimeScale.new()
	loco_tree.add_node(BLEND_NODE, space)
	loco_tree.add_node(SCALE_NODE, scale_node)
	loco_tree.connect_node(SCALE_NODE, 0, BLEND_NODE)
	var tail := SCALE_NODE
	# The idle variant replaces the pose; the flinch adds to it, so it comes last. A rig without the
	# clip simply has no node (a flinch or a variant is skipped, not faked with another clip).
	for spec in [[IDLE_NODE, IDLE_CLIP_NODE, "idle_look", false], [HIT_NODE, HIT_CLIP_NODE, "hit", true],
			[UPPER_NODE, UPPER_CLIP_NODE, ATTACK_UNARMED if player.has_animation(ATTACK_UNARMED) else ATTACK_DEFAULT, false]]:
		if not player.has_animation(spec[2]):
			continue
		var shot := AnimationNodeOneShot.new()
		if spec[0] == UPPER_NODE:
			# #726: a rig whose bones match none of `UPPER_BONES` would get an empty filter, so the moving swing
			# would play nothing; without the node the swing falls back to the full-body Attack state.
			var paths := upper_body_paths(player)
			if paths.is_empty():
				continue
			shot.filter_enabled = true
			for path in paths:
				shot.set_filter_path(path, true)
		shot.fadein_time = 0.05
		shot.fadeout_time = 0.1
		if spec[3]:
			shot.mix_mode = AnimationNodeOneShot.MIX_MODE_ADD
		var shot_clip := AnimationNodeAnimation.new()
		shot_clip.animation = spec[2]
		loco_tree.add_node(spec[0], shot)
		loco_tree.add_node(spec[1], shot_clip)
		loco_tree.connect_node(spec[0], 0, tail)
		if spec[0] == UPPER_NODE:
			shot.fadein_time = 0.0   # the body layer's cut is the fade in
			shot.fadeout_time = UPPER_FADE_OUT
			loco_tree.add_node(UPPER_SEEK_NODE, AnimationNodeTimeSeek.new())
			loco_tree.connect_node(UPPER_SEEK_NODE, 0, spec[1])
			loco_tree.connect_node(spec[0], 1, UPPER_SEEK_NODE)
		else:
			loco_tree.connect_node(spec[0], 1, spec[1])
		tail = spec[0]
	loco_tree.connect_node("output", 0, tail)
	sm.add_node(NODE_LOCOMOTION, loco_tree)
	var added := {NODE_LOCOMOTION: true}
	for s in Locomotion.State.values():
		var n := node_for_state(s)
		if n == "" or added.has(n):
			continue
		var clip := AnimationNodeAnimation.new()
		# The Gesture node has no clip of its own: `set_gesture_clip` points it at the gesture played.
		clip.animation = _resolve_clip(player, "idle" if n == "Gesture" else n.to_lower())
		sm.add_node(n, clip)
		added[n] = true
	for a in added:
		for b in added:
			if a != b:
				var tr := AnimationNodeStateMachineTransition.new()
				tr.xfade_time = xfade_for(a, b)
				sm.add_transition(a, b, tr)
	# Auto-enter the locomotion space so the machine runs before the first travel().
	var entry := AnimationNodeStateMachineTransition.new()
	entry.advance_mode = AnimationNodeStateMachineTransition.ADVANCE_MODE_AUTO
	sm.add_transition("Start", NODE_LOCOMOTION, entry)
	tree.tree_root = sm
	tree.set_meta("clip_speeds", clip_ground_speeds(player))
	var clips := {}
	for clip_name in player.get_animation_list():
		clips[str(clip_name)] = true
	tree.set_meta("clips", clips)
	tree.set_meta("clip_lengths", clip_lengths(player))
	tree.set_meta("loco_tree", loco_tree)
	tree.set_meta("attack_node", sm.get_node("Attack"))
	tree.set_meta("death_node", sm.get_node("Death"))
	tree.set_meta("gesture_node", sm.get_node("Gesture"))
	return tree


## Phase 405 — the idle point of the locomotion space: `relaxed` and the ready idle through one blend.
static func _standing(relaxed: AnimationNodeAnimation) -> AnimationNodeBlendTree:
	var ready := AnimationNodeAnimation.new()
	ready.animation = COMBAT_IDLE
	var out := AnimationNodeBlendTree.new()
	out.add_node("Relaxed", relaxed)
	out.add_node("Ready", ready)
	out.add_node(STANCE_NODE, AnimationNodeBlend2.new())
	out.connect_node(STANCE_NODE, 0, "Relaxed")
	out.connect_node(STANCE_NODE, 1, "Ready")
	out.connect_node("output", 0, STANCE_NODE)
	return out


## Phase 406 — the run at the tempo of the walk's cycle, so one time scale drives both and a stride is a stride at any
## speed between them (`apply_motion` counts strides, not seconds of a clip).
static func _in_step(run: AnimationNodeAnimation) -> AnimationNodeBlendTree:
	var out := AnimationNodeBlendTree.new()
	out.add_node("Clip", run)
	out.add_node(SCALE_NODE, AnimationNodeTimeScale.new())
	out.connect_node(SCALE_NODE, 0, "Clip")
	out.connect_node("output", 0, SCALE_NODE)
	return out


## The animation track paths of the bones from the spine up (`UPPER_BONES`), read from the rig's clips.
static func upper_body_paths(player: AnimationPlayer) -> Array:
	var seen := {}
	for clip_name in player.get_animation_list():
		var anim := player.get_animation(clip_name)
		for t in anim.get_track_count():
			var path := str(anim.track_get_path(t))
			if path.contains(":") and path.get_slice(":", 1) in UPPER_BONES:
				seen[path] = true
	var out := []
	for path in seen:
		out.append(NodePath(path))
	return out


## Is this swing played over the locomotion (the body is moving and the rig has the upper-body node)?
static func swing_on_upper_body(tree: Object, loco) -> bool:
	var loco_tree: AnimationNodeBlendTree = tree.get_meta("loco_tree", null)
	return loco_tree != null and loco_tree.has_node(UPPER_NODE) and loco.get_state() == Locomotion.State.ATTACK \
		and loco.get_speed() > UPPER_ATTACK_MIN_SPEED

## Travel to `node` unless the tree is already heading there: `drive` runs per frame per avatar, and
## re-issuing the same travel hides real transition bugs. `playback` is the tree's state machine
## playback (anything with `travel(node)` in tests).
static func travel_once(tree: Object, playback: Object, node: String) -> bool:
	if playback == null or tree.get_meta("travel_node", "") == node:
		return false
	var left := str(tree.get_meta("travel_node", ""))
	tree.set_meta("travel_node", node)
	playback.travel(node)
	var handed_over := left == "Attack" and bool(tree.get_meta("swing_upper", false))
	if (left == "Attack" or node == "Attack") and not handed_over \
			and playback is AnimationNodeStateMachinePlayback and BodyLayer.of(tree) != null:
		# The layer's cut alone carries the pose into a swing and out of it. The tree's own cross-fade turns each bone from
		# its rest pose, and an arm more than half a turn from it would go the wrong way round.
		playback.start(node)
	_cut(tree, node, left)
	return true


## Phase 406 — the pose is about to change clips: let the body layer carry the drawn pose over.
static func _cut(tree: Object, node: String, left: String = "") -> void:
	var layer := BodyLayer.of(tree)
	if layer != null:
		var seconds := float(CUTS.get(node, BodyLayer.BodyMotion.CUT_SECONDS))
		var swing: AnimationNodeAnimation = tree.get_meta("attack_node", null)
		if (node == "Attack" or left == "Attack") and swing != null and str(swing.animation) in WORK_CLIPS:
			seconds = maxf(seconds, WORK_CUT) if node != "Death" else seconds
		layer.cut(seconds)


## Set the locomotion blend position and the stride-matched time scale for a ground `speed`.
static func apply_motion(tree: AnimationTree, speed: float, blend: float) -> void:
	tree.set(BLEND_PARAM, blend)
	var speeds: Vector2 = tree.get_meta("clip_speeds", Vector2(WALK_STRIDE_M / WALK_CYCLE_S, RUN_STRIDE_M / RUN_CYCLE_S))
	tree.set(SCALE_PARAM, time_scale(speed, blend, speeds) / cycle_seconds(blend, speed))
	tree.set(RUN_SCALE_PARAM, RUN_CYCLE_S / WALK_CYCLE_S)


## Point the Attack node at `clip` (a variant), falling back to `attack` when the rig lacks it (warns
## once per name, like every missing clip). Returns the clip it settled on.
static func set_attack_clip(tree: Object, clip: String) -> String:
	var clips: Dictionary = tree.get_meta("clips", {})
	var chosen := clip
	if not clips.has(chosen):
		if not _warned_missing.has(chosen):
			_warned_missing[chosen] = true
			Diag.warn("[RigTree] rig has no '%s' clip; falling back to attack" % chosen)
		chosen = ATTACK_DEFAULT
	var node: AnimationNodeAnimation = tree.get_meta("attack_node", null)
	if node != null and clips.has(chosen):
		node.animation = chosen
	tree.set_meta("attack_clip", chosen)
	return chosen


## Phase 157 — point the Death node at the variant `clip`, falling back to `death_side` for a rig with the one
## side clip (Phase 377), then to `death`.
## Returns the clip it settled on.
static func set_death_clip(tree: Object, clip: String) -> String:
	var clips: Dictionary = tree.get_meta("clips", {})
	var chosen := clip
	if not clips.has(chosen):
		chosen = "death_side" if clip.begins_with("death_side") and clips.has("death_side") else "death"
	var node: AnimationNodeAnimation = tree.get_meta("death_node", null)
	if node != null and clips.has(chosen):
		node.animation = chosen
	tree.set_meta("death_clip", chosen)
	return chosen


## Phase 159 — point the Gesture node at `clip`, falling back to `idle` when the rig lacks it. Returns the
## clip it settled on.
static func set_gesture_clip(tree: Object, clip: String) -> String:
	var clips: Dictionary = tree.get_meta("clips", {})
	var chosen := clip if clips.has(clip) else "idle"
	var node: AnimationNodeAnimation = tree.get_meta("gesture_node", null)
	if node != null and clips.has(chosen):
		node.animation = chosen
	tree.set_meta("gesture_clip", chosen)
	return chosen


## Fire a OneShot (`param` is its request parameter) after pointing its clip node at `clip`.
## `count_key` is the meta counter the suite reads; no frames elapse there, so it counts what was fired.
static func _fire_shot(tree: Object, node_name: String, clip_node: String, param: String, clip: String, count_key: String) -> bool:
	var loco_tree: AnimationNodeBlendTree = tree.get_meta("loco_tree", null)
	if loco_tree == null or not loco_tree.has_node(node_name):
		return false
	var clips: Dictionary = tree.get_meta("clips", {})
	if clips.has(clip):
		(loco_tree.get_node(clip_node) as AnimationNodeAnimation).animation = clip
	tree.set(param, AnimationNodeOneShot.ONE_SHOT_REQUEST_FIRE)
	if node_name != HIT_NODE:   # a flinch is added to the pose, it does not replace it
		_cut(tree, node_name)
	tree.set_meta(count_key, int(tree.get_meta(count_key, 0)) + 1)
	return true


static func fire_hit(tree: Object, clip: String = "hit") -> bool:
	if not tree.get_meta("clips", {}).has(clip):
		clip = "hit"
	return _fire_shot(tree, HIT_NODE, HIT_CLIP_NODE, HIT_REQUEST_PARAM, clip, "hit_shots")


static func fire_idle_variant(tree: Object, clip: String) -> bool:
	return _fire_shot(tree, IDLE_NODE, IDLE_CLIP_NODE, IDLE_REQUEST_PARAM, clip, "idle_shots")


## Cut an idle variant short (the body started moving).
static func abort_idle_variant(tree: Object) -> void:
	var loco_tree: AnimationNodeBlendTree = tree.get_meta("loco_tree", null)
	if loco_tree != null and loco_tree.has_node(IDLE_NODE):
		tree.set(IDLE_REQUEST_PARAM, AnimationNodeOneShot.ONE_SHOT_REQUEST_ABORT)


## Run the one-shots a locomotion object asked for since the last call: a new swing restarts the Attack
## clip (a second hit in the same state would otherwise leave it playing), a new hit fires the flinch, a
## new idle variant fires once and is cut when the body leaves idle.
static func drive_shots(tree: Object, playback: Object, loco) -> void:
	var swing: int = loco.swing_serial
	if swing != int(tree.get_meta("swing_serial", 0)):
		tree.set_meta("swing_serial", swing)
		# The choice is made once, when the swing starts: a body that speeds up or stops mid-swing keeps the
		# node it began on (re-deciding every frame cut a full-body swing short, or replayed a stale clip).
		var upper := swing_on_upper_body(tree, loco)
		tree.set_meta("swing_upper", upper)
		if upper:
			var clip: String = loco.attack_clip if tree.get_meta("clips", {}).has(loco.attack_clip) else ATTACK_DEFAULT
			_fire_shot(tree, UPPER_NODE, UPPER_CLIP_NODE, UPPER_REQUEST_PARAM, clip, "upper_shots")
		elif loco.get_state() == Locomotion.State.ATTACK:
			set_attack_clip(tree, loco.attack_clip)
			if playback != null and tree.get_meta("travel_node", "") == "Attack":
				playback.start("Attack")
				_cut(tree, "Attack")
				tree.set_meta("swing_restarts", int(tree.get_meta("swing_restarts", 0)) + 1)
	elif loco.get_state() == Locomotion.State.ATTACK and not bool(tree.get_meta("swing_upper", false)) and swing_on_upper_body(tree, loco):
		# Phase 406 — the body set off in the middle of a standing swing: the arms finish it from where it is, the legs run.
		tree.set_meta("swing_upper", true)
		var clip: String = str(tree.get_meta("attack_clip", ATTACK_DEFAULT))
		if _fire_shot(tree, UPPER_NODE, UPPER_CLIP_NODE, UPPER_REQUEST_PARAM, clip, "upper_shots"):
			tree.set(UPPER_SEEK_PARAM, loco.attack_elapsed)
			tree.set_meta("swing_handovers", int(tree.get_meta("swing_handovers", 0)) + 1)
	var gesture: int = loco.gesture_serial
	if gesture != int(tree.get_meta("gesture_serial", 0)):
		tree.set_meta("gesture_serial", gesture)
		if loco.get_state() == Locomotion.State.GESTURE:
			set_gesture_clip(tree, loco.gesture_clip)
			if playback != null and tree.get_meta("travel_node", "") == "Gesture":
				playback.start("Gesture")   # the same gesture twice restarts the clip
				_cut(tree, "Gesture")
				tree.set_meta("gesture_restarts", int(tree.get_meta("gesture_restarts", 0)) + 1)
	var hit: int = loco.hit_serial
	if hit != int(tree.get_meta("hit_serial", 0)):
		tree.set_meta("hit_serial", hit)
		fire_hit(tree, loco.hit_clip)
	var idle: int = loco.idle_serial
	if idle != int(tree.get_meta("idle_serial", 0)):
		tree.set_meta("idle_serial", idle)
		fire_idle_variant(tree, loco.idle_clip)
		tree.set_meta("idle_live", true)
	elif loco.get_state() != Locomotion.State.IDLE and tree.get_meta("idle_live", false):
		tree.set_meta("idle_live", false)   # abort once, not every frame the body moves
		abort_idle_variant(tree)


## Push a locomotion update into the tree: travel to the state's node (once per change), set the
## blend position and the time scale.
static func drive(tree: AnimationTree, loco) -> void:
	var playback: Object = tree.get(PLAYBACK_PARAM)
	drive_shots(tree, playback, loco)
	if loco.get_state() == Locomotion.State.DEATH and tree.get_meta("travel_node", "") != "Death":
		set_death_clip(tree, loco.death_clip)
	var on_upper: bool = loco.get_state() == Locomotion.State.ATTACK and bool(tree.get_meta("swing_upper", false))
	travel_once(tree, playback, NODE_LOCOMOTION if on_upper else node_for_state(loco.get_state()))
	apply_motion(tree, loco.gait_speed, loco.get_gait_weight())
	if loco.land_serial != int(tree.get_meta("land_serial", 0)):
		tree.set_meta("land_serial", loco.land_serial)
		var layer := BodyLayer.of(tree)
		if layer != null and loco.get_state() != Locomotion.State.LAND:   # the landing clip bends the knees itself
			layer.settle(loco.land_strength)
	if tree.get_meta("clips", {}).has(COMBAT_IDLE):
		tree.set(STANCE_PARAM, loco.stance)
