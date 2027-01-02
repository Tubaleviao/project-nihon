extends Node3D
## Phase 343 — draws the arrows the host announced. It flies them along the same path from when the announcement
## arrives and never decides what they hit; the host's "end" removes one early.

const ProjectileRules := preload("res://src/battle/projectile_rules.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")

## Most arrows drawn at once.
const MAX_VIEWS := 64

## () -> Vector3: the scene's shift from logical positions (the player's floating origin).
var shift_fn: Callable
var _arrows: Dictionary = {}   # id -> { node, origin, velocity, gravity, range, travelled, t }
var _mesh: Mesh = null

func count() -> int:
	return _arrows.size()

func spawn(data: Dictionary) -> void:
	var origin: Variant = data.get("origin")
	var velocity: Variant = data.get("velocity")
	if not (origin is Dictionary) or not WorldPos.is_plausible_pos(origin) or not (velocity is Vector3) \
			or not (velocity as Vector3).is_finite() or _arrows.size() >= MAX_VIEWS:
		return
	var id := int(data.get("id", 0))
	end(id)
	var node := MeshInstance3D.new()
	node.mesh = _arrow_mesh()
	add_child(node)
	_arrows[id] = { "node": node, "origin": origin, "velocity": velocity, "gravity": float(data.get("gravity", 0.0)),
		"range": float(data.get("range", 0.0)), "travelled": 0.0, "t": 0.0 }
	_place(_arrows[id], Vector3.ZERO)

func end(id: int) -> void:
	var a: Variant = _arrows.get(id)
	if a != null:
		(a["node"] as Node).free()
		_arrows.erase(id)

func _arrow_mesh() -> Mesh:
	if _mesh == null:
		var key := AssetOverlay.item_model_key("Arrow")
		if AssetOverlay.has_key("meshes", key):
			_mesh = AssetOverlay.load_mesh(key)
		if _mesh == null:
			var box := BoxMesh.new()
			box.size = Vector3(0.03, 0.03, 0.7)
			_mesh = box
	return _mesh

func _place(a: Dictionary, offset: Vector3) -> void:
	var shift: Vector3 = shift_fn.call() if shift_fn.is_valid() else Vector3.ZERO
	var node: MeshInstance3D = a["node"]
	node.position = WorldPos.to_scene(a["origin"], Vector2i.ZERO) + shift + offset
	var heading: Vector3 = (a["velocity"] as Vector3) + Vector3.DOWN * float(a["gravity"]) * float(a["t"])
	if heading.length_squared() > 0.001 and absf(heading.normalized().y) < 0.99:
		node.basis = Basis.looking_at(heading.normalized(), Vector3.UP, true)

func _process(delta: float) -> void:
	step(delta)

func step(delta: float) -> void:
	for id: int in _arrows.keys():
		var a: Dictionary = _arrows[id]
		var from := ProjectileRules.position_at(Vector3.ZERO, a["velocity"], a["gravity"], a["t"])
		a["t"] = float(a["t"]) + delta
		var to := ProjectileRules.position_at(Vector3.ZERO, a["velocity"], a["gravity"], a["t"])
		a["travelled"] = float(a["travelled"]) + from.distance_to(to)
		if float(a["travelled"]) >= float(a["range"]):
			end(id)
		else:
			_place(a, to)
