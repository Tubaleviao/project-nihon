extends RefCounted
## What a body does: equipment visuals, `_make_visual`, attack/work/gesture/hit clips, seat lift and remote-body driving. Methods moved verbatim out of `character_slice.gd` (Phase 154, renamed Phase 257). `sl` is the owning slice; each moved method keeps a forwarder there. Does not hold: appearance recipes (`character_appearance.gd`) or the avatar sync and nameplates (`character_avatar.gd`).

var sl: Node

const ComboChain := preload("res://src/battle/combo_chain.gd")

## Seconds a one-shot gesture plays when the rig has no clip to measure (the procedural body).
const DEFAULT_GESTURE_SECONDS := 1.5
const WornGear := preload("res://src/character/worn_gear.gd")
const WorkAnim := preload("res://src/character/work_anim.gd")

func _init(slice: Node) -> void:
	sl = slice

## Equip an item onto a character slot (replaces any existing equipment there).
## `item_key` is a GameData.ITEMS key; `state` is the attachment state
## (equipped/sheathed/stored/hidden). Returns true on success.
func apply_equipment(instance_id: String, slot: String, item_key: String, state: String = "equipped") -> bool:
	if not sl._instances.has(instance_id):
		return false
	var def = sl._equipment_def(item_key)
	# Reject an item that doesn't actually fit this slot — mirrors
	# deserialize_appearance()'s recipe-side guard so a caller can't force any
	# equippable item into any slot regardless of what it fits (§30).
	if def.is_empty() or str(def.get("slot", "")) != slot:
		return false

	var inst: Dictionary = sl._instances[instance_id]
	var rig = inst["rig"]
	var props: Dictionary = inst["appearance"].get("proportions", {})

	var entry = sl._normalize_equipment({
		"item": item_key,
		"state": state,
	})
	var rec: Dictionary = sl._attach_equipment(rig, slot, entry, props)
	if rec.is_empty():
		return false

	# Replace any existing mesh on the slot.
	var equipment: Dictionary = inst["equipment"]
	if equipment.has(slot):
		var old: Dictionary = equipment[slot]
		var old_node: Node3D = old.get("node", null)
		if old_node != null:
			old_node.queue_free()

	equipment[slot] = rec
	inst["parts"][slot] = { "node": rec["node"], "max_lod": int(rec["def"].get("minLodLevel", sl.MAX_LOD)) }

	# Reflect the change in the appearance recipe so persistence / visual state
	# stay consistent with the live instance.
	var app: Dictionary = inst["appearance"]
	var eq: Dictionary = app.get("equipment", {})
	eq[slot] = entry
	app["equipment"] = eq
	# The new equipment node defaults to visible; reset the early-out state so
	# _apply_lod applies the correct visibility (e.g. hides it at impostor LOD)
	# rather than skipping the freshly-built node.
	inst["lod"] = -1
	inst.erase("_hidden")
	sl._apply_lod(instance_id)
	WornGear.refresh(sl, inst.get("rig_node", null), equipment)
	if slot == "MainHand":
		sl.refresh_held_item(instance_id)   # Phase 280 — a held hotbar item keeps replacing the worn mesh
	GameBus.character_appearance_changed.emit(instance_id, app)
	return true

func _make_visual(instance_id: String, appearance: Dictionary) -> Dictionary:
	var rig = sl.SkeletonRig.new()
	rig.name = "Character_%s" % instance_id
	var parts: Dictionary = {}

	var props: Dictionary = appearance.get("proportions", {})
	var height: float = props.get("height", 1.0)
	var mass: float = props.get("bodyMass", 1.0)
	var shoulder: float = props.get("shoulderWidth", 1.0)
	var head_scale: float = props.get("headScale", 1.0)

	var skin_idx: int = int(appearance.get("skinColor", 12))
	var hair_idx: int = int(appearance.get("hairColor", 40))
	var beard_idx: int = int(appearance.get("beardColor", 40))

	# Skeleton rig (Phase 20) — build a real Skeleton3D from the fabric
	# SkeletonDefinition so the character carries a bone hierarchy. Body and head
	# are skinned to their bones (torso / legs / head) so they deform with the
	# skeleton; hair/beard stay rig-root children (placeholder details) pending
	# real skinned assets; equipment attaches to sockets through the rig.
	var skeleton_res: Resource = GameData.SKELETONS.get(str(appearance.get("skeleton", sl.DEFAULT_SKELETON)), null)
	rig.build(skeleton_res, props)
	var is_humanoid: bool = rig.get_family() == "humanoid"

	var torso_bone = sl._torso_bone(rig)
	var head_bone = rig.socket_to_bone("socket_head")
	if rig.get_bone_index(head_bone) == -1:
		head_bone = ""

	## Procedural-limb pivots for the walk/run cycle, populated by the humanoid
	## branch and left empty for non-humanoid families (which get no limb
	## animation). Stored on the instance record so sync_player_avatar can swing
	## them.
	var limb_pivots: Dictionary = {}

	if is_humanoid:
		# Humanoid placeholders use the full body-shape landmark system (torso/
		# hip/head landmarks — docs/characters.md §37.4), which only humanoid
		# skeletons declare `bodyShapeCoefficients` for.
		var landmarks: Dictionary = sl.SkeletonRig.compute_landmarks(rig.get_body_shape_coefficients(), props)
		var torso_h: float = landmarks["torso_h"]
		var hip_y: float = landmarks["hip_y"]
		var neck_len: float = landmarks["neck_len"]
		var head_size: float = landmarks["head_size"]
		var head_y: float = landmarks["head_y"]
		var foot_side: float = landmarks["foot_side"]

		# Chest — a rounded vertical capsule (not the old flat box) so the torso
		# reads as a 3D body rather than a plate, skinned to the torso bone.
		var torso_radius: float = 0.20 * shoulder * mass
		var chest = sl._make_capsule(torso_radius, torso_h, skin_idx)
		var chest_pos = Vector3(0.0, hip_y + torso_h * 0.5, 0.0)
		rig.attach_to_bone(torso_bone, chest, chest_pos - rig.get_bone_global_rest(torso_bone))
		parts["body_chest"] = { "node": chest, "max_lod": sl.MAX_LOD }

		# Legs — a thigh hanging from a hip pivot and a shin hanging from a knee
		# pivot, so the procedural walk cycle can swing each leg around its local
		# X axis and bend it at the knee. Both hip pivots live under a "body_legs"
		# container so hide/LOD toggle both at once (§16 BodyLegs); each foot rides
		# its knee pivot so it follows the shin.
		var leg_radius: float = 0.09 * mass * shoulder
		var legs_container = Node3D.new()
		legs_container.name = "Legs"
		rig.add_child(legs_container)
		for side in [["leg_l", -1.0], ["leg_r", 1.0]]:
			var pivot_key: String = side[0]
			var side_sign: float = side[1]
			var leg = sl._make_limb(Vector3(foot_side * side_sign, hip_y, 0.0), hip_y, leg_radius, skin_idx)
			legs_container.add_child(leg["pivot"])
			limb_pivots[pivot_key] = leg["pivot"]
			limb_pivots[pivot_key.replace("leg", "knee")] = leg["joint"]
			var foot = sl._make_box(Vector3(0.14 * shoulder, 0.08, 0.26), skin_idx)
			foot.position = Vector3(0.0, -leg["lower_length"] + 0.04, -0.10)
			leg["joint"].add_child(foot)
		parts["body_legs"] = { "node": legs_container, "max_lod": sl.MAX_LOD }

		# Arms — one capsule per arm hanging from a shoulder pivot (at the top of
		# the torso, not the chest) so they read as attached to the shoulders and
		# swing in opposition to the legs during the walk cycle.
		var arm_radius: float = 0.08 * mass
		var arm_len: float = 0.55 * height * props.get("armLength", 1.0)
		var arm_side: float = 0.20 * shoulder * mass
		var shoulder_y: float = hip_y + torso_h - 0.06
		for side in [["arm_l", -1.0], ["arm_r", 1.0]]:
			var pivot_key: String = side[0]
			var side_sign: float = side[1]
			var arm = sl._make_limb(Vector3(arm_side * side_sign, shoulder_y, 0.0), arm_len, arm_radius, skin_idx)
			rig.add_child(arm["pivot"])
			limb_pivots[pivot_key] = arm["pivot"]
			limb_pivots[pivot_key.replace("arm", "elbow")] = arm["joint"]
			parts[pivot_key] = { "node": arm["pivot"], "max_lod": sl.MAX_LOD }

		# Neck — a short capsule bridging the torso and head, so the head reads
		# as sitting on a neck (the Neck bone spans this gap) rather than fused
		# to the torso.
		var neck_radius: float = 0.06 * mass
		var neck = sl._make_capsule(neck_radius, neck_len, skin_idx)
		neck.position = Vector3(0.0, hip_y + torso_h + neck_len * 0.5, 0.0)
		rig.add_child(neck)
		parts["neck"] = { "node": neck, "max_lod": sl.MAX_LOD }

		# Head — a rounded ovoid (slightly taller than wide) sitting on the neck.
		var head_radius: float = head_size * 0.55
		var head_height: float = head_size * 1.25
		var head = sl._make_sphere(head_radius, head_height, skin_idx)
		var head_pos = Vector3(0.0, head_y, 0.0)
		rig.attach_to_bone(head_bone, head, head_pos - rig.get_bone_global_rest(head_bone))
		parts["head"] = { "node": head, "max_lod": sl.MAX_LOD }

		# Hair (independent component — §13) caps the top of the head.
		var hair_id: String = str(appearance.get("hair", "none"))
		if hair_id != "none" and hair_id != "":
			var hair = sl._make_box(Vector3(head_size * 1.05, head_size * 0.4, head_size * 1.05), hair_idx)
			hair.position = Vector3(0.0, head_y + head_height * 0.5 + head_size * 0.1, 0.0)
			rig.add_child(hair)
			parts["hair"] = { "node": hair, "max_lod": 0 }

		# Beard (independent component — §14) hangs on the front of the chin
		# (the face side is -Z), not inside the head.
		var beard_id: String = str(appearance.get("beard", "none"))
		if beard_id != "none" and beard_id != "":
			var beard = sl._make_box(Vector3(head_size * 0.7, head_size * 0.5, head_size * 0.25), beard_idx)
			beard.position = Vector3(0.0, head_y - head_height * 0.35, -head_radius - head_size * 0.15)
			rig.add_child(beard)
			parts["beard"] = { "node": beard, "max_lod": 0 }
	else:
		# Non-humanoid families (quadruped/bird/serpent) don't declare
		# bodyShapeCoefficients and don't share the humanoid torso/hip/head
		# layout, so use a single generic body box and a generic head box,
		# sized from height/mass/headScale only and centered on their bone
		# (zero bone-local offset) rather than the humanoid landmark math.
		var body = sl._make_box(Vector3(0.5 * mass, height * 0.5, 0.5 * mass), skin_idx)
		rig.attach_to_bone(torso_bone, body, Vector3.ZERO)
		parts["body"] = { "node": body, "max_lod": sl.MAX_LOD }

		var nh_head_size: float = 0.25 * head_scale
		var head = sl._make_box(Vector3(nh_head_size, nh_head_size, nh_head_size), skin_idx)
		rig.attach_to_bone(head_bone, head, Vector3.ZERO)
		parts["head"] = { "node": head, "max_lod": sl.MAX_LOD }

	# Equipment — socket attachment with deformation modes (Phase 20 §10).
	var equipment: Dictionary = appearance.get("equipment", {})
	var eq_records: Dictionary = {}
	for slot in equipment:
		var entry: Dictionary = equipment[slot]
		var rec: Dictionary = sl._attach_equipment(rig, str(slot), entry, props)
		if rec.is_empty():
			continue
		eq_records[str(slot)] = rec
		parts[str(slot)] = { "node": rec["node"], "max_lod": int(rec["def"].get("minLodLevel", sl.MAX_LOD)) }

	var locomotion = sl.Locomotion.new()

	# Impostor billboard (Phase 23) — a camera-facing quad tinted to the
	# character's dominant (skin) palette colour, shown in place of the full rig
	# at LOD ≥ IMPOSTOR_LOD. This is a coloured-quad placeholder; the real
	# pre-baked sprite impostor is deferred (ROADMAP Phase 23).
	var impostor = sl._make_impostor(rig, appearance, props)

	return {
		"root":        rig,
		"rig":         rig,
		"parts":       parts,
		"equipment":   eq_records,
		"locomotion":  locomotion,
		"impostor":    impostor,
		"limb_pivots": limb_pivots,
	}

## Play an attack swing on an instance. `clip` is the variant ("" for the one the main hand picks); the
## hold time follows the clip that will actually play (a variant the rig lacks plays `attack`).
func trigger_attack(instance_id: String, clip: String = "", now: float = -1.0, blow: bool = true) -> void:
	if not sl._instances.has(instance_id):
		return
	var inst: Dictionary = sl._instances[instance_id]
	var lengths: Dictionary = inst.get("swing_lengths", {})
	if clip == "":
		clip = combo_clip(inst, instance_id, lengths, now)
	elif not lengths.is_empty():
		clip = ComboChain.resolve_clip(clip, lengths)   # #726: a named step this rig lacks falls back like `clip_for`
	var played: String = clip if lengths.has(clip) else sl.RigTree.ATTACK_DEFAULT
	inst["locomotion"].trigger_attack(clip, float(lengths.get(played, -1.0)), blow)

## Phase 287 — the clip of the next swing: repeated swings inside the weapon class's window step through its variants
## (`ComboChain`), a pause or another weapon restarts the chain, a rig without a variant plays the base clip.
## `now` is the swing's time in seconds (the clock when negative); `inst["combo"]` keeps the chain's state.
func combo_clip(inst: Dictionary, instance_id: String, lengths: Dictionary, now: float = -1.0) -> String:
	var held: String = sl._held.hand_of(instance_id)   # Phase 367: an empty box is bare hands
	var weapon: String = ComboChain.weapon_class(held, GameData.ITEMS)
	if now < 0.0:
		now = Time.get_ticks_msec() / 1000.0
	var last: Dictionary = inst.get("combo", {})
	var step: int = ComboChain.next_step(weapon, str(last.get("weapon", "")), int(last.get("step", -1)), now - float(last.get("at", -1e9)))
	inst["combo"] = { "weapon": weapon, "step": step, "at": now }
	return ComboChain.clip_for(weapon, step, lengths if not lengths.is_empty() else null)

## Phase 281 — play the clip of work `kind` on an instance (its own clip, `attack_tool` when the rig lacks it).
## Returns the clip played ("" when the instance is unknown). A body with no rig yet (a peer's copy is built
## procedural) has no clip list to miss from, so it gets the kind's own clip, as a body not drawn at all does.
func trigger_work(instance_id: String, kind: String) -> String:
	if not sl._instances.has(instance_id):
		return ""
	var inst: Dictionary = sl._instances[instance_id]
	var lengths: Dictionary = inst.get("swing_lengths", {})
	var clip: String = WorkAnim.resolve(kind, lengths) if inst.has("swing_lengths") else WorkAnim.clip_of(kind)
	inst["locomotion"].trigger_attack(clip, float(lengths.get(clip, -1.0)), false)
	inst["work_clip"] = clip
	inst["work_serial"] = int(inst["locomotion"].swing_serial)   # #714: which swing is the work clip
	return clip

## Phase 281 — turn the body to face `target` (the work target) at once; the horizontal offset only.
func face_toward(instance_id: String, target: Vector3) -> bool:
	if not sl._instances.has(instance_id):
		return false
	var inst: Dictionary = sl._instances[instance_id]
	var d: Vector3 = target - (inst["position"] as Vector3)
	if Vector2(d.x, d.z).length() < 0.05:
		return false
	var body: Node3D = inst["root"]
	var yaw := atan2(-d.x, -d.z)   # the face is -Z, as in the movement turn
	var layer: Node = sl.RigTree.BodyLayer.of(inst.get("anim_tree", null))
	if layer != null:
		layer.turn_over(angle_difference(body.rotation.y, yaw))   # Phase 406: drawn coming round, not snapped
	body.rotation.y = yaw
	return true

## Phase 281 — the hold ended: back to idle/locomotion. #714 — only while the pose is still the work clip: a combat
## swing started since (a newer `swing_serial`), or no work clip at all, is left to play out.
func stop_work(instance_id: String) -> void:
	if not sl._instances.has(instance_id):
		return
	var inst: Dictionary = sl._instances[instance_id]
	var loco = inst["locomotion"]
	if str(inst.get("work_clip", "")) != "" and int(inst.get("work_serial", -1)) == int(loco.swing_serial):
		loco.end_attack()
	inst["work_clip"] = ""

## Phase 159 — see `CharacterSlice.trigger_gesture`.
func trigger_gesture(instance_id: String, clip: String, hold: bool, seat_lift: float = 0.0) -> bool:
	if not sl._instances.has(instance_id):
		return false
	var inst: Dictionary = sl._instances[instance_id]
	var loco = inst["locomotion"]
	if loco.get_state() == sl.Locomotion.State.DEATH:
		return false
	var lengths: Dictionary = inst["anim_tree"].get_meta("clip_lengths", {}) if inst.has("anim_tree") and is_instance_valid(inst["anim_tree"]) else {}
	loco.trigger_gesture(clip, hold, float(lengths.get(clip, DEFAULT_GESTURE_SECONDS)))
	inst["seat_lift"] = seat_lift
	_settle_lift(inst)
	return true

## Raise a seated body's root by its seat lift; any state but a gesture drops the lift. Called right after the
## root was placed on the ground, so the whole lift is added.
func apply_seat_lift(inst: Dictionary, root: Node3D) -> void:
	if not inst["locomotion"].is_gesturing():
		inst["seat_lift"] = 0.0
	var lift := float(inst.get("seat_lift", 0.0))
	root.position.y += lift
	inst["lift_applied"] = lift

## Move the root by the change in lift since it was last applied, so a pose started or ended while the body
## stands still sits down or stands up at once instead of at the next position report.
func _settle_lift(inst: Dictionary) -> void:
	var node: Variant = inst.get("root")
	var lift := float(inst.get("seat_lift", 0.0))
	if node is Node3D:
		(node as Node3D).position.y += lift - float(inst.get("lift_applied", 0.0))
	inst["lift_applied"] = lift

## Step the locomotion machine of an avatar whose gesture would otherwise never advance (a remote peer's:
## only the local body runs `sync_player_avatar`). A no-op for a body that is not gesturing.
func advance_gesture(instance_id: String, delta: float) -> void:
	if not sl._instances.has(instance_id):
		return
	var inst: Dictionary = sl._instances[instance_id]
	# Phase 294 — a body `drive_remote_body` moves is stepped there (once per frame), not here as well.
	if bool(inst.get("remote_driven", false)) or not inst["locomotion"].is_gesturing():
		return
	sl.update_locomotion(instance_id, 0.0, true, 0.0, delta)
	if not inst["locomotion"].is_gesturing():
		inst["seat_lift"] = 0.0
		_settle_lift(inst)
	if inst.has("anim_tree") and is_instance_valid(inst["anim_tree"]):
		sl.RigTree.drive(inst["anim_tree"], inst["locomotion"])

func end_gesture(instance_id: String) -> void:
	if not sl._instances.has(instance_id):
		return
	var inst: Dictionary = sl._instances[instance_id]
	inst["locomotion"].end_gesture()
	inst["seat_lift"] = 0.0
	_settle_lift(inst)
	# A remote avatar's tree has no other driver, so leave the pose node here.
	if inst.has("anim_tree") and is_instance_valid(inst["anim_tree"]):
		sl.RigTree.drive(inst["anim_tree"], inst["locomotion"])

func gesture_clip_of(instance_id: String) -> String:
	if not sl._instances.has(instance_id):
		return ""
	var loco = sl._instances[instance_id]["locomotion"]
	return loco.gesture_clip if loco.is_gesturing() else ""

## The swing an instance plays by its main hand: bare hands punch, an item whose equipment category swings the `tool`
## chain (axe, pick, shovel, hammer; Phase 296) uses the work swing, any other held item swings one-handed.
func attack_clip_of(instance_id: String) -> String:
	# Phase 280 — a hotbar item in the hand swings in place of the equipped main hand.
	var in_hand: String = sl._held.hand_of(instance_id)   # Phase 367: an empty box is bare hands
	return sl.RigTree.attack_clip_for(in_hand, GameData.ITEMS)

## Phase 294 — one rendered frame of a remote player's body from its `RemoteMotion` track: stand it at `pos` (feet,
## world metres), face `yaw`, and step its locomotion with the played-back `speed` (horizontal m/s), `grounded` and
## `velocity_y`, so the clip (idle, walk, run, fall) follows the ground it covers. A seated pose keeps its lift.
func drive_remote_body(instance_id: String, pos: Vector3, yaw: float, speed: float, grounded: bool, velocity_y: float, delta: float) -> bool:
	if not sl._instances.has(instance_id):
		return false
	var inst: Dictionary = sl._instances[instance_id]
	inst["remote_driven"] = true
	var root: Node3D = inst["root"]
	var rise: float = pos.y - (inst["position"] as Vector3).y if grounded and bool(inst.get("on_ground", false)) else 0.0
	inst["on_ground"] = grounded
	inst["position"] = pos
	root.position = pos + sl._origin.value
	root.rotation.y = yaw
	sl.update_locomotion(instance_id, speed, grounded, velocity_y, delta)
	apply_seat_lift(inst, root)
	if inst.has("anim_tree") and is_instance_valid(inst["anim_tree"]):
		sl.RigTree.drive(inst["anim_tree"], inst["locomotion"])
		track_body(inst, Vector3(-sin(yaw), 0.0, -cos(yaw)) * speed, yaw, rise, Vector2.ZERO, delta)
	return true

func set_character_position(instance_id: String, pos: Vector3) -> bool:
	if not sl._instances.has(instance_id):
		return false
	var inst: Dictionary = sl._instances[instance_id]
	inst["position"] = pos
	(inst["root"] as Node3D).position = pos + sl._origin.value + Vector3(0.0, float(inst.get("seat_lift", 0.0)), 0.0)
	return true

func get_character_yaw(instance_id: String) -> Variant:
	if not sl._instances.has(instance_id):
		return null
	return (sl._instances[instance_id]["root"] as Node3D).rotation.y

func trigger_hit(instance_id: String, stagger: bool = false, blow: bool = true) -> void:
	if sl._instances.has(instance_id):
		sl._instances[instance_id]["locomotion"].trigger_hit(stagger, blow)

## Phase 406 — see `CharacterSlice.push_body`. False when the body is dead or has no rig.
func push_body(instance_id: String, dir: Vector3, strength: float) -> bool:
	var inst: Dictionary = sl._instances.get(instance_id, {})
	var layer: Node = sl.RigTree.BodyLayer.of(inst.get("anim_tree", null))
	if layer == null or inst["locomotion"].get_state() == sl.Locomotion.State.DEATH:
		return false
	layer.push(dir, strength)
	return true

## Phase 406 — this frame's motion for the body layer. `velocity` is the horizontal one; `rise` is how far the ground
## moved the body up since the last frame while it stayed on it; `feet` is the ground under each foot, metres below it.
const STEP_M := 0.12          # less is a slope, which the body simply follows
const PLANT_SPEED := 0.4      # slower than this the body stands, and its feet find the ground
func track_body(inst: Dictionary, velocity: Vector3, yaw: float, rise: float, feet: Vector2, delta: float) -> void:
	var layer: Node = sl.RigTree.BodyLayer.of(inst.get("anim_tree", null))
	if layer == null:
		return
	layer.track(velocity, yaw, delta)
	if absf(rise) > STEP_M:
		layer.step_over(rise)
	var stands: bool = velocity.length() < PLANT_SPEED and inst["locomotion"].get_state() == sl.Locomotion.State.IDLE
	layer.plant(feet.x if stands else 0.0, feet.y if stands else 0.0)

## The worn set of an instance as { slot: item_key } (empty for an unknown id).
func get_equipment_set(instance_id: String) -> Dictionary:
	var out: Dictionary = {}
	if not sl._instances.has(instance_id):
		return out
	var eq: Dictionary = sl._instances[instance_id]["appearance"].get("equipment", {})
	for slot in eq:
		var entry: Variant = eq[slot]
		if entry is Dictionary:
			var item := str((entry as Dictionary).get("item", ""))
			if item != "" and str((entry as Dictionary).get("state", "equipped")) == "equipped":
				out[str(slot)] = item
	return out
