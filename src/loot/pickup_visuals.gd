extends Node3D
## Phase 403 — what the dropped items look like: each lies on the ground as its item's own model
## (`AssetOverlay.item_model_key`), seated by its bounds and turned by its pickup id, so host and client agree. One
## multimesh per item type draws every drop of that type, and one more draws the soft marker under all of them. With no
## model that loads, a drop is its item's icon on an upright card, never a box. `LootSlice` owns the drops and makes this
## node only where something is drawn (never on a server or a headless boot).

const Diag := preload("res://src/core/diag.gd")
const UiIcons := preload("res://src/ui/ui_icons.gd")
const ICON_KEY_FORMAT := "icons/items/%s.png.raw"   # UISlice.ICON_KEY_FORMAT
const MARKER_SHADER := preload("res://src/loot/pickup_marker.gdshader")

## The longest side of a drawn drop, m: a smaller model is drawn larger (a lockpick), a bigger one smaller (a forge).
const MIN_SIZE_M := 0.45
const MAX_SIZE_M := 0.9
## A model this much thinner than it is tall (a sword, a cloak, a door) lies on its flat side; the rest stand as built.
const LIES_FLAT_BELOW := 0.3
## Side of the icon card a drop with no model is drawn as, m.
const CARD_M := 0.5
## The marker is drawn up to this far from the camera, fading over the last MARKER_FADE_M.
const MARKER_END_M := 40.0
const MARKER_FADE_M := 10.0
## Ground the marker's ring shows round the item, m.
const MARKER_MARGIN_M := 0.22
## Seconds between looks at the ground under the drops (a dig, a chunk just built), and the drops read each time.
const RESEAT_S := 0.5
const RESEAT_MAX := 32

## `(logical position) -> float`: the height a drop at that position lies at, or NAN when it is not known (the drop then
## lies at its own height). Wired by LootWiring.
var ground_fn: Callable = Callable()

## pickup id -> { item, pos (logical), y (the ground it lies on) }.
var _drops: Dictionary = {}
var _origin := Vector3.ZERO
## item id -> MultiMeshInstance3D.
var _groups: Dictionary = {}
var _marker: MultiMeshInstance3D = null
var _dirty: Dictionary = {}
var _clock := 0.0
var _next_seat := 0

static var _meshes: Dictionary = {}
static var _cards: Dictionary = {}
static var _marker_mesh: ArrayMesh = null

# ---------------------------------------------------------------------------
# Pure: what a drop looks like
# ---------------------------------------------------------------------------

## The item's own model, or null when it has none that loads (told once).
static func model_of(item_id: String) -> Mesh:
	if not _meshes.has(item_id):
		var key := AssetOverlay.item_model_key(item_id)
		_meshes[item_id] = AssetOverlay.load_mesh(key) if AssetOverlay.has_key("meshes", key) else null
		if _meshes[item_id] == null:
			Diag.warn("[Loot] no usable model for %s; drawing its icon" % item_id)
	return _meshes[item_id]

## The icon card for an item with no model: upright, turned to the camera, the icon's own outline.
static func card_of(item_id: String) -> Mesh:
	if _cards.has(item_id):
		return _cards[item_id]
	var quad := QuadMesh.new()
	quad.size = Vector2(CARD_M, CARD_M)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
	mat.billboard_keep_scale = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	mat.albedo_texture = UiIcons.load_icon(ICON_KEY_FORMAT % item_id)   # null for an id with no icon: a white card
	quad.material = mat
	_cards[item_id] = quad
	return quad

static func mesh_of(item_id: String) -> Mesh:
	var m := model_of(item_id)
	return m if m != null else card_of(item_id)

## The scale a model with bounds `bb` is drawn at: its longest side inside MIN_SIZE_M..MAX_SIZE_M.
static func fit_scale(bb: AABB) -> float:
	var longest := maxf(bb.size.x, maxf(bb.size.y, bb.size.z))
	return clampf(longest, MIN_SIZE_M, MAX_SIZE_M) / longest if longest > 0.0001 else 1.0

## How a model with bounds `bb` rests: thin and tall ones on their flat side, the others as built.
static func rest_basis(bb: AABB) -> Basis:
	var s := bb.size
	if s.y <= 0.0001 or minf(s.x, s.z) >= s.y * LIES_FLAT_BELOW:
		return Basis.IDENTITY
	return Basis(Vector3.BACK, PI * 0.5) if s.x <= s.z else Basis(Vector3.RIGHT, PI * 0.5)

## The turn of the drop `pickup_id`, radians: the same on every machine.
static func yaw_of(pickup_id: String) -> float:
	return float(posmod(hash([pickup_id, "pickup_look"]), 36000)) / 36000.0 * TAU

## Where the model of a drop goes, from its spot on the ground: turned, at rest, its lowest point on the ground and its
## middle over the spot. A card stands on its lower edge.
static func seated(pickup_id: String, mesh: Mesh, flat: bool = true) -> Transform3D:
	var bb := mesh.get_aabb()
	var k := fit_scale(bb)
	var b := Basis(Vector3.UP, yaw_of(pickup_id)) * (rest_basis(bb) if flat else Basis.IDENTITY)
	b = b.scaled(Vector3(k, k, k))
	var box := Transform3D(b, Vector3.ZERO) * bb
	var mid := b * bb.get_center()
	return Transform3D(b, Vector3(-mid.x, -box.position.y, -mid.z))

## The seated transform of an item's drop: its model lying, or its card standing.
static func look_of(pickup_id: String, item_id: String) -> Transform3D:
	return seated(pickup_id, mesh_of(item_id), model_of(item_id) != null)

## The drawn bounds of a drop round its spot on the ground (y 0 is the ground).
static func bounds_of(pickup_id: String, item_id: String) -> AABB:
	return look_of(pickup_id, item_id) * mesh_of(item_id).get_aabb()

## The one marker mesh: a ring of radius 1 on the ground and two crossed upright quads of the glint, told apart by the
## vertex colour's red.
static func marker_mesh() -> ArrayMesh:
	if _marker_mesh != null:
		return _marker_mesh
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var quads := [
		[0.0, Vector3(-1, 0, -1), Vector3(1, 0, -1), Vector3(1, 0, 1), Vector3(-1, 0, 1)],
		[1.0, Vector3(-0.45, 0, 0), Vector3(0.45, 0, 0), Vector3(0.45, 2.2, 0), Vector3(-0.45, 2.2, 0)],
		[1.0, Vector3(0, 0, -0.45), Vector3(0, 0, 0.45), Vector3(0, 2.2, 0.45), Vector3(0, 2.2, -0.45)],
	]
	var uvs := [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]
	for q: Array in quads:
		for i: int in [0, 1, 2, 0, 2, 3]:
			st.set_color(Color(float(q[0]), 0, 0))
			st.set_uv(uvs[i])
			st.set_normal(Vector3.UP)
			st.add_vertex(q[i + 1])
	var mat := ShaderMaterial.new()
	mat.shader = MARKER_SHADER
	mat.set_shader_parameter("end_m", MARKER_END_M)
	mat.set_shader_parameter("fade_m", MARKER_FADE_M)
	st.set_material(mat)
	_marker_mesh = st.commit()
	return _marker_mesh

# ---------------------------------------------------------------------------
# The drops on show
# ---------------------------------------------------------------------------

## Show the drop `pickup_id` of `item_id` at the logical position `pos`.
func put(pickup_id: String, item_id: String, pos: Vector3) -> void:
	remove(pickup_id)
	_drops[pickup_id] = { "item": item_id, "pos": pos, "y": _ground(pos) }
	_dirty[item_id] = true

func remove(pickup_id: String) -> void:
	if _drops.has(pickup_id):
		_dirty[str(_drops[pickup_id]["item"])] = true
		_drops.erase(pickup_id)

## The logical spot on the ground the drop lies at (Vector3.INF when it is not shown).
func spot_of(pickup_id: String) -> Vector3:
	var d: Dictionary = _drops.get(pickup_id, {})
	return Vector3((d["pos"] as Vector3).x, float(d["y"]), (d["pos"] as Vector3).z) if not d.is_empty() else Vector3.INF

## Where the drop is drawn, in the scene.
func scene_transform(pickup_id: String) -> Transform3D:
	var at := look_of(pickup_id, str(_drops[pickup_id]["item"]))
	at.origin += spot_of(pickup_id) + _origin
	return at

## The scene origin moved: every drop is placed again from its logical position.
func set_origin(origin: Vector3) -> void:
	_origin = origin
	for id: String in _drops:
		_dirty[str(_drops[id]["item"])] = true
	flush()

func _ground(pos: Vector3) -> float:
	var y: float = float(ground_fn.call(pos)) if ground_fn.is_valid() else NAN
	return pos.y if is_nan(y) else y

## Read the ground under up to RESEAT_MAX drops again. Returns the ids that moved.
func reseat() -> Array:
	var ids := _drops.keys()
	var settled: Array = []
	for i in mini(ids.size(), RESEAT_MAX):
		var id: String = ids[(_next_seat + i) % ids.size()]
		var d: Dictionary = _drops[id]
		var y := _ground(d["pos"])
		if absf(y - float(d["y"])) > 0.01:
			d["y"] = y
			_dirty[str(d["item"])] = true
			settled.append(id)
	_next_seat += RESEAT_MAX
	return settled

func _process(delta: float) -> void:
	_clock += delta
	if _clock >= RESEAT_S:
		_clock = 0.0
		for id: String in reseat():
			moved.emit(id)
	flush()

## A drop settled on ground that changed: its click body follows (LootSlice).
signal moved(pickup_id: String)

## Rebuild the multimeshes of the item types that changed, and the markers.
func flush() -> void:
	if _dirty.is_empty():
		return
	for item: String in _dirty:
		var ids := _drops.keys().filter(func(id: String) -> bool: return str(_drops[id]["item"]) == item)
		if ids.is_empty():
			if _groups.has(item):
				(_groups[item] as Node).free()
				_groups.erase(item)
			continue
		if not _groups.has(item):
			_groups[item] = _group("Drop_%s" % item, mesh_of(item))
		var mm: MultiMesh = (_groups[item] as MultiMeshInstance3D).multimesh
		mm.instance_count = ids.size()
		for i in ids.size():
			mm.set_instance_transform(i, scene_transform(ids[i]))
	_dirty.clear()
	if _drops.is_empty():
		if _marker != null:
			_marker.free()
			_marker = null
		return
	if _marker == null:
		_marker = _group("DropMarkers", marker_mesh())
		_marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_marker.multimesh.instance_count = _drops.size()
	var n := 0
	for id: String in _drops:
		var foot := bounds_of(id, str(_drops[id]["item"])).size
		var r := maxf(foot.x, foot.z) * 0.5 + MARKER_MARGIN_M
		_marker.multimesh.set_instance_transform(n, Transform3D(Basis.IDENTITY.scaled(Vector3(r, r, r)), spot_of(id) + _origin + Vector3(0.0, 0.05, 0.0)))
		n += 1

func _group(node_name: String, mesh: Mesh) -> MultiMeshInstance3D:
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mmi.multimesh = mm
	add_child(mmi)
	return mmi

## item id -> its multimesh, for the suite.
func drawn() -> Dictionary:
	var out := {}
	for item: String in _groups:
		out[item] = (_groups[item] as MultiMeshInstance3D).multimesh
	return out
