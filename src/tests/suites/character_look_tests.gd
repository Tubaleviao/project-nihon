extends "res://src/tests/test_support.gd"
## Phase 405 — the look of the player's character: the shipped meshes measured against the ranges of
## `docs/art/character-style.md` ("Measured shape"), what sits on the head, what is in the hand, the triangle budgets, and
## the light steps and outline that the graphics option turns off.

const AvatarBuilder := preload("res://src/character/avatar_builder.gd")
const CharacterMaterial := preload("res://src/character/character_material.gd")
const CreationRules := preload("res://src/character/creation_rules.gd")
const CharacterSheet := preload("res://src/ui/character_sheet.gd")
const HeldItem := preload("res://src/character/held_item.gd")
const RigLod := preload("res://src/character/rig_lod.gd")
const RigTree := preload("res://src/character/rig_tree.gd")
const WornGear := preload("res://src/character/worn_gear.gd")

const STYLE_DOC := "res://docs/art/character-style.md"
const HEAD_KEY := "models/characters/heads/chibi_head_%s.glb.raw"
const EYES_KEY := "models/characters/eyes/%s_chibi_head_%s.glb.raw"
## The scalp in head-mesh units: this high all around, and this high behind, is under the hair of every style.
const SCALP_Y := 0.335
const NAPE_Y := 0.12
const MAX_HAIR_GAP := 0.05
## Hair lies at least this far above the skull: closer, the skull's edges come through it or flicker with it.
const MIN_HAIR_LIFT := 0.002
const GENDERS := ["masculine", "feminine"]
## What a character wears in each state of the document's "Measured shape": item per slot.
const STATES := { "plain": {}, "dressed": { "Chest": "NoviceTunic" } }
const OUTFIT := "novice"
const HAIR := { "masculine": "hair_m_crop", "feminine": "hair_f_bob" }

func register() -> void:
	_run_test("character look: both bodies measure inside the style document's ranges and differ by its margins (Phase 405)", _test_measured_shape)
	_run_test("character look: triangle counts are within the document's budget at every LOD, and a LOD keeps the outline (Phase 405)", _test_budgets)
	_run_test("character look: no scalp shows under any hair style, and none floats (Phase 405)", _test_no_scalp)
	_run_test("character look: every hair style has an outline of its own (Phase 405)", _test_hair_apart)
	_run_test("character look: the eyes of every style are half closed, the lid cuts the iris (Phase 405)", _test_eyes)
	_run_test("character look: every eye style is drawn on the head, and each looks unlike the others (Phase 405)", _test_eye_styles)
	_run_test("character look: with nothing equipped a shirt and shorts, hands and feet bare; clothes dress the body (Phase 405)", _test_plain_and_dressed)
	_run_test("character look: skin and eyes take the colours the player picked (Phase 405)", _test_colors)
	_run_test("character look: every helmet and beard sits on the head (Phase 405)", _test_helmet_and_beard)
	_run_test("character look: a held item is in the hand in every clip, and no clip sinks into the ground (Phase 405)", _test_clips)
	_run_test("character look: the bodies keep every bone, socket and clip of the default rig (Phase 405)", _test_rig_contract)
	_run_test("character look: the graphics option turns the light steps and the outline off and on (Phase 405)", _test_look_option)
	_run_test("character look: worn gear is drawn on the rig, on the doll too, and goes with the slot (Phase 405)", _test_worn_gear)
	_run_test("character look: the doll faces the player and fills its frame (Phase 405)", _test_doll_faces_the_player)
	_run_test("character look: a body away from the camera draws its LOD mesh (Phase 405)", _test_lod_mesh)
	_run_test("character look: a blow raises the guard, which then relaxes (Phase 405)", _test_combat_stance)

# --- Building and measuring --------------------------------------------------------------------------------------

func _slice() -> CharacterSlice:
	var ch := CharacterSlice.new()
	ch.render_visuals = true
	add_child(ch)
	return ch

func _body(ch: CharacterSlice, gender: String, hair := "") -> String:
	return ch.build_player_body({ "name": "Look", "gender": gender, "hair": hair if hair != "" else str(HAIR[gender]), "hairColor": 41 }, Vector3.ZERO)

func _scene(ch: CharacterSlice, iid: String) -> Node3D:
	return ch._instances[iid]["rig_node"]

func _skeleton(scene: Node) -> Skeleton3D:
	return scene.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D

func _skinned(scene: Node) -> MeshInstance3D:
	for n in scene.find_children("*", "MeshInstance3D", true, false):
		if (n as MeshInstance3D).skin != null:
			return n
	return null

## The skinned body as { pos, tris, bones, weights, names }: `bones` index into `names`, the skeleton's bone per skin bind.
func _skin(node: MeshInstance3D, mesh: Mesh = null) -> Dictionary:
	var arrays := (mesh if mesh != null else node.mesh).surface_get_arrays(0)
	var names: Array = []
	for i in node.skin.get_bind_count():
		var bound := node.skin.get_bind_name(i)
		names.append(str(bound) if bound != &"" else _skeleton(node.get_parent().get_parent()).get_bone_name(node.skin.get_bind_bone(i)))
	return { "pos": arrays[Mesh.ARRAY_VERTEX], "tris": arrays[Mesh.ARRAY_INDEX], "bones": arrays[Mesh.ARRAY_BONES], "weights": arrays[Mesh.ARRAY_WEIGHTS], "names": names }

## The bone that holds the largest share of a vertex.
func _owner(s: Dictionary, v: int) -> String:
	var best := 0
	for k in 4:
		if s["weights"][v * 4 + k] > s["weights"][v * 4 + best]:
			best = k
	return s["names"][s["bones"][v * 4 + best]]

## Half the width of the slice of the body at height `y`, over triangles owned by one of `bones`.
func _half_width(s: Dictionary, owners: PackedStringArray, y: float, bones: Array) -> float:
	var wide := 0.0
	var pos: PackedVector3Array = s["pos"]
	var tris: PackedInt32Array = s["tris"]
	for t in range(0, tris.size(), 3):
		if not bones.has(owners[tris[t]]):
			continue
		for e in 3:
			var a := pos[tris[t + e]]
			var b := pos[tris[t + (e + 1) % 3]]
			if (a.y - y) * (b.y - y) <= 0.0 and not is_equal_approx(a.y, b.y):
				wide = maxf(wide, absf(lerpf(a.x, b.x, (y - a.y) / (b.y - a.y))))
	return wide

func _bone_box(s: Dictionary, owners: PackedStringArray, bone: String) -> AABB:
	var box := AABB()
	var first := true
	for i in owners.size():
		if owners[i] == bone:
			box = AABB(s["pos"][i], Vector3.ZERO) if first else box.expand(s["pos"][i])
			first = false
	return box

## The body's measures, in shares of the whole figure's height (feet to the top of the bare head).
func _measure(scene: Node3D) -> Dictionary:
	var s := _skin(_skinned(scene))
	var owners := PackedStringArray()
	for v in (s["pos"] as PackedVector3Array).size():
		owners.append(_owner(s, v))
	var skel := _skeleton(scene)
	var joint := skel.get_bone_global_rest(skel.find_bone("Head")).origin.y
	var head := scene.find_child(AvatarBuilder.HEAD_NODE, true, false) as MeshInstance3D
	var box: AABB = head.transform * head.mesh.get_aabb()
	var tall := joint + box.end.y
	var torso := ["Hips", "Spine", "Chest", "Neck"]
	var waist := INF
	var shoulder := 0.0
	var hip := 0.0
	for i in 40:
		var y := 0.10 + i * 0.015
		if y > 0.485 and y < 0.56:
			waist = minf(waist, _half_width(s, owners, y, torso))
		if y > 0.58 and y < 0.68:
			shoulder = maxf(shoulder, _half_width(s, owners, y, torso + ["Arm_L", "Arm_R"]))
		if y < 0.46:
			hip = maxf(hip, _half_width(s, owners, y, ["Hips", "Leg_L", "Leg_R", "Shin_L", "Shin_R"]))
	var shoe := _bone_box(s, owners, "Foot_R")
	var hand := _bone_box(s, owners, "Hand_R")
	var hair := AvatarBuilder.hair_node(scene)
	var crown: float = (hair.transform * hair.mesh.get_aabb()).end.y
	return { "heads_tall": (joint + crown) / (crown - box.position.y), "shoulder": shoulder * 2.0 / tall, "waist": waist * 2.0 / tall,
		"hip": hip * 2.0 / tall, "shoe_width": shoe.size.x / tall, "shoe_length": shoe.size.z / tall, "hand": hand.size.z / tall,
		"waist_to_shoulder": waist / shoulder, "shoulder_to_hip": shoulder / hip }

## The rows of the document's table whose header starts with `| <first> |`: first cell -> the other cells.
func _doc_table(first: String) -> Dictionary:
	var out := {}
	var inside := false
	for line in FileAccess.get_file_as_string(STYLE_DOC).split("\n"):
		if line.begins_with("| %s |" % first):
			inside = true
		elif inside and not line.begins_with("|"):
			break
		elif inside and not line.begins_with("|---"):
			var cells: Array = Array(line.trim_prefix("|").trim_suffix("|").split("|")).map(func(c: String) -> String: return c.strip_edges())
			out[cells[0]] = cells.slice(1)
	return out

func _tris(mesh: Mesh) -> int:
	var n := 0
	for i in mesh.get_surface_count():
		n += (mesh.surface_get_arrays(i)[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	return n

## A mesh's triangles as one list of corners, moved by `to`.
func _corners(mesh: Mesh, to := Transform3D.IDENTITY) -> PackedVector3Array:
	var arrays := mesh.surface_get_arrays(0)
	var out := PackedVector3Array()
	for i in arrays[Mesh.ARRAY_INDEX]:
		out.append(to * arrays[Mesh.ARRAY_VERTEX][i])
	return out

## How far from `from` along `dir` the first triangle is, INF when there is none.
func _hit(corners: PackedVector3Array, from: Vector3, dir: Vector3) -> float:
	var best := INF
	for i in range(0, corners.size(), 3):
		var at: Variant = Geometry3D.ray_intersects_triangle(from, dir, corners[i], corners[i + 1], corners[i + 2])
		if at != null:
			best = minf(best, from.distance_to(at))
	return best

# --- The tests ---------------------------------------------------------------------------------------------------

func _test_measured_shape() -> void:
	var ch := _slice()
	var ranges := _doc_table("Measure")
	assert_eq(ranges.size(), 9, "the document lists nine measures")
	var margins := _doc_table("Difference")
	assert_eq(margins.size(), 2, "the document lists two margins")
	for state in STATES:
		var at: int = STATES.keys().find(state) * 2
		var got := {}
		for g in GENDERS:
			var iid := _body(ch, g)
			for slot in STATES[state]:
				assert_true(ch.apply_equipment(iid, slot, STATES[state][slot]), "%s wears %s" % [g, STATES[state][slot]])
			got[g] = _measure(_scene(ch, iid))
			assert_eq(got[g].size(), ranges.size(), "every measure has a range")
			for m in ranges:
				var v: float = got[g].get(m, -1.0)
				assert_true(v >= float(ranges[m][at]) and v <= float(ranges[m][at + 1]), "%s, %s: %s is %.3f, inside %s to %s" % [g, state, m, v, ranges[m][at], ranges[m][at + 1]])
		for m in margins:
			var apart: float = got["masculine"][m] - got["feminine"][m]
			assert_true(apart >= float(margins[m][0]), "%s: the bodies' %s differs by %.3f, at least %s" % [state, m, apart, margins[m][0]])
	ch.free()

func _test_budgets() -> void:
	var budget := _doc_table("Mesh")
	var checked := 0
	var bodies: Array = []
	for tag in ["m", "f"]:
		var plain := "models/characters/bodies/chibi_body_%s.glb.raw" % tag
		bodies.append(["body", plain])
		assert_true(RigLod.dressed_key(plain, OUTFIT) != plain, "%s has the outfit" % plain)
		bodies.append(["outfit", RigLod.dressed_key(plain, OUTFIT)])
	for pair in bodies:
		var key: String = pair[1]
		var full := AssetOverlay.load_mesh(key)
		assert_true(_tris(full) <= int(budget[pair[0]][0]), "%s: %d triangles" % [key, _tris(full)])
		var last := _tris(full)
		for level in [1, 2, 3]:
			var mesh := RigLod.mesh_for(key, level)
			assert_true(mesh != null, "%s has LOD %d" % [key, level])
			if mesh == null:
				continue
			assert_true(_tris(mesh) <= int(budget[pair[0]][level]) and _tris(mesh) < last, "%s LOD %d: %d triangles, budget %s" % [key, level, _tris(mesh), budget[pair[0]][level]])
			last = _tris(mesh)
			var a := full.get_aabb()
			var b := mesh.get_aabb()
			var off := maxf((a.position - b.position).abs()[(a.position - b.position).abs().max_axis_index()], (a.end - b.end).abs()[(a.end - b.end).abs().max_axis_index()])
			assert_true(off <= 0.04 * 0.94, "%s LOD %d keeps the outline (bounds %.3f m off)" % [key, level, off])
	for pair in [["head", "models/characters/heads/"], ["eyes", "models/characters/eyes/"], ["hair", "models/characters/hair/"], ["beard", "models/characters/beards/"]]:
		for key in AssetOverlay.manifest()["meshes"]:
			if str(key).begins_with(pair[1]):
				checked += 1
				var n := _tris(AssetOverlay.load_mesh(key))
				assert_true(n <= int(budget[pair[0]][0]), "%s: %d triangles, budget %s" % [key, n, budget[pair[0]][0]])
	assert_true(checked >= 27, "two heads, six eye styles on each, twelve hair styles and a beard are checked (%d)" % checked)

## Points of the bare skull that hair must cover, with the way out of the head at each: the middle of every triangle, and
## with `edges` points along its sides too, where the skull stands out most.
func _scalp(head: Mesh, edges := false) -> Array:
	var corners := _corners(head)
	var out: Array = []
	var seen := {}
	for i in range(0, corners.size(), 3):
		var points: Array = [(corners[i] + corners[i + 1] + corners[i + 2]) / 3.0]
		if edges:
			for side in 3:
				for t in [0.0, 0.25, 0.5, 0.75]:
					points.append(corners[i + side].lerp(corners[i + (side + 1) % 3], t))
		for p: Vector3 in points:
			var at := p.snappedf(0.0005)
			if not seen.has(at) and absf(p.x) < 0.17 and p.y < 0.399 and (p.y > SCALP_Y or (p.z > 0.09 and p.y > NAPE_Y)):
				seen[at] = true
				out.append([p, (p - Vector3(0.0, minf(p.y, 0.20), 0.01)).normalized()])
	return out

func _test_no_scalp() -> void:
	for tag in ["m", "f"]:
		var head := AssetOverlay.load_mesh(HEAD_KEY % tag)
		var scalp := _scalp(head, true)
		assert_true(scalp.size() >= 150, "the skull is sampled (%d points)" % scalp.size())
		for id in CreationRules.data().get("hairStyles"):
			var hair := _corners(AssetOverlay.load_mesh(AvatarBuilder.hair_key(str(id))))   # both anchors are at the same height
			var bare := 0
			var far := 0.0
			for s in scalp:
				var d := _hit(hair, s[0] + s[1] * MIN_HAIR_LIFT, s[1])
				if is_inf(d):
					bare += 1
				else:
					far = maxf(far, d + MIN_HAIR_LIFT)
			assert_eq(bare, 0, "%s on head %s: no bare scalp" % [id, tag])
			assert_true(far <= MAX_HAIR_GAP, "%s on head %s: the hair lies within %.3f m of the scalp" % [id, tag, far])

## The cells a style covers in a grid seen from the front and one seen from the side, as one set.
func _shadow(hair: Mesh) -> Dictionary:
	const CELL := 0.025
	var out := {}
	var corners := _corners(hair)
	for i in range(0, corners.size(), 3):
		var a := corners[i]
		var b := corners[i + 1]
		var c := corners[i + 2]
		var n := int(ceil(maxf(a.distance_to(b), maxf(b.distance_to(c), c.distance_to(a))) / (CELL * 0.7))) + 1
		for u in n + 1:
			for v in n + 1 - u:
				var p := a + (b - a) * (float(u) / n) + (c - a) * (float(v) / n)
				out[Vector3i(0, floori(p.x / CELL), floori(p.y / CELL))] = true
				out[Vector3i(1, floori(p.z / CELL), floori(p.y / CELL))] = true
	return out

func _test_hair_apart() -> void:
	const SHARED_MAX := 0.76   # the document's "Hair"
	for g in GENDERS:
		var shadows := {}
		for id in CreationRules.hair_options(g):
			shadows[id] = _shadow(AssetOverlay.load_mesh(AvatarBuilder.hair_key(id)))
		var ids := shadows.keys()
		assert_eq(ids.size(), 6, "%s has six styles" % g)
		for i in ids.size():
			for j in range(i + 1, ids.size()):
				var both := 0
				for cell in shadows[ids[i]]:
					both += 1 if shadows[ids[j]].has(cell) else 0
				var share: float = float(both) / (shadows[ids[i]].size() + shadows[ids[j]].size() - both)
				assert_true(share <= SHARED_MAX, "%s and %s share %.2f of their outline, at most %.2f" % [ids[i], ids[j], share, SHARED_MAX])

func _test_eyes() -> void:
	const OPEN_MAX := 0.65   # the document's "Head and face"
	for id: String in CreationRules.eye_options():
		for tag in ["m", "f"]:
			var arrays := AssetOverlay.load_mesh(EYES_KEY % [id, tag]).surface_get_arrays(0)
			var white := AABB()
			var iris := AABB()
			var seen := [false, false]
			for i in (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size():
				var p: Vector3 = arrays[Mesh.ARRAY_VERTEX][i]
				var c: Color = arrays[Mesh.ARRAY_COLOR][i]
				if p.x < 0.0:
					continue   # one eye of the two
				if c.a < 0.1 and c.g > 0.8:   # its own light colour: the white and the glints on it
					white = white.expand(p) if seen[0] else AABB(p, Vector3.ZERO)
					seen[0] = true
				elif c.a > 0.2 and c.a < 0.3:   # tinted by the eye colour
					iris = iris.expand(p) if seen[1] else AABB(p, Vector3.ZERO)
					seen[1] = true
			assert_true(seen[0] and seen[1], "%s on head %s has an iris in the eye colour" % [id, tag])
			assert_true(white.size.y <= white.size.x * OPEN_MAX, "%s on head %s: the eye is %.3f high and %.3f wide" % [id, tag, white.size.y, white.size.x])
			# The white reaches up to a raised outer corner, over the lid at the iris: a slanted eye may differ by that much.
			assert_true(iris.end.y > white.end.y - 0.013 and iris.size.x < white.size.x * 0.7, "%s on head %s: the lid cuts the iris, with white beside it" % [id, tag])

func _test_eye_styles() -> void:
	var ch := _slice()
	var ids := CreationRules.eye_options()
	assert_eq(ids.size(), 6, "six eye styles")
	for g in GENDERS:
		var look := { "name": "Look", "gender": g, "hair": str(HAIR[g]), "hairColor": 41 }
		var plain := _scene(ch, ch.build_player_body(look, Vector3.ZERO)).find_child(AvatarBuilder.EYES_NODE, true, false) as MeshInstance3D
		assert_true(plain != null, "%s: a look without an eye style has eyes" % g)
		var faces: Array = []
		for id: String in ids:
			var iid := ch.build_player_body(look.merged({ "eyes": id }), Vector3.ZERO)
			var scene := _scene(ch, iid)
			var head := scene.find_child(AvatarBuilder.HEAD_NODE, true, false) as MeshInstance3D
			var drawn := scene.find_children(AvatarBuilder.EYES_NODE, "MeshInstance3D", true, false)
			assert_eq(drawn.size(), 1, "%s with %s has one pair of eyes" % [g, id])
			var eyes := drawn[0] as MeshInstance3D
			assert_eq(eyes.transform, head.transform, "they move and scale with the head")
			assert_true(eyes.get_parent() == head.get_parent(), "on the same bone")
			var skin := _corners(head.mesh)
			var points: PackedVector3Array = eyes.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
			var off := 0.0
			for p in points:
				off = maxf(off, absf(p.z - (_hit(skin, Vector3(p.x, p.y, -1.0), Vector3(0, 0, 1)) - 1.0)))
			assert_true(off < 0.02, "%s lies on the face of %s (at most %.3f m from the skin)" % [id, g, off])
			assert_false(faces.has(points), "%s is not another style again" % id)
			faces.append(points)
			if id == CreationRules.default_eyes(g):
				assert_eq(points, plain.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX], "%s: without a choice they are the preset's" % g)
			ch.remove_character(iid)
	assert_eq(AvatarBuilder.eyes_key({ "eyes": "eyes_no_such" }, HEAD_KEY % "m"), EYES_KEY % [CreationRules.default_choice()["eyes"], "m"], "an unknown style is drawn as the default, not as a blank face")
	assert_eq(AvatarBuilder.eyes_key({ "eyes": ids[0] }, "models/characters/heads/no_such_head.glb.raw"), "", "a head without eyes of its size gets none")
	ch.free()

func _test_plain_and_dressed() -> void:
	var ch := _slice()
	for g in GENDERS:
		var iid := _body(ch, g)
		var scene := _scene(ch, iid)
		var node := _skinned(scene)
		var plain := node.mesh
		var s := _skin(node)
		var colors: PackedColorArray = plain.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
		var cloth := {}
		var covered := 0
		for v in colors.size():
			var bone := _owner(s, v)
			if colors[v].a < 0.1:
				cloth[colors[v].to_html(false)] = true
				covered += 1 if bone.get_slice("_", 0) in ["Hand", "Foot", "Forearm"] else 0
		assert_eq(cloth.size(), 2, "%s: two plain colours, the shirt's and the shorts'" % g)
		assert_eq(covered, 0, "%s: hands, forearms and feet are bare skin" % g)
		# Clothes redraw the body, at every distance, and come off again.
		assert_true(ch.apply_equipment(iid, "Chest", "NoviceTunic"), "%s puts the tunic on" % g)
		var key: String = ch._instances[iid]["rig_key"]
		assert_eq(node.mesh, RigLod.full_mesh(RigLod.dressed_key(key, OUTFIT)), "%s is drawn in the outfit" % g)
		assert_true(scene.find_child(WornGear.NODE_PREFIX + "Chest", true, false) == null, "with no box hung on top of it")
		RigLod.apply(scene, key, 1)
		assert_eq(node.mesh, RigLod.mesh_for(RigLod.dressed_key(key, OUTFIT), 1), "from afar too")
		assert_true(ch.apply_equipment(iid, "Chest", "VeilsteelChestplate"), "%s changes into armour" % g)
		assert_eq(node.mesh, plain, "armour goes over the plain body")
		assert_true(ch.apply_equipment(iid, "Chest", "NoviceTunic") and ch.clear_equipment(iid, "Chest"), "%s takes the tunic off" % g)
		assert_eq(node.mesh, plain, "%s has the shirt and shorts again" % g)
	assert_eq(RigLod.dressed_key("models/no_such_rig.glb.raw", OUTFIT), "models/no_such_rig.glb.raw", "a rig without the outfit stays as it is")
	# The doll is dressed the same way.
	var recipe: Dictionary = ch.creation_recipe({ "gender": "feminine", "hair": "hair_f_bob", "hairColor": 41 })
	recipe["equipment"] = { "Chest": { "item": "NoviceTunic", "state": "equipped" } }
	var doll: Dictionary = ch.build_avatar("look_doll", recipe)
	assert_eq(_skinned(doll["rig_node"]).mesh, RigLod.full_mesh(RigLod.dressed_key(doll["rig_key"], OUTFIT)), "the doll wears the clothes")
	(doll["root"] as Node).free()
	ch.free()

func _test_colors() -> void:
	var ch := _slice()
	for g in GENDERS:
		var look := { "name": "Look", "gender": g, "hair": str(HAIR[g]), "hairColor": 41, "skinColor": 40, "eyeColor": 157 }
		var iid := ch.build_player_body(look, Vector3.ZERO)
		var scene := _scene(ch, iid)
		var head := scene.find_child(AvatarBuilder.HEAD_NODE, true, false) as MeshInstance3D
		var eyes := scene.find_child(AvatarBuilder.EYES_NODE, true, false) as MeshInstance3D
		for node: MeshInstance3D in [head, _skinned(scene)]:
			assert_eq(node.get_instance_shader_parameter("base_index"), 40, "%s: %s has the skin colour" % [g, node.name])
		assert_eq([eyes.get_instance_shader_parameter("secondary_index"), eyes.get_instance_shader_parameter("primary_index")], [157, 41], "%s: the iris has the eye colour, the brows the hair's" % g)
		# In clothes the hands are gloved and the face is not: the colour stays on the same node.
		ch.apply_equipment(iid, "Chest", "NoviceTunic")
		assert_eq(_skinned(scene).get_instance_shader_parameter("base_index"), 40, "%s: and keeps it when dressed" % g)
	ch.free()

func _test_helmet_and_beard() -> void:
	var ch := _slice()
	var helmets: Array = GameData.ITEMS.keys().filter(func(id): return str(ch._equipment_def(id).get("slot", "")) == "Head")
	assert_true(not helmets.is_empty(), "there is a helmet to wear")
	for g in GENDERS:
		var iid := _body(ch, g)
		var scene := _scene(ch, iid)
		var head := scene.find_child(AvatarBuilder.HEAD_NODE, true, false) as MeshInstance3D
		var hair := AvatarBuilder.hair_node(scene)
		for id in helmets:
			assert_true(ch.apply_equipment(iid, "Head", id), "%s wears %s" % [g, id])
			var worn := scene.find_child(WornGear.NODE_PREFIX + "Head", true, false) as MeshInstance3D
			assert_true(worn != null, "%s: %s is drawn" % [g, id])
			if worn == null:
				continue
			assert_eq((worn.get_parent() as BoneAttachment3D).bone_name, "Head", "%s follows the head" % id)
			# In head space: the Head bone has no rest rotation, and both nodes hang from it.
			var shell := _corners(worn.mesh, head.transform.affine_inverse() * worn.transform)
			var rim: float = (head.transform.affine_inverse() * worn.transform * worn.mesh.get_aabb()).position.y
			var open := 0
			for s in _scalp(head.mesh):
				if s[0].y > rim + 0.02 and is_inf(_hit(shell, s[0] - s[1] * 0.002, s[1])):
					open += 1
			assert_eq(open, 0, "%s: no scalp shows through %s" % [g, id])
			var face := 0.132 + 0.05   # the top of the eyes, `chibi_shapes.head_parts`
			assert_true(rim > face and rim < 0.30, "%s: the rim of %s is on the brow (%.3f)" % [g, id, rim])
			var cut: float = hair.get_instance_shader_parameter("cut_above")
			assert_true(cut > rim and cut < rim + 0.05 and hair.visible, "%s: the hair is cut just inside %s (%.3f, rim %.3f)" % [g, id, cut, rim])
		assert_true(ch.clear_equipment(iid, "Head"), "the helmet comes off")
		assert_true(scene.find_child(WornGear.NODE_PREFIX + "Head", true, false) == null, "and is no longer drawn")
		assert_true(float(hair.get_instance_shader_parameter("cut_above")) > 100.0, "the hair is whole again")
	var beards := 0
	for key in AssetOverlay.manifest()["meshes"]:
		if not str(key).begins_with("models/characters/beards/"):
			continue
		beards += 1
		var iid := _body(ch, "masculine")
		var scene := _scene(ch, iid)
		var node := AvatarBuilder.attach_beard(ch, scene, { "beard": str(key).get_file().trim_suffix(".glb.raw"), "beardColor": 7 })
		assert_true(node != null, "%s is drawn" % key)
		if node == null:
			continue
		var head := scene.find_child(AvatarBuilder.HEAD_NODE, true, false) as MeshInstance3D
		assert_eq(node.transform, head.transform, "the beard moves and scales with the head")
		assert_eq(node.get_instance_shader_parameter("base_index"), 7, "the beard has the beard colour")
		var skin := _corners(head.mesh)
		var chin := 0
		var loose := 0
		var corners := _corners(node.mesh)
		var seen := {}
		for p in corners:
			if seen.has(p):
				continue
			seen[p] = true
			chin += 1 if p.y < 0.06 and p.z < -0.05 else 0
			assert_true(p.y < 0.132, "the beard stays under the eyes (%s)" % p)
		# Every part of the beard starts under the skin: from its inside there is head close by.
		for i in range(0, corners.size(), 3):
			var c := (corners[i] + corners[i + 1] + corners[i + 2]) / 3.0
			var inward := (Vector3(0.0, 0.15, 0.0) - c).normalized()
			if _hit(skin, c - inward * 0.03, inward) > 0.03 + 0.06:
				loose += 1
		assert_true(chin > 0, "the beard covers the chin")
		assert_eq(loose, 0, "no part of the beard hangs away from the face")
	assert_true(beards > 0, "there is a beard")
	ch.free()

func _test_clips() -> void:
	var ch := _slice()
	for g in GENDERS:
		for outfit in ["", OUTFIT]:
			_check_clips(ch, g, outfit)
	ch.free()

## Every clip on one body, plain or in an outfit: the grip stays in the hand and nothing sinks into the ground.
func _check_clips(ch: CharacterSlice, g: String, outfit: String) -> void:
	const GRIP_TO_PALM := 0.05
	const SINK := 0.03
	var who := g if outfit == "" else "%s in %s" % [g, outfit]
	var iid := _body(ch, g)
	var scene := _scene(ch, iid)
	var skel := _skeleton(scene)
	# The coarse body has the same outline and a fifth of the vertices.
	var s := _skin(_skinned(scene), RigLod.mesh_for(RigLod.dressed_key(ch._instances[iid]["rig_key"], outfit), 2))
	var pos: PackedVector3Array = s["pos"]
	var owners := PackedStringArray()
	for v in pos.size():
		owners.append(_owner(s, v))
	var palm := _bone_box(s, owners, "Hand_R").get_center()
	ch.set_held_item(iid, "FerriteShortSword")
	var held := scene.find_child("Held", true, false) as MeshInstance3D
	assert_true(held != null, "%s: the sword is in the hand" % who)
	var handle: Vector3 = held.transform * HeldItem.grip_point("FerriteShortSword")
	var player := scene.find_child("AnimationPlayer", true, false) as AnimationPlayer
	(ch._instances[iid]["anim_tree"] as AnimationTree).active = false
	for clip in player.get_animation_list():
		skel.reset_bone_poses()
		var low := INF
		var off := 0.0
		for k in 5:
			player.play(clip)
			player.seek(player.get_animation(clip).length * k / 4.0, true)
			skel.force_update_all_bone_transforms()
			var turn: Array = []
			for b in s["names"]:
				var i := skel.find_bone(b)
				turn.append(skel.get_bone_global_pose(i) * skel.get_bone_global_rest(i).affine_inverse())
			for v in pos.size():
				var y := 0.0
				for w in 4:
					if s["weights"][v * 4 + w] > 0.0:
						y += (turn[s["bones"][v * 4 + w]] * pos[v]).y * s["weights"][v * 4 + w]
				low = minf(low, y)
			var hand := skel.find_bone("Hand_R")
			off = maxf(off, (skel.get_bone_global_pose(hand) * skel.get_bone_global_rest(hand).affine_inverse() * palm).distance_to(skel.get_bone_global_pose(hand) * handle))
		assert_true(off <= GRIP_TO_PALM, "%s, %s: the grip is %.3f m from the middle of the hand" % [who, clip, off])
		if clip != "fall":   # in the air
			assert_true(low >= -SINK, "%s, %s: the lowest point is %.3f m" % [who, clip, low])

func _test_rig_contract() -> void:
	var names := func(scene: Node) -> Array:
		var skel := _skeleton(scene)
		return range(skel.get_bone_count()).map(func(i): return "%s<%s" % [skel.get_bone_name(i), skel.get_bone_name(skel.get_bone_parent(i)) if skel.get_bone_parent(i) >= 0 else ""])
	var clips := func(scene: Node) -> Dictionary:
		var out := {}
		var player := scene.find_child("AnimationPlayer", true, false) as AnimationPlayer
		for c in player.get_animation_list():
			out[str(c)] = player.get_animation(c).length
		return out
	var base := AssetOverlay.load_rig_scene("models/player_rig.glb.raw")
	var want_clips: Dictionary = clips.call(base)
	for tag in ["m", "f"]:
		var scene := AssetOverlay.load_rig_scene("models/characters/bodies/chibi_body_%s.glb.raw" % tag)
		assert_eq(names.call(scene), names.call(base), "body %s has the bones of the default rig" % tag)
		var got: Dictionary = clips.call(scene)
		for c in want_clips:
			assert_true(got.has(c) and absf(got.get(c, 0.0) - want_clips[c]) < 0.001, "body %s has %s, as long" % [tag, c])
		scene.free()
	for c in RigTree.LOOPING_CLIPS:
		assert_true(want_clips.has(c), "the looping clip %s exists" % c)
	base.free()

func _test_look_option() -> void:
	var old: Variant = ProjectSettings.get_setting(CharacterMaterial.LOOK_SETTING, true)
	var ch := _slice()
	var iid := _body(ch, "masculine")
	ch.apply_equipment(iid, "Head", "FerriteHelmet")
	ch.set_held_item(iid, "FerriteShortSword")
	var drawn: Array = _scene(ch, iid).find_children("*", "MeshInstance3D", true, false)
	assert_true(drawn.size() >= 5, "body, head, hair, helmet and sword are drawn (%d)" % drawn.size())
	for on in [false, true]:
		ProjectSettings.set_setting(CharacterMaterial.LOOK_SETTING, on)
		CharacterMaterial.refresh_look()
		for n in drawn:
			var mat := (n as MeshInstance3D).material_override as ShaderMaterial
			assert_eq(mat.shader.code.contains("#define TOON"), on, "%s: light steps %s" % [n.name, "on" if on else "off"])
			assert_eq(mat.next_pass != null, on, "%s: outline %s" % [n.name, "on" if on else "off"])
	assert_false(CharacterMaterial.SHADER.code.contains("#define TOON"), "the shader in the file has no light steps by itself")
	assert_true(CharacterMaterial.SHADER.code.contains("#ifdef TOON"), "they are a part of it")
	# Creatures keep the plain look whatever the option says.
	assert_true(CharacterMaterial.creature_material(ch._palette_colors()).next_pass == null, "a creature has no outline")
	ProjectSettings.set_setting(CharacterMaterial.LOOK_SETTING, old)
	CharacterMaterial.refresh_look()
	ch.free()

func _test_worn_gear() -> void:
	const GEAR := { "Head": "FerriteHelmet", "Cape": "DuskfiberCloak", "Chest": "VeilsteelChestplate", "OffHand": "FerriteShield" }
	var ch := _slice()
	for g in GENDERS:
		var iid := _body(ch, g)
		var scene := _scene(ch, iid)
		var skel := _skeleton(scene)
		var head := scene.find_child(AvatarBuilder.HEAD_NODE, true, false) as MeshInstance3D
		var body := _skinned(scene).mesh.get_aabb().merge(skel.get_bone_global_rest(skel.find_bone("Head")) * head.transform * head.mesh.get_aabb())
		for slot in GEAR:
			assert_true(ch.apply_equipment(iid, slot, GEAR[slot]), "%s wears %s" % [g, GEAR[slot]])
			var node := scene.find_child(WornGear.NODE_PREFIX + slot, true, false) as MeshInstance3D
			assert_true(node != null and node.is_visible_in_tree(), "%s: %s is drawn on the rig" % [g, GEAR[slot]])
			var box: AABB = skel.get_bone_global_rest(skel.find_bone(WornGear.BONES[slot])) * node.transform * node.mesh.get_aabb()
			assert_true(body.grow(0.16).encloses(box), "%s: %s is the size of its wearer (%s in %s)" % [g, slot, box, body])
			if slot == "Cape":
				assert_true(box.position.z > 0.0, "the cape hangs behind")
		for slot in GEAR:
			assert_true(ch.clear_equipment(iid, slot), "%s takes off %s" % [g, slot])
			assert_true(scene.find_child(WornGear.NODE_PREFIX + slot, true, false) == null, "%s: %s is gone" % [g, slot])
	# The creation screen's and the Character window's doll is built apart, equipment and all.
	var recipe: Dictionary = ch.creation_recipe({ "gender": "masculine", "hair": "hair_m_crop", "hairColor": 41 })
	recipe["equipment"] = { "Head": { "item": "FerriteHelmet", "state": "equipped" } }
	var doll: Dictionary = ch.build_avatar("look_doll", recipe)
	assert_true((doll["rig_node"] as Node).find_child(WornGear.NODE_PREFIX + "Head", true, false) != null, "the doll wears its helmet")
	(doll["root"] as Node).free()
	var worn_id := _body(ch, "masculine")
	ch.apply_equipment(worn_id, "Head", "FerriteHelmet")
	var rec: Dictionary = ch._instances[worn_id]["equipment"]["Head"]
	rec["opts"]["wear"] = 0.75
	WornGear.refresh(ch, _scene(ch, worn_id), ch._instances[worn_id]["equipment"])
	var helmet := _scene(ch, worn_id).find_child(WornGear.NODE_PREFIX + "Head", true, false) as MeshInstance3D
	assert_eq(float(helmet.get_instance_shader_parameter("wear")), 0.75, "worn gear shows its wear")
	var arrays := BoxMesh.new().get_mesh_arrays()
	var plain := ArrayMesh.new()
	plain.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var part := MeshInstance3D.new()
	part.mesh = plain
	CharacterMaterial.apply_instance(part, 3, { "own_colour": true })
	assert_eq(float(part.get_instance_shader_parameter("own_colour")), 0.0, "a model without colours keeps its tint")
	part.free()
	ch.free()

func _test_doll_faces_the_player() -> void:
	var ch := _slice()
	var doll := CharacterSheet.Doll.new()
	add_child(doll)
	doll.rebuild(ch.build_avatar("look_doll", ch.creation_recipe({ "gender": "feminine", "hair": "hair_f_bob", "hairColor": 41 }))["root"])
	var face := doll.pivot.basis * Vector3.FORWARD
	assert_true(face.dot(Vector3.BACK) > 0.85, "a new doll looks at the camera (%s)" % face)
	var cam := doll.camera.position
	var half := tan(deg_to_rad(doll.camera.fov * 0.5)) * cam.z
	assert_true(cam.y - half < -0.05 and cam.y + half > 1.1, "the figure and its hair fit the doll (%.2f to %.2f m)" % [cam.y - half, cam.y + half])
	assert_true(half < 0.85, "and fill it (%.2f m)" % half)
	doll.free()
	ch.free()

func _test_lod_mesh() -> void:
	var ch := _slice()
	var iid := _body(ch, "feminine")
	var body := _skinned(_scene(ch, iid))
	var full := body.mesh
	var key: String = ch._instances[iid]["rig_key"]
	RigLod.apply(_scene(ch, iid), key, 1)
	assert_eq(body.mesh, RigLod.mesh_for(key, 1), "LOD 1 is drawn from afar")
	assert_true(body.mesh != full and body.skin != null, "on the same skin")
	RigLod.apply(_scene(ch, iid), key, 0)
	assert_eq(body.mesh, full, "the full mesh is back up close")
	assert_true(RigLod.mesh_for("models/no_such_rig.glb.raw", 1) == null, "a rig without LOD files has no LOD mesh")
	ch.free()

func _test_combat_stance() -> void:
	var loco := Locomotion.new()
	loco.update(0.0, true, 0.0, 0.1)
	assert_eq(loco.stance, 0.0, "a body that stands is relaxed")
	loco.trigger_attack("attack_1h", 0.4)
	for i in 10:
		loco.update(0.0, true, 0.0, 0.1)
	assert_eq(loco.stance, 1.0, "a blow raises the guard")
	for i in int(Locomotion.COMBAT_STANCE_S * 10.0):
		loco.update(0.0, true, 0.0, 0.1)
	assert_eq(loco.stance, 0.0, "it is down again after a while")
	loco.trigger_hit()
	for i in 10:
		loco.update(0.0, true, 0.0, 0.1)
	assert_eq(loco.stance, 1.0, "so does a blow taken")
	loco.reset()
	assert_eq(loco.stance, 0.0, "a reset relaxes")
	for clip in ["mine", "chop", "attack_tool"]:
		loco.trigger_attack(clip, 0.4, false)
		loco.update(0.0, true, 0.0, 0.5)
		assert_eq(loco.stance, 0.0, "%s as work keeps the body relaxed" % clip)
	loco.trigger_hit(false, false)
	loco.update(0.0, true, 0.0, 0.5)
	assert_eq(loco.stance, 0.0, "damage nobody struck does too")
	loco.trigger_attack("attack_tool", 0.4)
	for i in 10:
		loco.update(0.0, true, 0.0, 0.1)
	assert_eq(loco.stance, 1.0, "a fight with a tool raises the guard")
	loco.reset()
	# The tree blends the two idles by it.
	var ch := _slice()
	var tree: AnimationTree = ch._instances[_body(ch, "masculine")]["anim_tree"]
	loco.trigger_attack("attack_1h", 0.4)
	for i in 10:
		loco.update(0.0, true, 0.0, 0.1)
	RigTree.drive(tree, loco)
	assert_eq(float(tree.get(RigTree.STANCE_PARAM)), 1.0, "the tree stands ready")
	ch.free()

