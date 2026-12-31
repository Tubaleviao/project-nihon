extends RefCounted
## Build placer (Phase 402) — the player's side of building with blocks, the sibling of `StationPlacer`. While a block is
## the build material (the selected hotbar box holds it), a translucent shape shows every frame exactly the cells the
## click would fill, tinted by `BuildPlacement.place_refusal`, the rule the host itself places by. N changes the piece
## (`BuildPieces`), R turns it, and the use input (left or middle click) sends one request: the piece, its anchor and
## its rotation. Nothing is placed here. Without a hammer in the hand the ghost is refused, with the hammer as its
## reason, and the click stays the player's own: an axe still chops and a sword still strikes.

const I18n := preload("res://src/core/i18n.gd")
const InputLabels := preload("res://src/ui/input_labels.gd")
const StationRules := preload("res://src/world/station_rules.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")
const VoxelConsts := preload("res://src/terrain/voxel_consts.gd")
const BuildPieces := preload("res://src/terrain/build_pieces.gd")
const BuildPlacement := preload("res://src/terrain/build_placement.gd")

const PIECE_KEY := preload("res://src/player/shovel_mode.gd").KEY
const TURN_KEY := KEY_R
## The station ghost's tints.
const OK_TINT := Color(0.2, 0.9, 0.3, 0.4)
const REFUSED_TINT := Color(0.95, 0.2, 0.2, 0.4)
## Metres the shape stands out of its cells, so it does not flicker on the ground and the walls it touches.
const SKIN := 0.015
const HIDDEN := "-"

var piece: String = BuildPieces.BLOCK
## The piece's quarter turns (0..3).
var rotation: int = 0
## The refusal the ghost showed last frame ("" = placeable, "-" = hidden).
var refusal: String = HIDDEN
## The answer it was drawn from (`BuildPlacement`), {} while hidden.
var answer: Dictionary = {}
var ghost: MeshInstance3D = null
var _key: Array = []
var _drawn: Array = []
var _line := ""

## The block being built with, "" when the selected box holds none.
static func material_of(voxel: Node) -> String:
	if voxel == null or not voxel.has_method("get_place_material"):
		return ""
	var m := str(voxel.get_place_material())
	return m if GameData.MATERIALS.has(m) else ""

## A block selected and an item in the hand that can do the fabric's build work.
static func has_hammer(voxel: Node, inventory: Node) -> bool:
	if material_of(voxel) == "" or inventory == null or not inventory.has_method("held_for_work"):
		return false
	var work: String = voxel._edit.build_work()
	return work == "" or str(inventory.held_for_work(work)) != ""

func showing() -> bool:
	return refusal != HIDDEN

func cycle() -> String:
	piece = BuildPieces.next(piece)
	return piece

func rotate() -> int:
	rotation = StationRules.next_rotation(rotation)
	return rotation

## Whether `event` is the bare key that changes the piece.
static func is_piece_key(event: InputEvent) -> bool:
	if not (event is InputEventKey) or not event.pressed or event.echo or event.keycode != PIECE_KEY:
		return false
	return not (event.alt_pressed or event.ctrl_pressed or event.shift_pressed or event.meta_pressed)

## One frame for the PlayerSlice `p`: the ghost on the aimed face (`{ position, normal, exact }`, {} for none) while a
## block is selected and `allowed`, else hidden. True when the HUD line changed.
func update(p: Node, aim: Dictionary, allowed: bool) -> bool:
	var voxel: Node = p.voxel_slice
	if not allowed or aim.is_empty() or material_of(voxel) == "":
		_hide()
		return _relabel(p.inventory_slice)
	var key := _state_of(voxel, p.inventory_slice, aim)
	if key != _key or answer.is_empty():
		_key = key
		answer = ask(voxel, aim)
		refusal = str(answer["reason"])
	_draw(p)
	return _relabel(p.inventory_slice)

## What the host would answer for the piece at `aim`, by the same rules.
func ask(voxel: Node, aim: Dictionary) -> Dictionary:
	var place: RefCounted = voxel._edit._place
	var mat := material_of(voxel)
	if piece == BuildPieces.BLOCK:
		return place.block_answer(aim["position"], aim["normal"], mat, "", aim["exact"])
	var at := anchor(voxel, aim)
	return place.piece_answer(piece, at["tile"], at["k"], rotation, mat, "")

func anchor(voxel: Node, aim: Dictionary) -> Dictionary:
	var tile: Vector2i = voxel._resolve_edit_tile("mine", aim["position"], aim["normal"], aim["exact"])["tile"]
	return BuildPieces.snap(piece, rotation, tile, (aim["position"] as Vector3).y, aim["normal"], voxel.get_runs_at_tile)

## Everything the answer depends on: asked again only when one of them moved.
func _state_of(voxel: Node, inventory: Node, aim: Dictionary) -> Array:
	var tile: Vector2i = voxel._resolve_edit_tile("mine", aim["position"], aim["normal"], aim["exact"])["tile"]
	var y: float = (aim["position"] as Vector3).y
	var mat := material_of(voxel)
	var out: Array = [piece, rotation, mat, tile, BuildPieces.steps_of(y), BuildPieces.cell_of(y), aim["normal"], has_hammer(voxel, inventory)]
	if inventory != null and inventory.has_method("get_item_count"):
		out.append(voxel._edit._place.placeable("", inventory, mat))
	for d: Vector2i in [Vector2i(-6, -6), Vector2i(6, -6), Vector2i(-6, 6), Vector2i(6, 6)]:
		out.append(int(voxel._edit_rev.get(voxel._chunk_key(voxel._tile_to_chunk(tile + d)), 0)))
	if voxel.structures != null and voxel.structures.has_method("cell_count"):
		out.append(voxel.structures.cell_count())
	return out

## The use input on `aim`. True when it was a building click, sent or refused: a hammer in the hand and the ghost up.
func click(voxel: Node, inventory: Node, aim: Dictionary) -> bool:
	if aim.is_empty() or not has_hammer(voxel, inventory):
		return false
	if piece == BuildPieces.BLOCK:
		# Both trailing args are "" = this machine's own player and its own material selection.
		GameBus.block_place_requested.emit(aim["position"], aim["normal"], "", "", aim["exact"])
		return true
	var at := anchor(voxel, aim)
	GameBus.block_piece_requested.emit(piece, rotation, BuildPlacement.anchor_pos(at["tile"], at["k"]), "",
		BuildPlacement.anchor_exact(at["tile"], at["k"]))
	return true

# --- the HUD line -------------------------------------------------------------------------------

## The piece, its two keys, what it costs of the pack's items and, when refused, why.
func hint() -> String:
	return _line

func _relabel(inventory: Node) -> bool:
	var line := ""
	if showing():
		var mat := str(answer["material"])
		var have := int(inventory.get_item_count(mat)) if inventory != null and inventory.has_method("get_item_count") else 0
		line = I18n.t("hud.build_place", [I18n.t("build.piece." + piece), I18n.content("item", mat), InputLabels.key_name(PIECE_KEY),
			InputLabels.key_name(TURN_KEY), I18n.number(BuildPlacement.items_for(mat, BuildPieces.count(answer["cells"]))), I18n.number(have)])
		if refusal != "":
			line += "\n" + I18n.t("structure.refused." + refusal)
	var changed := line != _line
	_line = line
	return changed

# --- the shape ----------------------------------------------------------------------------------

func _hide() -> void:
	refusal = HIDDEN
	answer = {}
	_key = []
	if ghost != null:
		ghost.visible = false

func _draw(p: Node) -> void:
	var cells: Array = answer.get("cells", [])
	if cells.is_empty():
		if ghost != null:
			ghost.visible = false
		return
	if ghost == null:
		ghost = MeshInstance3D.new()
		ghost.name = "BuildGhost"
		ghost.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		p.add_child(ghost)
	var tile: Vector2i = answer["tile"]
	var shape := local_boxes(cells, tile, int(answer["k"]))
	if shape != _drawn:
		_drawn = shape
		ghost.mesh = mesh_of(shape)
		var fill := StandardMaterial3D.new()
		fill.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		fill.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		fill.cull_mode = BaseMaterial3D.CULL_DISABLED
		ghost.material_override = fill
	(ghost.material_override as StandardMaterial3D).albedo_color = OK_TINT if refusal == "" else REFUSED_TINT
	ghost.position = WorldPos.to_scene(BuildPlacement.anchor_exact(tile, int(answer["k"])), p._scene_origin_chunk)
	ghost.visible = true

## The cells as boxes round the anchor: `[[tile offset, bottom slab, top slab], ...]`.
static func local_boxes(cells: Array, tile: Vector2i, k: int) -> Array:
	return cells.map(func(sp: Array) -> Array: return [(sp[0] as Vector2i) - tile, int(sp[1]) - k, int(sp[1]) + int(sp[2]) - k])

## The outside of the boxes, faces between two of them left out (seen through, they would read as walls inside it).
static func mesh_of(boxes: Array) -> ArrayMesh:
	var by_tile := {}
	for b: Array in boxes:
		by_tile[b[0]] = b
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half := VoxelConsts.TILE_SIZE * 0.5
	for b: Array in boxes:
		var c := Vector3(float((b[0] as Vector2i).x), 0.0, float((b[0] as Vector2i).y)) * VoxelConsts.TILE_SIZE
		var lo := float(b[1]) * VoxelConsts.STEP_HEIGHT - SKIN
		var hi := float(b[2]) * VoxelConsts.STEP_HEIGHT + SKIN
		var e := half + SKIN
		_quad(tool, c + Vector3(-e, hi, -e), c + Vector3(e, hi, -e), c + Vector3(e, hi, e), c + Vector3(-e, hi, e))
		_quad(tool, c + Vector3(-e, lo, -e), c + Vector3(e, lo, -e), c + Vector3(e, lo, e), c + Vector3(-e, lo, e))
		for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var out := Vector3(d.x, 0.0, d.y) * e
			var along := Vector3(-d.y, 0.0, d.x) * e
			for part: Vector2i in _uncovered(b, by_tile.get((b[0] as Vector2i) + d, [])):
				var y0 := Vector3.UP * (float(part.x) * VoxelConsts.STEP_HEIGHT - SKIN)
				var y1 := Vector3.UP * (float(part.y) * VoxelConsts.STEP_HEIGHT + SKIN)
				_quad(tool, c + out - along + y0, c + out + along + y0, c + out + along + y1, c + out - along + y1)
	return tool.commit()

## The slab ranges of box `b`'s side that its neighbour `n` ([] for none) does not cover.
static func _uncovered(b: Array, n: Array) -> Array:
	if n.is_empty() or int(n[1]) >= int(b[2]) or int(n[2]) <= int(b[1]):
		return [Vector2i(b[1], b[2])]
	var out: Array = []
	if int(n[1]) > int(b[1]):
		out.append(Vector2i(b[1], n[1]))
	if int(n[2]) < int(b[2]):
		out.append(Vector2i(n[2], b[2]))
	return out

static func _quad(tool: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	for v: Vector3 in [a, b, c, a, c, d]:
		tool.add_vertex(v)
