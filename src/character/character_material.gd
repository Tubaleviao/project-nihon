extends RefCounted
## Character material pipeline (ROADMAP Phase 22) — docs/characters.md §17–§25.
##
## Builds ONE shared, parameterised ShaderMaterial and a shared 256×1 palette
## texture; every character part references the same material and carries only
## per-instance palette indices + channel scalars (§20), written with
## `set_instance_shader_parameter` — no new material (or texture) per part.
##
## All state lives in static members so a single preloaded script serves every
## CharacterSlice instance (tests create and free many within one run) and the
## palette texture / material are built once and shared.

const SHADER := preload("res://src/character/character_material.gdshader")
const OUTLINE_SHADER := preload("res://src/character/character_outline.gdshader")
const PALETTE_SIZE := 256

## Phase 405 — whether characters are drawn with light steps and an outline (docs/art/character-style.md "Shading").
## The graphics option `character_look` writes it (`GameSettings`); off, the material is lit like any other.
const LOOK_SETTING := "nihon/graphics/character_look"

## Palette index channels a caller may set per-instance (§20). Unknown keys are
## rejected (see set_index / get_index).
const INDEX_KEYS := ["base_index", "primary_index", "secondary_index", "accent_index"]

## Cached shared palette texture, keyed by colour CONTENT (not entry count) so
## two same-sized palettes with different colours never alias.
static var _palette_tex: ImageTexture = null
static var _palette_tex_key: int = 0

## The single shared ShaderMaterial every part uses (§20).
static var _shared_material: ShaderMaterial = null

## The single ShaderMaterial every attached glTF rig uses: same shader and palette as the
## capsules' material, but a separate resource so the rig's body sheets (detail, colour mask,
## channel mask) are never bound onto the procedural parts. One per kind, not one per character.
static var _rig_material: ShaderMaterial = null

## One rig material per creation body (`chibi_body_m`, ...) whose own sheets are bound (Phase 215).
## A body without sheets uses `_rig_material` and the `player*` sheets.
static var _body_materials: Dictionary = {}

## Phase 405 — `SHADER` compiled with its `TOON` part, and the one outline pass every drawn material shares.
static var _look_shader: Shader = null
static var _outline: ShaderMaterial = null

# ---------------------------------------------------------------------------
# The drawn look (Phase 405)
# ---------------------------------------------------------------------------

static func look_enabled() -> bool:
	return bool(ProjectSettings.get_setting(LOOK_SETTING, true))

## The character shader with the light steps compiled in: the same source, so the two cannot drift apart.
static func look_shader() -> Shader:
	if _look_shader == null:
		_look_shader = Shader.new()
		_look_shader.code = SHADER.code.replace("shader_type spatial;", "shader_type spatial;\n#define TOON")
	return _look_shader

static func outline_material() -> ShaderMaterial:
	if _outline == null:
		_outline = ShaderMaterial.new()
		_outline.shader = OUTLINE_SHADER
	return _outline

## Give a body, hair or gear material the look the option asks for. Its parameters stay, and so does every mesh on it.
static func apply_look(mat: ShaderMaterial) -> void:
	var on := look_enabled()
	var shader: Shader = look_shader() if on else SHADER
	if mat.shader != shader:
		mat.shader = shader
	mat.next_pass = outline_material() if on else null

## The option changed: every character already drawn follows, since they share these materials.
static func refresh_look() -> void:
	for mat in [_shared_material, _rig_material] + _body_materials.values():
		if mat != null:
			apply_look(mat)

# ---------------------------------------------------------------------------
# Palette texture
# ---------------------------------------------------------------------------

## Build (once) and return the shared 256×1 palette texture from a list of
## `Color` entries. Nearest/Point filtering is declared on the shader's sampler
## (`filter_nearest`), not the texture, so no import preset is involved. The
## texture is always PALETTE_SIZE wide (empty input is guarded), so a palette
## shorter than 256 entries repeats its last colour and a longer one truncates —
## the one-byte-per-index framing (§19) holds regardless of source length.
static func palette_texture(colors: Array) -> ImageTexture:
	if colors.is_empty():
		if _palette_tex == null:
			var empty := Image.create(1, 1, false, Image.FORMAT_RGBA8)
			empty.fill(Color.BLACK)
			_palette_tex = ImageTexture.create_from_image(empty)
			_palette_tex_key = 0
		return _palette_tex
	var key := _content_key(colors)
	if _palette_tex != null and _palette_tex_key == key:
		return _palette_tex
	var img := Image.create(PALETTE_SIZE, 1, false, Image.FORMAT_RGBA8)
	var last := colors.size() - 1
	for i in range(PALETTE_SIZE):
		img.set_pixel(i, 0, colors[mini(i, last)])
	_palette_tex = ImageTexture.create_from_image(img)
	_palette_tex_key = key
	return _palette_tex

# ---------------------------------------------------------------------------
# Shared material + per-instance parameters (§20)
# ---------------------------------------------------------------------------

## A ShaderMaterial on the character shader with `colors` bound as its palette.
static func _make_material(colors: Array) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = SHADER
	mat.set_shader_parameter("palette_tex", palette_texture(colors))
	return mat

## Point `mat` at the palette texture for `colors`. `palette_texture` is cached by colour
## content, so an unchanged palette is the same texture and writes nothing; a changed one
## (a later palette) is picked up by the already-built material instead of being ignored.
static func _refresh_palette(mat: ShaderMaterial, colors: Array) -> void:
	var tex := palette_texture(colors)
	if mat.get_shader_parameter("palette_tex") != tex:
		mat.set_shader_parameter("palette_tex", tex)

## The single shared ShaderMaterial (built once). The palette texture is bound
## here; per-part colour/channel values are written per-instance on each mesh
## via apply_instance() — a palette swap is a uniform write, never a new
## material or texture.
static func shared_material(colors: Array) -> ShaderMaterial:
	if _shared_material == null:
		_shared_material = _make_material(colors)
		apply_look(_shared_material)
	else:
		_refresh_palette(_shared_material, colors)
	return _shared_material

## The single rig ShaderMaterial (built once). Its textures are bound by the caller
## (CharacterSlice.attach_rig) through `bind_rig_textures`; per-character colour is written
## per mesh with apply_instance, so two characters share this resource.
static func rig_material(colors: Array) -> ShaderMaterial:
	if _rig_material == null:
		_rig_material = _make_material(colors)
		apply_look(_rig_material)
	else:
		_refresh_palette(_rig_material, colors)
	return _rig_material

## The rig material of one creation body. Same shader and palette as `rig_material`, a separate
## resource per body id so each keeps its own three sheets. An empty id returns `rig_material`.
static func body_material(colors: Array, body_id: String) -> ShaderMaterial:
	if body_id == "":
		return rig_material(colors)
	if not _body_materials.has(body_id):
		_body_materials[body_id] = _make_material(colors)
		apply_look(_body_materials[body_id])
	else:
		_refresh_palette(_body_materials[body_id], colors)
	return _body_materials[body_id]

## A fresh rig-style ShaderMaterial for one creature type (Phase 143). The avatar's rig material is
## shared and its three sheets are bound once, so a creature's own sheets need their own material;
## the caller caches it per type and binds the sheets with `bind_rig_textures`.
static func creature_material(colors: Array) -> ShaderMaterial:
	return _make_material(colors)

## The novice outfit's region of a 64x64 body sheet, in pixels (x, y, w, h): the band holding the
## torso, arms and legs UV islands. The art repo paints the NoviceTunic here in place; documented in
## assets/README.md ("Chibi body sheets") and docs/characters.md (Phase 215).
const NOVICE_OUTFIT_REGION := Rect2i(0, 20, 64, 32)

## The three sheet keys (detail, colour mask, channel) of a creation body such as `chibi_body_m`,
## in the order `bind_rig_textures` takes them. The public masks are black, so the body shows its
## skin index; the production pack overrides the keys by name.
static func body_sheet_keys(body_id: String) -> Array:
	var base := "textures/characters/bodies/%s" % body_id
	return [base + ".png.raw", base + "_color_mask.png.raw", base + "_channel.png.raw"]

## The own sheets of a creation body as { id, detail, color_mask, channel }, or {} when any of the
## three is not in the manifest or does not decode (the caller falls back to the `player*` sheets).
static func body_sheets(body_id: String) -> Dictionary:
	if body_id == "":
		return {}
	var texs: Array = []
	for k in body_sheet_keys(body_id):
		if not AssetOverlay.has_key("textures", k):
			return {}
		texs.append(AssetOverlay.load_texture(k))
	if texs.has(null):
		return {}
	return { "id": body_id, "detail": texs[0], "color_mask": texs[1], "channel": texs[2] }

## Bind the three body sheets on the rig material. Idempotent and write-free when the
## textures are already bound, so a rig attach does not rebind the same three.
static func bind_rig_textures(mat: ShaderMaterial, detail: Texture2D, color_mask: Texture2D, channel: Texture2D) -> void:
	for pair in [["detail_tex", detail], ["color_mask_tex", color_mask], ["channel_tex", channel]]:
		if mat.get_shader_parameter(pair[0]) != pair[1]:
			mat.set_shader_parameter(pair[0], pair[1])

## Write every per-instance shader parameter onto a part mesh (no new material).
## `base_index` is the base palette colour; `opts` carries the optional channel
## scalars (primary/secondary/accent indices, metalness, emission_strength,
## emission_index, roughness, wear) and `own_colour` (an item model drawn in its vertex colours, Phase 405).
static func apply_instance(mesh: GeometryInstance3D, base_index: int, opts: Dictionary = {}) -> void:
	mesh.set_instance_shader_parameter("base_index", _idx(base_index))
	mesh.set_instance_shader_parameter("primary_index", _idx(opts.get("primary_index", 0)))
	mesh.set_instance_shader_parameter("secondary_index", _idx(opts.get("secondary_index", 0)))
	mesh.set_instance_shader_parameter("accent_index", _idx(opts.get("accent_index", 0)))
	mesh.set_instance_shader_parameter("emission_index", _idx_region(opts.get("emission_index", 192), 192, 223))
	mesh.set_instance_shader_parameter("metalness", clampf(float(opts.get("metalness", 0.0)), 0.0, 1.0))
	mesh.set_instance_shader_parameter("emission_strength", clampf(float(opts.get("emission_strength", 0.0)), 0.0, 1.0))
	mesh.set_instance_shader_parameter("roughness", clampf(float(opts.get("roughness", 0.55)), 0.0, 1.0))
	mesh.set_instance_shader_parameter("wear", clampf(float(opts.get("wear", 0.0)), 0.0, 1.0))
	# A model exported without vertex colours would read as white: it keeps the palette tint instead.
	mesh.set_instance_shader_parameter("own_colour", 1.0 if bool(opts.get("own_colour", false)) and not _lacks_colours(mesh) else 0.0)

static func _lacks_colours(node: GeometryInstance3D) -> bool:
	var mesh := (node as MeshInstance3D).mesh as ArrayMesh if node is MeshInstance3D else null
	return mesh != null and mesh.get_surface_count() > 0 and mesh.surface_get_format(0) & Mesh.ARRAY_FORMAT_COLOR == 0

## CPU mirror of the shader's colour-mask blend (before detail and wear): the base
## palette colour, then each mask channel mixes toward its own index (R primary,
## G secondary, B accent). `indices` holds the INDEX_KEYS of a part mesh. Tests use
## it to prove a lit mask pixel overrides skin without rendering a frame.
static func mask_albedo(colors: Array, indices: Dictionary, mask: Color) -> Color:
	var pick := func(key: String) -> Color:
		if colors.is_empty():
			return Color.BLACK
		return colors[clampi(int(indices.get(key, 0)), 0, colors.size() - 1)]
	var col: Color = pick.call("base_index")
	col = col.lerp(pick.call("primary_index"), mask.r)
	col = col.lerp(pick.call("secondary_index"), mask.g)
	col = col.lerp(pick.call("accent_index"), mask.b)
	return col

# ---------------------------------------------------------------------------
# Per-instance palette swap (§20)
# ---------------------------------------------------------------------------

## Write one palette index channel on a part mesh (no new texture, no new
## material). `key` is one of base_index / primary_index / secondary_index /
## accent_index; unknown keys are rejected (-1). Returns the clamped value.
static func set_index(mesh: GeometryInstance3D, key: String, index: int) -> int:
	if key not in INDEX_KEYS:
		return -1
	var clamped := _idx(index)
	mesh.set_instance_shader_parameter(key, clamped)
	return clamped

## Read a palette index channel back from a part mesh (round-trip / tests).
static func get_index(mesh: GeometryInstance3D, key: String) -> int:
	if key not in INDEX_KEYS:
		return -1
	return int(mesh.get_instance_shader_parameter(key))

# ---------------------------------------------------------------------------
# Internals
# ---------------------------------------------------------------------------

## Stable content hash so two palettes with equal size but different colours
## never alias in the cache.
static func _content_key(colors: Array) -> int:
	var h := 17
	for c in colors:
		h = (h * 31 + str(c).hash()) & 0x7fffffff
	return h

static func _idx(v) -> int:
	if v is int or v is float:
		return clampi(int(v), 0, PALETTE_SIZE - 1)
	return 0

static func _idx_region(v, lo: int, hi: int) -> int:
	if v is int or v is float:
		return clampi(int(v), lo, hi)
	return lo
