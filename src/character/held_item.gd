extends RefCounted
## Phase 280 — the hotbar item in the hand. Pure rules (what may be held, the rate limit) and the view
## that attaches the held item's mesh to `socket_weapon_r`. `sl` is the owning CharacterSlice.

const StationRules := preload("res://src/world/station_rules.gd")
const HoldablesData := preload("res://src/inventory/holdables.gd")   # by path: a boot with no import has no global classes
const SKILL_PREFIX := "skill:"
## The longest item id a held-item packet may carry.
const MAX_ID_CHARS := 64
## Held-item changes a player may make per RATE_WINDOW_MS; the rest are dropped.
const RATE_LIMIT := 6
const RATE_WINDOW_MS := 1000
const SOCKET := "socket_weapon_r"
## Edge of the box that stands in for an item without a model.
const FALLBACK_BOX := 0.25
## The longest side of a material or harvest output in the hand, m (Phase 403).
const HELD_STACK_M := 0.35
## Metadata keys a model resource may carry for its grip (offset in metres, rotation in degrees).
const GRIP_POS_META := "grip_pos"
const GRIP_ROT_META := "grip_rot"
## The node of an item model that marks its hand point.
const GRIP_NODE := "grip"
const GameDataReader := preload("res://src/core/game_data_reader.gd")
## Phase 280 — a station in the slot is carried, not held: shrunk so its longest edge is CARRY_EXTENT metres and
## held at the chest, in front of the body between both hands (follow-up #719), never a full-size station.
const CARRY_SOCKET := "socket_chest"
const CARRY_EXTENT := 0.45

var sl: Node

## instance id -> { node: MeshInstance3D, item: String } of the mesh in the hand.
var _held: Dictionary = {}

func _init(slice: Node = null) -> void:
	sl = slice

## Whether `item_id` may be held: an item or a block of the fabric, never a skill entry or an unknown id.
static func holdable(item_id: String, items: Dictionary, materials: Dictionary) -> bool:
	if item_id == "" or item_id.length() > MAX_ID_CHARS or item_id.begins_with(SKILL_PREFIX):
		return false
	return items.has(item_id) or materials.has(item_id)

## Whether a player whose recent change times are `stamps` (msec, oldest first) may change again at `now`.
## Returns the pruned list with `now` appended, or an empty array when the change is over the limit.
static func admit(stamps: Array, now: int) -> Array:
	var kept: Array = []
	for t in stamps:
		if now - int(t) < RATE_WINDOW_MS:
			kept.append(t)
	if kept.size() >= RATE_LIMIT:
		return []
	kept.append(now)
	return kept

## Show `item_id` in the instance's hand. Phase 367: "" is an empty hand (an empty hotbar box), the worn main hand
## hidden too. False for an unknown instance.
func set_held(instance_id: String, item_id: String) -> bool:
	return _show_hand(instance_id, item_id, true)

## Whether the hand was chosen (`set_held`, from the hotbar or the host's sync): then `held_item_of` is the hand, "" an
## empty one. An instance never given a hand (a body built before any selection) falls back to its worn main hand.
func hand_chosen(instance_id: String) -> bool:
	return bool(_held.get(instance_id, {}).get("chosen", false))

## What the instance has in its hand: the chosen item ("" empty), else the worn main hand when none was chosen.
func hand_of(instance_id: String) -> String:
	if hand_chosen(instance_id):
		return held_item_of(instance_id)
	if not sl._instances.has(instance_id):
		return ""
	return str(sl._instances[instance_id]["equipment"].get("MainHand", {}).get("item_id", ""))

func _show_hand(instance_id: String, item_id: String, chosen: bool) -> bool:
	if not sl._instances.has(instance_id):
		return false
	_clear_mesh(instance_id)
	var inst: Dictionary = sl._instances[instance_id]
	var main: Dictionary = inst["equipment"].get("MainHand", {})
	var main_node: Node3D = main.get("node", null)
	var main_item := str(main.get("item_id", ""))
	# Phase 356 fix — worn gear hangs on the procedural skeleton, which a rig scene hides: on a rig body this view
	# draws whatever is in the hand itself, the worn main hand included (an empty box shows the main hand, Phase 309).
	var on_scene := scene_skeleton(inst) != null
	# Phase 367 — a chosen empty hand shows nothing; only a body never given a hand shows its worn main hand.
	var shown := main_item if item_id == "" and on_scene and not chosen else item_id
	# The held item replaces the equipped main hand only while it is something else (on a rig body, always).
	var replaces: bool = shown != "" and (shown != main_item or on_scene)
	var hides_worn: bool = replaces or (chosen and item_id == "")
	if main_node != null and is_instance_valid(main_node):
		# Only a mesh this view hid is shown again: LOD or a rig may keep the worn mesh hidden for its own reasons.
		if hides_worn and main_node.visible:
			main_node.visible = false
			main_node.set_meta("held_hid", true)
		elif not hides_worn and main_node.has_meta("held_hid"):
			main_node.remove_meta("held_hid")
			main_node.visible = true
	if not replaces:
		if chosen:
			_held[instance_id] = { "node": null, "item": item_id, "chosen": true }
		return true
	var rig = inst["rig"]
	var props: Dictionary = inst["appearance"].get("proportions", {})
	var model: Mesh = sl._item_model(shown) if sl.render_visuals else null
	var mesh: MeshInstance3D
	if model != null:
		mesh = MeshInstance3D.new()
		mesh.mesh = model
		sl._finish_part(mesh, 0, { "own_colour": true })   # Phase 405 — its parts' own colours, as in the world
		mesh.set_meta("item_model", shown)
	else:
		mesh = sl._make_box(Vector3(FALLBACK_BOX, FALLBACK_BOX, FALLBACK_BOX), 0)
	mesh.name = "Held"
	var carried := StationRules.is_station_item(shown)
	var socket: String = CARRY_SOCKET if carried else SOCKET
	var bone: String = rig.socket_to_bone(socket)
	var offset: Vector3 = sl._socket_offset(rig, socket, props) - rig.get_bone_global_rest(bone)
	var grip := grip_of(model)
	if model != null and not model.has_meta(GRIP_POS_META):
		grip["pos"] = -grip_point(shown)
	if carried:
		# Centred on the chest and pushed forward to the hands' reach; no grip (both hands hold the body).
		var s := carry_scale(mesh.get_aabb().size)
		mesh.scale = Vector3(s, s, s)
		var forward: float = sl._socket_offset(rig, SOCKET, props).z
		grip = { "pos": Vector3(0.0, 0.0, forward) - mesh.get_aabb().get_center() * s, "rot": Vector3.ZERO }
	var in_palm: Vector3 = grip["pos"]
	if model != null and not carried and not GameData.ITEMS.has(shown) and HoldablesData.ids().has(shown):
		# Phase 403 — a log, a hide, a heap of soil has a ground model and no grip: held by its middle, at a hand's size.
		var size := mesh.get_aabb().size
		var k := minf(1.0, HELD_STACK_M / maxf(size.x, maxf(size.y, size.z)))
		mesh.scale = Vector3(k, k, k)
		in_palm = -mesh.get_aabb().get_center()
		grip["pos"] = in_palm * k
	mesh.rotation_degrees = grip["rot"]
	# Phase 356 fix — a rig scene (the glTF body, public placeholder included) hides the procedural body and its
	# skeleton: the item hangs on the scene's own bone, so it shows and follows the clips. The procedural rig
	# is the fallback for a body with no rig scene (or a scene without the bone).
	if not _attach_to_scene(inst, mesh, socket, bone, offset + grip["pos"], in_palm, hold_of(shown)):
		rig.attach(socket, mesh, "SKINNED", offset + grip["pos"])
		mesh.rotation_degrees = grip["rot"]
	if carried:
		mesh.set_meta("carried", true)
	_held[instance_id] = { "node": mesh, "item": item_id, "chosen": chosen }
	return true

## Name of the bone attachment a held item hangs from on a rig scene's skeleton.
const SCENE_ATTACH := "HeldSocket"

## Phase 356 fix — the skeleton of the instance's rig scene (`inst["rig_node"]`, set by `attach_rig`), null when the body
## has no rig scene or the scene no skeleton.
static func scene_skeleton(inst: Dictionary) -> Skeleton3D:
	var scene: Variant = inst.get("rig_node", null)
	if scene == null or not is_instance_valid(scene):
		return null
	for n in (scene as Node).find_children("*", "Skeleton3D", true, false):
		return n as Skeleton3D
	return null

## Phase 356 fix — hang `mesh` from `bone` of the rig scene's skeleton. A tool in the hand is set in the hand bone's own
## frame (`in_hand`, with the model's `grip_pos`), so it turns with the hand. Anything else (a carried station on the
## chest) keeps `local`, the offset the procedural rig would give it from that bone (its bones carry no rotation, so the
## offset and the mesh's rotation are in the body root's axes), and that orientation at rest, whatever the scene bone's
## axes or the scene's import scale. False (nothing attached) when there is no scene skeleton or it lacks the bone.
func _attach_to_scene(inst: Dictionary, mesh: MeshInstance3D, socket: String, bone: String, local: Vector3,
		grip_pos := Vector3.ZERO, hold := {}) -> bool:
	var skel := scene_skeleton(inst)
	if skel == null or bone == "":
		return false
	var idx := skel.find_bone(bone)
	if idx == -1:
		return false
	var bone_rest: Transform3D = to_root(skel, inst["root"]) * skel.get_bone_global_rest(idx)
	var att := BoneAttachment3D.new()
	att.name = SCENE_ATTACH
	att.bone_name = bone
	skel.add_child(att)
	att.add_child(mesh)
	if socket == SOCKET:
		mesh.transform = in_hand(mesh.transform.basis, grip_pos, bone_rest.basis.get_scale().x, hold)
	else:
		mesh.transform = bone_rest.affine_inverse() * Transform3D(mesh.transform.basis, bone_rest.origin + local)
	mesh.set_meta("deformation_mode", "SKINNED")
	mesh.set_meta("socket", socket)
	mesh.set_meta("attached_bone", bone)
	return true

## Distance (metres, along the hand bone) from the wrist to the palm, where the grip sits.
const PALM := 0.06
## How a thing that is no hand tool (a material, food, a book) sits in the hand; tools have their own grip in the fabric.
const LOOSE_HOLD := { "tilt": 40.0, "face": "swing", "out": 0.0 }

## Phase 381 — the fabric's grip of an item's archetype (`shape.grip`: { at, tilt, face, out }), or LOOSE_HOLD.
static func hold_of(item_id: String) -> Dictionary:
	var res: Resource = GameData.ITEMS.get(item_id, null)
	var shape: Dictionary = GameDataReader.json_field(res, "shape", {}) if res != null else {}
	return shape.get("grip", LOOSE_HOLD)

## item id -> the `grip` node's position in its model (zero without one), read once per item.
static var _grip_points: Dictionary = {}

## Phase 381 — the point of the item's model the palm holds: its `grip` node, which the generator puts at the fabric's
## `at` and a production model puts at its own hand point.
static func grip_point(item_id: String) -> Vector3:
	if not _grip_points.has(item_id):
		var key: String = AssetOverlay.item_model_key(item_id)
		var at: Variant = AssetOverlay.load_marker(key, GRIP_NODE) if AssetOverlay.has_key("meshes", key) else null
		_grip_points[item_id] = at if at is Vector3 else Vector3.ZERO
	return _grip_points[item_id]

## The directions of a held model's axes in the hand bone's frame. In the glTF rig +Y runs from the wrist out past the
## fingers, +Z faces forward and +X away from the body while the arm hangs. The model's +Y (shaft, head end) leans
## `tilt` from the forearm's line towards the front; its +Z faces the way a swing comes down, the other way, or out.
static func hold_basis(hold: Dictionary) -> Basis:
	var t := deg_to_rad(float(hold.get("tilt", LOOSE_HOLD["tilt"])))
	var up := Vector3(0.0, cos(t), sin(t))
	var face := Vector3(0.0, sin(t), -cos(t))
	match str(hold.get("face", "swing")):
		"back": face = -face
		"out": face = Vector3.RIGHT
	return Basis(up.cross(face), up, face)

## Phase 356 fix, Phase 381 — where a tool sits in the rig scene's hand, in the hand bone's own frame: turned by its
## `hold`, its grip point on the palm, `out` metres off the body. `grip` is the model's own grip (rotation, and the
## offset that brings its grip point to the origin); `bone_scale` undoes the scene's import scale.
static func in_hand(grip: Basis, grip_pos: Vector3, bone_scale: float, hold := {}) -> Transform3D:
	var turn := hold_basis(hold)
	var s := 1.0 / bone_scale if bone_scale > 0.0 else 1.0
	var palm := Vector3(float(hold.get("out", 0.0)), PALM, 0.0)
	return Transform3D(turn.scaled(Vector3(s, s, s)) * grip, (palm + turn * (grip * grip_pos)) * s)

## The transform from `node`'s space to `root`'s, by walking the parents (no scene tree needed).
static func to_root(node: Node, root: Node) -> Transform3D:
	var t := Transform3D.IDENTITY
	var n: Node = node
	while n != null and n != root:
		if n is Node3D:
			t = (n as Node3D).transform * t
		n = n.get_parent()
	return t

## Uniform scale that shrinks a carried station whose bounds are `size` so its longest edge is CARRY_EXTENT (never grows it).
static func carry_scale(size: Vector3) -> float:
	var longest := maxf(size.x, maxf(size.y, size.z))
	return 1.0 if longest <= CARRY_EXTENT else CARRY_EXTENT / longest

## The grip of a model from its resource metadata: { pos: Vector3, rot: Vector3 }, zero when it has none.
static func grip_of(model: Mesh) -> Dictionary:
	var pos := Vector3.ZERO
	var rot := Vector3.ZERO
	if model != null:
		var p: Variant = model.get_meta(GRIP_POS_META) if model.has_meta(GRIP_POS_META) else null
		var r: Variant = model.get_meta(GRIP_ROT_META) if model.has_meta(GRIP_ROT_META) else null
		if p is Vector3:
			pos = -(p as Vector3)   # the grip point goes to the hand: move the model by its negative
		if r is Vector3:
			rot = r
	return { "pos": pos, "rot": rot }

## The worn main hand or the body changed: show the right mesh again (the new worn mesh starts visible). A chosen empty
## hand stays empty (Phase 367); a body never given a hand shows its worn main hand (on a rig body, drawn by this view).
func refresh(instance_id: String) -> void:
	_show_hand(instance_id, held_item_of(instance_id), hand_chosen(instance_id))

func held_item_of(instance_id: String) -> String:
	return str(_held.get(instance_id, {}).get("item", ""))

func held_node_of(instance_id: String) -> Node3D:
	var n: Variant = _held.get(instance_id, {}).get("node", null)
	return n if n != null and is_instance_valid(n) else null

func _clear_mesh(instance_id: String) -> void:
	var node: Variant = _held.get(instance_id, {}).get("node", null)
	if node != null and is_instance_valid(node):
		var parent: Node = (node as Node).get_parent()
		if parent != null:
			parent.remove_child(node)
		(node as Node).free()
		# The bone attachment made for the held item goes too, so switching items never piles up empty sockets.
		if parent is BoneAttachment3D and parent.get_child_count() == 0 and parent.get_parent() != null:
			parent.get_parent().remove_child(parent)
			parent.free()
	_held.erase(instance_id)

## The instance is going away: its held mesh goes with the rig, only the record is dropped.
func forget(instance_id: String) -> void:
	_held.erase(instance_id)
