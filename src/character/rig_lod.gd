extends RefCounted
## Phase 405 — the coarser meshes of a rig scene. A body `<key>.glb.raw` may have `<key>_lod1.glb.raw` to `_lod3`, on the
## same skeleton and without clips (issue #1019): the mesh is swapped on the playing skeleton. The avatar's level 1
## (`CharacterSlice.LOD1_DISTANCE` to the impostor) draws `_lod1`.

const FULL_META := "lod0_mesh"
## LOD key -> its Mesh, or null once settled as missing.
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

## Draw the body of a rig scene at `level` (0 is the full mesh).
static func apply(scene: Node, rig_key: String, level: int) -> void:
	for n in scene.find_children("*", "MeshInstance3D", true, false):
		var body := n as MeshInstance3D
		if body.skin == null:
			continue
		if not body.has_meta(FULL_META):
			if level <= 0:
				return
			body.set_meta(FULL_META, body.mesh)
		var mesh: Mesh = mesh_for(rig_key, level) if level > 0 else null
		body.mesh = mesh if mesh != null else body.get_meta(FULL_META)
		return
