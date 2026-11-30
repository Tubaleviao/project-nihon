extends RefCounted
## Phase 247 — the placeholder meshes and material of the ground cover, made in code: a tuft of three crossed tapered
## blades (the kinds that align to the surface) and a low six-sided dome (upright kinds). Vertex alpha carries the
## height share the wind shader sways by; vertex rgb the shade (dark root, light tip). Production art replaces them
## through the usual placeholder rule (same keys, same scale: a tuft is about 0.5 m tall, a bush 0.7 m).

const SHADER := preload("res://src/terrain/ground_cover.gdshader")
const DEFAULT_SWAY := 0.14
const SWAY_SETTING := "nihon/graphics/tree_sway"   # the same low-quality switch trees use

static func tuft() -> ArrayMesh:
	var verts := PackedVector3Array()
	var cols := PackedColorArray()
	var norms := PackedVector3Array()
	var idx := PackedInt32Array()
	for blade in 3:
		var dir := Vector3(cos(float(blade) * PI / 3.0), 0.0, sin(float(blade) * PI / 3.0))
		var base := verts.size()
		verts.append_array([dir * -0.09, dir * 0.09, dir * 0.02 + Vector3.UP * 0.5, dir * -0.02 + Vector3.UP * 0.5])
		cols.append_array([Color(0.55, 0.55, 0.55, 0.0), Color(0.55, 0.55, 0.55, 0.0), Color(1, 1, 1, 1), Color(1, 1, 1, 1)])
		for _i in 4:
			norms.append(Vector3.UP)
		idx.append_array([base, base + 1, base + 2, base, base + 2, base + 3])
	return _mesh(verts, norms, cols, idx)

static func bush() -> ArrayMesh:
	var verts := PackedVector3Array()
	var cols := PackedColorArray()
	var norms := PackedVector3Array()
	var idx := PackedInt32Array()
	var sides := 6
	for ring in [[0.0, 0.5, 0.0], [0.35, 0.45, 0.5]]:
		for s in sides:
			var a := TAU * float(s) / float(sides)
			var h: float = ring[0]
			verts.append(Vector3(cos(a) * ring[1], h, sin(a) * ring[1]))
			cols.append(Color(0.6 + 0.4 * ring[2], 0.6 + 0.4 * ring[2], 0.6 + 0.4 * ring[2], h / 0.7))
			norms.append(Vector3(cos(a), 0.5, sin(a)).normalized())
	verts.append(Vector3(0, 0.7, 0))
	cols.append(Color(1, 1, 1, 1))
	norms.append(Vector3.UP)
	for s in sides:
		var s2 := (s + 1) % sides
		idx.append_array([s, s2, sides + s, s2, sides + s2, sides + s, sides + s, sides + s2, sides * 2])
	return _mesh(verts, norms, cols, idx)

static func _mesh(verts: PackedVector3Array, norms: PackedVector3Array, cols: PackedColorArray, idx: PackedInt32Array) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

## One shared material; wind off when the low-quality path turned tree sway off.
static func material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SHADER
	apply_sway(m)
	return m

static func sway_enabled() -> bool:
	return bool(ProjectSettings.get_setting(SWAY_SETTING, true))

## Wind on or off from the setting; `GroundCover` calls it again when the setting changes.
static func apply_sway(m: ShaderMaterial) -> void:
	m.set_shader_parameter("sway_amount", DEFAULT_SWAY if sway_enabled() else 0.0)
