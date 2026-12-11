extends RefCounted
## Chunk build, input gathering and unload, moved out of `VoxelSlice` verbatim (Phase 154).
## `s` is the owning slice; every moved method keeps a forwarder on the slice.

const TickProbe := preload("res://src/core/tick_probe.gd")
const VoxelConsts := preload("res://src/terrain/voxel_consts.gd")
const VoxelMesh := preload("res://src/terrain/voxel_mesh.gd")
const FreshWaterMesh := preload("res://src/terrain/fresh_water_mesh.gd")
const ChunkSurface := preload("res://src/terrain/chunk_surface.gd")
const GroundCover := preload("res://src/terrain/ground_cover.gd")
const TerrainWeights := preload("res://src/terrain/terrain_weights.gd")
const EditRemesh := preload("res://src/terrain/edit_remesh.gd")
var s: Node

## Phase 239 — draw each chunk's ground through the RenderingServer (`ChunkSurface`) instead of a
## `MeshInstance3D`. Off by default so the suite's rigs keep their node-based meshes; the game turns it on.
var render_server_surfaces := false
## Phase 243 — when set (a rendered client on the high terrain shader), a rebuilt chunk's old surface is
## handed to this `LodFade` and cross-fades with the new one instead of vanishing in one frame.
var lod_fade: Node = null

func _init(slice: Node) -> void:
	s = slice

## A chunk heightmap of the full shape (`CHUNK_SIZE`²). Only those are handed to a build as a known neighbour: the
## native builders index a neighbour as a whole chunk, and an out-of-range read there is a worker segfault, not an
## error (Perf playtest, flight step). A wrong-shaped one counts as unknown, so the worker fills its edge itself.
static func is_full_map(hm: Variant) -> bool:
	return hm is Array and (hm as Array).size() == VoxelConsts.CHUNK_SIZE * VoxelConsts.CHUNK_SIZE

## Set once `build_chunk` has warned about a wrong-shaped heightmap.
var _warned_short_map := false

## Build (or rebuild) the mesh and collision for one chunk.
##
## Phase 42 — `arrays` is the optional result of a `build_chunk_arrays()` call made
## on a WORKER, and `revision` is the `chunk_revision` it was dispatched at (see
## `chunk_revision`); omit both for the synchronous build, which resolves its own
## input and is what the bus path, the edit path and every isolated test use.
##
## Returns TRUE when a mesh was attached, FALSE when the call was a no-op. Two refusals:
## a worker result whose revision has moved on, and (Phase 42 review) a worker result that
## carried NOTHING — a failed task. The second one used to fall through to the synchronous
## branch below and rebuild the whole chunk on the main thread, which is exactly the stall
## the worker exists to remove, done SILENTLY. It is a refusal now, and the manager answers
## a refusal with a fresh dispatch (see `ChunkManager._apply_build_entry`). The 2-arg form
## is untouched: an empty `arrays` with no revision means "build it here", on purpose.
## Phase 189 — `collide` false parks the chunk's collision shape instead of attaching it (see
## `attach_parked_collision`); the chunk manager passes it for ground no body can reach yet.
func build_chunk(chunk_pos: Vector2i, heightmap: Array, arrays: Dictionary = {}, revision: int = -1, collide: bool = true, stagger: bool = false) -> bool:
	var key = s._chunk_key(chunk_pos)
	if revision >= 0 and revision != s.chunk_revision(chunk_pos):
		return false   # stale worker result: this chunk was rebuilt while it was in flight
	if arrays.is_empty() and revision >= 0:
		return false   # a worker build that produced nothing: refuse, do not rebuild here
	s._chunk_revision[key] = s.chunk_revision(chunk_pos) + 1

	# Remember the base heightmap so edits can be reapplied on rebuild.
	if not is_full_map(heightmap) and not _warned_short_map:
		_warned_short_map = true   # once: the gathers already treat it as an unknown neighbour
		s.Diag.warn("VoxelSlice: chunk %s was built from a heightmap of %d tiles, not %d; its neighbours will regenerate its edge" % [key, heightmap.size(), s.CHUNK_SIZE * s.CHUNK_SIZE])
	s._heightmaps[key] = heightmap
	s._settle.release_chunk(key)   # Phase 137: columns parked until this chunk loaded settle now
	if s._guess_heightmaps.has(key):
		if s._guess_heightmaps[key] != heightmap:
			s.Diag.warn("VoxelSlice: chunk %s was built from a heightmap that differs from the guess its neighbours were built against; seams may show" % key)
		s._guess_heightmaps.erase(key)

	# Remove any previous version of this chunk (Phase 243: its drawn surface cross-fades out).
	var old_surface: Node = null
	var old_shapes: Array = _shapes_of(key)   # PR #648 review: an edit's unchanged quadrants keep their built shape
	if s._chunks.has(key):
		if lod_fade != null and is_instance_valid(lod_fade):
			old_surface = (s._chunks[key] as Node).get_node_or_null("Surface")   # freed with its root unless handed over
		s._chunks[key].queue_free()
		s._chunks.erase(key)

	var root := Node3D.new()
	root.name = "Chunk_%s" % key
	s.add_child(root)
	s._chunks[key] = root
	if s._standins.has(key):
		s._free_standin(key)   # the folded-frame chunk is here: its stand-in goes (Phase 120)

	# --- Visual mesh + collision from ONE triangle soup ---
	# The rare-vein deposits below are added AFTER this, deliberately: they are
	# decoration, and a box the player can see but not stand on is the correct
	# read for "a vein showing through the ground". Collision built from this
	# surface can therefore never inherit one.
	var built: Dictionary = arrays
	TickProbe.begin("chunk_attach_arrays")
	if built.is_empty() and not s.attach_geometry and not s.attach_collision:
		built = s.no_geometry_arrays()   # #437: nothing below reads the arrays on a rig that wants neither
	elif built.is_empty():
		# Only the SYNCHRONOUS path reaches this now: a worker result that carried nothing
		# was refused above rather than quietly rebuilt here (Phase 42 review).
		built = VoxelMesh.build_terrain_arrays(chunk_pos, heightmap, s.collect_build_runs(chunk_pos, heightmap), true)
		if s.attach_geometry:
			var biomes: Dictionary = s.gather_biomes_for(chunk_pos)
			TerrainWeights.apply(built, chunk_pos, biomes, s._world_seed())   # Phase 242
			TerrainWeights.apply_dug(built, chunk_pos, heightmap, { "edits": _gather_edits(chunk_pos),
				"neighbour_heightmaps": _gather_neighbour_heightmaps(chunk_pos), "biomes": biomes })   # Phase 300/301
	# A chunk-local build puts the node at the chunk's corner: the corner is summed with the scene
	# offset in double precision, so far from the origin the node's position is small and exact and
	# the vertices stay small too (float32 vertices at 2e7 m would snap to 2 m and shatter the ground).
	root.position = s._origin.value
	if bool(built.get("local", false)):
		root.position = Vector3(
			float(chunk_pos.x * s.CHUNK_SIZE) * s.TILE_SIZE + s._origin.value.x,
			s._origin.value.y,
			float(chunk_pos.y * s.CHUNK_SIZE) * s.TILE_SIZE + s._origin.value.z)
	# The chunk's middle in the root's own space: what a fold reads to know which chunk a carried
	# root stands in for (`adopt_standins`).
	var half = float(s.CHUNK_SIZE) * s.TILE_SIZE * 0.5
	if bool(built.get("local", false)):
		root.set_meta("centre", Vector3(half, 0.0, half))
	else:
		root.set_meta("centre", Vector3(float(chunk_pos.x * s.CHUNK_SIZE) * s.TILE_SIZE + half, 0.0,
			float(chunk_pos.y * s.CHUNK_SIZE) * s.TILE_SIZE + half))
	TickProbe.end()
	var chunk_mat = null
	TickProbe.begin("chunk_attach_mesh")
	if s.attach_geometry:
		chunk_mat = s._terrain_material_for(s._biome_at(s._chunk_center_xz(chunk_pos)))
		var drawn := false
		if render_server_surfaces:
			# Phase 239: the ground goes in through the RenderingServer, no MeshInstance3D per chunk.
			var surface_node: Node3D = ChunkSurface.new()
			surface_node.name = "Surface"
			if surface_node.setup(built, chunk_mat):
				root.add_child(surface_node)
				if not surface_node.index_pending():
					GameBus.ground_drawn.emit(surface_node)   # Phase 305; an indexing surface emits it once indexed
				drawn = true
				if old_surface != null:
					lod_fade.cross_fade([old_surface], [surface_node])
					old_surface = null
			else:
				surface_node.free()
		if not drawn:
			var surface = s._mesh_from_arrays(built)
			var mesh_inst := MeshInstance3D.new()
			mesh_inst.mesh = surface
			mesh_inst.material_override = chunk_mat
			root.add_child(mesh_inst)

		# Phase 247: grass and bushes on the drawn natural ground; part of the chunk root, so a rebuild or unload takes them.
		var cover: Node3D = GroundCover.ground_cover_for(built, chunk_pos, int(s._world_seed()), s._biome_at(s._chunk_center_xz(chunk_pos)), s.chunk_manager._near.ring_from_player(chunk_pos) if s.chunk_manager != null and s.chunk_manager.get("_near") != null else -1)
		if cover != null:
			root.add_child(cover)

		# --- Water (Phase 51): a flat, collision-free surface where the ground is below sea level. ---
		var water_mesh = s.water_mesh_for(chunk_pos, heightmap, bool(built.get("local", false)))
		if water_mesh != null:
			var water_inst := MeshInstance3D.new()
			water_inst.name = "Water"
			water_inst.mesh = water_mesh
			water_inst.material_override = s._ice_material() if s.is_frozen_chunk(chunk_pos) else s._water_material()
			root.add_child(water_inst)
		# Phase 217: lake and river surfaces, at their own level.
		# A streamed build brings the arrays from its worker (`fresh_water`); only the synchronous path walks the tiles here.
		var fresh_arrays: Array = built["fresh_water"] if built.has("fresh_water") \
			else FreshWaterMesh.worker_arrays(chunk_pos, int(s._world_seed()), bool(built.get("local", false)))
		var fresh_mesh = FreshWaterMesh.mesh_from(fresh_arrays)
		if fresh_mesh != null:
			var fresh_inst := MeshInstance3D.new()
			fresh_inst.name = "FreshWater"
			fresh_inst.mesh = fresh_mesh
			fresh_inst.material_override = s._ice_material() if s.is_frozen_chunk(chunk_pos) else s._water_material()   # #573: frozen like the sea
			root.add_child(fresh_inst)

		# --- Rare-vein deposits: a SECOND mesh, from arrays the build already carries. ---
		# Phase 42 review pass 8 — this used to call `vein_deposits()` HERE, on the main thread,
		# walking all 4096 of the chunk's columns a second time (run replay + a biome and
		# material roll per tile) after the worker had already finished. The list is resolved
		# by `collect_build_runs` now and the boxes are emitted by `build_chunk_arrays`, so the
		# main thread only attaches what it is handed. They stay a separate mesh with no
		# collision, deliberately: they are decoration, and a box the player can see but not
		# stand on is the correct read for "a vein showing through the ground".
		var deposit_vertices: PackedVector3Array = built.get("deposit_vertices", PackedVector3Array())
		if not deposit_vertices.is_empty():
			var deposit_inst := MeshInstance3D.new()
			deposit_inst.name = "Deposits"
			deposit_inst.mesh = s._mesh_from_arrays({
				"vertices": built["deposit_vertices"],
				"normals":  built["deposit_normals"],
				"colors":   built["deposit_colors"],
				"indices":  built["deposit_indices"],
			})
			deposit_inst.material_override = chunk_mat
			root.add_child(deposit_inst)

	# --- Collision: ONE ConcavePolygonShape3D per chunk, from the same triangles
	# the mesh shows. The per-row run-merge this replaces existed because
	# TILE_SIZE 0.5 would otherwise emit 4096 boxes per chunk; a single trimesh is
	# smaller than a handful of boxes AND describes everything the boxes could
	# not (ceilings, overhangs, a span of solid material). A CharacterBody3D does
	# not stand ON a concave shape directly — it collides WITH the static body
	# carrying it, which is the supported direction. ---
	TickProbe.end()
	s._parked_shapes.erase(key)
	if not s.attach_collision:
		return true
	# Phase 172 — a worker build hands the shape over already made; only the synchronous path builds it
	# here. Both sides of a wall collide, so a body inside a tunnel is held by the roof from below too.
	var prepared = built.get("shape")
	var parts: Array = built.get("shape_parts", [])
	# Phase 183 — a split build carries its collision as quadrant shapes (`VoxelMesh.collision_parts`).
	var shape: Variant = reuse_shapes(old_shapes, parts) if not parts.is_empty() \
		else (prepared if prepared is ConcavePolygonShape3D else s.VoxelMesh.collision_shape(built["collision"]))
	# Phase 189 — a chunk no body can reach keeps its shape parked: the body is ~9 ms of main thread per
	# chunk, and at 90 m/s most of the window is ground nobody touches. `attach_parked_collision` adds it
	# when the chunk enters the near ring.
	if not collide:
		_park_shape(key, shape)
		return true
	# Phase 183 — `stagger` (a chunk the body is not on or beside): the first quadrant now, the rest parked
	# for the near ring to attach one a pump step.
	if stagger and shape is Array and (shape as Array).size() > 1:
		_attach_collision(root, [(shape as Array).pop_front()])
		_park_shape(key, shape)
		return true
	_attach_collision(root, shape)
	return true

## PR #648 review — the collision shapes `key`'s chunk holds now (attached or parked), before a rebuild drops them.
func _shapes_of(key: String) -> Array:
	var out: Array = []
	var parked: Variant = s._parked_shapes.get(key)
	if parked != null:
		out.append_array(parked as Array if parked is Array else [parked])
	var root: Node = s._chunks.get(key)
	var body: Node = root.get_node_or_null("Collision") if root != null else null
	if body != null:
		for c in body.get_children():
			if c is CollisionShape3D and (c as CollisionShape3D).shape is ConcavePolygonShape3D:
				out.append((c as CollisionShape3D).shape)
	return out

## PR #648 review — a rebuilt chunk's quadrant shapes (`parts`), each replaced by an old shape with the same
## faces: the physics server builds a shape's mesh the moment its body enters the world (~2.5 ms a quadrant on the
## main thread), and an edit changes one quadrant, so the other three keep the mesh already built.
static func reuse_shapes(old: Array, parts: Array) -> Array:
	var out: Array = parts.duplicate()
	if old.is_empty():
		return out
	for i in out.size():
		var faces: PackedVector3Array = (out[i] as ConcavePolygonShape3D).get_faces()
		for o in old:
			var prev := o as ConcavePolygonShape3D
			if prev.backface_collision == (out[i] as ConcavePolygonShape3D).backface_collision and prev.get_faces() == faces:
				out[i] = prev
				old.erase(prev)
				break
	return out

## Phase 194 (#504) — bumped by every shape parked (never by one attached or dropped): the near ring rescans the
## parked set only when this or its bodies moved.
var parked_rev: int = 0

func _park_shape(key: String, shape: Variant) -> void:
	s._parked_shapes[key] = shape
	parked_rev += 1

## Phase 189 — give `root` its terrain collision body carrying `shape`: one Shape3D, or (Phase 183) an Array
## of quadrant shapes, added to the body `root` already has when an earlier quadrant made it.
func _attach_collision(root: Node3D, shape: Variant) -> void:
	TickProbe.begin("chunk_attach_collision")
	var static_body: StaticBody3D = root.get_node_or_null("Collision")
	if static_body == null:
		static_body = StaticBody3D.new()
		static_body.name = "Collision"
		static_body.collision_layer = s.TERRAIN_COLLISION_LAYER
		static_body.collision_mask = 0
		_add_shapes(static_body, shape)
		root.add_child(static_body)
	else:
		_add_shapes(static_body, shape)
	TickProbe.end()

static func _add_shapes(body: StaticBody3D, shape: Variant) -> void:
	for sh in (shape as Array if shape is Array else [shape]):
		var col_shape := CollisionShape3D.new()
		col_shape.shape = sh
		body.add_child(col_shape)

## Phase 189 — attach the collision a gated build parked for `chunk_pos`, on its chunk root or on the fold
## stand-in covering it. False when nothing was parked (not built, or its collision is already there).
## Phase 183 — with `all` false a parked set of quadrants gives up one, and the rest stay parked.
## Phase 194 (#504) — a parked shape lives in `_parked_shapes` only, whichever node will carry it; the
## stand-in meta is a fold's carrier between `carry_parked_shapes` and `adopt_standins`, never a second store.
func attach_parked_collision(chunk_pos: Vector2i, all: bool = true) -> bool:
	var key = s._chunk_key(chunk_pos)
	var shape: Variant = s._parked_shapes.get(key)
	if shape == null:
		return false
	var target: Node3D = s._chunks.get(key)
	if target == null:
		var standin = s._standins.get(key)
		if standin == null or not is_instance_valid(standin):
			return false
		target = standin
	if not all and shape is Array and (shape as Array).size() > 1:
		_attach_collision(target, [(shape as Array).pop_front()])
		return true
	s._parked_shapes.erase(key)
	_attach_collision(target, shape)
	return true

## Phase 189 — true when `chunk_pos` has a parked collision shape (for its root or its stand-in).
func has_parked_collision(chunk_pos: Vector2i) -> bool:
	return s._parked_shapes.has(s._chunk_key(chunk_pos))

## Phase 189 — every chunk, root or stand-in, that holds a parked shape (canonical chunk coordinates).
## Cost is O(parked), not O(ring), so the near-ring tick can scan it each frame.
func parked_chunks() -> Array:
	var out: Array = []
	for key in s._parked_shapes:
		out.append(_key_chunk(key))
	return out

static func _key_chunk(key: String) -> Vector2i:
	var parts := key.split(",")
	return Vector2i(int(parts[0]), int(parts[1]))

## Phase 189 — a fold carries the chunk roots across as stand-ins (`detach_standins`): each takes its
## parked shape along on its meta (the restream between keys the chunks afresh), and `adopt_standins` puts it
## back in `_parked_shapes` under the chunk the stand-in now covers.
func carry_parked_shapes() -> void:
	for key in s._parked_shapes:
		var holder = s._chunks.get(key, s._standins.get(key))
		if holder != null and is_instance_valid(holder):
			(holder as Node3D).set_meta("parked_shape", s._parked_shapes[key])
	s._parked_shapes.clear()

## Phase 189 — true when the built chunk at `chunk_pos` has its collision body attached.
func has_collision(chunk_pos: Vector2i) -> bool:
	var root: Node = s._chunks.get(s._chunk_key(chunk_pos))
	return root != null and root.has_node("Collision")

## Free the stand-in of `key`. Phase 194 (#504): a parked shape with no chunk root to go to goes with it.
func free_standin(key: String) -> void:
	var root: Variant = s._standins.get(key)
	s._standins.erase(key)
	if not s._chunks.has(key):
		s._parked_shapes.erase(key)
	if is_instance_valid(root):
		(root as Node3D).queue_free()

## Carry `roots` (from `detach_standins`) by the fold's scene transform `xform` and keep each as the
## stand-in of the chunk it now covers. A second stand-in on the same chunk is freed.
func adopt_standins(roots: Array, xform: Transform3D) -> void:
	for r in roots:
		if not is_instance_valid(r):
			continue
		var root := r as Node3D
		root.transform = xform * root.transform
		var centre: Vector3 = root.transform * (root.get_meta("centre", Vector3.ZERO) as Vector3)
		var chunk := Vector2i(floori((float(centre.x) - float(s._origin.value.x)) / s.TerrainSlice.CHUNK_METERS),
			floori((float(centre.z) - float(s._origin.value.z)) / s.TerrainSlice.CHUNK_METERS))
		var key: String = s._chunk_key(chunk)
		if s._standins.has(key) and is_instance_valid(s._standins[key]):
			(s._standins[key] as Node3D).queue_free()
		root.set_meta("standin_chunk", chunk)
		s._standins[key] = root
		var carried: Variant = null
		if root.has_meta("parked_shape"):
			carried = root.get_meta("parked_shape")
			root.remove_meta("parked_shape")
		if not s._chunks.has(key):   # a built root's own shape is its own; a replaced stand-in's goes with it
			s._parked_shapes.erase(key)
			if carried != null:
				_park_shape(key, carried)

## Resolve every column a chunk build must READ into a plain table the pure builder can
## consume — plus the chunk's rare-vein deposit list.
##
## Phase 42 review pass 9 — this is a two-line ACCESSOR now, over a split that makes the whole
## resolve worker-legal. The main thread only GATHERS the plain state it reads
## (`gather_build_input`: the chunk's own edits plus the ring's, the ring chunks' heightmaps,
## the ring chunks' biomes), and the STATIC `build_runs()` does the per-tile work from nothing
## but that payload — so `ChunkManager._dispatch_build` can run the resolve AND the build on the
## worker, and the main thread stops paying the ~43 ms per-tile resolve per dispatch (measured;
## see the split probe). This wrapper keeps the synchronous callers — the bus path, an isolated
## test — on the same code path, and the answer is identical because the payload carries exactly
## what the old body read off the slice.
##
## The table covers the chunk's own tiles AND its one-tile ring (the seam neighbours
## whose runs the wall subtraction reads), keyed by global tile ("gx,gz") → Array of
## run records carrying `bottom`, `top`, `material` and the resolved `color`. A ring
## tile whose chunk is not built reads as an EMPTY list, which is the documented
## UNKNOWN-column path: the side that HAS the material emits the facing wall.
##
## Returns `{ "runs": <that table>, "deposits": [ { position, size, color } ] }`.
##
## Phase 42 review pass 8 — three things that pass fixed in the resolve half, all three of them
## still true of `build_runs()`:
##   * the DEPOSITS are resolved here, not in `build_chunk`. `vein_deposits()` walked
##     all 4096 of the chunk's own columns a second time (its own run replay, plus a
##     biome lookup and a material roll per tile) on the MAIN thread, on every build —
##     including every build the worker had just finished, i.e. the stall the worker
##     exists to remove, paid on the main thread right after it. The pure builder emits
##     the deposit BOXES from the list resolved here, so the worker owns all the
##     geometry and `build_chunk` only attaches.
##   * the BIOME is resolved by CHUNK, from the gathered map (`biome_of`). Biome assignment is a
##     per-chunk property, so a 66×66 ring asks for a handful of chunks' worth of answers rather
##     than 4356 — and the terrain-slice call behind each one is a method lookup plus a
##     world→chunk conversion.
##   * the material → COLOUR map is memoised per call. A biome rolls a handful of
##     materials out of a 100-weight table, so the same few colours came back 4356
##     times, each resolution going through `material_for_biome` again.
func collect_build_runs(chunk_pos: Vector2i, heightmap: Array) -> Dictionary:
	return s.build_runs(chunk_pos, heightmap, s.gather_build_input(chunk_pos, heightmap))

## Phase 42 review pass 9 — copy the mutable slice state a chunk's resolve reads, as PLAIN data,
## on the MAIN thread. Everything here is a read that must not happen on a worker: `_edits` and
## `_heightmaps` are the main thread's to mutate, and the biome comes from the terrain slice.
##
## Three things are gathered, and the resolve's reads map onto them exactly:
##   * `edits` — the ops of every tile in the chunk PLUS its one-tile ring that HAS ops
##     (deep-copied, because the main thread can still append to an op list while the worker
##     reads it). An absent key means "no ops for this tile", which is what `_edits.get` said.
##   * `neighbour_heightmaps` — the ring's chunks' maps, for the tiles the ring reaches into.
##     MEMBERSHIP IS THE ANSWER: a chunk absent here is the UNKNOWN neighbour `_neighbour_runs`
##     reads as empty, so the payload carries that decision rather than re-deriving it later.
##   * `biomes` — the biome of every chunk the ring touches, keyed by chunk. A tile's biome is
##     its chunk's biome, so this is the host-rock half of the colour step.
##
## Phase 43 — and the ORE FIELD's two inputs, the other half of the colour step:
##   * `seed` — the world seed the field is a function of (`_world_seed`).
##   * `depleted` — vein id → units taken (`_vein_taken`, copied), so an exhausted vein
##     renders as host rock. It is the whole index, not a window: a vein's anchor tile can
##     sit outside the chunk's ring, and the index is one entry per vein ever mined.
func gather_build_input(chunk_pos: Vector2i, _heightmap: Array) -> Dictionary:
	return {
		"edits":                s._gather_edits(chunk_pos),
		"neighbour_heightmaps": s._gather_neighbour_heightmaps(chunk_pos),
		"biomes":               s.gather_biomes_for(chunk_pos),
		"seed":                 s._world_seed(),
		"depleted":             s._vein_taken.duplicate(),
		"pad":                  VoxelMesh.terrain_pad(),   # Phase 240: the smooth mesher reads two tiles out
	}

## The edited tiles of the chunk + its one-tile ring, deep-copied. It walks the CHUNK INDEX
## (`_edits_by_chunk`) and not the whole `_edits` log, so it is proportional to how much has
## been edited around THIS chunk; a fresh world gathers nothing at all.
##
## Phase 42 review pass 10 — this used to iterate every key in `_edits` and `split(",")` its
## string to test it against the window bounds, i.e. one string split per edit in the WORLD
## per dispatch (the row's measurement), even when nothing near the chunk had been touched.
## The ring is at most 3×3 chunks (`_ring_chunks`), and every tile of the chunk+ring window
## belongs to one of those chunks, so reading their three buckets IS the window.
func _gather_edits(chunk_pos: Vector2i) -> Dictionary:
	var out: Dictionary = {}
	if s._edits_by_chunk.is_empty():
		return out
	for chunk in s._ring_chunks(chunk_pos):
		var bucket: Dictionary = s._edits_by_chunk.get(s._chunk_key(chunk), {})
		for key in bucket:
			out[key] = s._edits[key].duplicate(true)
	return out

## Phase 69 — the neighbour offsets (each component in -1..1, never (0,0)) across which `chunk_pos`
## carries a height-changing edit on a border tile. Deplete ops never change a height, so a
## chunk whose only edits are deplete ops reports none. A tile on a corner names both edge
## neighbours and the diagonal one.
func seam_borders(chunk_pos: Vector2i) -> Array:
	var found: Dictionary = {}
	var bucket: Dictionary = s._edits_by_chunk.get(s._chunk_key(chunk_pos), {})
	for tile_key in bucket:
		for off in s._shaped_border_offsets(s._key_to_tile(str(tile_key)), s._edits.get(tile_key, [])):
			found[off] = true
	return found.keys()

## The heightmaps of the chunks the ring reads across, when they are KNOWN.
##
## Phase 42 review pass 10 — the maps are shared BY REFERENCE, deliberately, and this is the
## stated half of an asymmetry with `_gather_edits` (which DEEP-COPIES the op lists). The
## reason is which of the two the main thread ever mutates in place: an edit op list is
## APPENDED to (`_append_edit` does `ops.append` on the very array the worker may be reading),
## so it must be copied; a heightmap array is only ever REPLACED wholesale (`build_chunk`
## stores a freshly generated one, `_prune_heightmaps` erases the entry) and never mutated in
## place, so sharing it is safe — the worker only reads it, and a rebuild that regenerates the
## map hands the worker a NEW array rather than editing the array it holds. If a future change
## ever writes a heightmap IN PLACE, it must copy here too. The same holds for the cached
## GUESS maps (`_generated_heightmap`): they are shared by reference too, and a guess is
## assumed to equal the map the chunk's own build later stores — `build_chunk` warns when a
## caller hands it a different one (tests, a future structure-flattening pass).
func _gather_neighbour_heightmaps(chunk_pos: Vector2i) -> Dictionary:
	var out: Dictionary = {}
	for chunk in s._ring_chunks(chunk_pos):
		var ckey = s._chunk_key(chunk)
		if s._heightmaps.has(ckey) and is_full_map(s._heightmaps[ckey]):
			out[ckey] = s._heightmaps[ckey]
		else:
			var guess: Array = [] if chunk == chunk_pos else s._generated_heightmap(chunk, ckey)
			if is_full_map(guess):
				out[ckey] = guess
	return out

## Phase 49 — an UNBUILT neighbour's heightmap, from the terrain's deterministic generator
## (identical to what its own build will store), so two chunks built from the same first
## ring each see the other's real surface instead of an empty column and neither emits a
## bedrock-to-top seam wall. Kept apart from `_heightmaps` (which means "built"): a guess
## is dropped when that chunk builds or leaves the ring. Empty when no generator is wired.
func _generated_heightmap(chunk: Vector2i, ckey: String) -> Array:
	s._sync_guess_seed()
	if s._guess_heightmaps.has(ckey):
		return s._guess_heightmaps[ckey]
	if s.terrain_slice == null or not s.terrain_slice.has_method("generate_heightmap"):
		return []
	var hm: Array = s.terrain_slice.generate_heightmap(chunk)
	s._guess_heightmaps[ckey] = hm
	while s._guess_heightmaps.size() > s.GUESS_CACHE_MAX:
		s._guess_heightmaps.erase(s._guess_heightmaps.keys()[0])
	return hm

## The heightmap a chunk's own build should use: a guess already generated for it when one is
## cached (consumed, since `build_chunk` stores it as the real map), else a fresh one from the
## generator. Each chunk's surface is therefore generated ONCE, whether a neighbour's gather
## got to it first or its own dispatch did; the neighbour's guess used to be thrown away and
## the same noise recomputed on the main thread at dispatch.
## Callers that pass the result to `build_chunk` keep the guess == real-map invariant that the
## neighbours' seams rely on. Empty when no generator is wired.
func take_heightmap_for_build(chunk: Vector2i) -> Array:
	s._sync_guess_seed()
	var ckey = s._chunk_key(chunk)
	if s._guess_heightmaps.has(ckey):
		var hm: Array = s._guess_heightmaps[ckey]
		s._guess_heightmaps.erase(ckey)
		return hm
	if s.terrain_slice == null or not s.terrain_slice.has_method("generate_heightmap"):
		return []
	return s.terrain_slice.generate_heightmap(chunk)

## Phase 141 — the cached guess map of `chunk` (consumed, like `take_heightmap_for_build`), or `[]`
## when there is none. Never generates: the streamed build generates a missing map on its worker.
func take_cached_heightmap(chunk: Vector2i) -> Array:
	s._sync_guess_seed()
	var ckey = s._chunk_key(chunk)
	if not s._guess_heightmaps.has(ckey):
		return []
	var hm: Array = s._guess_heightmaps[ckey]
	s._guess_heightmaps.erase(ckey)
	return hm

## Phase 141 — `gather_build_input` for a WORKER build: the same payload, except that a ring
## neighbour with no known map (not built, no cached guess) is not generated here. It is listed
## under `missing_neighbours` instead, and `fill_seam_strips` generates on the worker only the
## edge of it the ring reads. Generating those guesses here cost the main thread up to eight full
## heightmaps per dispatch (120 ms at the equator, 290 ms by a pole, measured).
func gather_build_input_deferred(chunk_pos: Vector2i) -> Dictionary:
	s._sync_guess_seed()
	var known: Dictionary = {}
	var missing: Array = []
	for chunk in s._ring_chunks(chunk_pos):
		var ckey = s._chunk_key(chunk)
		if s._heightmaps.has(ckey) and is_full_map(s._heightmaps[ckey]):
			known[ckey] = s._heightmaps[ckey]
		elif s._guess_heightmaps.has(ckey) and is_full_map(s._guess_heightmaps[ckey]):
			known[ckey] = s._guess_heightmaps[ckey]
		elif chunk != chunk_pos:
			missing.append(chunk)
	return {
		"edits":                s._gather_edits(chunk_pos),
		"neighbour_heightmaps": known,
		"missing_neighbours":   missing,
		"biomes":               s.gather_biomes_for(chunk_pos),
		"seed":                 s._world_seed(),
		"depleted":             s._vein_taken.duplicate(),
		"pad":                  VoxelMesh.terrain_pad(),   # Phase 240: the smooth mesher reads two tiles out
	}

## Phase 241 review — a COARSE build's gather: the biomes, and the ring's known maps (no copy, no
## generation) with the rest listed under `missing_neighbours` for `fill_seam_strips` to fill one tile
## deep on the worker. The coarse mesher reads only the tile ring past the edge (`VoxelCoarse.edge_tops`).
func gather_coarse_input(chunk_pos: Vector2i) -> Dictionary:
	s._sync_guess_seed()
	var known: Dictionary = {}
	var missing: Array = []
	for chunk in s._ring_chunks(chunk_pos):
		if chunk == chunk_pos:
			continue
		var ckey = s._chunk_key(chunk)
		if s._heightmaps.has(ckey) and is_full_map(s._heightmaps[ckey]):
			known[ckey] = s._heightmaps[ckey]
		elif s._guess_heightmaps.has(ckey) and is_full_map(s._guess_heightmaps[ckey]):
			known[ckey] = s._guess_heightmaps[ckey]
		else:
			missing.append(chunk)
	return {
		"biomes":               s.gather_biomes_for(chunk_pos),
		"neighbour_heightmaps": known,
		"missing_neighbours":   missing,
		"pad":                  1,
	}

## Drop every cached guess when the world seed changed under them (`set_world_seed` runs
## before any chunk streams in production, but a re-seed mid-session must not serve a map
## of the old world).
func _sync_guess_seed() -> void:
	var seed_now = s._world_seed()
	if seed_now != s._guess_seed:
		s._guess_seed = seed_now
		s._guess_heightmaps.clear()
		s._shown_biomes.clear()

## The biome of every chunk the ring touches, keyed by chunk — what the colour step needs.
## The gather is ≤ 9 terrain-slice calls, against the 4356 a per-tile lookup would make.
## A ring chunk past the polar rows is left out (it lends nothing, `blended_biome` falls back to
## `own`), the same rule as `Minimap._blendable`; the chunk itself is always in the map.
func gather_biomes_for(chunk_pos: Vector2i) -> Dictionary:
	var out: Dictionary = {}
	for chunk in s._lending_ring(chunk_pos, s._ring_chunks(chunk_pos)):
		out[s._chunk_key(chunk)] = s._biome_at(s._chunk_world_center(chunk))
	return out

## Phase 92 — the one pole-ring rule: of `candidates` (the chunks around `own`), `own` itself and
## every chunk short of the polar ice, in order. Both `gather_biomes_for` and `shown_biome_at` use it.
func _lending_ring(own: Vector2i, candidates: Array) -> Array:
	var bound = s._polar_bound()
	var out: Array = []
	for chunk in candidates:
		if chunk == own or s.TerrainSlice.lends_biome(chunk, bound):
			out.append(chunk)
	return out

## The distinct chunks a chunk's tile+ring spans: at most 3×3, because the ring is one tile wide.
func _ring_chunks(chunk_pos: Vector2i) -> Array:
	var first = chunk_pos * s.CHUNK_SIZE + Vector2i(-1, -1)
	var last = chunk_pos * s.CHUNK_SIZE + Vector2i(s.CHUNK_SIZE, s.CHUNK_SIZE)
	var c0 = s._tile_to_chunk(first)
	var c1 = s._tile_to_chunk(last)
	var out: Array = []
	for cz in range(c0.y, c1.y + 1):
		for cx in range(c0.x, c1.x + 1):
			out.append(Vector2i(cx, cz))
	return out

## Free a chunk's visual + collision nodes without touching its base heightmap
## or any voxel edits. The heightmap is cached in `_heightmaps` so a later
## build_chunk() re-applies edits and restores the column exactly. Used by
## ChunkManager to stream chunks out of view.
##
## The cached map is then PRUNED down to what a loaded chunk can still ask about
## (see `_prune_heightmaps`): session-long retention is the memory this streaming
## is meant to bound, and a chunk nobody can reach for reads as UNKNOWN, which the
## mesher already handles by construction.
func unload_chunk(chunk_pos: Vector2i) -> void:
	var key = s._chunk_key(chunk_pos)
	if s._chunks.has(key):
		s._chunks[key].queue_free()
		s._chunks.erase(key)
	if s._standins.has(key):
		s._free_standin(key)
	s._parked_shapes.erase(key)
	s._prune_heightmaps(chunk_pos)

## Drop the base heightmaps of chunks that are no longer worth remembering: one
## that is unloaded AND not edge-adjacent to any loaded chunk.
##
## `_heightmaps` used to grow for the whole session — every chunk ever streamed in
## kept its `CHUNK_SIZE²` floats so a streamed-out neighbour could still answer with
## its real runs — which means a long walk held the whole route in memory. The KEPT
## set is the loaded window plus its one-tile ring: exactly the set a visible chunk
## can ask a NEIGHBOUR about, so a loaded chunk still subtracts against its
## neighbour's real runs. A chunk outside that ring reads as UNKNOWN instead, which
## is the documented, order-independent empty-neighbour path (the side carrying the
## material emits the facing wall, and the pruned chunk rebuilds from its heightmap
## when it is streamed back). Nothing is lost with the map: edits are keyed by
## TILE, and a pruned chunk's natural run comes from the same height function the
## map was sampled from.
##
## Indexed by chunk: unloading one chunk can only change the keep verdict of that chunk
## and its four edge neighbours, so only those five are probed (each against its own
## four neighbours) instead of scanning every loaded chunk and every stored map. A
## crossing unloads a dozen chunks in one frame; the full scan made that quadratic.
##
## The candidates are the full 3x3 around the unloaded chunk, not just its plus ring: a build
## also guesses its DIAGONAL neighbours' maps (`_ring_chunks` is 3x3, for the corner tile),
## and those guesses must be dropped when the chunk that caused them unloads. The keep rule
## itself is unchanged (loaded or edge-adjacent to a loaded chunk).
func _prune_heightmaps(around: Vector2i) -> void:
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var candidate := Vector2i(around.x + dx, around.y + dz)
			var kept := false
			for probe in s._plus_ring(candidate):
				if s._chunks.has(s._chunk_key(probe)):
					kept = true
					break
			if not kept:
				var ckey = s._chunk_key(candidate)
				s._heightmaps.erase(ckey)
				s._guess_heightmaps.erase(ckey)

## Rebuild the chunk holding `tile` — and every chunk whose mesh READS that tile.
##
## A wall face is emitted from the DIFFERENCE between a column's runs and its
## neighbour's, so a chunk's mesh depends on the columns just ACROSS its edge. A
## tile on a chunk boundary is a neighbour column to the next chunk's tiles, so
## editing it changes what THOSE emit: rebuild only the tile's own chunk and the
## neighbour keeps drawing the wall it had — a see-through slot where the seam
## terrain now differs (mine a tunnel into a seam tile and the mouth is open), and
## a ghost wall where it no longer does. Nothing else rebuilds a chunk when its
## neighbour changes, so the hole would stay for the session.
##
## Only the four edge-ADJACENT chunks can read the tile, and only when the tile is
## actually on that edge, so this is one chunk build in a chunk's interior and at
## most three at a corner (see `_touched_chunks`).
##
## Phase 42 REVIEW — the rebuild is DISPATCHED, not built here. `ChunkManager.request_rebuild`
## hands it to the worker like any other streamed chunk, which is the whole point of the
## phase: this method used to build up to three chunks SYNCHRONOUSLY in the frame that
## placed the block, the exact stall the worker exists to remove. Two cases it also fixes:
##
##   * a chunk whose build is still IN FLIGHT has no cached heightmap yet, so the old
##     `_heightmaps.has(ckey)` guard skipped it entirely and the edit was LOST — the
##     in-flight result then attached the pre-edit arrays. `request_rebuild` needs no
##     cached map: it supersedes the in-flight build and dispatches a fresh one.
##   * a chunk that is NOT in the streamed set is a no-op there, which is the existing
##     rule: it has no node to refresh, and it rebuilds from the current edit log when it
##     streams back in. Building it here would resurrect a chunk the manager has already
##     streamed away (see `apply_edits`).
##
## A slice with NO manager wired (the suite, a probe) keeps the synchronous build, and only
## for a chunk that is LOADED — the same rule `ChunkManager.request_rebuild` applies on the
## other path (`if not _loaded.has(key): return`), and the same rule `apply_edits` applies
## for a re-scope. The guard used to be `_heightmaps.has(ckey)`, and since the Phase 41
## review that map deliberately RETAINS the one-tile ring around the loaded window, so an
## unloaded neighbour that a loaded chunk can still ask about answered TRUE: an edit on a
## chunk edge rebuilt — and so RESURRECTED — a chunk `ChunkManager` had already streamed
## away and would never stream out again. A loaded chunk always has its cached map
## (`build_chunk` stores it and `_prune_heightmaps` keeps it), so `_chunks` is the guard.
##
## Phase 263 — a player's dig or placement (`priority`, an `EditRemesh` level for the tile's own chunk) jumps the
## manager's build queue: `PRIMARY` (the local player's own edit) may be attached on the main thread at once,
## `NEIGHBOUR` (another player's edit, and every seam neighbour) takes the next worker. Settling and other bulk
## edits keep the ordinary queue.
func _rebuild_chunk_at_tile(tile: Vector2i, priority: int = EditRemesh.NONE) -> void:
	var touched := _touched_chunks(tile)
	for i in touched.size():
		s._rebuild_chunk(touched[i], priority if i == 0 else mini(priority, EditRemesh.NEIGHBOUR))

## PR #648 review — while set, rebuild requests are noted here (chunk -> highest level) instead of dispatched: an
## edit applied for a moment (`VoxelEdit.prebuild_edit`) or a prediction's rewind and replay (`EditPrediction`),
## whose caller decides what really changed.
var sink: Variant = null

## Rebuild ONE chunk by the route described above: dispatched through the manager when one is
## wired, else synchronously and only when the chunk is loaded.
func _rebuild_chunk(chunk: Vector2i, priority: int = 0) -> void:
	if sink is Dictionary:
		(sink as Dictionary)[chunk] = maxi(int((sink as Dictionary).get(chunk, EditRemesh.NONE)), priority)
		return
	if s.chunk_manager != null and s.chunk_manager.has_method("request_rebuild"):
		if priority > EditRemesh.NONE:
			s.chunk_manager.request_rebuild(chunk, priority)
		else:
			s.chunk_manager.request_rebuild(chunk)
		return
	var ckey = s._chunk_key(chunk)
	if s._chunks.has(ckey):
		s.build_chunk(chunk, s._heightmaps[ckey])

## The chunks whose mesh reads `tile`, deduplicated: the tile's own chunk plus every neighbour
## (edge or diagonal) within `VoxelMesh.terrain_pad()` tiles of it. The smooth mesher reads two tiles past its
## edge, so a tile in the outer two rows of a chunk is read by the neighbour across that edge, and
## one in the outer two of both by the diagonal one too. An interior tile names one chunk.
func _touched_chunks(tile: Vector2i) -> Array:
	var out: Array = []
	var seen: Dictionary = {}
	var m := VoxelMesh.terrain_pad()   # Phase 240: the smooth mesher reads two tiles past a chunk's edge
	for probe in [tile, tile + Vector2i(-m, 0), tile + Vector2i(m, 0), tile + Vector2i(0, -m),
			tile + Vector2i(0, m), tile + Vector2i(-m, -m), tile + Vector2i(m, -m),
			tile + Vector2i(-m, m), tile + Vector2i(m, m)]:
		var chunk = s._tile_to_chunk(probe)
		var ckey = s._chunk_key(chunk)
		if seen.has(ckey):
			continue
		seen[ckey] = true
		out.append(chunk)
	return out
