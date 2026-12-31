extends Node
## AssetOverlay (autoload) — mounts the production asset pack over res:// at
## startup and resolves each canonical asset key to whichever content is live.
##
## The production pack (`assets.pck`) is built from the private assets
## submodule by `tools/build_pck.sh` (which shells out to Godot's own
## `--export-pack`). Inside that pck, production files sit under the fixed
## `res://_overlay/` namespace — NOT at the same path as the public
## placeholder — because `--export-pack` cannot remap a source file to an
## arbitrary destination path, so packing the private submodule's own tree in
## place can only ever reproduce that submodule's own layout under res://,
## never the public `res://assets/<rel>` layout. `resolve_path`
## below is the explicit substitute for path-collision overlay: prefer
## `res://_overlay/<rel>` when the mounted pack has it, else fall back to the
## committed placeholder at `res://assets/<rel>`.
##
## Every asset resolved this way must be committed with a non-import-claimed
## extension (`.raw`) — see assets/README.md. Godot's import pipeline compiles
## recognized types (e.g. `.png`) into `res://.godot/imported/*.ctex` and drops
## the raw bytes at the bare path entirely from any real export, so a plain
## `.png` can never be read back via FileAccess in a shipped build. `.raw`
## files are opaque to the importer and are packed byte-for-byte instead.
##
## This same pack-mount mechanism is how paid DLC content packs will be
## layered in later — a .pck is the unit of optional content.
const Diag := preload("res://src/core/diag.gd")

const PCK_NAME := "assets.pck"
## Internal namespace inside `assets.pck` for production-art overrides.
const OVERLAY_PREFIX := "res://_overlay/"
## Canonical placeholder key/path. Production art for this key lives at
## OVERLAY_PREFIX + PLACEHOLDER_REL inside the pack.
const PLACEHOLDER_REL := "textures/placeholder_character.png.raw"
const PLACEHOLDER_PATH := "res://assets/" + PLACEHOLDER_REL

var _production_active := false


func _ready() -> void:
	_production_active = _mount_production_pack()
	if _production_active:
		reload_manifest()   # a lookup made before the mount cached the public-only view


## True once the production .pck has been mounted over res://.
func has_production_assets() -> bool:
	return _production_active


## "production" when the .pck is mounted, "placeholder" otherwise.
func asset_mode() -> String:
	return "production" if _production_active else "placeholder"


## Resolve a canonical asset key (e.g. "textures/placeholder_character.png.raw")
## to whichever content is currently live: the mounted production override if
## present, else the committed public placeholder. Never hardcodes a
## private-only path — only the public prefix and the pack's internal
## namespace, both of which are safe to ship.
func resolve_path(rel: String) -> String:
	var overlay_path := OVERLAY_PREFIX + rel
	if FileAccess.file_exists(overlay_path):
		return overlay_path
	return "res://assets/" + rel


## Whether the mounted pack replaces this key.
func is_overridden(rel: String) -> bool:
	return resolve_path(rel).begins_with(OVERLAY_PREFIX)


## Load a canonical asset key as a texture, decoding raw PNG bytes directly
## (never `Image.load()` / `load()` — both resolve through Godot's disk/import
## machinery and do not see pack-mounted overrides at the bare `res://` path;
## see the module comment above).
func load_texture(rel: String) -> ImageTexture:
	var img := load_image(rel)
	return ImageTexture.create_from_image(img) if img != null else null


## The decoded image behind a canonical key, or null. PNG, and since Phase 242 JPEG (the terrain
## maps, `*.jpg.raw`), chosen by the key's extension.
func load_image(rel: String) -> Image:
	var path := resolve_path(rel)
	var bytes := FileAccess.get_file_as_bytes(path)
	var img := Image.new()
	var err := img.load_jpg_from_buffer(bytes) if rel.trim_suffix(".raw").ends_with(".jpg") else img.load_png_from_buffer(bytes)
	if err != OK:
		Diag.warn("[AssetOverlay] failed to decode %s: %s" % [path, error_string(err)])
		return null
	return img


## Phase 275 — decoded sounds by key, and the keys already reported unplayable (each warned once).
var _sounds: Dictionary = {}
var _sounds_missing: Dictionary = {}


## The Ogg Vorbis stream behind a canonical sound key (`sounds/....ogg.raw`), decoded from the raw bytes with
## `AudioStreamOggVorbis.load_from_buffer` (never `load()`, see the module comment) and cached, so the
## production override wins by key like a texture's. A key not ending in `.ogg.raw`, a key with no file, or
## bytes that do not decode warn once and return null every time after: the caller plays nothing and never
## crashes. Bytes cut off inside the headers decode to a stream of length 0 that never plays nor emits
## `finished` (a one-shot's player would never free), so length 0 counts as not decoding.
func load_sound(rel: String) -> AudioStream:
	if _sounds.has(rel):
		return _sounds[rel]
	if _sounds_missing.has(rel):
		return null
	if not rel.ends_with(".ogg.raw"):
		_sounds_missing[rel] = true
		Diag.warn("[AssetOverlay] sound key %s is not a .ogg.raw file; it stays silent" % rel)
		return null
	var path := resolve_path(rel)
	var stream: AudioStreamOggVorbis = null
	if FileAccess.file_exists(path):
		stream = AudioStreamOggVorbis.load_from_buffer(FileAccess.get_file_as_bytes(path))
	if stream == null or stream.get_length() <= 0.0:
		_sounds_missing[rel] = true
		Diag.warn("[AssetOverlay] no playable sound at %s (key %s); it stays silent" % [path, rel])
		return null
	_sounds[rel] = stream
	return stream


## Forget decoded sounds and the warned-missing keys (after mounting another pack; the suite uses it too).
func clear_sound_cache() -> void:
	_sounds = {}
	_sounds_missing = {}


## Committed public manifest: canonical key -> relative path, per asset kind
## ("textures", "meshes", "animations", and since Phase 275 "sounds"). Lists what EXISTS; an unlisted key is
## never an error — callers warn and fall back. The private pack overrides by
## key through `resolve_path`, so nothing branches on which side is present.
const MANIFEST_REL := "manifest.json"

var _manifest: Dictionary = {}
var _manifest_loaded := false


## The parsed manifest ({} when missing or malformed): the public manifest with the
## mounted pack's `manifest.json` merged over it by key, so a private pack that lists
## only its own keys does not hide the public ones. Parsed once and cached, including
## the "nothing found" outcome, so a missing file is not re-read on every lookup.
func manifest() -> Dictionary:
	if not _manifest_loaded:
		_manifest = merge_manifests(
			_read_manifest("res://assets/" + MANIFEST_REL),
			_read_manifest(OVERLAY_PREFIX + MANIFEST_REL))
		_manifest_loaded = true
	return _manifest


## Forget the cached manifest so the next lookup re-reads it. The cache holds the "nothing
## found" outcome too (a missing file is not re-read on every lookup), so anything that changes
## what is mounted under res:// after a first lookup must call this: `_ready` does after it
## mounts the production pack, and a caller that mounts one later should do the same.
func reload_manifest() -> void:
	_manifest = {}
	_manifest_loaded = false
	clear_sound_cache()   # Phase 275: a newly mounted pack may override a sound key


## `overlay` merged over `base`, per asset kind and per key (the overlay wins a clash).
## Neither argument is modified.
static func merge_manifests(base: Dictionary, overlay: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for source in [base, overlay]:
		for kind in source:
			var section = source[kind]
			if not section is Dictionary:
				continue
			if not out.has(kind):
				out[kind] = {}
			for key in section:
				out[kind][key] = section[key]
	return out


func _read_manifest(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}


## The first of `candidates` the manifest lists under `kind`, or "" when none is.
func first_key(kind: String, candidates: Array) -> String:
	for key in candidates:
		if has_key(kind, str(key)):
			return str(key)
	return ""


## Keys listed for `kind` ("textures" | "meshes" | "animations" | "sounds"), sorted.
func keys(kind: String) -> Array:
	var section = manifest().get(kind, {})
	var out: Array = section.keys() if section is Dictionary else []
	out.sort()
	return out


## True when the manifest lists `key` under `kind`.
func has_key(kind: String, key: String) -> bool:
	var section = manifest().get(kind, {})
	return section is Dictionary and key in section


## Canonical key for a creature-family model: `models/creatures/<Entity>.glb.raw`.
static func creature_model_key(entity_name: String) -> String:
	return "models/creatures/%s.glb.raw" % entity_name


## Canonical key for an item model: `models/items/<ItemId>.glb.raw`.
static func item_model_key(item_id: String) -> String:
	return "models/items/%s.glb.raw" % item_id


## Parse a `.glb.raw` key into a scene root via GLTFDocument (bytes only —
## never `load()`). Null (with a warning) when missing or undecodable.
func _load_gltf_scene(rel: String, public_only: bool = false) -> Node:
	var path := "res://assets/" + rel if public_only else resolve_path(rel)
	if not FileAccess.file_exists(path):
		Diag.warn("[AssetOverlay] missing model %s" % rel)
		return null
	var bytes := FileAccess.get_file_as_bytes(path)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err := doc.append_from_buffer(bytes, "", state)
	if err != OK:
		Diag.warn("[AssetOverlay] failed to parse %s: %s" % [path, error_string(err)])
		return null
	var scene := doc.generate_scene(state)
	_note_strides(scene, state.json)
	return scene


## The metres of ground a cycle of a rig's `walk` and `run` covers, from the clips' glTF extras (`stride_m`), as the
## metadata `RigTree.clip_ground_speeds` reads on the AnimationPlayer: the importer drops the extras of an animation.
static func _note_strides(scene: Node, json: Dictionary) -> void:
	var clips: Variant = json.get("animations", null)
	if scene == null or not clips is Array:
		return
	var player := scene.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if player == null:
		return
	for clip in clips:
		var extras: Variant = (clip as Dictionary).get("extras", null) if clip is Dictionary else null
		if not extras is Dictionary or not str((clip as Dictionary).get("name", "")) in ["walk", "run"]:
			continue
		var metres: Variant = (extras as Dictionary).get("stride_m", null)
		if (metres is float or metres is int) and is_finite(float(metres)) and float(metres) > 0.0:
			player.set_meta("%s_stride_m" % clip["name"], float(metres))


static func _first_mesh(n: Node) -> Mesh:
	var node := _first_mesh_node(n)
	return node.mesh if node != null else null

static func _first_mesh_node(n: Node) -> MeshInstance3D:
	if n is MeshInstance3D and n.mesh != null:
		return n
	for c in n.get_children():
		var m := _first_mesh_node(c)
		if m != null:
			return m
	return null


## Load a canonical key as a full scene root (meshes, skeleton and AnimationPlayer
## with node paths intact, so its clips resolve). Caller owns the node. Null on failure. `public_only` reads the committed
## placeholder even when the mounted pack overrides it (a test of the public files).
func load_rig_scene(rel: String, public_only: bool = false) -> Node3D:
	var root := _load_gltf_scene(rel, public_only)
	if root == null:
		return null
	if not root is Node3D:
		Diag.warn("[AssetOverlay] %s root is not a Node3D" % rel)
		root.free()
		return null
	return root as Node3D


## Load a canonical key as a Mesh (first mesh in the glTF). Null on failure.
func load_mesh(rel: String) -> Mesh:
	var root := _load_gltf_scene(rel)
	if root == null:
		return null
	var mesh := _first_mesh(root)
	root.free()
	if mesh == null:
		Diag.warn("[AssetOverlay] %s contains no mesh" % rel)
		return null
	# The glTF importer leaves COLOR_0 unused for albedo; item models carry their
	# per-part palette only there, so switch it on for surfaces that have colours.
	for s in mesh.get_surface_count():
		var mat := mesh.surface_get_material(s)
		if mat is BaseMaterial3D and mesh.surface_get_arrays(s)[Mesh.ARRAY_COLOR] != null:
			(mat as BaseMaterial3D).vertex_color_use_as_albedo = true
	return mesh


## Position of the first node named `node_name` in a model, in the model root's space (an empty marker such as a
## hair `anchor`, Phase 284). Null when the key does not load or has no such node. `in_mesh` gives it in the space of the
## mesh `load_mesh` returns, which leaves the mesh node's own transform behind (#1031).
func load_marker(rel: String, node_name: String, in_mesh: bool = false) -> Variant:
	var root := _load_gltf_scene(rel)
	if root == null:
		return null
	var out: Variant = marker_in(root, node_name, in_mesh)
	root.free()
	return out

static func marker_in(root: Node, node_name: String, in_mesh: bool = false) -> Variant:
	var node := root.find_child(node_name, true, false)
	if not node is Node3D:
		return null
	var at := _in_root(node, root)
	var mesh := _first_mesh_node(root) if in_mesh else null
	return (_in_root(mesh, root).affine_inverse() * at).origin if mesh != null else at.origin

static func _in_root(node: Node, root: Node) -> Transform3D:
	var t := Transform3D.IDENTITY
	var n := node
	while n != null and n != root:
		if n is Node3D:
			t = (n as Node3D).transform * t
		n = n.get_parent()
	return t


## Load a canonical key's clips as an AnimationLibrary. Empty library (with a
## warning) on failure, so callers can always attach the result.
func load_animation_library(rel: String) -> AnimationLibrary:
	var lib := AnimationLibrary.new()
	var root := _load_gltf_scene(rel)
	if root == null:
		return lib
	var player := root.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if player != null:
		for lib_name in player.get_animation_library_list():
			var src := player.get_animation_library(lib_name)
			for clip in src.get_animation_list():
				lib.add_animation(clip, src.get_animation(clip).duplicate())
	root.free()
	return lib


## Search well-known locations for the pack. No private path is hardcoded here —
## only the pack's file name and the standard binary/project directories.
func _mount_production_pack() -> bool:
	for candidate in _pack_candidates():
		if FileAccess.file_exists(candidate):
			var ok := ProjectSettings.load_resource_pack(candidate, true)
			if ok:
				return true
			Diag.warn("[AssetOverlay] found %s but failed to mount it" % candidate)
	return false


func _pack_candidates() -> Array[String]:
	var out: Array[String] = []
	# Next to the running binary (Steam / exported builds place it there).
	out.append(OS.get_executable_path().get_base_dir().path_join(PCK_NAME))
	# Project root (dev builds).
	out.append(ProjectSettings.globalize_path("res://" + PCK_NAME))
	return out
