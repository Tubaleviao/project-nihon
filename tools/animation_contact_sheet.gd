extends Node
## Phase 406 — renders motion the owner can review, and measures it. Two modes:
##
##   strips of a clip, frame by frame, straight from the rig:
##     godot --path . --fixed-fps 60 res://tools/animation_contact_sheet.tscn -- --sheet-out <file.png>
##         --sheet-rig m|f|<CreatureType> --sheet-clips chop,mine [--sheet-frames 8] [--sheet-yaw 60]
##   a scripted scene through the game's own bodies (locomotion, animation tree, body layer), one PNG per frame:
##     godot --path . --fixed-fps 60 res://tools/animation_contact_sheet.tscn -- --live <scenario> --sheet-dir <folder>
##         [--sheet-rig ...] [--sheet-every 2] [--sheet-yaw 60]
##
## A live run also prints one line, `[live] <scenario> worst joint speed <deg/s> pops <n>`: a pop is a joint that turns
## faster than POP_DEG_PER_S in one frame, which is what a cut between two poses looks like. Needs a display
## (`xvfb-run` works). It never opens a world and never touches a save.

const CharacterSliceScript := preload("res://src/character/character_slice.gd")
const CreatureSliceScript := preload("res://src/creature/creature_slice.gd")
const CELL := Vector2i(240, 240)
const POP_DEG_PER_S := 2400.0

## Player scenarios: [seconds, event], run in order. Events are read by `_event`.
const PLAYER_SCENES := {
	"run_stop": { "seconds": 2.6, "events": [[0.4, "run"], [1.6, "stop"]] },
	"turn": { "seconds": 2.4, "events": [[0.2, "run"], [1.0, "right"], [1.7, "back"]] },
	"jump": { "seconds": 1.8, "events": [[0.3, "jump"]] },
	"run_jump": { "seconds": 2.2, "events": [[0.1, "run"], [0.7, "jump"]] },
	"combo": { "seconds": 2.6, "held": "FerriteShortSword", "events": [[0.3, "swing"], [0.8, "swing"], [1.3, "swing"]] },
	"punch": { "seconds": 1.8, "events": [[0.3, "swing"], [0.7, "swing"]] },
	"run_swing": { "seconds": 2.0, "held": "FerriteShortSword", "events": [[0.2, "swing"], [0.35, "run"], [1.2, "swing"], [1.3, "stop"]] },
	"hit": { "seconds": 2.4, "events": [[0.3, "hit_front"], [0.9, "hit_left"], [1.5, "stagger"]] },
	"chop": { "seconds": 2.8, "held": "StoneAxe", "events": [[0.2, "chop"], [2.3, "release"]] },
	"mine": { "seconds": 2.8, "held": "FerritePick", "events": [[0.2, "mine"], [2.3, "release"]] },
	"death": { "seconds": 1.8, "events": [[0.3, "die"]] },
}
const CREATURE_SCENES := {
	"walk_run": { "seconds": 3.6, "events": [[0.3, "walk"], [1.6, "run"], [2.8, "stop"]] },
	"bite": { "seconds": 2.0, "events": [[0.4, "swing"], [1.2, "swing"]] },
	"hurt": { "seconds": 2.0, "events": [[0.4, "hit_front"], [1.1, "stagger"]] },
	"circle": { "seconds": 3.0, "events": [[0.1, "run"], [0.8, "right"], [1.5, "right"], [2.2, "right"]] },
	"death": { "seconds": 1.8, "events": [[0.4, "die"]] },
}

var _view: SubViewport
var _camera: Camera3D
var _chars: Node
var _beasts: Node

func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(flag)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else fallback

func _ready() -> void:
	_build_stage()
	if _arg("--live", "") != "":
		for scene in _arg("--live", "").split(","):
			await _live(scene)
	else:
		await _strips()
	get_tree().quit()

func _build_stage() -> void:
	_view = SubViewport.new()
	_view.size = CELL
	_view.own_world_3d = true
	_view.msaa_3d = Viewport.MSAA_2X
	_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_view)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.62, 0.74, 0.86)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.6, 0.7)
	env.ambient_light_energy = 0.6
	var we := WorldEnvironment.new()
	we.environment = env
	_view.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48.0, 215.0, 0.0)
	sun.shadow_enabled = true
	sun.light_energy = 1.4
	_view.add_child(sun)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(80, 80)
	ground.mesh = plane
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = "shader_type spatial; varying vec3 w; void vertex() { w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() { vec2 g = step(0.5, fract(w.xz * 0.5)); ALBEDO = mix(vec3(0.42, 0.52, 0.32), vec3(0.36, 0.46, 0.28), abs(g.x - g.y)); ROUGHNESS = 1.0; }"
	ground.material_override = mat
	_view.add_child(ground)
	_camera = Camera3D.new()
	_camera.fov = 26.0
	_view.add_child(_camera)
	_chars = CharacterSliceScript.new()
	_view.add_child(_chars)

func _look(at: Vector3, size: float) -> void:
	var yaw := deg_to_rad(float(_arg("--sheet-yaw", "60")))
	var away := size * 3.4
	_camera.look_at_from_position(at + Vector3(sin(yaw) * away, size * 0.55, -cos(yaw) * away), at)

func _grab() -> Image:
	await RenderingServer.frame_post_draw
	var img := _view.get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	return img

func _player_body(held: String) -> String:
	var g := "feminine" if _arg("--sheet-rig", "m") == "f" else "masculine"
	var iid: String = _chars.build_player_body({ "name": "Sheet", "gender": g, "hair": "hair_f_bob" if g == "feminine" else "hair_m_crop",
		"hairColor": 41, "skinColor": 6, "eyeColor": 225 }, Vector3.ZERO)
	_chars.apply_equipment(iid, "Chest", "NoviceTunic")
	_chars.set_nameplate(iid, "")
	_chars.set_held_item(iid, held)
	return iid

func _is_player() -> bool:
	return _arg("--sheet-rig", "m") in ["m", "f"]

# --- strips ------------------------------------------------------------------------------------------------------

func _strips() -> void:
	var clips := _arg("--sheet-clips", "idle").split(",")
	var frames := int(_arg("--sheet-frames", "8"))
	var sheet := Image.create(CELL.x * frames, CELL.y * clips.size(), false, Image.FORMAT_RGB8)
	var rig: Node
	var held := _arg("--sheet-held", "")
	if _is_player():
		var iid := _player_body(held)
		rig = _chars._instances[iid]["rig_node"]
		(_chars._instances[iid]["anim_tree"] as AnimationTree).active = false
		_look(Vector3(0, 0.62, 0), 0.95)
	else:
		_beasts = CreatureSliceScript.new()
		_view.add_child(_beasts)
		_beasts.apply_creature_state("b", _arg("--sheet-rig", ""), "idle", Vector3.ZERO, 10.0)
		_beasts.visuals().attach("b", _beasts._instances["b"])
		_beasts.set_process(false)
		var m: Dictionary = _beasts.visuals().models["b"]
		(m["tree"] as AnimationTree).active = false
		(m["node"] as Node3D).scale = Vector3.ONE
		rig = m["node"]
		_look(Vector3(0, 0.5, 0), 1.3)
	var player := rig.find_child("AnimationPlayer", true, false) as AnimationPlayer
	for row in clips.size():
		if not player.has_animation(clips[row]):
			print("[sheet] no clip %s" % clips[row])
			continue
		player.play(clips[row])
		for f in frames:
			player.seek(player.get_animation(clips[row]).length * float(f) / float(maxi(1, frames - 1)), true)
			player.pause()
			await _grab()
			sheet.blit_rect(await _grab(), Rect2i(Vector2i.ZERO, CELL), Vector2i(f * CELL.x, row * CELL.y))
	sheet.save_png(_arg("--sheet-out", "sheet.png"))
	print("[sheet] wrote %s" % _arg("--sheet-out", "sheet.png"))

# --- live --------------------------------------------------------------------------------------------------------

## The scripted body: where it is and what it does this frame. Player movement mirrors `PlayerSlice` (instant
## horizontal velocity, 5 m/s jump, 9.8 m/s2), creature movement a constant speed along its heading.
var _pos := Vector3.ZERO
var _vel := Vector3.ZERO
var _heading := Vector3(0, 0, -1)
var _speed := 0.0
var _ground := true
var _state := "idle"
var _work := ""
var _work_t := 0.0

func _live(scene: String) -> void:
	var table: Dictionary = PLAYER_SCENES if _is_player() else CREATURE_SCENES
	if not table.has(scene):
		print("[live] unknown scenario %s" % scene)
		return
	_pos = Vector3.ZERO; _vel = Vector3.ZERO; _heading = Vector3(0, 0, -1); _speed = 0.0; _ground = true; _state = "idle"; _work = ""
	var spec: Dictionary = table[scene]
	var iid := "b"
	var skel: Skeleton3D
	if _is_player():
		iid = _player_body(str(spec.get("held", "")))
		_chars.set_player_character(iid)
		skel = (_chars._instances[iid]["rig_node"] as Node).find_children("*", "Skeleton3D", true, false)[0]
	else:
		_beasts = CreatureSliceScript.new()
		_view.add_child(_beasts)
		_beasts.set_process(false)
		_beasts.apply_creature_state("b", _arg("--sheet-rig", ""), "idle", Vector3.ZERO, 10.0)
		_beasts.visuals().attach("b", _beasts._instances["b"])
		skel = (_beasts.visuals().models["b"]["node"] as Node).find_children("*", "Skeleton3D", true, false)[0]
	var posed := { "now": [] }
	var note := func() -> void: posed["now"] = range(skel.get_bone_count()).map(func(i): return skel.global_basis.get_rotation_quaternion() * skel.get_bone_global_pose(i).basis.get_rotation_quaternion())
	skel.skeleton_updated.connect(note)
	var dir := _arg("--sheet-dir", "")
	var every := int(_arg("--sheet-every", "2"))
	var events: Array = (spec["events"] as Array).duplicate()
	var t := -0.6   # the body settles before the clock starts: a new model grows in, the tree enters its idle
	var frame := 0
	var last: Array = []
	var worst := 0.0
	var pops := 0
	var worst_at := ""
	while t < float(spec["seconds"]):
		await get_tree().process_frame
		var delta := get_process_delta_time()
		t += delta
		while not events.is_empty() and t >= float(events[0][0]):
			_event(iid, events.pop_front()[1])
		_advance(iid, delta)
		var img := await _grab()
		if t < 0.0:
			last = posed["now"]
			continue
		var now: Array = posed["now"]
		for i in mini(last.size(), now.size()):
			var rate := rad_to_deg((last[i] as Quaternion).angle_to(now[i])) / delta
			if rate > POP_DEG_PER_S:
				pops += 1
			if rate > worst:
				worst = rate
				worst_at = "%s at %.2f s" % [skel.get_bone_name(i), t]
		last = now
		if dir != "" and frame % every == 0:
			img.save_png("%s/%s_%s_%03d.png" % [dir, _arg("--sheet-rig", "m"), scene, frame / every])
		frame += 1
	print("[live] %s %s worst joint speed %d deg/s (%s) pops %d" % [_arg("--sheet-rig", "m"), scene, roundi(worst), worst_at, pops])
	if _is_player():
		_chars.remove_character(iid)
	else:
		_beasts.free()

func _event(iid: String, what: String) -> void:
	match what:
		"walk": _speed = 1.6
		"run": _speed = 4.5
		"stop": _speed = 0.0
		"right": _heading = _heading.rotated(Vector3.UP, -PI / 2.0)
		"back": _heading = -_heading
		"jump":
			_vel.y = 5.0
			_ground = false
		"swing":
			if _is_player():
				_chars.trigger_attack(iid)
			else:
				_beasts.trigger_attack_animation("b")
		"hit_front", "hit_left", "stagger":
			var from := _heading if what != "hit_left" else _heading.rotated(Vector3.UP, PI / 2.0)
			var target: Node = _chars if _is_player() else _beasts.visuals()
			if target.has_method("push_body"):   # the direction of the blow, on a build that has it
				target.push_body(iid, -from, 1.0 if what == "stagger" else 0.6)
			if _is_player():
				_chars.trigger_hit(iid, what == "stagger")
			else:
				_beasts.trigger_hit_animation("b", "stagger" if what == "stagger" else "hit")
		"chop", "mine":
			_work = what
			_work_t = 0.0
			_chars.trigger_work(iid, what)
		"release":
			_work = ""
			_chars.stop_work(iid)
		"die":
			if _is_player():
				_chars._instances[iid]["locomotion"].trigger_death("death_back")
			else:
				_state = "dead"

func _advance(iid: String, delta: float) -> void:
	var flat := _heading * _speed
	if not _ground:
		_vel.y -= 9.8 * delta
	_pos += Vector3(flat.x, _vel.y, flat.z) * delta
	if _pos.y <= 0.0:
		_pos.y = 0.0
		_vel.y = 0.0
		_ground = true
	var at := Vector3(_pos.x, 0.0, _pos.z)
	if _is_player():
		if _work != "":
			_work_t += delta
			var length: float = _chars.work_clip_length(iid, _work)
			if _work_t >= length:
				_work_t -= length
				_chars.trigger_work(iid, _work)
		_chars.sync_player_avatar(iid, _pos, flat, _vel.y, _ground, delta, func(_xz: Vector2) -> float: return 0.0)
		_look(at + Vector3(0, 0.75, 0), 1.25)
	else:
		_beasts.apply_creature_state("b", _arg("--sheet-rig", ""), _state, _pos, 10.0)
		_beasts.visuals().tick(_beasts._instances, Vector3(0, 0, 3), false, delta)
		_look(at + Vector3(0, 0.5, 0), 1.5)
