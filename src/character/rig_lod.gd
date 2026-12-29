extends RefCounted
## Phase 405 — the coarser meshes of a rig scene. A body `<key>.glb.raw` may have `<key>_lod1.glb.raw` to `_lod3`, on the
## same skeleton and without clips (issue #1019): the mesh is swapped on the playing skeleton. The avatar's level 1
## (`CharacterSlice.LOD1_DISTANCE` to the impostor) draws `_lod1`.
## Clothes work the same way: an item with an `outfit` draws the wearer as `outfits/<outfit>_<body>.glb.raw` (and its LODs)
## in place of the plain body, so there is one mesh to draw and nothing under the cloth to show through it.

const OUTFIT_KEY_FORMAT := "models/characters/outfits/%s_%s"
const FULL_META := "lod0_mesh"
## On a rig scene: the key it was loaded from, the outfit it wears and the level it is drawn at.
const KEY_META := "rig_key"
const OUTFIT_META := "outfit"
const LEVEL_META := "lod_level"
## LOD or outfit key -> its Mesh, or null once settled as missing.
static var _meshes: Dictionary = {}

static func lod_key(rig_key: String, level: int) -> String:
	return rig_key.replace(".glb.raw", "_lod%d.glb.raw" % level)

## The mesh of `rig_key` at `level`, null when it has none. A pack that replaces the body but not its LOD must not
## show the public placeholder far away, so both have to come from the same side.
static func mesh_for(rig_key: String, level: int) -> Mesh:
	var key := lod_key(rig_key, level)
	if not _meshes.has(key):
		var usable: bool = AssetOverlay.has_key("meshes", key) and AssetOverlay.is_overridden(key) == AssetOverlay.is_overridden(rig_key)
		_meshes[key] = AssetOverlay.load_mesh(key) if usable else null
	return _meshes[key]

## The key of `rig_key`'s body in an outfit, `rig_key` itself when there is no such mesh on the body's own side (public or
## pack): a pack without the outfit keeps showing its plain body.
static func dressed_key(rig_key: String, outfit: String) -> String:
	if outfit == "":
		return rig_key
	var key := OUTFIT_KEY_FORMAT % [outfit, rig_key.get_file()]
	return key if AssetOverlay.has_key("meshes", key) and AssetOverlay.is_overridden(key) == AssetOverlay.is_overridden(rig_key) else rig_key

## Put the body of a rig scene in `outfit` ("" takes it off), at the level it is drawn at. True when there is a mesh for it.
static func wear(scene: Node, outfit: String) -> bool:
	var key := str(scene.get_meta(KEY_META, ""))
	if key == "":
		return false
	scene.set_meta(OUTFIT_META, outfit)
	apply(scene, key, int(scene.get_meta(LEVEL_META, 0)))
	return dressed_key(key, outfit) != key

## The full mesh of an outfit's key, one for everyone who wears it: `AssetOverlay.load_mesh` reads the file every time.
static func full_mesh(key: String) -> Mesh:
	if not _meshes.has(key):
		_meshes[key] = AssetOverlay.load_mesh(key)
	return _meshes[key]

## Draw the body of a rig scene at `level` (0 is the full mesh), in the outfit it wears.
static func apply(scene: Node, rig_key: String, level: int) -> void:
	scene.set_meta(LEVEL_META, level)
	var key := dressed_key(rig_key, str(scene.get_meta(OUTFIT_META, "")))
	for n in scene.find_children("*", "MeshInstance3D", true, false):
		var body := n as MeshInstance3D
		if body.skin == null:
			continue
		if not body.has_meta(FULL_META):
			if level <= 0 and key == rig_key:
				return
			body.set_meta(FULL_META, body.mesh)
		var mesh: Mesh = mesh_for(key, level) if level > 0 else null
		if mesh == null and key != rig_key:
			mesh = full_mesh(key)
		body.mesh = mesh if mesh != null else body.get_meta(FULL_META)
		return
