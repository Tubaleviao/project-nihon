extends Node3D
## Farming view (Phase 338) — draws the tilled spots around the local player: a low bed of earth and, on it, the crop's
## mesh at its stage. Fed by `FarmingWiring` with `FarmingSlice.view_near`; a dedicated server makes none.

const FarmingRules := preload("res://src/world/farming_rules.gd")
const FarmingSlice := preload("res://src/world/farming_slice.gd")
const SeamWrap := preload("res://src/terrain/seam_wrap.gd")

const MAX_DRAWN := 1024
const BED_HEIGHT := 0.08
const BED_COLOR := Color(0.27, 0.17, 0.10)
const CROP_COLORS := { "Sunwheat": Color(0.86, 0.71, 0.30), "Marrowroot": Color(0.45, 0.58, 0.27), "Duskbean": Color(0.50, 0.38, 0.62) }

var _nodes: Dictionary = {}   # cell -> { node, key, y }
var _meshes: Dictionary = {}
var _origin := Vector3.INF
var _bed: BoxMesh = null

func _init() -> void:
	top_level = true
	_bed = BoxMesh.new()
	var side := FarmingRules.spot_metres() * 0.92
	_bed.size = Vector3(side, BED_HEIGHT, side)
	_bed.material = _tint(BED_COLOR)

static func _tint(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = 1.0
	return m

func drawn() -> int:
	return _nodes.size()

## The `MAX_DRAWN` spots of `view` nearest (x, z) `at`, so a crowded view never leaves out the field underfoot.
static func nearest(view: Dictionary, at: Vector2) -> Dictionary:
	if view.size() <= MAX_DRAWN:
		return view
	var m := FarmingRules.spot_metres()
	var lap := FarmingSlice.lap()
	var far := func(c: Vector2i) -> float:
		return Vector2(SeamWrap.delta_f((c.x + 0.5) * m, at.x, lap), (c.y + 0.5) * m - at.y).length_squared()
	var cells := view.keys()
	cells.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return far.call(a) < far.call(b))
	var out := {}
	for i in MAX_DRAWN:
		out[cells[i]] = view[cells[i]]
	return out

## Draw the spots of `view` ({ cell: [y, crop, stage] }) nearest `at` in the scene frame of `origin`.
func show_view(all: Dictionary, origin: Vector3, at: Vector2 = Vector2.ZERO) -> void:
	var view := nearest(all, at)
	for cell: Vector2i in _nodes.keys():
		if not view.has(cell):
			(_nodes[cell]["node"] as Node).queue_free()
			_nodes.erase(cell)
	for cell: Vector2i in view:
		var row: Array = view[cell]
		var key := FarmingRules.mesh_key(str(row[1]), int(row[2])) if str(row[1]) != "" else ""
		if not _nodes.has(cell):
			var bed := MeshInstance3D.new()
			bed.mesh = _bed
			var plant := MeshInstance3D.new()
			plant.position.y = BED_HEIGHT * 0.5
			bed.add_child(plant)
			add_child(bed)
			_nodes[cell] = { "node": bed, "key": "", "y": float(row[0]) }
			_place(cell, origin)
		var n: Dictionary = _nodes[cell]
		if float(n["y"]) != float(row[0]):   # tilled again at another height
			n["y"] = float(row[0])
			_place(cell, origin)
		if str(n["key"]) != key:
			n["key"] = key
			var plant := (n["node"] as Node).get_child(0) as MeshInstance3D
			plant.mesh = _mesh(key)
			plant.material_override = _tint(CROP_COLORS.get(str(row[1]), Color(0.4, 0.6, 0.3))) if _bare(plant.mesh) else null
	set_origin(origin)

## A placeholder mesh carries no material of its own and is tinted; production art keeps its own.
static func _bare(mesh: Mesh) -> bool:
	return mesh != null and mesh.get_surface_count() > 0 and mesh.surface_get_material(0) == null

func _mesh(key: String) -> Mesh:
	if key == "":
		return null
	if not _meshes.has(key):
		_meshes[key] = AssetOverlay.load_mesh(key)
	return _meshes[key]

## A rebase moved the scene origin: every bed follows it.
func set_origin(origin: Vector3) -> void:
	if origin == _origin:
		return
	_origin = origin
	for cell: Vector2i in _nodes:
		_place(cell, origin)

func _place(cell: Vector2i, origin: Vector3) -> void:
	var m := FarmingRules.spot_metres()
	# 64-bit sums: only the small scene-frame result becomes a 32-bit Vector3. The copy nearest the origin is drawn, so
	# a field across the world seam lies where the player sees its ground.
	(_nodes[cell]["node"] as Node3D).position = Vector3(SeamWrap.wrap_f((cell.x + 0.5) * m + float(origin.x), FarmingSlice.lap()),
		float(_nodes[cell]["y"]) + float(origin.y) + BED_HEIGHT * 0.25, (cell.y + 0.5) * m + float(origin.z))
