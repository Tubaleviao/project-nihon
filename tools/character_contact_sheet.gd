extends Node
## Phase 405 — renders the character contact sheet the owner reviews. Per gender: the plain body from four sides and up close,
## in the novice's clothes and in armour; the main poses; every hair style from the front and from behind; every eye
## style; skin and eye colours; by day and by night. The bodies are the ones the game
## builds (`CharacterSlice.build_player_body`), so what is on the sheet is what is in the world, with or without the pack.
##
##   godot --path . res://tools/character_contact_sheet.tscn -- --sheet-out <file.png> [--sheet-look off] [--sheet-rows 0,1]
##       [--sheet-clips kneel:1,sit:0.5]
##   godot --headless --path . res://tools/character_contact_sheet.tscn -- --sheet-out <file.png> --sheet-join <a.png>,<b.png>
##
## The twelve rows (six per gender) may be drawn by several runs side by side and joined, top to bottom, by the second form.
##
## Needs a display (`xvfb-run` works). It never opens a world and never touches a save.

const CharacterSliceScript := preload("res://src/character/character_slice.gd")
const CELL := Vector2i(300, 340)
## The follow camera's default distance and pivot height (`PlayerSlice.CAMERA_DISTANCE`, `CAMERA_PIVOT_HEIGHT`).
const GAME_DISTANCE := 12.0
const GAME_PIVOT := 2.0
const GAME_FOV := 60.0
const GENDERS := ["masculine", "feminine"]
const HAIR := { "masculine": ["hair_m_crop", "hair_m_spiky", "hair_m_swept", "hair_m_mop", "hair_m_topknot", "hair_m_mohawk"],
	"feminine": ["hair_f_bob", "hair_f_long", "hair_f_twintails", "hair_f_ponytail", "hair_f_bun", "hair_f_braid"] }
const EYES := ["eyes_calm", "eyes_bright", "eyes_sharp", "eyes_gentle", "eyes_sleepy", "eyes_cat"]
const COLORS := { "masculine": 41, "feminine": 133 }
const CLOTHES := { "Chest": "NoviceTunic" }
const GEAR := { "Head": "FerriteHelmet", "Cape": "DuskfiberCloak", "Chest": "VeilsteelChestplate", "OffHand": "FerriteShield" }

var _view: SubViewport
var _camera: Camera3D
var _sun: DirectionalLight3D
var _env: Environment
var _slice: Node
var _label: Label

func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(flag)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else fallback

func _ready() -> void:
	var parts := _arg("--sheet-join", "")
	if parts != "":
		_join(parts.split(","))
	else:
		ProjectSettings.set_setting("nihon/graphics/character_look", _arg("--sheet-look", "on") != "off")
		_build_stage()
		await _render_all()
	get_tree().quit()

func _build_stage() -> void:
	_view = SubViewport.new()
	_view.size = CELL
	_view.own_world_3d = true
	_view.msaa_3d = Viewport.MSAA_4X
	_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_view)
	_env = Environment.new()
	_env.background_mode = Environment.BG_COLOR
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	var we := WorldEnvironment.new()
	we.environment = _env
	_view.add_child(we)
	_sun = DirectionalLight3D.new()
	_sun.rotation_degrees = Vector3(-48.0, 215.0, 0.0)   # the bodies face -Z: the light comes over the camera's shoulder
	_sun.shadow_enabled = true
	_view.add_child(_sun)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(60, 60)
	ground.mesh = plane
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.42, 0.52, 0.32)
	mat.roughness = 1.0
	ground.material_override = mat
	_view.add_child(ground)
	_camera = Camera3D.new()
	_view.add_child(_camera)
	_slice = CharacterSliceScript.new()
	_view.add_child(_slice)
	_label = Label.new()
	_label.position = Vector2(8, 4)
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_label.add_theme_constant_override("outline_size", 6)
	_view.add_child(_label)

func _light(night: bool) -> void:
	_env.background_color = Color(0.05, 0.07, 0.13) if night else Color(0.62, 0.74, 0.86)
	# The levels of `WeatherWiring.apply_sun`: noon, and a night with the sun gone.
	_env.ambient_light_color = Color(0.55, 0.6, 0.7)
	_env.ambient_light_energy = 0.08 if night else 0.5
	_sun.light_energy = 0.0 if night else 1.4
	_sun.light_color = Color(1.0, 0.95, 0.85)

## One picture: a body in a pose, seen from `yaw` degrees around it (0 looks at its face).
func _shot(c: Dictionary) -> Image:
	_light(bool(c.get("night", false)))
	var g: String = c["gender"]
	var look := { "name": "Sheet", "gender": g, "hair": c.get("hair", HAIR[g][0]), "hairColor": int(c.get("color", COLORS[g])),
		"skinColor": int(c.get("skin", 6)), "eyeColor": int(c.get("eyes", 225)) }
	if c.has("style"):
		look["eyes"] = c["style"]
	var iid: String = _slice.build_player_body(look, Vector3.ZERO)
	var worn: Dictionary = GEAR if c.get("gear", false) else CLOTHES if c.get("clothes", false) else {}
	for slot in worn:
		_slice.apply_equipment(iid, slot, worn[slot])
	_slice.set_held_item(iid, str(c.get("held", "")))
	var inst: Dictionary = _slice._instances[iid]
	var tree: AnimationTree = inst.get("anim_tree")
	var player := (inst["rig_node"] as Node).find_child("AnimationPlayer", true, false) as AnimationPlayer
	if tree != null:
		tree.active = false
	var clip: String = c.get("clip", "idle")
	if not player.has_animation(clip):
		clip = "idle"
	player.play(clip)
	player.seek(player.get_animation(clip).length * float(c.get("at", 0.0)), true)
	player.pause()
	var yaw := deg_to_rad(float(c.get("yaw", 0.0)))
	if c.get("far", false):
		_view.size = Vector2i(1920, 1080)   # the player's own pixels: a full screen, cut around the body
		_camera.fov = GAME_FOV
		var pitch := deg_to_rad(22.0)
		var dir := Vector3(sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch))
		_camera.position = Vector3(0, GAME_PIVOT, 0) + dir * GAME_DISTANCE
		_camera.look_at_from_position(_camera.position, Vector3(0, GAME_PIVOT * 0.5, 0))
	else:
		_view.size = CELL
		_camera.fov = 24.0
		var close: float = c.get("close", 0.0)   # 1 is the face alone, 0.6 the head with all its hair
		var at := Vector3(0, lerpf(0.56, 0.80, minf(1.0, close * 1.4)), 0)
		var away := lerpf(3.55, 0.95, close)
		_camera.look_at_from_position(at + Vector3(sin(yaw) * away, 0.45 * (1.0 - close), -cos(yaw) * away), at)
	_label.text = str(c["label"])
	_label.position = Vector2(8, 4)
	_label.scale = Vector2.ONE
	if c.get("far", false):   # inside the part of the screen that is cut out, at half its size
		_label.position = _camera.unproject_position(Vector3(0, 0.5, 0)) - Vector2(CELL) / 4.0 + Vector2(4, 2)
		_label.scale = Vector2.ONE * 0.5
	for i in 2:
		await RenderingServer.frame_post_draw
	var img := _view.get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	if c.get("far", false):
		# Twice as large as on the screen, to the pixel, so the lines can be judged.
		var at := Vector2i(_camera.unproject_position(Vector3(0, 0.5, 0)))
		img = img.get_region(Rect2i(at - CELL / 4, CELL / 2))
		img.resize(CELL.x, CELL.y, Image.INTERPOLATE_NEAREST)
	_slice.remove_character(iid)
	return img

func _rows() -> Array:
	var rows: Array = []
	for g in GENDERS:
		var tag: String = g.left(1).to_upper()
		rows.append([
			{ "gender": g, "label": tag + " front" }, { "gender": g, "label": tag + " three-quarter", "yaw": 40 },
			{ "gender": g, "label": tag + " side", "yaw": 90 }, { "gender": g, "label": tag + " back", "yaw": 180 },
			{ "gender": g, "label": tag + " face", "yaw": 0, "close": 1.0 }, { "gender": g, "label": tag + " face, turned", "yaw": 35, "close": 1.0 },
			{ "gender": g, "label": tag + " game camera", "yaw": 150, "far": true }])
		rows.append([
			{ "gender": g, "label": tag + " tunic worn", "clothes": true }, { "gender": g, "label": tag + " tunic, turned", "yaw": 40, "clothes": true },
			{ "gender": g, "label": tag + " tunic, back", "yaw": 180, "clothes": true },
			{ "gender": g, "label": tag + " armour", "yaw": 30, "gear": true, "held": "FerriteShortSword", "clip": "idle_combat" },
			{ "gender": g, "label": tag + " armour, back", "yaw": 205, "gear": true, "held": "FerriteShortSword", "clip": "idle_combat" },
			{ "gender": g, "label": tag + " run", "yaw": 70, "clip": "run", "clothes": true },
			{ "gender": g, "label": tag + " game camera, tunic", "yaw": 150, "far": true, "clothes": true }])
		rows.append([
			{ "gender": g, "label": tag + " idle", "yaw": 35, "at": 0.25 },
			{ "gender": g, "label": tag + " combat idle", "yaw": 35, "clip": "idle_combat", "held": "FerriteShortSword" },
			{ "gender": g, "label": tag + " walk", "yaw": 70, "clip": "walk" }, { "gender": g, "label": tag + " run", "yaw": 70, "clip": "run" },
			{ "gender": g, "label": tag + " attack: wind-up", "yaw": 50, "clip": "attack_1h", "at": 0.3, "held": "FerriteShortSword" },
			{ "gender": g, "label": tag + " attack: blow", "yaw": 50, "clip": "attack_1h", "at": 0.6, "held": "FerriteShortSword" },
			{ "gender": g, "label": tag + " night", "yaw": 35, "night": true }])
		for back in [false, true]:
			var hair_row: Array = []
			for h in HAIR[g]:
				hair_row.append({ "gender": g, "label": h + (" back" if back else ""), "yaw": 145 if back else 25, "hair": h, "close": 0.45 })
			var tone: Dictionary = { "masculine": [{ "skin": 40, "eyes": 128, "color": 33 }, { "skin": 20, "eyes": 235, "color": 151 }],
				"feminine": [{ "skin": 31, "eyes": 192, "color": 62 }, { "skin": 0, "eyes": 157, "color": 49 }] }[g][int(back)]
			hair_row.append({ "gender": g, "label": tag + " other skin and eyes", "close": 1.0, "yaw": 12, "hair": HAIR[g][1 + int(back)] }.merged(tone))
			rows.append(hair_row)
		var eyes_row: Array = []
		for i in EYES.size():
			eyes_row.append({ "gender": g, "label": tag + " " + EYES[i], "close": 1.0, "yaw": 8, "style": EYES[i], "eyes": [225, 149, 128, 41, 157, 245][i], "hair": HAIR[g][5 if g == "masculine" else 1] })
		eyes_row.append({ "gender": g, "label": tag + " eyes, turned", "close": 1.0, "yaw": 40, "style": "eyes_cat", "eyes": 239 })
		rows.append(eyes_row)
	var clips := _arg("--sheet-clips", "")
	if clips != "":   # `kneel:1,sit:0.5`: any clip at a share of its length, one gender a row
		return GENDERS.map(func(g): return Array(clips.split(",")).map(func(c: String): return { "gender": g, "label": c,
			"yaw": 50, "clip": c.get_slice(":", 0), "at": float(c.get_slice(":", 1)), "gear": _arg("--sheet-gear", "") != "" }))
	var picked := _arg("--sheet-rows", "")
	if picked != "":
		var some: Array = []
		for i in picked.split(","):
			some.append(rows[int(i)])
		return some
	return rows

func _render_all() -> void:
	var rows := _rows()
	var sheet := Image.create(CELL.x * (rows[0] as Array).size(), CELL.y * rows.size(), false, Image.FORMAT_RGB8)
	for y in rows.size():
		for x in (rows[y] as Array).size():
			sheet.blit_rect(await _shot(rows[y][x]), Rect2i(Vector2i.ZERO, CELL), Vector2i(x, y) * CELL)
	_save(sheet)

func _join(paths: PackedStringArray) -> void:
	var images: Array = []
	var height := 0
	for p in paths:
		images.append(Image.load_from_file(p))
		height += (images[-1] as Image).get_height()
	var sheet := Image.create((images[0] as Image).get_width(), height, false, Image.FORMAT_RGB8)
	var y := 0
	for img: Image in images:
		img.convert(Image.FORMAT_RGB8)
		sheet.blit_rect(img, Rect2i(Vector2i.ZERO, img.get_size()), Vector2i(0, y))
		y += img.get_height()
	_save(sheet)

func _save(sheet: Image) -> void:
	var out := _arg("--sheet-out", "user://character_contact_sheet.png")
	sheet.save_png(out)
	print("[Sheet] wrote %s (%s)" % [out, sheet.get_size()])
