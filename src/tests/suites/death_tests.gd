extends "res://src/tests/test_support.gd"
## Phase 157 — the death push, the clip variants and a body that lies on the ground.

const DeathPush := preload("res://src/battle/death_push.gd")
const RigTree := preload("res://src/character/rig_tree.gd")
const GameRoot := preload("res://src/core/game_root.gd")
const CreatureVisuals := preload("res://src/creature/creature_visuals.gd")


func register() -> void:
	_run_test("death: a killing blow throws the body away from the killer, short of a wall", _test_push_direction_and_wall)
	_run_test("death: the battle slice decides the landing and the creature takes it", _test_battle_landing_is_host_value)
	_run_test("death: no client-reported landing exists to trust", _test_landing_is_host_only)
	_run_test("death: a body lands on the ground below it, a bigger attacker throws further, no instance no push", _test_landing_ground_size_unresolved)
	_run_test("death: the clip follows the hit direction", _test_variant_by_direction)
	_run_test("death: a four-legged or long body only rolls onto a side, away from the blow (Phase 377)", _test_side_kinds)
	_run_test("death: the side clips end lying flat, on the named side (Phase 377)", _test_side_clips_lie_flat)
	_run_test("death: a rig without the side clips falls back, and a fresh carcass lies on its side (Phase 377)", _test_side_fallbacks)
	_run_test("death: every rig has the variants and ends lying on the ground", _test_rigs_end_grounded)
	_run_test("death: a creature model falls to its landing and plays the variant", _test_visuals_fall_and_variant)
	_run_test("death: the host settles the side and the heading, and every screen draws them (#1026)", _test_host_settles_the_pose)
	_run_test("death: the corpse lifetime is the fabric's corpseSeconds, else the constant", _test_corpse_lifetime)


func _flat_ground(_p: Vector3) -> bool:
	return true


func _test_push_direction_and_wall() -> void:
	var pos := Vector3(10.0, 2.0, 5.0)
	# A killer to the west, so the body lands east.
	for dmg in [1.0, 10.0, 100.0]:
		var spot := DeathPush.landing(pos, Vector3(5.0, 2.0, 5.0), dmg, 50.0, 1.0, Callable(self, "_flat_ground"))
		var d := spot.x - pos.x
		assert_true(d >= 0.5 and d <= 1.5, "damage %s lands %.2f m east (needs 0.5..1.5)" % [dmg, d])
		assert_true(absf(spot.z - pos.z) <= 0.001, "the push stays on the killer's line")
	assert_true(DeathPush.distance(50.0, 50.0, 2.0) <= DeathPush.MAX_PUSH_M, "a big attacker never throws past the cap")
	assert_true(DeathPush.distance(0.0, 50.0, 0.5) >= DeathPush.MIN_PUSH_M, "a tiny hit still moves the body")
	# A wall 0.7 m east: the body stops short of it, never inside.
	var wall := func(p: Vector3) -> bool: return p.x < pos.x + 0.7
	var short := DeathPush.landing(pos, Vector3(5.0, 2.0, 5.0), 50.0, 50.0, 1.0, wall)
	assert_true(short.x > pos.x and short.x < pos.x + 0.7, "the body lands short of the wall (x=%.2f)" % short.x)
	var blocked := DeathPush.landing(pos, Vector3(5.0, 2.0, 5.0), 50.0, 50.0, 1.0, func(_p: Vector3) -> bool: return false)
	assert_eq(blocked, pos, "a body against a wall stays put")
	assert_eq(DeathPush.landing(pos, pos, 50.0, 50.0, 1.0, Callable()), pos, "a killer on top pushes nothing")


func _test_battle_landing_is_host_value() -> void:
	var cr := CreatureSlice.new()
	add_child(cr)
	cr.apply_creature_state("w0", "GraywolfPack", "aggressive", Vector3(10.0, 0.0, 0.0), 10.0)
	var b := BattleSlice.new()
	add_child(b)
	b.creature_slice = cr
	b.attacker_pos_fn = func(_id: String) -> Variant: return Vector3(5.0, 0.0, 0.0)
	b.walkable_fn = Callable(self, "_flat_ground")
	var seen := {}
	var on_died := func(id: String, pos: Vector3, _killer: String, landing: Vector3) -> void:
		seen["id"] = id
		seen["pos"] = pos
		seen["landing"] = landing
	GameBus.creature_died.connect(on_died)
	b._hp_state["w0"] = 0.01
	seed(7)
	for _i in range(200):
		b.resolve_round("player", "w0")
		if seen.has("id"):
			break
	GameBus.creature_died.disconnect(on_died)
	assert_true(seen.has("id"), "the creature died")
	var landing: Vector3 = seen.get("landing", Vector3.ZERO)
	var d := landing.x - 10.0
	assert_true(d >= 0.5 and d <= 1.5, "it lands %.2f m east of where it stood" % d)
	assert_eq(cr.get_instance_position("w0"), landing, "the creature's authoritative position is the landing")
	b.free()
	cr.free()


func _test_landing_ground_size_unresolved() -> void:
	var b := BattleSlice.new()
	add_child(b)
	b.attacker_pos_fn = func(_id: String) -> Variant: return Vector3(5.0, 3.0, 0.0)
	b.walkable_fn = Callable(self, "_flat_ground")
	b.ground_fn = func(_p: Vector3) -> float: return 1.0
	var spot := b.death_landing(Vector3(10.0, 3.0, 0.0), "player", 5.0, 10.0)
	assert_true(spot != Vector3.ZERO, "the body is thrown")
	assert_eq(spot.y, 1.0, "downhill, it rests on the lower ground rather than hovering at its old height")
	var near := b.death_landing(Vector3(10.0, 3.0, 0.0), "player", 1.0, 100.0, 1.0).x - 10.0
	var far := b.death_landing(Vector3(10.0, 3.0, 0.0), "player", 1.0, 100.0, 2.0).x - 10.0
	assert_true(far > near, "a bigger attacker throws further (%.2f > %.2f)" % [far, near])
	assert_eq(b.size_ratio("no_such_attacker", 50.0), 1.0, "an unknown attacker reads as even")
	# A dying creature with no resolved instance is not thrown from the world origin.
	var seen := {}
	var on_died := func(_id: String, _pos: Vector3, _killer: String, landing: Vector3) -> void:
		seen["landing"] = landing
	GameBus.creature_died.connect(on_died)
	b._hp_state["ghost"] = 0.01
	seed(3)
	for _i in range(200):
		b.resolve_round("player", "ghost")
		if seen.has("landing"):
			break
	GameBus.creature_died.disconnect(on_died)
	assert_eq(seen.get("landing", Vector3.ONE), Vector3.ZERO, "no instance, no push")
	b.free()


func _test_landing_is_host_only() -> void:
	# No request a client can send carries a landing: the combat request is attacker and defender only.
	var args := 0
	for sig in GameBus.get_signal_list():
		if sig["name"] == "combat_round_requested":
			args = (sig["args"] as Array).size()
	assert_eq(args, 2, "combat_round_requested has no landing argument")
	# Without the host's wiring (a client), a kill pushes nothing.
	var b := BattleSlice.new()
	add_child(b)
	assert_eq(b.death_landing(Vector3(1, 0, 1), "player", 10.0, 10.0), Vector3.ZERO, "no host wiring, no push")
	b.free()
	# A creature_died with no landing leaves the body where the creature stood.
	var cr := CreatureSlice.new()
	add_child(cr)
	cr.apply_creature_state("w0", "GraywolfPack", "aggressive", Vector3(3.0, 0.0, 3.0), 10.0)
	GameBus.creature_died.emit("w0", Vector3(3.0, 0.0, 3.0), "player", Vector3.ZERO)
	assert_eq(cr.get_instance_position("w0"), Vector3(3.0, 0.0, 3.0), "a zero landing moves nothing")
	cr.free()


func _test_variant_by_direction() -> void:
	# The body faces -Z (yaw 0). A killer behind it (+Z) hits along -Z: it falls on its face.
	assert_eq(DeathPush.variant(Vector3(0, 0, -1), 0.0), "death_forward", "from behind: forward")
	assert_eq(DeathPush.variant(Vector3(0, 0, 1), 0.0), "death_back", "from the front: back")
	assert_eq(DeathPush.variant(Vector3(1, 0, 0), 0.0), "death_side", "from the side: side")
	assert_eq(DeathPush.variant(Vector3(-1, 0, 0), 0.0), "death_side", "from the other side: side")
	# Turned a quarter: the same world direction reads differently.
	assert_eq(DeathPush.variant(Vector3(0, 0, -1), PI / 2.0), "death_side", "facing changes the variant")
	assert_eq(DeathPush.variant(Vector3.ZERO, 0.0), "death", "no direction, plain death")


## Phase 377 — four-legged and long bodies only roll onto a side, away from the blow.
func _test_side_kinds() -> void:
	for cid: String in GameData.CREATURES:
		var kind := CreatureVisuals.skeleton_kind(cid)
		assert_true(kind != "", "%s names its skeleton" % cid)
		if not DeathPush.SIDE_KINDS.has(kind):
			assert_eq(DeathPush.variant(Vector3(0, 0, -1), 0.0, kind), "death_forward", "%s keeps the old variants" % kind)
			continue
		for i in 16:
			var dir := Vector3.FORWARD.rotated(Vector3.UP, TAU * i / 16.0)
			for yaw: float in [0.0, 1.0, PI]:
				assert_true(DeathPush.variant(dir, yaw, kind) in ["death_side_left", "death_side_right"], "%s: only a side" % kind)
		assert_eq(DeathPush.variant(Vector3(-1, 0, 0), 0.0, kind), "death_side_left", "hit from its right it falls to the left")
		assert_eq(DeathPush.variant(Vector3(1, 0, 0), 0.0, kind), "death_side_right", "hit from its left, to the right")
		assert_eq(DeathPush.variant(Vector3(-1, 0, 0), PI, kind), "death_side_right", "turned about, the other way")
		assert_eq(DeathPush.variant(Vector3.ZERO, 0.0, kind), "death_side_right", "no hit direction: its right side")
	for kind: String in DeathPush.SIDE_KINDS:
		assert_true(GameData.CREATURES.values().any(func(r: Resource) -> bool: return str(r.get("skeleton")) == kind), "%s is a fabric kind" % kind)


## Phase 377 — at the end of each side clip the body lies flat: Root rolled 80 to 95 degrees with no pitch, every bone
## on the ground or within the body's own width of it. The committed files are read, whatever pack is mounted: the
## production models get their side clips on their own time.
func _test_side_clips_lie_flat() -> void:
	for cid: String in GameData.CREATURES:
		if not DeathPush.SIDE_KINDS.has(CreatureVisuals.skeleton_kind(cid)):
			continue
		var root := AssetOverlay.load_rig_scene("models/creatures/%s.glb.raw" % cid, true)
		assert_true(root != null, "%s loads" % cid)
		if root == null:
			continue
		var player := root.find_child("AnimationPlayer", true, false) as AnimationPlayer
		var skeleton := root.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
		for side: Array in [["death_side_left", -1.0], ["death_side_right", 1.0]]:
			var clip: String = side[0]
			assert_true(player.has_animation(clip), "%s has %s" % [cid, clip])
			if not player.has_animation(clip):
				continue
			var low := _lowest_bone_at_end(player.get_animation(clip), skeleton)
			var pose := _pose_of(skeleton, skeleton.find_bone("Root")).basis.orthonormalized()
			var pitch := rad_to_deg(asin(clampf((pose * Vector3.FORWARD).y, -1.0, 1.0)))
			var roll := rad_to_deg((pose * Vector3.UP).angle_to(Vector3.UP))
			assert_true(absf(pitch) < 10.0, "%s %s: pitch %.1f" % [cid, clip, pitch])
			assert_true(roll >= 80.0 and roll <= 95.0, "%s %s: roll %.1f" % [cid, clip, roll])
			assert_true((pose * Vector3.UP).x * float(side[1]) > 0.9, "%s %s: onto the named side (up %s)" % [cid, clip, pose * Vector3.UP])
			var high := -INF
			var front := INF
			var back := -INF
			for i in skeleton.get_bone_count():
				var at := _pose_of(skeleton, i).origin
				high = maxf(high, at.y)
				front = minf(front, at.z)
				back = maxf(back, at.z)
			assert_true(low >= -0.05 and low <= 0.15, "%s %s: the lowest bone is at %.3f m" % [cid, clip, low])
			assert_true(high - low <= 0.4 * (back - front), "%s %s: %.2f m high over %.2f m of body" % [cid, clip, high - low, back - front])
		root.free()


## A carcass with no dying model to adopt lies on its side too, and a rig with the one old side clip plays that.
func _test_side_fallbacks() -> void:
	var tree := AnimationTree.new()
	tree.set_meta("clips", { "death": true, "death_side": true })
	assert_eq(RigTree.set_death_clip(tree, "death_side_left"), "death_side", "a rig with one side clip plays it")
	tree.set_meta("clips", { "death": true })
	assert_eq(RigTree.set_death_clip(tree, "death_side_left"), "death", "a rig with none plays plain death")
	tree.free()
	var cr := CreatureSlice.new()
	add_child(cr)
	var node: Node3D = cr.visuals().corpse_model("GraywolfPack")
	assert_true(node != null, "a corpse model")
	if node != null:
		add_child(node)
		var player := node.find_child("AnimationPlayer", true, false) as AnimationPlayer
		assert_eq(str(player.assigned_animation), _side_clip_of(player, "death_side_right"), "it holds the side pose")
		node.free()
	# #1026 — the pose the host recorded, and a pose this kind cannot fall into reads as the default.
	for pose: Array in [["death_side_left", "death_side_left"], ["death_back", "death_side_right"], ["idle", "death_side_right"], ["", "death_side_right"]]:
		var body: Node3D = cr.build_corpse_model("GraywolfPack", pose[0])
		add_child(body)
		var held := body.find_child("AnimationPlayer", true, false) as AnimationPlayer
		assert_eq(str(held.assigned_animation), _side_clip_of(held, pose[1]), "asked for '%s'" % pose[0])
		body.free()
	cr.free()


## The clip a rig plays for the side clip `clip`: a production model may still have the one old side clip.
func _side_clip_of(player: AnimationPlayer, clip: String) -> String:
	return clip if player.has_animation(clip) else ("death_side" if player.has_animation("death_side") else "death")


## A bone's pose in the skeleton's frame, from the poses just set. Outside the tree `get_bone_global_pose` keeps the
## first clip's answer, so a loop over clips would judge that one again and again.
func _pose_of(skeleton: Skeleton3D, bone: int) -> Transform3D:
	var t := skeleton.get_bone_pose(bone)
	var up := skeleton.get_bone_parent(bone)
	while up >= 0:
		t = skeleton.get_bone_pose(up) * t
		up = skeleton.get_bone_parent(up)
	return t


## Lowest bone height (m) with every bone of `skeleton` posed at the last key of `anim`.
func _lowest_bone_at_end(anim: Animation, skeleton: Skeleton3D) -> float:
	skeleton.reset_bone_poses()
	for t in anim.get_track_count():
		var bone := skeleton.find_bone(str(anim.track_get_path(t)).get_slice(":", 1))
		if bone < 0 or anim.track_get_key_count(t) == 0:
			continue
		var last := anim.track_get_key_count(t) - 1
		match anim.track_get_type(t):
			Animation.TYPE_ROTATION_3D:
				skeleton.set_bone_pose_rotation(bone, anim.track_get_key_value(t, last))
			Animation.TYPE_POSITION_3D:
				skeleton.set_bone_pose_position(bone, anim.track_get_key_value(t, last))
	var lowest := INF
	for i in skeleton.get_bone_count():
		lowest = minf(lowest, _pose_of(skeleton, i).origin.y)
	return lowest


func _test_rigs_end_grounded() -> void:
	var keys := _clip_rig_keys()
	var checked := 0
	for key in keys:
		var root := AssetOverlay.load_rig_scene(key, true)
		if root == null:
			assert_true(false, "%s loads" % key)
			continue
		var player := root.find_child("AnimationPlayer", true, false) as AnimationPlayer
		var skeleton := root.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
		var sided := DeathPush.SIDE_KINDS.has(CreatureVisuals.skeleton_kind(key.get_file().get_slice(".", 0)))
		for clip in ["death"] + (["death_side_left", "death_side_right"] if sided else ["death_back", "death_forward", "death_side"]):
			assert_true(player.has_animation(clip), "%s has %s" % [key, clip])
			if not player.has_animation(clip):
				continue
			var low := _lowest_bone_at_end(player.get_animation(clip), skeleton)
			# A bone runs inside its limb: the body rests on its skin, the lowest bone up to half a limb above.
			assert_true(low >= -0.05 and low <= 0.15, "%s: %s ends %.3f m from the ground (needs -0.05 to 0.15)" % [key, clip, low])
			checked += 1
		root.free()
	assert_true(checked >= 8, "the death clips of the player and the creatures were checked (%d)" % checked)


func _test_visuals_fall_and_variant() -> void:
	var cr := CreatureSlice.new()
	add_child(cr)
	cr.apply_creature_state("w0", "GraywolfPack", "aggressive", Vector3(10.0, 0.0, 0.0), 10.0)
	var vis := cr.visuals()
	assert_true(vis.attach("w0", cr._instances["w0"]), "the wolf has a model")
	vis._update_model("w0", cr._instances["w0"], 0.016)
	var m: Dictionary = vis.models["w0"]
	# Killed from the east side of a model that faces -Z: the host moved the body 1 m east... of a
	# model at x=10, so it travels along +X, a side hit.
	cr._instances["w0"]["state"] = "dead"
	CreatureSlice._store_pos(cr._instances["w0"], {"chunk": Vector2i.ZERO, "local": Vector3(11.0, 0.0, 0.0)})
	vis._update_model("w0", cr._instances["w0"], 0.016)
	var node: Node3D = m["node"]
	var clips := node.find_child("AnimationPlayer", true, false) as AnimationPlayer
	assert_eq(str(m["tree"].get_meta("death_clip", "")), _side_clip_of(clips, "death_side_right"), "a throw to its right rolls it onto its right side (Phase 377)")
	assert_true(node.position.x < 11.0 and node.position.x >= 10.0, "mid-fall the body is between start and landing")
	assert_true(node.position.y > 0.0, "and above the ground on the arc")
	vis._update_model("w0", cr._instances["w0"], 1.0)
	assert_true(absf(node.position.x - 11.0) <= 0.001, "after the fall it lies at the landing")
	assert_true(absf(node.position.y - 0.0) <= 0.001, "on the ground")
	cr.free()


## #1026 — the host settles the side and the heading of a body; every screen draws that, whenever it first sees it.
func _test_host_settles_the_pose() -> void:
	var gr := GameRoot.new()
	var cr := CreatureSlice.new()
	add_child(cr)
	var sl := CarcassSlice.new()
	sl.render_visuals = true
	add_child(sl)
	gr._creature = cr
	gr._carcass = sl
	var w: RefCounted = gr._carcass_wiring
	w.root = gr
	cr.corpse_pose = sl.pose_near
	cr.corpse_handoff = sl.adopt_corpse
	sl.model_source = cr.build_corpse_model
	cr.apply_creature_state("w0", "GraywolfPack", "patrol", Vector3(10.0, 0.0, 0.0), 10.0)
	assert_eq(cr.facing_of("w0"), 0.0, "a creature that never walked faces the way its model is first drawn")
	cr.set_instance_position("w0", Vector3(10.0, 0.0, 0.0))
	cr.set_instance_position("w0", Vector3(11.0, 0.0, 0.0))
	assert_true(is_equal_approx(cr.facing_of("w0"), -PI / 2.0), "it walked east: it faces east (%.2f)" % cr.facing_of("w0"))
	cr.set_instance_position("w0", Vector3(11.0, 0.0, 0.05))
	assert_true(is_equal_approx(cr.facing_of("w0"), -PI / 2.0), "a nudge does not turn it")
	cr.set_instance_position("w0", Vector3(500.0, 0.0, 0.0))
	cr.set_instance_position("w0", Vector3(500.0, 0.0, 0.05))
	assert_true(is_equal_approx(cr.facing_of("w0"), -PI / 2.0), "nor does being put somewhere else")
	# Facing east its right is south (+Z): a throw to the north lays it on its left.
	w._on_creature_died("w0", Vector3(500.0, 0.0, 0.0), "p1", Vector3(500.0, 0.0, -1.0))
	var cid := str(sl.ids()[0])
	var rec: Dictionary = sl.get_carcass(cid)
	assert_eq(rec["pose"], "death_side_left", "thrown to its left, it lies on its left")
	assert_true(is_equal_approx(float(rec["yaw"]), -PI / 2.0), "facing the way it stood")
	assert_eq(sl.pose_near("GraywolfPack", Vector3(500.0, 0.0, -1.0)), { "pose": rec["pose"], "yaw": rec["yaw"] }, "the dying model asks for it")
	assert_eq(sl.pose_near("GraywolfPack", Vector3(520.0, 0.0, 0.0)), {}, "one that died elsewhere gets none")
	# A dying model drawn facing another way turns to the record as it falls, and plays its side.
	var vis := cr.visuals()
	assert_true(vis.attach("w0", cr._instances["w0"]), "the wolf has a model")
	vis.models["w0"]["yaw"] = 1.0
	cr._instances["w0"]["state"] = "dead"
	CreatureSlice._store_pos(cr._instances["w0"], { "chunk": Vector2i.ZERO, "local": Vector3(500.0, 0.0, -1.0) })
	vis._update_model("w0", cr._instances["w0"], 0.05)
	var m: Dictionary = vis.models["w0"]
	var node: Node3D = m["node"]
	var clips := node.find_child("AnimationPlayer", true, false) as AnimationPlayer
	assert_eq(str(m["tree"].get_meta("death_clip", "")), _side_clip_of(clips, "death_side_left"), "the recorded side")
	var early := absf(angle_difference(float(m["yaw"]), 1.0))
	assert_true(early > 0.0 and early < 1.0, "it has begun to turn (%.2f)" % early)
	vis._update_model("w0", cr._instances["w0"], 1.0)
	assert_eq(sl._nodes.get(cid), node, "landed, it is the carcass's")
	assert_true(absf(angle_difference(node.basis.get_euler().y, -PI / 2.0)) < 0.001, "lying the recorded way")
	# A later joiner's copy builds its own body from the same record.
	var late := CarcassSlice.new()
	late.render_visuals = true
	add_child(late)
	var asked: Array = []
	late.model_source = func(_c: String, pose: String) -> Node3D:
		asked.append(pose)
		return Node3D.new()
	late.apply_view(sl.view_of(cid).merged({ "remaining": 1.0 }, true))
	assert_eq(asked, ["death_side_left"], "in the same pose")
	assert_true(is_equal_approx((late._nodes[cid] as Node3D).rotation.y, -PI / 2.0), "and heading")
	late.free()
	w.root = null
	gr._creature = null
	gr._carcass = null
	gr.free()
	sl.free()
	cr.free()


func _test_corpse_lifetime() -> void:
	assert_eq(CreatureVisuals.corpse_seconds("GraywolfPack"), float(GameData.CREATURES["GraywolfPack"].get("corpseSeconds")), "the fabric value (Phase 160)")
	assert_eq(CreatureVisuals.corpse_seconds("NoSuchBeast"), CreatureVisuals.CORPSE_SECONDS, "unknown type, the constant")
