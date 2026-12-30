extends RefCounted
## Phase 405 — worn gear on a rig scene. The equipment `CharacterSlice` attaches hangs on the procedural skeleton, which a
## rig scene hides, so a helmet, a cape, a chestplate and a shield were never drawn on a player. This view draws them on the
## scene's own bones, each fitted to the body that wears it: an item's model is one size for everyone, the box it is fitted
## to comes from the wearer's bones and head. The main hand is `HeldItem`'s. Pure view: it reads the equipment records and
## changes none of them.

const AvatarBuilder := preload("res://src/character/avatar_builder.gd")
const RigLod := preload("res://src/character/rig_lod.gd")
const SOCKET_NODE := "WornSocket"
const NODE_PREFIX := "Worn_"
## Where each slot hangs. A slot not named here (or an item without a model) draws nothing.
const BONES := { "Head": "Head", "Chest": "Chest", "Cape": "Chest", "OffHand": "Hand_L" }
## The helmet's lower rim and top, as shares of the head's height, and its width over the head's. The rim is on the brow.
const HELMET_RIM := 0.56
const HELMET_TOP := 1.16
const HELMET_WIDTH := 1.36
## Hair is cut this share of the head's height above the rim, where the helmet covers the cut.
const HAIR_CUT_ABOVE_RIM := 0.05
## Shares of the shoulder's distance from the middle: half the width of a chestplate and of a cape, the torso's depth.
const CHEST_HALF_WIDTH := 1.55
const CAPE_HALF_WIDTH := 1.35
const TORSO_DEPTH := 2.6
const SHIELD_SIZE := 3.1

## Redraw what `equipment` (slot -> record of `CharacterSlice._attach_equipment`) shows on the rig scene.
static func refresh(sl: Node, scene: Variant, equipment: Dictionary) -> void:
	if scene == null or not is_instance_valid(scene):
		return
	for old in (scene as Node).find_children(SOCKET_NODE + "*", "BoneAttachment3D", true, false):
		old.get_parent().remove_child(old)
		old.free()
	var skel: Skeleton3D = null
	for n in (scene as Node).find_children("*", "Skeleton3D", true, false):
		skel = n as Skeleton3D
		break
	if skel == null:
		return
	var covers_hair := false
	# Clothes change the body itself; an item drawn that way has no model of its own on top.
	var clothes := worn_outfit(equipment)
	var dressed := RigLod.wear(scene, clothes[1])
	for slot in equipment:
		var rec: Dictionary = equipment[slot]
		if dressed and slot == clothes[0]:
			continue
		if not BONES.has(slot) or skel.find_bone(BONES[slot]) == -1 or not str(rec.get("socket", "")) in _worn_sockets(slot):
			continue
		var model: Mesh = sl._item_model(str(rec.get("item_id", ""))) if sl.render_visuals else null
		if model == null:
			continue
		var node := MeshInstance3D.new()
		node.name = NODE_PREFIX + str(slot)
		node.mesh = model
		var opts: Dictionary = rec.get("opts", {})   # wear and glow, as on the procedural rig
		sl._finish_part(node, int(rec.get("base", 0)), opts.merged({ "own_colour": true }, true))
		node.set_meta("socket", rec["socket"])   # like every worn mesh: it does not move the nameplate
		var bone := skel.find_bone(BONES[slot])
		var att := BoneAttachment3D.new()
		att.name = SOCKET_NODE + str(slot)
		att.bone_name = BONES[slot]
		skel.add_child(att)
		att.add_child(node)
		node.transform = skel.get_bone_global_rest(bone).affine_inverse() * fit(str(slot), model.get_aabb(), measure(scene, skel))
		if slot == "Head" and (rec["def"].get("hideRegions", []) as Array).has("Hair"):
			covers_hair = true
	_cut_hair(scene, skel, covers_hair)

## The slot and outfit of the clothes worn in `equipment`, ["", ""] without any.
static func worn_outfit(equipment: Dictionary) -> Array:
	for slot in equipment:
		var rec: Dictionary = equipment[slot]
		var outfit := str((rec.get("def", {}) as Dictionary).get("outfit", ""))
		if outfit != "" and str(rec.get("socket", "")) in _worn_sockets(slot):
			return [slot, outfit]
	return ["", ""]

## The sockets that count as worn in a slot: a cape stored on the back or a shield slung there is not drawn on the arm.
static func _worn_sockets(slot: String) -> Array:
	match slot:
		"Head": return ["socket_head", "socket_face"]
		"Chest": return ["socket_chest"]
		"Cape": return ["socket_cape"]
	return ["socket_shield", "socket_weapon_l"]

## What the fit needs of a body, in its skeleton's space: joint heights, the shoulder's distance from the middle, the left
## hand, and the head's box (its own mesh, or the part of the body mesh above the Head joint).
static func measure(scene: Node, skel: Skeleton3D) -> Dictionary:
	var at := func(bone: String) -> Vector3:
		var i := skel.find_bone(bone)
		return skel.get_bone_global_rest(i).origin if i != -1 else Vector3.ZERO
	var head_at: Vector3 = at.call("Head")
	var head := AABB(head_at, Vector3.ZERO)
	var own := scene.find_child(AvatarBuilder.HEAD_NODE, true, false) as MeshInstance3D
	if own != null and own.mesh != null:
		head = own.transform * own.mesh.get_aabb()
		head.position += head_at
	else:
		for n in skel.find_children("*", "MeshInstance3D", false, false):
			var top: float = (n as MeshInstance3D).mesh.get_aabb().end.y
			var size := maxf(0.0, top - head_at.y)
			head = AABB(head_at + Vector3(-size * 0.5, 0.0, -size * 0.5), Vector3.ONE * size)
			break
	return { "hips": (at.call("Hips") as Vector3).y, "neck": (at.call("Neck") as Vector3).y,
		"shoulder": absf((at.call("Arm_R") as Vector3).x), "hand": at.call("Hand_L"), "head": head }

## Where a model whose bounds are `box` sits on a body of these measures, in the skeleton's space.
static func fit(slot: String, box: AABB, m: Dictionary) -> Transform3D:
	var shoulder: float = m["shoulder"]
	var hips: float = m["hips"]
	var torso: float = float(m["neck"]) - hips
	match slot:
		"Head":
			var head: AABB = m["head"]
			var centre := head.get_center()
			var size := Vector3(head.size.x * HELMET_WIDTH, head.size.y * (HELMET_TOP - HELMET_RIM), head.size.z * HELMET_WIDTH)
			return _into(box, AABB(Vector3(centre.x - size.x * 0.5, head.position.y + head.size.y * HELMET_RIM, centre.z - size.z * 0.5), size))
		"Chest":
			var half := shoulder * CHEST_HALF_WIDTH
			var deep := shoulder * TORSO_DEPTH
			return _into(box, AABB(Vector3(-half, hips + torso * 0.24, -deep * 0.5), Vector3(half * 2.0, torso * 0.80, deep)))
		"Cape":
			var wide := shoulder * CAPE_HALF_WIDTH
			return _into(box, AABB(Vector3(-wide, hips * 0.30, shoulder * TORSO_DEPTH * 0.40), Vector3(wide * 2.0, float(m["neck"]) - hips * 0.30, shoulder * 0.40)))
	# A shield: on the outside of the left hand, its face (+Z of the model) turned out and a little forward.
	var s := shoulder * SHIELD_SIZE / maxf(0.01, maxf(box.size.x, box.size.y))
	var turn := Basis(Vector3.UP, deg_to_rad(-108.0))
	return Transform3D(turn.scaled(Vector3.ONE * s), (m["hand"] as Vector3) + Vector3(-shoulder * 0.55, -shoulder * 0.1, 0.0)) \
		* Transform3D(Basis.IDENTITY, -box.get_center())

## The transform that carries the box `from` onto the box `to`.
static func _into(from: AABB, to: AABB) -> Transform3D:
	var s := Vector3(to.size.x / maxf(from.size.x, 0.001), to.size.y / maxf(from.size.y, 0.001), to.size.z / maxf(from.size.z, 0.001))
	return Transform3D(Basis.from_scale(s), to.get_center() - from.get_center() * s)

## A helmet hides the hair it covers, not the hair below it: the shader leaves out what is above the rim.
static func _cut_hair(scene: Node, _skel: Skeleton3D, covered: bool) -> void:
	var hair := AvatarBuilder.hair_node(scene)
	if hair == null:
		return
	var cut := 1000.0
	var head := scene.find_child(AvatarBuilder.HEAD_NODE, true, false) as MeshInstance3D
	if covered and head != null and head.mesh != null:
		var box := head.mesh.get_aabb()
		cut = box.position.y + box.size.y * (HELMET_RIM + HAIR_CUT_ABOVE_RIM) - hair.position.y / maxf(hair.scale.y, 0.001)
	hair.set_instance_shader_parameter("cut_above", cut)
	hair.visible = not covered or head != null   # a rig whose head is part of its body has nothing to measure the cut on
