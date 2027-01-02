extends Node3D
## Phase 350 — at most `budget()` `OmniLight3D`s, given to the lit sources nearest the camera; a farther source shows
## only its flame. The light fades in as the daylight goes (energy 0 at full day), and a lit fire near the camera
## crackles. Client-side drawing only: a server or a headless boot builds no pool.

const BUDGET_SETTING := "nihon/graphics/lights"
const DEFAULT_BUDGET := 8
## Flames drawn at once, the nearest first.
const MAX_FLAMES := 128
const CRACKLE_EVENT := "fire.crackle"
const LIGHT_EVENT := "torch.light"
const CRACKLES := 4
## Seconds between two choices of which sources get the lights.
const PICK_SECONDS := 0.2

## `() -> Array` of sources (LightWiring.sources) and `() -> float` daylight 0..1.
var sources: Callable = Callable()
var daylight: Callable = Callable()

var _lights: Array[OmniLight3D] = []
var _flames: Dictionary = {}      ## key -> MeshInstance3D
var _crackles: Dictionary = {}    ## key -> sound player
var _chosen: Array = []           ## the sources that hold a light, in `_lights` order
var _known: Dictionary = {}
var _accum := PICK_SECONDS
var _time := 0.0
var _primed := false
var _flame_mesh: SphereMesh = null

static func budget() -> int:
	return clampi(int(ProjectSettings.get_setting(BUDGET_SETTING, DEFAULT_BUDGET)), 0, 64)

## The `n` sources nearest `eye`, nearest first.
static func nearest(list: Array, eye: Vector3, n: int) -> Array:
	var out := list.duplicate()
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return eye.distance_squared_to(a["position"]) < eye.distance_squared_to(b["position"]))
	return out.slice(0, n)

func _process(delta: float) -> void:
	_time += delta
	_accum += delta
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if _accum >= PICK_SECONDS and cam != null:
		_accum = 0.0
		refresh(cam.global_position - global_position)
	_shine()

## Choose what is lit for a camera at `eye` (logical, like the sources).
func refresh(eye: Vector3) -> void:
	var list: Array = sources.call() if sources.is_valid() else []
	var near := nearest(list, eye, MAX_FLAMES)
	_chosen = near.slice(0, budget())
	while _lights.size() < _chosen.size():
		var l := OmniLight3D.new()
		l.shadow_enabled = false
		add_child(l)
		_lights.append(l)
	for i in _lights.size():
		var on := i < _chosen.size()
		_lights[i].visible = on
		if on:
			var s: Dictionary = _chosen[i]
			_lights[i].position = s["position"]
			_lights[i].omni_range = s["radius"]
			_lights[i].light_color = s["color"]
	_draw_flames(near)
	_crackle(near)
	_shine()

func _shine() -> void:
	var dark := 1.0 - clampf(float(daylight.call()) if daylight.is_valid() else 0.0, 0.0, 1.0)
	for i in _chosen.size():
		var s: Dictionary = _chosen[i]
		var wobble := 1.0 + float(s["flicker"]) * 0.5 * (sin(_time * 11.0 + i * 2.1) + sin(_time * 7.3 + i))
		_lights[i].light_energy = float(s["energy"]) * dark * maxf(wobble, 0.2)
		_lights[i].visible = dark > 0.0

func _draw_flames(near: Array) -> void:
	if _flame_mesh == null:
		_flame_mesh = SphereMesh.new()
		_flame_mesh.radius = 0.09
		_flame_mesh.height = 0.24
		_flame_mesh.radial_segments = 6
		_flame_mesh.rings = 3
	var keep := {}
	for s: Dictionary in near:
		var key: String = s["key"]
		keep[key] = true
		var m: MeshInstance3D = _flames.get(key, null)
		if m == null:
			var mat := StandardMaterial3D.new()
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			mat.emission_enabled = true
			mat.albedo_color = s["color"]
			mat.emission = s["color"]
			m = MeshInstance3D.new()
			m.mesh = _flame_mesh
			m.material_override = mat
			add_child(m)
			_flames[key] = m
		m.position = s["position"]
		if _primed and not _known.has(key) and s["fire"]:
			Sound.play(LIGHT_EVENT, (s["position"] as Vector3) + global_position if is_inside_tree() else s["position"])
	for key: String in _flames.keys():
		if not keep.has(key):
			(_flames[key] as Node).free()
			_flames.erase(key)
	_known = keep
	_primed = true

func _crackle(near: Array) -> void:
	var keep := {}
	for s: Dictionary in near:
		if keep.size() >= CRACKLES:
			break
		if not s["fire"]:
			continue
		var key: String = s["key"]
		keep[key] = true
		var at: Vector3 = (s["position"] as Vector3) + (global_position if is_inside_tree() else Vector3.ZERO)
		var p: Variant = _crackles.get(key, null)
		if p == null or not is_instance_valid(p):
			p = Sound.play(CRACKLE_EVENT, at)
			if p != null:
				_crackles[key] = p
		elif p is AudioStreamPlayer3D:
			(p as AudioStreamPlayer3D).position = at
	for key: String in _crackles.keys():
		if not keep.has(key):
			if is_instance_valid(_crackles[key]):
				(_crackles[key] as Node).queue_free()
			_crackles.erase(key)
