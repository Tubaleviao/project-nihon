extends SkeletonModifier3D
## Phase 406 — what a body does on top of its clips, for people and creatures alike: poses never jump from one clip to
## the next (`cut`), a blow throws the body the way it was struck (`push`), it leans into speeding up, braking and
## turning (`track`), the knees take a landing or a step while the feet stay where they are (`settle`, `step_over`,
## `plant`), and a tail trails behind. It runs after the AnimationTree and changes nothing the game reads.
##
## Everything is by bone name, and a bone a rig lacks is skipped, so the placeholder and the production rigs use the same
## layer. Directions are world directions. The arithmetic is in `body_motion.gd`.

const BodyMotion := preload("res://src/character/body_motion.gd")

const NODE_NAME := "BodyLayer"
const TREE_META := "body_layer"

## How a push spreads over the trunk, and the share of it the head answers with (it stays behind, then whips after).
const TRUNK := { "Spine": 0.5, "Chest": 0.35, "Neck": 0.15, "Spine_2": 0.35, "Spine_3": 0.4 }
const HEAD_BONE := "Head"
const TAIL_BONE := "Tail"
const ROOT_BONE := "Root"
const HIPS_BONE := "Hips"
const LEGS := [["Leg_L", "Shin_L", "Foot_L"], ["Leg_R", "Shin_R", "Foot_R"]]

## Radians per second a push of strength 1 gives the trunk, and the whole body about its feet.
const PUSH_TRUNK := 7.5
const PUSH_BODY := 1.6
const MAX_PUSH := 1.6
## Metres per second the hips drop at for a landing of strength 1, and the lowest they go, as a share of the leg.
const SETTLE_SPEED := 6.5
const MAX_DIP := 0.5
## Seconds the drawn body takes to catch up with a step up or down that the ground took at once.
const STEP_SECONDS := 0.13
const MAX_STEP_M := 1.2
const SPIN_SECONDS := 0.22
## Metres a foot may be moved down to reach lower ground than the other, as a share of the leg.
const MAX_REACH := 0.45

var _skel: Skeleton3D = null
var _bones: Dictionary = {}          # name -> index, those the rig has
var _leg_length := 0.0               # hip to ankle at rest, skeleton units; 0 without jointed legs

var _trunk := BodyMotion.Spring.new(2.6, 0.42)
var _head := BodyMotion.Spring.new(3.2, 0.38)
var _body := BodyMotion.Spring.new(1.7, 0.75)
var _lean := BodyMotion.Spring.new(1.6, 0.9)
var _tail := BodyMotion.Spring.new(1.5, 0.35)
var _hips := BodyMotion.Spring.new(2.4, 0.62)
var _look := BodyMotion.Spring.new(1.8, 1.0)
var _slope := BodyMotion.Spring.new(1.6, 1.0)

var _shown: Array = []               # local rotation per bone, as last drawn (before the springs)
var _shown_root := Vector3.ZERO
var _offsets: Array = []             # rotation from the new pose back to the one shown at the cut
var _offset_root := Vector3.ZERO
var _cut_pending := false
var _cut_t := 0.0
var _cut_seconds := 0.0
var _step := 0.0
var _step_from := 0.0
var _step_t := 0.0
var _spin := 0.0
var _spin_from := 0.0
var _spin_t := 0.0
var _plant := Vector2.ZERO           # metres each foot is wanted below the root, eased
var _plant_target := Vector2.ZERO
var _velocity := Vector3.ZERO
var _yaw := NAN
var _accel := Vector3.ZERO
## Cuts asked for, and pushes taken: what the suite reads, since no frame runs there.
var cuts := 0
var pushes := 0


## Put a layer on the skeleton of `scene` and tell `tree` about it. Null when the rig has no skeleton.
static func attach(scene: Node, tree: Object) -> Node:
	for n in scene.find_children("*", "Skeleton3D", true, false):
		var layer: Node = (load("res://src/character/body_layer.gd") as GDScript).new()
		layer.name = NODE_NAME
		n.add_child(layer)
		layer.bind(n as Skeleton3D)
		tree.set_meta(TREE_META, layer)
		return layer
	return null


## The layer of an animation tree, or null (no skeleton, or a body that is gone).
static func of(tree: Object) -> Node:
	if tree == null or not is_instance_valid(tree) or not tree.has_meta(TREE_META):
		return null
	var layer: Variant = tree.get_meta(TREE_META)
	return layer if is_instance_valid(layer) else null


func bind(skel: Skeleton3D) -> void:
	_skel = skel
	_bones.clear()
	for i in skel.get_bone_count():
		_bones[skel.get_bone_name(i)] = i
	_leg_length = 0.0
	if _has_legs():
		_leg_length = skel.get_bone_global_rest(_bones["Leg_L"]).origin.distance_to(skel.get_bone_global_rest(_bones["Shin_L"]).origin) \
			+ skel.get_bone_global_rest(_bones["Shin_L"]).origin.distance_to(skel.get_bone_global_rest(_bones["Foot_L"]).origin)


func _has_legs() -> bool:
	for leg in LEGS:
		for b in leg:
			if not _bones.has(b):
				return false
	return _bones.has(HIPS_BONE)


## The next pose may be another clip's: fade from what is drawn now to it over `seconds`.
func cut(seconds: float = BodyMotion.CUT_SECONDS) -> void:
	cuts += 1
	_cut_pending = not _shown.is_empty()
	_cut_seconds = seconds


## A blow that travels along `dir` (world) with `strength` (0.4 a scratch, 1 a heavy blow).
func push(dir: Vector3, strength: float) -> void:
	var s := clampf(strength, 0.0, MAX_PUSH)
	var axis := BodyMotion.tip(dir, 1.0)
	if s <= 0.0 or axis == Vector3.ZERO:
		return
	pushes += 1
	# A blow from the side also turns the shoulders.
	var ahead := -(global_transform.basis.z if is_inside_tree() else Vector3.BACK)
	var twist := Vector3.UP * ahead.normalized().cross(dir.normalized()).y * 0.5
	_trunk.kick((axis + twist) * PUSH_TRUNK * s)
	_head.kick((axis * -0.9 - twist) * PUSH_TRUNK * s)
	_body.kick(axis * PUSH_BODY * s)
	_tail.kick(axis * -PUSH_TRUNK * 0.6 * s)


## The knees take a landing (`strength` 1 for a drop of about 3 m).
func settle(strength: float) -> void:
	_hips.kick(Vector3.DOWN * SETTLE_SPEED * clampf(strength, 0.0, 1.5) * maxf(_leg_length, 0.3))
	_trunk.kick(BodyMotion.tip(_forward(), 1.0) * 2.4 * clampf(strength, 0.0, 1.5))


## The body was moved up or down by `metres` at once (a block step): draw it catching up.
func step_over(metres: float) -> void:
	if absf(metres) > MAX_STEP_M:
		return
	_step = clampf(_step - metres, -MAX_STEP_M, MAX_STEP_M)
	_step_from = _step
	_step_t = 0.0


## The body was turned by `radians` at once (to its work, to its prey): draw it coming round.
func turn_over(radians: float) -> void:
	_spin = wrapf(_spin - radians, -PI, PI)
	_spin_from = _spin
	_spin_t = 0.0


## Ground under each foot, in metres below the body's own height (0 or less); zero while it moves or is in the air.
func plant(left: float, right: float) -> void:
	_plant_target = Vector2(minf(left, 0.0), minf(right, 0.0))


## This frame's velocity (world, m/s) and facing (radians about +Y): what the leans follow. `slope` tilts the body with
## the ground it runs over (radians, up positive).
func track(velocity: Vector3, yaw: float, delta: float, slope: float = 0.0) -> void:
	if delta <= 0.0:
		return
	var flat := Vector3(velocity.x, 0.0, velocity.z)
	var rate := 0.0 if is_nan(_yaw) else angle_difference(_yaw, yaw) / delta
	if absf(rate) > 30.0:
		rate = 0.0   # turned at once (a teleport, a target): not a turn to lean into
	var accel := (flat - _velocity) / delta
	if accel.length() > 400.0:
		accel = Vector3.ZERO
	_velocity = flat
	_yaw = yaw
	_accel = _accel.lerp(accel, 1.0 - exp(-delta * 9.0))
	_lean.target = BodyMotion.lean_for(_accel)
	_look.target = Vector3(0.0, BodyMotion.look_for(rate) if flat.length() > 0.5 else 0.0, 0.0)
	_tail.target = Vector3(0.0, clampf(-rate * 0.12, -0.7, 0.7), 0.0)
	_slope.target = BodyMotion.tip(_forward(), -slope)


## The body was put somewhere else (a respawn, a teleport): nothing carries over.
func still() -> void:
	for s in [_trunk, _head, _body, _lean, _tail, _hips, _look, _slope]:
		s.clear()
	_velocity = Vector3.ZERO
	_accel = Vector3.ZERO
	_yaw = NAN
	_step = 0.0
	_spin = 0.0
	_cut_pending = false
	_cut_seconds = 0.0
	_offsets.clear()
	_offset_root = Vector3.ZERO
	_plant = Vector2.ZERO
	_plant_target = Vector2.ZERO
	_shown.clear()


func _forward() -> Vector3:
	return Vector3.FORWARD if is_nan(_yaw) else Vector3(-sin(_yaw), 0.0, -cos(_yaw))


func _process_modification_with_delta(delta: float) -> void:
	if _skel != null:
		apply(delta)


## One frame: what `_process_modification_with_delta` does, callable by itself.
func apply(delta: float) -> void:
	_apply_cut(delta)
	_trunk.step(delta)
	_head.step(delta)
	_body.step(delta)
	_lean.step(delta)
	_tail.step(delta)
	_hips.step(delta)
	_look.step(delta)
	_slope.step(delta)
	if _step != 0.0:
		_step_t += delta
		_step = _step_from * BodyMotion.fade(_step_t, STEP_SECONDS)
	if _spin != 0.0:
		_spin_t += delta
		_spin = _spin_from * BodyMotion.fade(_spin_t, SPIN_SECONDS)
	_plant = _plant.lerp(_plant_target, 1.0 - exp(-delta * 10.0))
	if _plant_target == Vector2.ZERO and _plant.length_squared() < 1e-6:
		_plant = Vector2.ZERO
	var frame := _skel.global_transform.basis if _skel.is_inside_tree() else Basis.IDENTITY
	var scale := maxf(frame.get_scale().y, 1e-4)
	var to_skel := frame.orthonormalized().inverse()
	_apply_feet(scale, to_skel)
	_turn_bone(ROOT_BONE, to_skel * (_body.value + _lean.value + _slope.value))
	_turn_bone(ROOT_BONE, to_skel * Vector3.UP * _spin)
	if not _trunk.at_rest():
		var hit := to_skel * _trunk.value
		for bone in TRUNK:
			_turn_bone(bone, hit * float(TRUNK[bone]))
	if not (_head.at_rest() and _look.at_rest() and _lean.at_rest()):
		# The head goes with a push a moment late, looks into a turn and stays upright in a lean.
		_turn_bone(HEAD_BONE, to_skel * (_head.value + _look.value - _lean.value * 0.6))
	if not _tail.at_rest():
		_turn_bone(TAIL_BONE, to_skel * _tail.value)


func _apply_cut(delta: float) -> void:
	var n := _skel.get_bone_count()
	var root: int = _bones.get(ROOT_BONE, -1)
	if _cut_pending and _shown.size() == n:
		_cut_pending = false
		_cut_t = 0.0
		_offsets.resize(n)
		for i in n:
			_offsets[i] = (_skel.get_bone_pose_rotation(i).inverse() * (_shown[i] as Quaternion)).normalized()
		_offset_root = _shown_root - _skel.get_bone_pose_position(root) if root != -1 else Vector3.ZERO
	var left := 0.0
	if _cut_seconds > 0.0 and _offsets.size() == n:
		left = BodyMotion.fade(_cut_t, _cut_seconds)
		_cut_t += delta
		if left <= 0.0:
			_cut_seconds = 0.0
	_shown.resize(n)
	for i in n:
		var q := _skel.get_bone_pose_rotation(i)
		if left > 0.0:
			q = (q * Quaternion.IDENTITY.slerp(_offsets[i], left)).normalized()
			_skel.set_bone_pose_rotation(i, q)
		_shown[i] = q
	if root != -1:
		var p := _skel.get_bone_pose_position(root)
		if left > 0.0:
			p += _offset_root * left
			_skel.set_bone_pose_position(root, p)
		_shown_root = p


## Lower the hips (a landing, a step, uneven ground) and bend the legs so the feet stay where the clip or the ground
## has them. A rig without jointed legs only follows its steps.
func _apply_feet(scale: float, to_skel: Basis) -> void:
	var up := to_skel * Vector3.UP
	if _step != 0.0:
		_shift_bone(ROOT_BONE, up * _step / scale)
	if _leg_length <= 0.0:
		return
	var reach := _leg_length * MAX_REACH
	var left := maxf(_plant.x / scale, -reach)
	var right := maxf(_plant.y / scale, -reach)
	var dip := clampf(_hips.value.y / scale, -_leg_length * MAX_DIP, _leg_length * 0.03) + minf(left, right)
	if absf(dip) < 1e-4 and left == 0.0 and right == 0.0:
		return
	var feet: Array = []
	for i in 2:
		feet.append(_skel.get_bone_global_pose(_bones[LEGS[i][2]]))
	_shift_bone(HIPS_BONE, up * dip)
	for i in 2:
		_set_foot(LEGS[i], feet[i], up * (left if i == 0 else right), to_skel)


func _set_foot(leg: Array, foot: Transform3D, moved: Vector3, to_skel: Basis) -> void:
	var hip := _skel.get_bone_global_pose(_bones[leg[0]]).origin
	var knee := _skel.get_bone_global_pose(_bones[leg[1]]).origin
	var ankle := _skel.get_bone_global_pose(_bones[leg[2]]).origin
	var turns := BodyMotion.solve_leg(hip, knee, ankle, foot.origin + moved, to_skel * _forward())
	_turn_by(_bones[leg[0]], turns[0])
	_turn_by(_bones[leg[1]], turns[1])
	var now := _skel.get_bone_global_pose(_bones[leg[2]]).basis.get_rotation_quaternion()
	_turn_by(_bones[leg[2]], foot.basis.get_rotation_quaternion() * now.inverse())


## Move a bone by `offset` in skeleton space.
func _shift_bone(bone: String, offset: Vector3) -> void:
	if not _bones.has(bone):
		return
	var i: int = _bones[bone]
	var parent := _skel.get_bone_parent(i)
	var local := offset if parent == -1 else _skel.get_bone_global_pose(parent).basis.inverse() * offset
	_skel.set_bone_pose_position(i, _skel.get_bone_pose_position(i) + local)


## Turn a bone, and all that hangs from it, by a rotation vector in skeleton space.
func _turn_bone(bone: String, v: Vector3) -> void:
	if v.length_squared() > 1e-10 and _bones.has(bone):
		_turn_by(_bones[bone], BodyMotion.turn(v))


func _turn_by(i: int, q: Quaternion) -> void:
	var parent := _skel.get_bone_parent(i)
	var p := Quaternion.IDENTITY if parent == -1 else _skel.get_bone_global_pose(parent).basis.get_rotation_quaternion()
	_skel.set_bone_pose_rotation(i, (p.inverse() * q * p * _skel.get_bone_pose_rotation(i)).normalized())
