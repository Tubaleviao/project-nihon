extends Node3D
## Shelter guide (Phase 402) — the tutorial's marker over the player's bed and, round it, the outline of each side
## `ShelterRule` still finds open and of the missing roof: where a wall would close that side. Shown by
## `TutorialWiring` on this machine alone; it builds nothing.

const I18n := preload("res://src/core/i18n.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")

const COLOR := Color(1.0, 0.85, 0.3, 0.9)
## The outlined wall: how far from the bed's tile (m), how wide and how high. Inside the rule's reach, clear of the bed.
const SIDE_M := 1.5
const WIDTH_M := 2.0
const HEIGHT_M := 2.5
const POLE_M := 4.0
const LINE_M := 0.05

var bed: Dictionary = {}
var open: Array = []
var roof := false
var _lines: MeshInstance3D = null
var _label: Label3D = null
var _shown_m := -1

func _init() -> void:
	name = "ShelterGuide"
	_lines = MeshInstance3D.new()
	_lines.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = COLOR
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_lines.material_override = mat
	add_child(_lines)
	_label = Label3D.new()
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.no_depth_test = true
	_label.fixed_size = true
	_label.pixel_size = 0.0015
	_label.outline_size = 6
	_label.position = Vector3(0.0, POLE_M + 0.3, 0.0)
	add_child(_label)

## Mark `at` (the bed, `{chunk, local}`) with what `list` (`ShelterRule.checklist`) says is missing.
func show_for(at: Dictionary, list: Dictionary) -> void:
	var sides: Array = list["open"] if int(list["walls"]) < int(list["need"]) else []
	if at == bed and sides == open and bool(list["roof"]) == roof and _lines.mesh != null:
		return
	bed = at
	open = sides
	roof = bool(list["roof"])
	_lines.mesh = _mesh()

## Follow the player's scene, so a rebase never shifts it (as `TutorialMarker.follow`).
func follow(player_world: Dictionary, player_scene: Vector3) -> void:
	if bed.is_empty():
		return
	var delta := WorldPos.offset_between(player_world, bed)
	position = player_scene + delta
	var metres := roundi(Vector2(delta.x, delta.z).length())
	if metres != _shown_m:
		_shown_m = metres
		_label.text = I18n.t("tutorial.shelter.bed", [I18n.number(metres)])

func _mesh() -> Mesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	_bar(tool, Vector3(0.0, HEIGHT_M, 0.0) if not roof else Vector3.UP, Vector3(0.0, POLE_M, 0.0))
	for dir: Vector2i in open:
		var out := Vector3(dir.x, 0.0, dir.y) * SIDE_M
		var along := Vector3(-dir.y, 0.0, dir.x) * WIDTH_M * 0.5
		_frame(tool, out - along, out + along, out + along + Vector3.UP * HEIGHT_M, out - along + Vector3.UP * HEIGHT_M)
	if not roof:
		var h := Vector3.UP * HEIGHT_M
		var e := SIDE_M - 0.25
		_frame(tool, h + Vector3(-e, 0, -e), h + Vector3(e, 0, -e), h + Vector3(e, 0, e), h + Vector3(-e, 0, e))
	return tool.commit()

static func _frame(tool: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	for pair: Array in [[a, b], [b, c], [c, d], [d, a]]:
		_bar(tool, pair[0], pair[1])

## A thin square bar from `a` to `b` (a line primitive is one pixel wide and is lost at a few metres).
static func _bar(tool: SurfaceTool, a: Vector3, b: Vector3) -> void:
	var half := Vector3.ONE * LINE_M * 0.5
	var lo := Vector3(minf(a.x, b.x), minf(a.y, b.y), minf(a.z, b.z)) - half
	var box := BoxMesh.new()
	box.size = Vector3(maxf(a.x, b.x), maxf(a.y, b.y), maxf(a.z, b.z)) + half - lo
	tool.append_from(box, 0, Transform3D(Basis.IDENTITY, lo + box.size * 0.5))
