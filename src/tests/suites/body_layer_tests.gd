extends "res://src/tests/test_support.gd"
## Phase 406 — how a body moves between and on top of its clips: cuts, pushes, leans, landings, jumps, the gait, and what
## the authored clips promise the runtime.

const RigTree := preload("res://src/character/rig_tree.gd")
const BodyLayer := preload("res://src/character/body_layer.gd")
const BodyMotion := preload("res://src/character/body_motion.gd")
const Loco := preload("res://src/character/locomotion.gd")
const Visuals := preload("res://src/creature/creature_visuals.gd")
const RemoteTrack := preload("res://src/networking/remote_motion.gd")
const DT := 1.0 / 60.0

func register() -> void:
	_run_test("body layer: a spring comes to rest, and a slow frame does not blow it up", _test_spring)
	_run_test("body layer: a leg reaches its target with its bones as long as they were", _test_solve_leg)
	_run_test("body layer: a cut starts from the drawn pose and ends in the new one", _test_cut)
	_run_test("body layer: a push throws the head the way the blow travels, and it comes back", _test_push)
	_run_test("body layer: a landing lowers the hips and leaves the feet where they are", _test_settle)
	_run_test("body layer: a foot over lower ground reaches down to it", _test_plant)
	_run_test("body layer: a body leans into speeding up, not into running on, and ignores a snap turn", _test_lean)
	_run_test("body layer: a block step is drawn over several frames", _test_step_over)
	_run_test("jump: a leap is JUMP, then FALL, then LAND; a bump is none of them", _test_jump_states)
	_run_test("jump: a runner lands in stride, a hard landing stops it", _test_landing_in_stride)
	_run_test("jump: the avatar is where the body is, off the ground and on it", _test_avatar_leaves_the_ground)
	_run_test("jump: a rig without the clip falls back to fall", _test_jump_fallback)
	_run_test("jump: another player's standing jump is seen, a climb is not one", _test_remote_jump)
	_run_test("gait: the drawn speed eases to the body's, and the walk and the run keep one stride", _test_gait)
	_run_test("gait: a foot on the ground stays where it was put, on every kind of legs", _test_feet_stay)
	_run_test("gait: a rig's own strides are read from its clips, and bad ones are not", _test_strides_read)
	_run_test("swing: a body that sets off in mid-swing finishes it on the upper body, from where it was", _test_swing_handover)
	_run_test("clips: every blow starts and ends in the guard, every work clip where it began", _test_clip_ends)
	_run_test("clips: the feet of a felling cut stay planted", _test_planted_feet)
	_run_test("creature: between bites it stands, and its gait has no steps", _test_creature_gait)
	_run_test("creature: a host's snap turn is drawn coming round", _test_creature_turn)
	_run_test("combat: a landed blow throws the struck body away from the striker, a miss does not", _test_combat_push)
	_run_test("work: a strike gives the blow back to the body, a cut with a knife does not", _test_work_recoil)

## The player rig with its tree and layer, in the scene: { scene, player, skel, tree, layer }.
func _rig(key: String = "models/characters/bodies/chibi_body_m.glb.raw") -> Dictionary:
	var scene := AssetOverlay.load_rig_scene(key)
	add_child(scene)
	var player := scene.find_child("AnimationPlayer", true, false) as AnimationPlayer
	RigTree.prepare_library(player)
	var tree := RigTree.build_tree(player)
	tree.active = false
	scene.add_child(tree)
	var skel := scene.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	return { "scene": scene, "player": player, "skel": skel, "tree": tree, "layer": BodyLayer.attach(scene, tree) }

func _pose(r: Dictionary, clip: String, share: float) -> void:
	var player: AnimationPlayer = r["player"]
	(r["skel"] as Skeleton3D).reset_bone_poses()
	player.play(clip)
	player.seek(player.get_animation(clip).length * share, true)

func _turns(skel: Skeleton3D) -> Array:
	return range(skel.get_bone_count()).map(func(i: int) -> Quaternion: return skel.get_bone_pose_rotation(i))

func _worst(a: Array, b: Array) -> float:
	var worst := 0.0
	for i in a.size():
		worst = maxf(worst, rad_to_deg((a[i] as Quaternion).normalized().angle_to((b[i] as Quaternion).normalized())))
	return worst

func _at(skel: Skeleton3D, bone: String) -> Vector3:
	return skel.global_transform * skel.get_bone_global_pose(skel.find_bone(bone)).origin

func _test_spring() -> void:
	var s := BodyMotion.Spring.new(2.6, 0.42)
	assert_true(s.at_rest(), "a new spring rests")
	s.kick(Vector3(7, 0, 0))
	var top := 0.0
	for i in 240:
		top = maxf(top, s.step(DT).x)
	assert_true(top > 0.15 and top < 0.6, "a kick swings it (%.2f rad)" % top)
	assert_true(s.at_rest(), "and four seconds later it rests")
	s.kick(Vector3(7, 0, 0))
	for i in 20:
		assert_true(s.step(0.5).length() < 1.0, "half-second frames stay bounded")
	assert_eq(BodyMotion.fade(0.0, 0.2), 1.0, "a fade starts whole")
	assert_eq(BodyMotion.fade(0.2, 0.2), 0.0, "and ends gone")

func _test_solve_leg() -> void:
	var hip := Vector3(0, 1, 0)
	var knee := Vector3(0, 0.5, -0.05)
	var foot := Vector3(0, 0, 0)
	for target: Vector3 in [Vector3(0, 0.2, 0), Vector3(0.1, 0.1, -0.3), Vector3(0, 0.05, 0.2)]:
		var turns := BodyMotion.solve_leg(hip, knee, foot, target, Vector3.FORWARD)
		var new_knee: Vector3 = hip + (turns[0] as Quaternion) * (knee - hip)
		var new_foot: Vector3 = new_knee + (turns[1] as Quaternion) * ((turns[0] as Quaternion) * (foot - knee))
		assert_true(new_foot.distance_to(target) < 0.002, "the foot is on %s (%s)" % [target, new_foot])
	var far := BodyMotion.solve_leg(hip, knee, foot, Vector3(0, -9, 0), Vector3.FORWARD)
	assert_true((far[0] as Quaternion).is_finite() and (far[1] as Quaternion).is_finite(), "a target out of reach is reached for")

func _test_cut() -> void:
	var r := _rig()
	var skel: Skeleton3D = r["skel"]
	var layer: Node = r["layer"]
	_pose(r, "idle", 0.0)
	layer.apply(DT)
	var before := _turns(skel)
	layer.cut(0.15)
	_pose(r, "attack_1h", 0.5)
	var wanted := _turns(skel)
	assert_true(_worst(before, wanted) > 40.0, "the two poses are far apart (%.0f degrees)" % _worst(before, wanted))
	layer.apply(DT)
	assert_true(_worst(before, _turns(skel)) < 8.0, "the first frame after a cut is the pose before it (%.1f degrees off)" % _worst(before, _turns(skel)))
	var last := _turns(skel)
	for i in 12:
		_pose(r, "attack_1h", 0.5)
		layer.apply(DT)
		assert_true(_worst(last, _turns(skel)) < 40.0, "no frame jumps")
		last = _turns(skel)
	assert_true(_worst(wanted, last) < 0.5, "and the new pose is reached (%.2f degrees off)" % _worst(wanted, last))
	# A respawn: nothing of the pose an unfinished cut was fading from may show on the next one.
	layer.cut(0.15)
	_pose(r, "idle", 0.0)
	layer.apply(DT)
	layer.still()
	layer.cut(0.15)
	_pose(r, "idle", 0.0)
	var fresh := _turns(skel)
	layer.apply(DT)
	assert_true(_worst(fresh, _turns(skel)) < 0.5, "a body that started again shows no old pose (%.1f degrees off)" % _worst(fresh, _turns(skel)))
	r["scene"].free()

func _test_push() -> void:
	var r := _rig()
	var skel: Skeleton3D = r["skel"]
	var layer: Node = r["layer"]
	_pose(r, "idle_combat", 0.0)
	var rest := _at(skel, "Head")
	for dir: Vector3 in [Vector3(0, 0, 1), Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 0, -1)]:
		layer.push(dir, 1.0)
		var most := 0.0
		for i in 12:
			_pose(r, "idle_combat", 0.0)
			layer.apply(DT)
			most = maxf(most, (_at(skel, "Head") - rest).dot(dir))
		assert_true(most > 0.03, "a blow along %s carries the head %.3f m along it" % [dir, most])
		for i in 240:
			_pose(r, "idle_combat", 0.0)
			layer.apply(DT)
		assert_true(_at(skel, "Head").distance_to(rest) < 0.002, "and it comes back")
	var taken: int = layer.pushes
	layer.push(Vector3.UP, 1.0)
	layer.push(Vector3.ZERO, 1.0)
	assert_eq(layer.pushes, taken, "a blow with no direction pushes nobody")
	r["scene"].free()

func _test_settle() -> void:
	var r := _rig()
	var skel: Skeleton3D = r["skel"]
	var layer: Node = r["layer"]
	_pose(r, "idle", 0.0)
	var hips := _at(skel, "Hips").y
	var feet := [_at(skel, "Foot_L"), _at(skel, "Foot_R")]
	layer.settle(1.0)
	var lowest := hips
	var drift := 0.0
	for i in 30:
		_pose(r, "idle", 0.0)
		layer.apply(DT)
		lowest = minf(lowest, _at(skel, "Hips").y)
	for i in 240:
		_pose(r, "idle", 0.0)
		layer.apply(DT)
	assert_true(hips - lowest > 0.03, "the hips go down (%.3f m)" % (hips - lowest))
	assert_true(absf(_at(skel, "Hips").y - hips) < 0.002, "and come up again")
	# The feet, without the forward tilt of the whole body a landing also has: the dip alone.
	layer.still()
	layer._hips.value = Vector3.DOWN * 0.08
	_pose(r, "idle", 0.0)
	layer.apply(0.0001)
	drift = maxf(_at(skel, "Foot_L").distance_to(feet[0]), _at(skel, "Foot_R").distance_to(feet[1]))
	assert_true(drift < 0.005, "with the hips 8 cm down the feet have not moved (%.4f m)" % drift)
	r["scene"].free()

func _test_plant() -> void:
	var r := _rig()
	var skel: Skeleton3D = r["skel"]
	var layer: Node = r["layer"]
	_pose(r, "idle", 0.0)
	var left := _at(skel, "Foot_L").y
	var right := _at(skel, "Foot_R").y
	layer.plant(0.0, -0.10)
	for i in 90:
		_pose(r, "idle", 0.0)
		layer.apply(DT)
	assert_true(absf(_at(skel, "Foot_L").y - left) < 0.01, "the foot on the higher ground stays (%.3f)" % (_at(skel, "Foot_L").y - left))
	assert_true(absf(_at(skel, "Foot_R").y - (right - 0.10)) < 0.015, "the other goes 10 cm down (%.3f)" % (_at(skel, "Foot_R").y - right))
	r["scene"].free()

func _test_lean() -> void:
	var r := _rig()
	var layer: Node = r["layer"]
	var ahead := Vector3(0, 0, -1)
	layer.track(Vector3.ZERO, 0.0, DT)
	var speed := 0.0
	for i in 10:
		speed += 0.45
		layer.track(ahead * speed, 0.0, DT)
	assert_true(BodyMotion.turn(layer._lean.target) * Vector3.UP != Vector3.UP and (BodyMotion.turn(layer._lean.target) * Vector3.UP).dot(ahead) > 0.05, "setting off leans forwards")
	for i in 90:
		layer.track(ahead * speed, 0.0, DT)
	assert_true(layer._lean.target.length() < 0.005, "running on is upright again")
	layer.track(ahead * speed, 0.05, DT)
	assert_true(layer._look.target.y > 0.05, "the head looks into a turn")
	layer.track(ahead * speed, 2.6, DT)
	assert_eq(layer._look.target.y, 0.0, "a body turned at once is not turning")
	assert_true(BodyMotion.lean_for(Vector3(900, 0, 0)).length() <= BodyMotion.MAX_LEAN + 0.001, "a lean has a limit")
	r["scene"].free()

func _test_step_over() -> void:
	var r := _rig()
	var skel: Skeleton3D = r["skel"]
	var layer: Node = r["layer"]
	_pose(r, "idle", 0.0)
	layer.apply(DT)
	var head := _at(skel, "Head").y
	layer.step_over(0.5)
	_pose(r, "idle", 0.0)
	layer.apply(DT)
	assert_true(_at(skel, "Head").y < head - 0.4, "the frame of the step the body is still drawn below (%.2f)" % (_at(skel, "Head").y - head))
	for i in 15:
		_pose(r, "idle", 0.0)
		layer.apply(DT)
	assert_true(absf(_at(skel, "Head").y - head) < 0.002, "and a quarter of a second later on it")
	layer.step_over(40.0)
	assert_eq(layer._step, 0.0, "a teleport is not a step")
	r["scene"].free()

## A leap from standing (or `speed`) at `vy` m/s: the states it goes through and the machine after it landed.
func _leap(speed: float, vy: float) -> Dictionary:
	var loco := Loco.new()
	loco.update(speed, true, 0.0, DT)
	var seen: Array = []
	var y := 0.0
	while true:
		vy -= 9.8 * DT
		y += vy * DT
		loco.update(speed, y <= 0.0, 0.0 if y <= 0.0 else vy, DT)
		if seen.is_empty() or seen[-1] != loco.get_state():
			seen.append(loco.get_state())
		if y <= 0.0:
			return { "seen": seen, "loco": loco }
	return {}

func _test_jump_states() -> void:
	var S := Loco.State
	assert_eq(_leap(0.0, 5.0)["seen"], [S.JUMP, S.FALL, S.LAND], "a standing jump")
	assert_eq(_leap(0.0, 1.5)["seen"], [S.IDLE], "a bump")
	assert_eq(RigTree.node_for_state(S.JUMP), "Jump", "the jump has a node")
	var dead := Loco.new()
	dead.update(0.0, true, 0.0, DT)
	dead.trigger_death()
	dead.update(0.0, false, 5.0, DT)
	assert_eq(dead.get_state(), S.DEATH, "the dead do not jump")

func _test_landing_in_stride() -> void:
	var S := Loco.State
	var run := _leap(4.5, 5.0)
	assert_eq(run["seen"], [S.JUMP, S.FALL, S.RUN], "a running jump lands running")
	assert_eq(run["loco"].land_serial, 1, "and its landing is told")
	assert_true(run["loco"].land_strength > 0.4 and run["loco"].land_strength < 1.0, "by how hard it was (%.2f)" % run["loco"].land_strength)
	assert_eq(_leap(4.5, 9.0)["seen"][-1], S.LAND, "from high up the legs give")

func _test_avatar_leaves_the_ground() -> void:
	var ch := CharacterSlice.new()
	add_child(ch)
	var iid := ch.create_character_from_recipe({"skeleton": "HumanoidSkeleton"}, Vector3.ZERO)
	ch.attach_rig(iid, "models/player_rig.glb.raw")
	var root: Node3D = ch._instances[iid]["root"]
	var flat := func(_xz: Vector2) -> float: return 1.0
	ch.sync_player_avatar(iid, Vector3(0, 1.0, 0), Vector3.ZERO, 0.0, true, DT, flat)
	assert_true(absf(root.position.y - 1.0) < 0.001, "it stands on the ground")
	ch.sync_player_avatar(iid, Vector3(0, 2.2, 0), Vector3.ZERO, 3.0, false, DT, flat)
	assert_true(absf(root.position.y - 2.2) < 0.001, "in a jump it is as high as the body (%.2f)" % root.position.y)
	ch.sync_player_avatar(iid, Vector3(0, 0.6, 0), Vector3.ZERO, -3.0, false, DT, flat)
	assert_true(absf(root.position.y - 1.0) < 0.001, "and never under the ground")
	ch.free()

func _test_jump_fallback() -> void:
	var player := AnimationPlayer.new()
	var lib := AnimationLibrary.new()
	for clip in ["idle", "fall"]:
		lib.add_animation(clip, Animation.new())
	player.add_animation_library("", lib)
	assert_eq(RigTree._resolve_clip(player, "jump"), "fall", "a rig from before the jump clip")
	player.free()

func _test_remote_jump() -> void:
	var seen := func(speed: float, height: Callable, seconds: float) -> Array:
		var track := RemoteTrack.new()
		var out: Array = []
		var next := 0.0
		var t := 0.0
		while t < seconds + 0.6:
			if t >= next and t <= seconds:
				track.push(t * 1000.0, Vector3(speed * t, height.call(t), 0.0))
				next += 0.1
			track.step(t * 1000.0, DT)
			if out.is_empty() or out[-1] != track.airborne:
				out.append(track.airborne)
			t += DT
		return out
	var hop := func(t: float) -> float: return maxf(0.0, 5.0 * (t - 0.5) - 4.9 * (t - 0.5) * (t - 0.5)) if t > 0.5 else 0.0
	assert_eq(seen.call(0.0, hop, 2.2), [false, true, false], "in the air once, and down")
	assert_eq(seen.call(4.0, func(t: float) -> float: return t * 4.0, 1.5), [false], "running up a slope of 45 degrees is not a jump")
	assert_eq(seen.call(4.5, hop, 2.2), [false, true, false], "a running jump is one too")
	var late := func(t: float) -> float: return hop.call(t - 0.05)
	assert_eq(seen.call(4.5, late, 2.2), [false, true, false], "whenever between two sends it began")
	var step := func(t: float) -> float: return 0.3 if t > 0.55 else 0.0
	assert_eq(seen.call(1.6, step, 1.5), [false], "a slow body stepping up a block is not a jump")

func _test_gait() -> void:
	var loco := Loco.new()
	loco.update(0.0, true, 0.0, DT)
	loco.update(4.5, true, 0.0, DT)
	assert_eq(loco.get_blend_weight(), 1.0, "the body is at full speed at once")
	assert_true(loco.get_gait_weight() < 0.4, "the legs are not (%.2f)" % loco.get_gait_weight())
	for i in 60:
		loco.update(4.5, true, 0.0, DT)
	assert_eq(loco.gait_speed, 4.5, "a second later they are")
	var r := _rig()
	var tree: AnimationTree = r["tree"]
	var loco_tree: AnimationNodeBlendTree = tree.get_meta("loco_tree")
	assert_true((loco_tree.get_node(RigTree.BLEND_NODE) as AnimationNodeBlendSpace1D).sync, "a clip at no weight keeps time")
	var own := RigTree.clip_ground_speeds(r["player"])
	for case in [[1.0, 0.5, own.x * RigTree.WALK_CYCLE_S], [4.5, 1.0, own.y * RigTree.RUN_CYCLE_S]]:
		RigTree.apply_motion(tree, case[0], case[1])
		var strides := float(tree.get(RigTree.SCALE_PARAM)) / RigTree.WALK_CYCLE_S
		assert_true(absf(strides * float(case[2]) - float(case[0])) < 0.01, "at %.1f m/s, %.2f strides a second cover it" % [case[0], strides])
	assert_true(absf(float(tree.get(RigTree.RUN_SCALE_PARAM)) - RigTree.RUN_CYCLE_S / RigTree.WALK_CYCLE_S) < 0.001, "the run's cycle is stretched to the walk's")
	r["scene"].free()

## How far the feet of `r` slide at `speed`: the share of the ground passing under each foot that the point of it touching the
## ground does not follow, over one stride at a steady speed, as the tree plays it.
func _slide(r: Dictionary, speed: float, blend: float) -> float:
	var tree: AnimationTree = r["tree"]
	var skel: Skeleton3D = r["skel"]
	tree.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	tree.anim_player = tree.get_path_to(r["player"])
	tree.active = true
	RigTree.apply_motion(tree, speed, blend)
	tree.advance(0.0)
	for i in 20:
		tree.advance(0.05)
	var feet := {}   # bone -> its lowest vertices, in the bone's space
	for mi in (r["scene"] as Node).find_children("*", "MeshInstance3D", true, false):
		var skin: Skin = mi.skin
		var arrays: Array = mi.mesh.surface_get_arrays(0) if skin != null else []
		if arrays.is_empty():
			continue
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var wide: int = arrays[Mesh.ARRAY_BONES].size() / points.size()
		for i in points.size():
			var top := 0
			for k in wide:
				if arrays[Mesh.ARRAY_WEIGHTS][i * wide + k] > arrays[Mesh.ARRAY_WEIGHTS][i * wide + top]:
					top = k
			var bind: int = arrays[Mesh.ARRAY_BONES][i * wide + top]
			var bone := skin.get_bind_bone(bind) if skin.get_bind_bone(bind) >= 0 else skel.find_bone(skin.get_bind_name(bind))
			var named := skel.get_bone_name(bone)
			if points[i].y < 0.06 and (named.begins_with("Foot_") or named.begins_with("Leg_")):
				(feet.get_or_add(bone, []) as Array).append(skin.get_bind_pose(bind) * points[i])
	assert_true(feet.size() >= 2, "the rig has feet")
	var step := 1.0 / 240.0
	var slid := 0.0
	var passed := 0.0
	var last := {}
	for i in int(ceilf(1.0 / (float(tree.get(RigTree.SCALE_PARAM)) * step))):
		for bone in feet:
			var at := skel.global_transform * skel.get_bone_global_pose(bone)
			if last.has(bone):
				slid += absf((at * (last[bone][0] as Vector3)).z - float(last[bone][1]) - speed * step)
				passed += speed * step
				last.erase(bone)
			var low := Vector3(0.0, INF, 0.0)
			var touching := Vector3.ZERO
			for p in feet[bone]:
				if (at * (p as Vector3)).y < low.y:
					low = at * (p as Vector3)
					touching = p
			if low.y <= 0.005:
				last[bone] = [touching, low.z]
		tree.advance(step)
	return slid / maxf(passed, 0.001)

func _test_feet_stay() -> void:
	# Box legs of the placeholder creatures turn over their corners, which costs them some.
	for case in [["models/characters/bodies/chibi_body_m.glb.raw", 1.6, 0.5, 0.15], ["models/characters/bodies/chibi_body_f.glb.raw", 4.5, 1.0, 0.15],
			["models/player_rig.glb.raw", 4.5, 1.0, 0.15], ["models/creatures/GraywolfPack.glb.raw", 1.2, Visuals.gait_blend(1.2), 0.3],
			["models/creatures/GraywolfPack.glb.raw", 4.5, 1.0, 0.3], ["models/creatures/RidgeHawk.glb.raw", 3.5, 1.0, 0.3]]:
		var r := _rig(case[0])
		var slide := _slide(r, case[1], case[2])
		assert_true(slide < float(case[3]), "%s at %.1f m/s: a planted foot slides over %d%% of the ground" % [str(case[0]).get_file(), case[1], roundi(slide * 100.0)])
		var cadence := float((r["tree"] as AnimationTree).get(RigTree.SCALE_PARAM)) / RigTree.WALK_CYCLE_S
		assert_true(cadence <= 3.2, "and its legs do not blur (%.1f strides a second)" % cadence)
		r["scene"].free()

func _test_strides_read() -> void:
	var note := func(clips: Variant) -> Vector2:
		var root := Node3D.new()
		var player := AnimationPlayer.new()
		player.name = "AnimationPlayer"
		root.add_child(player)
		AssetOverlay._note_strides(root, { "animations": clips } if clips != null else {})
		var speeds := RigTree.clip_ground_speeds(player)
		root.free()
		return speeds
	var plain := Vector2(RigTree.WALK_STRIDE_M / RigTree.WALK_CYCLE_S, RigTree.RUN_STRIDE_M / RigTree.RUN_CYCLE_S)
	assert_eq(note.call([{ "name": "walk", "extras": { "stride_m": 0.5 } }, { "name": "run", "extras": { "stride_m": 1.5 } }]), Vector2(0.5, 1.5 / RigTree.RUN_CYCLE_S), "both strides are the rig's")
	for bad in [null, "x", [], ["x"], [{ "name": "walk" }], [{ "name": "walk", "extras": 3 }], [{ "name": "walk", "extras": { "stride_m": "1" } }],
			[{ "name": "walk", "extras": { "stride_m": 0.0 } }], [{ "name": "run", "extras": { "stride_m": -1.0 } }], [{ "name": "walk", "extras": { "stride_m": INF } }], [{ "name": "hit", "extras": { "stride_m": 2.0 } }]]:
		assert_eq(note.call(bad), plain, "the stride of a rig that names none: %s" % [bad])
	# Half way from the walk to the run both clips are in step and the foot covers the mean of the two strides.
	var strides := RigTree.time_scale(2.0, 0.75, Vector2(0.6, 1.5 / RigTree.RUN_CYCLE_S)) / RigTree.cycle_seconds(0.75, 2.0)
	assert_true(absf(strides * (0.6 + 1.5) * 0.5 - 2.0) < 0.001, "%.2f strides a second cover 2 m" % strides)

class _Playback:
	var travels: Array = []
	func travel(node: String) -> void: travels.append(node)
	func start(_node: String) -> void: pass

func _test_swing_handover() -> void:
	var r := _rig()
	var tree: AnimationTree = r["tree"]
	var loco := Loco.new()
	loco.update(0.0, true, 0.0, DT)
	loco.trigger_attack("attack_1h", 0.5)
	RigTree.drive_shots(tree, _Playback.new(), loco)
	assert_false(bool(tree.get_meta("swing_upper", false)), "standing, the whole body swings")
	for i in 6:
		loco.update(4.5, true, 0.0, DT)
		RigTree.drive_shots(tree, _Playback.new(), loco)
	assert_true(bool(tree.get_meta("swing_upper", false)), "setting off hands it to the upper body")
	assert_eq(int(tree.get_meta("swing_handovers", 0)), 1, "once")
	assert_true(absf(float(tree.get(RigTree.UPPER_SEEK_PARAM)) - DT) < 0.02, "from where it was (%.3f s)" % float(tree.get(RigTree.UPPER_SEEK_PARAM)))
	r["scene"].free()

func _test_clip_ends() -> void:
	var r := _rig()
	var skel: Skeleton3D = r["skel"]
	_pose(r, Loco.new().hit_clip, 0.0)
	_pose(r, RigTree.COMBAT_IDLE, 0.0)
	var guard := _turns(skel)
	for clip in ["attack", "attack_unarmed", "attack_unarmed_2", "attack_1h", "attack_1h_2", "attack_1h_3", "attack_2h", "attack_2h_2", "attack_tool"]:
		for share in [0.0, 1.0]:
			_pose(r, clip, share)
			assert_true(_worst(guard, _turns(skel)) < 12.0, "%s at %.0f is in the guard (%.1f degrees off)" % [clip, share, _worst(guard, _turns(skel))])
	for clip in RigTree.WORK_CLIPS:
		_pose(r, clip, 0.0)
		var first := _turns(skel)
		_pose(r, clip, 1.0)
		assert_true(_worst(first, _turns(skel)) < 1.0, "%s ends where it begins (%.1f degrees off)" % [clip, _worst(first, _turns(skel))])
	r["scene"].free()

func _test_planted_feet() -> void:
	var r := _rig()
	var skel: Skeleton3D = r["skel"]
	_pose(r, "chop", 0.0)
	var feet := [_at(skel, "Foot_L"), _at(skel, "Foot_R")]
	for k in 21:
		_pose(r, "chop", k / 20.0)
		for i in 2:
			var off := _at(skel, ["Foot_L", "Foot_R"][i]).distance_to(feet[i])
			assert_true(off < 0.02, "foot %d is where it was at %d%% (%.3f m)" % [i, k * 5, off])
	r["scene"].free()

func _creature() -> Dictionary:
	var c := CreatureSlice.new()
	add_child(c)
	c.apply_creature_state("w0", "GraywolfPack", "aggressive", Vector3.ZERO, 10.0)
	c.visuals().attach("w0", c._instances["w0"])
	return { "c": c, "v": c.visuals() }

func _test_creature_gait() -> void:
	var f := _creature()
	f["v"]._update_model("w0", f["c"]._instances["w0"], DT)
	assert_eq(int(f["v"].models["w0"]["loco"]), Loco.State.IDLE, "an aggressor at rest stands ready, it is not frozen in a bite")
	f["v"].trigger_attack("w0")
	f["v"]._update_model("w0", f["c"]._instances["w0"], DT)
	assert_eq(int(f["v"].models["w0"]["loco"]), Loco.State.ATTACK, "and bites when it bites")
	var last := 0.0
	for i in 101:
		var w := Visuals.gait_blend(Loco.run_speed() * i / 100.0)
		assert_true(w >= last and w - last < 0.08, "no step at %d%% of the run (%.2f to %.2f)" % [i, last, w])
		last = w
	assert_eq(Visuals.gait_blend(0.0), 0.0, "standing")
	assert_eq(last, 1.0, "running")
	f["c"].free()

func _test_creature_turn() -> void:
	var f := _creature()
	var c: Node = f["c"]
	c.apply_creature_state("w0", "GraywolfPack", "fleeing", Vector3(0, 0, -0.1), 10.0)
	f["v"]._update_model("w0", c._instances["w0"], DT)
	for i in 5:
		c.apply_creature_state("w0", "GraywolfPack", "fleeing", Vector3(0.1 * (i + 1), 0, -0.1), 10.0)
		f["v"]._update_model("w0", c._instances["w0"], DT)
	var layer: Node = BodyLayer.of(f["v"].models["w0"]["tree"])
	assert_true(absf(float(f["v"].models["w0"]["yaw"]) + PI / 2.0) < 0.01, "the record faces where it runs")
	assert_true(absf(layer._spin) > 1.0, "the drawn body is still on its way (%.2f rad)" % layer._spin)
	f["c"].free()

func _test_combat_push() -> void:
	var gr: Node = (load("res://src/core/game_root.gd") as GDScript).new()
	var ch := CharacterSlice.new()
	add_child(ch)
	gr._character = ch
	gr._registry = PlayerRegistry.new()
	var iid := ch.create_character_from_recipe({"skeleton": "HumanoidSkeleton"}, Vector3(0, 0, 2))
	ch.attach_rig(iid, "models/player_rig.glb.raw")
	ch.set_player_character(iid)
	var f := _creature()
	gr._creature = f["c"]
	var cw: RefCounted = gr._combat_wiring
	cw.wire(gr)
	var wolf: Node = BodyLayer.of(f["v"].models["w0"]["tree"])
	var man: Node = BodyLayer.of(ch._instances[iid]["anim_tree"])
	cw._animate_hit("p:1", "c:w0", "miss")
	assert_eq(wolf.pushes, 0, "a miss moves nobody")
	cw._animate_hit("p:1", "c:w0", "hit")
	assert_eq(wolf.pushes, 1, "a landed blow does")
	assert_true((BodyMotion.turn(wolf._trunk.speed.normalized() * 0.3) * Vector3.UP).z < -0.05, "away from the one who struck")
	cw._animate_hit("c:w0", "p:1", "hit")
	assert_eq(man.pushes, 1, "and the player by the wolf")
	assert_true((BodyMotion.turn(man._trunk.speed.normalized() * 0.3) * Vector3.UP).z > 0.05, "the other way")
	assert_true(cw._drawn_position("c:nobody") == null and cw._drawn_position("p:99") == null, "a body that is not here has no place")
	assert_false(cw._push_struck("p:99", "c:w0", "hit"), "so it throws nobody")
	var other := ch.create_character_from_recipe({"skeleton": "HumanoidSkeleton"}, Vector3(0, 0, 3))
	ch.attach_rig(other, "models/player_rig.glb.raw")
	ch._peer_characters[7] = other
	var tree: AnimationTree = ch._instances[other]["anim_tree"]
	var mode := tree.callback_mode_process
	cw._hit_feel("p:7")
	assert_eq(tree.callback_mode_process, AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL, "a struck player stops with the striker")
	tree.callback_mode_process = mode
	cw.unwire()
	gr._registry.free()
	gr.free()
	ch.free()
	f["c"].free()

func _test_work_recoil() -> void:
	var gr: Node = (load("res://src/core/game_root.gd") as GDScript).new()
	var ch := CharacterSlice.new()
	add_child(ch)
	gr._character = ch
	var iid := ch.create_character_from_recipe({"skeleton": "HumanoidSkeleton"}, Vector3.ZERO)
	ch.attach_rig(iid, "models/player_rig.glb.raw")
	ch.set_player_character(iid)
	var wiring: RefCounted = (load("res://src/character/work_anim_wiring.gd") as GDScript).new()
	wiring.root = gr
	var layer: Node = BodyLayer.of(ch._instances[iid]["anim_tree"])
	wiring._strike_feel(2, { "kind": "dissect", "iid": iid })
	assert_eq(layer.pushes, 0, "a knife meets nothing")
	wiring._strike_feel(2, { "kind": "mine", "iid": iid })
	assert_eq(layer.pushes, 1, "a pick meets rock")
	wiring._strike_feel(2, { "kind": "mine", "iid": "nobody" })
	gr.free()
	ch.free()
