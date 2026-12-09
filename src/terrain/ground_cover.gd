extends Node3D
## Phase 247 — the drawn ground cover of one chunk: one MultiMeshInstance3D per (kind, distance band), children of the
## chunk's root, so a rebuilt or unloaded chunk takes its cover with it. Distance culling is the renderer's own
## `visibility_range_end`, density falls with distance through the three bands (`GroundCoverRules.band_of`). Client
## only: its one caller (`VoxelBuild.build_chunk`) sits inside the `attach_geometry` branch, so a headless or server
## boot attaches nothing.

const Rules := preload("res://src/terrain/ground_cover_rules.gd")
const SHADER := preload("res://src/terrain/ground_cover.gdshader")

static var _meshes: Dictionary = {}
static var _materials: Dictionary = {}   # kind name -> the one shared material of that kind (a plain uniform: instance uniforms exhaust the GPU's per-instance slots). Fabric data is read once per run and has no reload path, so it holds one entry per kind.

## The node for a chunk's built `arrays`, or null when nothing grows there (or ground cover is off).
## `ring` is the chunk's Chebyshev distance from the player's chunk (-1 unknown): a chunk past the fade distance plans and
## draws nothing (Phase 319, #779), so the main thread never plans cover for far or coarse chunks.
static func ground_cover_for(arrays: Dictionary, chunk_pos: Vector2i, seed_v: int, biome: String, ring: int = -1) -> Node3D:
	var t := Rules.table()
	var fade := Rules.fade_metres(t)
	if fade <= 0.0 or (ring >= 0 and not Rules.ring_in_range(ring, fade)):
		return null
	# The worker brings the plan with the build (`cover_plan`); a synchronous build plans here.
	# A stored plan (it may come from the disk cache) counts only when its signature matches seed, biome and table.
	var plants: Array
	if arrays.has("cover_plan") and int(arrays.get("cover_sig", 0)) == Rules.plan_signature(seed_v, biome, t):
		plants = arrays["cover_plan"]
	else:
		plants = Rules.plan(arrays, chunk_pos, seed_v, biome, t)
	if plants.is_empty():
		return null
	var falloff := float((t["fade"] as Dictionary).get("falloff", 0.5))
	var node := Node3D.new()
	node.name = "Cover"
	var groups := {}
	for p in plants:
		var key := "%s/%d" % [p["kind"], Rules.band_of(float(p["rank"]), falloff)]
		if not groups.has(key):
			groups[key] = []
		(groups[key] as Array).append(p)
	for key in groups:
		var list: Array = groups[key]
		var parts := str(key).split("/")
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = mesh_for(str(((t["kinds"] as Dictionary)[parts[0]] as Dictionary).get("meshKey", "tuft")))
		mm.instance_count = list.size()
		for i in list.size():
			var p: Dictionary = list[i]
			mm.set_instance_transform(i, transform_of(p))
		var inst := MultiMeshInstance3D.new()
		inst.multimesh = mm
		var kind_def: Dictionary = (t["kinds"] as Dictionary)[parts[0]]
		inst.material_override = material(str(parts[0]), float(kind_def.get("windSway", 0.0)))
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		inst.visibility_range_end = Rules.band_range_end(int(parts[1]), fade)
		inst.visibility_range_end_margin = Rules.band_margin(fade)
		inst.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		node.add_child(inst)
	return node

## A plant's transform: upright or leaning with its normal, turned by its yaw, scaled.
static func transform_of(p: Dictionary) -> Transform3D:
	var up: Vector3 = p["normal"]
	var basis := Basis()
	if up.dot(Vector3.UP) < 0.9999:
		var axis := Vector3.UP.cross(up).normalized()
		basis = Basis(axis, acos(clampf(Vector3.UP.dot(up), -1.0, 1.0)))
	basis = basis * Basis(Vector3.UP, float(p["yaw"]))
	basis = basis.scaled(Vector3.ONE * float(p["scale"]))
	return Transform3D(basis, p["pos"])

## The one shared sway material of a kind: the wind moves the top of each plant (vertex height above its root).
static func material(kind: String, sway: float = 0.06) -> ShaderMaterial:
	if not _materials.has(kind):
		var m := ShaderMaterial.new()
		m.shader = SHADER
		m.set_shader_parameter("sway_amount", sway)
		_materials[kind] = m
	return _materials[kind]

## The placeholder meshes, generated in code: crossed quads for a tuft, a squat low-poly sphere for a bush.
static func mesh_for(key: String) -> Mesh:
	if _meshes.has(key):
		return _meshes[key]
	var m: Mesh = _bush_mesh() if key == "bush" else _tuft_mesh()
	_meshes[key] = m
	return m

static func _tuft_mesh() -> ArrayMesh:
	var v := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	var w := 0.35
	var h := 0.55
	for k in 3:
		var a := float(k) * PI / 3.0
		var d := Vector3(cos(a), 0.0, sin(a)) * w
		var base := v.size()
		v.append_array([-d, d, d + Vector3.UP * h * 0.8, -d + Vector3.UP * h * 0.8])
		uv.append_array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)])
		idx.append_array([base, base + 1, base + 2, base, base + 2, base + 3, base, base + 2, base + 1, base, base + 3, base + 2])
	return _mesh(v, uv, idx)

static func _bush_mesh() -> ArrayMesh:
	var v := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	var rings := 3
	var seg := 6
	for r in rings + 1:
		var phi := float(r) / float(rings) * PI * 0.5
		for s in seg:
			var th := float(s) / float(seg) * TAU
			v.append(Vector3(cos(th) * cos(phi) * 0.5, sin(phi) * 0.45, sin(th) * cos(phi) * 0.5))
			uv.append(Vector2(float(s) / float(seg), float(r) / float(rings)))
	for r in rings:
		for s in seg:
			var a := r * seg + s
			var b := r * seg + (s + 1) % seg
			idx.append_array([a, b, a + seg, b, b + seg, a + seg])
	return _mesh(v, uv, idx)

static func _mesh(v: PackedVector3Array, uv: PackedVector2Array, idx: PackedInt32Array) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = v
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_INDEX] = idx
	var normals := PackedVector3Array()
	for p in v:
		normals.append(Vector3.UP)
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
