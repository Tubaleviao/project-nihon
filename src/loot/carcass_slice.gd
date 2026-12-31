extends Node
## Carcass slice (Phase 161) — the body a kill leaves, worked or carried by players.
##
## Plug contract (GameBus):
##   IN  : creature_died (host: leaves a carcass instead of rolling a drop table)
##   OUT : carcass_changed(carcass_id), carcass_removed(carcass_id)  — the wiring scopes them to the AOI
##
## The host owns every record; a client holds a view (`apply_view` / `remove_view`) the host sent. Records:
##   { id, creature, position: Vector3, entries: Array (harvest entries not yet worked), killer, remaining
##     (seconds until it decays), carrier (player id or ""), mode ("carry" | "drag" | "") , mass, yaw (radians about +Y,
##     the way it faced), pose (the `DeathPush` clip it lies in) }
## #1026 — the host chooses `yaw` and `pose` at the kill, saves and sends them; a client only draws them.
## Phase 378 — a record with no entry left is a skeleton (`is_skeleton`): bones that nobody can work or carry and that
## decay on the fabric's `skeletonSeconds`.
## The rules (what a tool can take, how a level scales a yield, capacity against mass) live in
## `carcass_rules.gd` and the fabric; this slice only keeps the bodies and decides who may touch them.

const CarcassRules := preload("res://src/loot/carcass_rules.gd")
const RegionStore := preload("res://src/persistence/region_store.gd")
const TerrainSlice := preload("res://src/terrain/terrain_slice.gd")
const SceneOffset := preload("res://src/core/scene_offset.gd")
const DeathPush := preload("res://src/battle/death_push.gd")
const CreatureVisuals := preload("res://src/creature/creature_visuals.gd")

## Why a harvest or carry was refused (also what the wiring sends the player as a key).
const OK := ""
const REASON_UNKNOWN := "unknown_carcass"
const REASON_RANGE := "out_of_range"
const REASON_EMPTY := "empty"
const REASON_NO_TOOL := "no_tool"
const REASON_CARRYING := "carrying"
const REASON_TAKEN := "carried_by_other"
const REASON_TOO_HEAVY := "too_heavy"

var _carcasses: Dictionary = {}
var _next_id: int = 0
## player id -> carcass id they carry.
var _carried: Dictionary = {}
## Scene node per carcass (clients and listen hosts only); empty when `render_visuals` is false.
var render_visuals: bool = false
var _nodes: Dictionary = {}
## carcass id -> seconds a fresh body has waited for its dying model to be handed over (see `adopt_corpse`).
var _pending: Dictionary = {}
## carcass id -> true once it drew the dying creature's own model.
var _adopted: Dictionary = {}
## carcass id -> true while its node draws the bones (Phase 378).
var _bones: Dictionary = {}
## `(creature_key, pose) -> Node3D`: a body lying in `pose` for a carcass with no dying model to adopt (null when
## the type has no usable model; the fallback marker is drawn then).
var model_source: Callable = Callable()
## A fresh body waits this long (seconds) for the dying creature's model before it builds its own.
const ADOPT_WAIT_SECONDS := 1.0
## A handed-over model belongs to the nearest unclaimed body of its type within this distance (metres).
const ADOPT_RADIUS_M := 2.5
## A carried body rides this high on its carrier (metres); a dragged one stays on the ground.
const CARRY_LIFT_M := 1.1
## The scene-origin offset a client rebase has applied; body nodes sit at world position + this.
var _origin: SceneOffset = SceneOffset.new()

# ---------------------------------------------------------------------------
# Host: records
# ---------------------------------------------------------------------------

## Leave the body of `creature_key`, which faced `yaw` and was thrown along `hit_dir` (ZERO: not thrown), at `position`.
## Returns the carcass id ("" when the creature has no harvest entries and so no body worth keeping).
func create_for_death(creature_key: String, position: Vector3, killer: String, yaw: float = 0.0, hit_dir: Vector3 = Vector3.ZERO) -> String:
	var entries := CarcassRules.entries_for(creature_key)
	if entries.is_empty():
		return ""
	var id := "carcass_%d" % _next_id
	_next_id += 1
	_carcasses[id] = {
		"id": id, "creature": creature_key, "position": position, "entries": entries, "killer": killer,
		"remaining": CarcassRules.corpse_seconds(creature_key), "carrier": "", "mode": "",
		"mass": CarcassRules.mass_of(creature_key), "yaw": clean_yaw(yaw),
		"pose": DeathPush.variant(hit_dir, yaw, CreatureVisuals.skeleton_kind(creature_key)),
	}
	_enforce_region_cap(position, id)
	_refresh(id)
	return id

## A heading off a save or the wire: finite and within a turn, else 0.
static func clean_yaw(raw: Variant) -> float:
	return wrapf(float(raw), -PI, PI) if (raw is float or raw is int) and is_finite(float(raw)) else 0.0

func has_carcass(id: String) -> bool:
	return _carcasses.has(id)

func get_carcass(id: String) -> Dictionary:
	return (_carcasses[id] as Dictionary).duplicate(true) if _carcasses.has(id) else {}

## Whether body `id` has been worked to the bones.
func is_skeleton(id: String) -> bool:
	return _carcasses.has(id) and (_carcasses[id]["entries"] as Array).is_empty()

func count() -> int:
	return _carcasses.size()

func ids() -> Array:
	return _carcasses.keys()

func position_of(id: String) -> Vector3:
	return (_carcasses[id]["position"] as Vector3) if _carcasses.has(id) else Vector3(INF, INF, INF)

## Who carries body `id` ("" when nobody does or there is no such body).
func carrier_of(id: String) -> String:
	return str(_carcasses[id]["carrier"]) if _carcasses.has(id) else ""

## The carcass mass (kg) of body `id` (0 when there is no such body).
func body_mass(id: String) -> float:
	return float(_carcasses[id].get("mass", 0.0)) if _carcasses.has(id) else 0.0

## A snapshot of the bodies for a client view: ids and what a prompt needs, no host-only fields.
func view_of(id: String) -> Dictionary:
	if not _carcasses.has(id):
		return {}
	var c: Dictionary = _carcasses[id]
	return { "id": id, "creature": c["creature"], "position": c["position"], "entries": (c["entries"] as Array).duplicate(true),
		"carrier": c["carrier"], "mode": c["mode"], "mass": c["mass"], "remaining": c["remaining"], "yaw": c["yaw"], "pose": c["pose"] }

## The yield entries left on `id`, read in place: the caller must not change them.
func entries_of(id: String) -> Array:
	return _carcasses[id]["entries"] if _carcasses.has(id) else []

func creature_of(id: String) -> String:
	return str(_carcasses[id]["creature"]) if _carcasses.has(id) else ""

## Tick the decay clock; a body whose time ran out is removed (a carried one is dropped with it).
func advance(delta: float) -> void:
	for id in _carcasses.keys():
		var c: Dictionary = _carcasses[id]
		c["remaining"] = float(c["remaining"]) - delta
		if float(c["remaining"]) <= 0.0:
			remove(id)

func remove(id: String) -> void:
	if not _carcasses.has(id):
		return
	var carrier := str(_carcasses[id]["carrier"])
	if carrier != "":
		_carried.erase(carrier)
		GameBus.carcass_carrier_lost.emit(carrier)
	_carcasses.erase(id)
	_free_node(id)
	GameBus.carcass_removed.emit(id)

## The region key ("rx,rz") a position falls in.
static func region_key(position: Vector3) -> String:
	var chunk := Vector2i(floori(position.x / TerrainSlice.CHUNK_METERS), floori(position.z / TerrainSlice.CHUNK_METERS))
	return RegionStore.region_key(RegionStore.region_of_chunk(chunk))

## Past `maxCarcassesPerRegion` in a region bones go before any body with something left (even `keep`, so bones never
## cost a player loot), then the one with the least time left.
func _enforce_region_cap(position: Vector3, keep: String) -> void:
	var cap := int(CarcassRules.rule_f("maxCarcassesPerRegion", 24.0))
	var key := region_key(position)
	var here: Array = []
	for id in _carcasses:
		if region_key(_carcasses[id]["position"]) == key:
			here.append(id)
	while here.size() > cap:
		var oldest := ""
		for id in here:
			if (id != keep or is_skeleton(id)) and (oldest == "" or _decays_before(id, oldest)):
				oldest = id
		if oldest == "":
			return
		here.erase(oldest)
		remove(oldest)

func _decays_before(a: String, b: String) -> bool:
	if is_skeleton(a) != is_skeleton(b):
		return is_skeleton(a)
	return float(_carcasses[a]["remaining"]) < float(_carcasses[b]["remaining"])

# ---------------------------------------------------------------------------
# Host: harvest
# ---------------------------------------------------------------------------

## "" when `player_pos` may harvest `id` with a tool of `category` ("" = bare hands), else the reason.
func check_harvest(id: String, player_pos: Vector3, category: String, player_id: String) -> String:
	if not _carcasses.has(id):
		return REASON_UNKNOWN
	var c: Dictionary = _carcasses[id]
	if (c["entries"] as Array).is_empty():
		return REASON_EMPTY
	if _carried.has(player_id):
		return REASON_CARRYING
	if str(c["carrier"]) != "" and str(c["carrier"]) != player_id:
		return REASON_TAKEN
	if player_pos.distance_to(c["position"]) > CarcassRules.rule_f("harvestRangeMetres", 3.0):
		return REASON_RANGE
	if workable_entries(id, category).is_empty():
		return REASON_NO_TOOL
	return OK

## Phase 195 — set every harvest entry of carcass `id` to `chance` (the playtest bot pins 1.0 so its harvest
## check does not depend on a roll, without reaching into `_carcasses`). False when the carcass is unknown.
func pin_entry_chances(id: String, chance: float) -> bool:
	if not _carcasses.has(id):
		return false
	for e: Dictionary in _carcasses[id]["entries"]:
		e["chance"] = chance
	return true

## The remaining entries a tool of `category` can work.
func workable_entries(id: String, category: String) -> Array:
	var out: Array = []
	if not _carcasses.has(id):
		return out
	for e in _carcasses[id]["entries"]:
		if CarcassRules.entry_workable(e, category):
			out.append(e)
	return out

## Work every entry `category` can reach: roll yield and grade from the (effective) level, remove those
## entries, and leave the bones when nothing is left. `efficiency` scales only the entries that need `category`;
## `none` entries are worked bare-handed at the full level, so holding a poor tool never costs them yield.
## Returns `[{ item, quantity, quality }]` (only entries that rolled above zero) — the worked entries are gone
## either way.
## Phase 178 — Perception: `yield_factor` scales each quantity (the fraction rolls on `rng`, only when the factor is
## not 1) and `quality_bonus` shifts the grade step. The defaults leave a base-10 harvest unchanged.
func resolve_harvest(id: String, category: String, efficiency: float, level: int, rng: RandomNumberGenerator, yield_factor: float = 1.0, quality_bonus: float = 0.0) -> Array:
	var out: Array = []
	if not _carcasses.has(id):
		return out
	var c: Dictionary = _carcasses[id]
	var tool_eff := CarcassRules.effective_level(level, efficiency)
	var bare_eff := CarcassRules.effective_level(level, 1.0)
	var left: Array = []
	for e in c["entries"]:
		if not CarcassRules.entry_workable(e, category):
			left.append(e)
			continue
		var eff := bare_eff if str(e.get("tool", "none")) == "none" else tool_eff
		var qty := CarcassRules.quantity(e, eff, rng.randf())
		if qty > 0 and yield_factor != 1.0:
			var scaled := float(qty) * maxf(yield_factor, 0.0)
			qty = int(floor(scaled)) + (1 if rng.randf() < scaled - floor(scaled) else 0)
		if qty > 0:
			out.append({ "item": str(e["item"]), "quantity": qty, "quality": CarcassRules.quality(eff + roundi(quality_bonus)) })
	c["entries"] = left
	if left.is_empty():
		_to_bones(id)
	_refresh(id)
	return out

## Host: the last entry of `id` was worked. A carrier lets go; the bones have their own, shorter time.
func _to_bones(id: String) -> void:
	var c: Dictionary = _carcasses[id]
	var carrier := str(c["carrier"])
	if carrier != "":
		_carried.erase(carrier)
		c["carrier"] = ""
		c["mode"] = ""
		GameBus.carcass_carrier_lost.emit(carrier)
	c["remaining"] = CarcassRules.rule_f("skeletonSeconds", 120.0)

# ---------------------------------------------------------------------------
# Host: carry
# ---------------------------------------------------------------------------

## Player ids that currently carry a body.
func carrier_ids() -> Array:
	return _carried.keys()

func carried_by(player_id: String) -> String:
	return str(_carried.get(player_id, ""))

## "" when `player_id` takes the body (carry or drag), else the reason. Sets the carrier on success.
func carry(id: String, player_id: String, player_pos: Vector3, level: int, base_kg: float = -1.0) -> String:
	if not _carcasses.has(id):
		return REASON_UNKNOWN
	var c: Dictionary = _carcasses[id]
	if (c["entries"] as Array).is_empty():
		return REASON_EMPTY
	if _carried.has(player_id):
		return REASON_CARRYING
	if str(c["carrier"]) != "":
		return REASON_TAKEN
	if player_pos.distance_to(c["position"]) > CarcassRules.rule_f("harvestRangeMetres", 3.0):
		return REASON_RANGE
	var mode := CarcassRules.carry_mode(CarcassRules.carry_rule(str(c["creature"])), float(c["mass"]), CarcassRules.capacity_kg(level, base_kg))
	if mode == "none":
		return REASON_TOO_HEAVY
	c["carrier"] = player_id
	c["mode"] = mode
	_carried[player_id] = id
	_refresh(id)
	return OK

## Put the carried body down at `position`. Returns its id ("" when nothing was carried).
func drop(player_id: String, position: Vector3) -> String:
	var id := carried_by(player_id)
	if id == "":
		return ""
	var c: Dictionary = _carcasses[id]
	c["carrier"] = ""
	c["mode"] = ""
	c["position"] = position
	_carried.erase(player_id)
	_refresh(id)
	return id

## Walk speed multiplier for a player: 1.0 unless they hold a body.
func speed_multiplier(player_id: String, level: int, base_kg: float = -1.0) -> float:
	var id := carried_by(player_id)
	if id == "":
		return 1.0
	var c: Dictionary = _carcasses[id]
	return CarcassRules.speed_multiplier(str(c["mode"]), float(c["mass"]), CarcassRules.capacity_kg(level, base_kg))

## The carried body follows its carrier (the host's own position knowledge).
func follow(player_id: String, position: Vector3) -> void:
	var id := carried_by(player_id)
	if id != "":
		_carcasses[id]["position"] = position
		_refresh(id, false)

## The nearest body to `position` within `radius` ("" when none). Bones are the answer only when no body with something
## left on it is in reach.
func nearest(position: Vector3, radius: float) -> String:
	var body := _nearest_of(position, radius, false)
	return body if body != "" else _nearest_of(position, radius, true)

func _nearest_of(position: Vector3, radius: float, bones: bool) -> String:
	var best := ""
	var best_d := radius
	for id in _carcasses:
		if str(_carcasses[id]["carrier"]) != "" or is_skeleton(id) != bones:
			continue
		var d: float = position.distance_to(_carcasses[id]["position"])
		if d <= best_d:
			best_d = d
			best = id
	return best

# ---------------------------------------------------------------------------
# Persistence (the world record) and the client view
# ---------------------------------------------------------------------------

func to_data() -> Dictionary:
	var list: Array = []
	for id in _carcasses:
		var c: Dictionary = _carcasses[id]
		var p: Vector3 = c["position"]
		list.append({ "id": id, "creature": c["creature"], "pos": [p.x, p.y, p.z], "entries": c["entries"],
			"killer": c["killer"], "remaining": c["remaining"], "mass": c["mass"], "yaw": c["yaw"], "pose": c["pose"] })
	return { "next_id": _next_id, "carcasses": list }

## Restore saved bodies. A carried body comes back on the ground; an unknown creature or a body past its
## time is dropped; one saved with no entries is a skeleton and stays one. Hostile input is bounded: only known creatures, finite numbers, entries from the fabric.
func from_data(data: Variant) -> void:
	clear()
	if not (data is Dictionary):
		return
	_next_id = maxi(0, int(data.get("next_id", 0)))
	var list: Variant = data.get("carcasses", [])
	if not (list is Array):
		return
	for rec in list:
		if not (rec is Dictionary) or not GameData.CREATURES.has(str(rec.get("creature", ""))):
			continue
		var p: Variant = rec.get("pos", [])
		var remaining := float(rec.get("remaining", 0.0))
		if not (p is Array) or (p as Array).size() != 3 or not is_finite(remaining) or remaining <= 0.0:
			continue
		var coords_ok := true
		for n in p:
			if not (n is float or n is int) or not is_finite(float(n)) or absf(float(n)) > 1.0e9:
				coords_ok = false
		if not coords_ok:
			continue
		var id := str(rec.get("id", ""))
		if id == "" or _carcasses.has(id):
			continue
		var creature := str(rec["creature"])
		var allowed := CarcassRules.entries_for(creature)
		if allowed.is_empty():
			continue   # a creature that leaves no body
		var kept: Array = []
		var bones: bool = rec.get("entries", null) is Array and (rec["entries"] as Array).is_empty()
		for e in (rec.get("entries", []) if rec.get("entries", []) is Array else []):
			if e is Dictionary:
				for a in allowed:
					if str(a["item"]) == str(e.get("item", "")):
						kept.append(a)
						break
		if kept.is_empty() and not bones:
			continue
		_carcasses[id] = { "id": id, "creature": creature, "position": Vector3(float(p[0]), float(p[1]), float(p[2])),
			"entries": kept, "killer": str(rec.get("killer", "")), "remaining": minf(remaining, CarcassRules.rule_f("skeletonSeconds", 120.0) if bones else CarcassRules.corpse_seconds(creature)),
			"carrier": "", "mode": "", "mass": CarcassRules.mass_of(creature),
			"yaw": clean_yaw(rec.get("yaw", 0.0)), "pose": DeathPush.clean_pose(rec.get("pose", ""), CreatureVisuals.skeleton_kind(creature)) }
		_refresh(id, false)
		_enforce_region_cap(_carcasses[id]["position"], id)
		# Never hand out an id a restored body already holds.
		if id.begins_with("carcass_") and id.substr(8).is_valid_int():
			_next_id = maxi(_next_id, id.substr(8).to_int() + 1)

func clear() -> void:
	for id in _nodes.keys():
		_free_node(id)
	_pending.clear()
	_adopted.clear()
	_bones.clear()
	_carcasses.clear()
	_carried.clear()

## Client: adopt the host's record for a body.
func apply_view(rec: Dictionary) -> void:
	var id := str(rec.get("id", ""))
	if id == "":
		return
	var pos: Variant = rec.get("position", null)
	if not (pos is Vector3):
		return
	_carcasses[id] = { "id": id, "creature": str(rec.get("creature", "")), "position": pos,
		"entries": rec.get("entries", []), "killer": "", "remaining": float(rec.get("remaining", 0.0)),
		"carrier": str(rec.get("carrier", "")), "mode": str(rec.get("mode", "")), "mass": float(rec.get("mass", 0.0)),
		"yaw": clean_yaw(rec.get("yaw", 0.0)),
		"pose": DeathPush.clean_pose(rec.get("pose", ""), CreatureVisuals.skeleton_kind(str(rec.get("creature", "")))) }
	_place(id)

func remove_view(id: String) -> void:
	if _carcasses.erase(id):
		_free_node(id)

# ---------------------------------------------------------------------------
# Visuals (the creature's own body; the prompt text is the UI's)
# ---------------------------------------------------------------------------

func _refresh(id: String, announce: bool = true) -> void:
	_place(id)
	if announce:
		GameBus.carcass_changed.emit(id)

func _process(delta: float) -> void:
	tick_visuals(delta)

## A fresh body that waited ADOPT_WAIT_SECONDS without being handed its dying model builds its own.
func tick_visuals(delta: float) -> void:
	for id in _pending.keys():
		_pending[id] = float(_pending[id]) + delta
		if float(_pending[id]) >= ADOPT_WAIT_SECONDS:
			_pending.erase(id)
			_build_own(id)

## A body is fresh (its creature's dying model may still be on screen to hand over) while it has lost no more
## decay time than the creature visuals keep offering that model.
func _is_fresh(c: Dictionary) -> bool:
	return float(c["remaining"]) >= CarcassRules.corpse_seconds(str(c["creature"])) - CreatureVisuals.HANDOFF_SECONDS

func _place(id: String) -> void:
	if not render_visuals or not _carcasses.has(id) or not is_inside_tree():
		return
	if is_skeleton(id) and not _bones.has(id):
		_free_node(id)   # the flesh is gone: bones take its place, lying the way it lay
		_build_own(id)
		return
	var node: Node3D = _nodes.get(id, null)
	if node != null:
		node.position = _scene_pos(id)
	elif not _pending.has(id):
		if _is_fresh(_carcasses[id]):
			_pending[id] = 0.0   # wait for the dying model (`adopt_corpse`) before drawing one of its own
		else:
			_build_own(id)

func _build_own(id: String) -> void:
	if not _carcasses.has(id) or _nodes.has(id) or not is_inside_tree():
		return
	var bones := is_skeleton(id)
	var node := _bones_of(str(_carcasses[id]["creature"])) if bones else _own_body(str(_carcasses[id]["creature"]), str(_carcasses[id]["pose"]))
	if bones:
		_bones[id] = true
	node.name = "Carcass_%s" % id
	add_child(node)
	_nodes[id] = node
	node.basis = _lie(id, bones)
	node.position = _scene_pos(id)

## How body `id` is turned. The bone models lie as a body fallen on its right does, so for one fallen on its left the
## bones are their mirror image.
func _lie(id: String, bones: bool) -> Basis:
	var turned := Basis(Vector3.UP, float(_carcasses[id]["yaw"]))
	var left := bones and str(_carcasses[id]["pose"]) == DeathPush.DEATH_SIDE_LEFT
	return turned * Basis.from_scale(Vector3(-1.0, 1.0, 1.0)) if left else turned

## Where body `id` is drawn: on the ground, or on its carrier's shoulders when carried (not dragged).
func _scene_pos(id: String) -> Vector3:
	var c: Dictionary = _carcasses[id]
	var p := _origin.to_scene(c["position"] as Vector3)
	if str(c["mode"]) == "carry" and str(c["carrier"]) != "":
		p.y += CARRY_LIFT_M
	if _nodes.has(id) and (_nodes[id] as Node).has_meta("marker"):
		p.y += 0.2
	return p

const BONES_KEY := "models/carcass/%s.glb.raw"
const BONE_COLOR := Color(0.87, 0.83, 0.72)

## Phase 378 — the bones a worked creature leaves: one model per fabric skeleton kind, drawn as it is made; a surface
## with no look of its own (the public placeholders) is bone-coloured. No model: the marker box, bone-coloured.
func _bones_of(creature: String) -> Node3D:
	var node := MeshInstance3D.new()
	node.mesh = AssetOverlay.load_mesh(BONES_KEY % CreatureVisuals.skeleton_kind(creature))
	var mat := StandardMaterial3D.new()
	mat.albedo_color = BONE_COLOR
	if node.mesh == null:
		node.free()
		node = _marker(creature)
		node.material_override = mat
		return node
	for s in node.mesh.get_surface_count():
		if _is_plain(node.mesh.surface_get_material(s)):
			node.set_surface_override_material(s, mat)
	return node

## Whether a surface's material says nothing about its look: none, or the untouched white the glTF importer gives a
## primitive without one.
static func _is_plain(mat: Material) -> bool:
	if mat == null:
		return true
	var base := mat as BaseMaterial3D
	return base != null and base.albedo_color == Color.WHITE and base.albedo_texture == null and not base.vertex_color_use_as_albedo

## The creature's body lying in `pose`, or a small earth-toned marker when its type has no usable model.
func _own_body(creature: String, pose: String) -> Node3D:
	var model: Node3D = model_source.call(creature, pose) if model_source.is_valid() else null
	if model != null:
		return model
	return _marker(creature)

func _marker(creature: String) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	var m := clampf(CarcassRules.mass_of(creature) / 100.0, 0.3, 1.5)
	box.size = Vector3(0.9, 0.35, 0.5) * (0.6 + m)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.36, 0.25, 0.18)
	box.material = mat
	mesh.mesh = box
	mesh.set_meta("marker", true)
	return mesh

## A dying creature's model (from `CreatureVisuals`) offered to the body it became. The nearest body of that
## type within ADOPT_RADIUS_M that has not adopted one takes the node over (replacing a body it built itself);
## false when none does, so the creature visuals keep it.
func adopt_corpse(creature: String, node: Node3D) -> bool:
	if not render_visuals or not is_inside_tree() or node == null:
		return false
	var best := _unclaimed_near(creature, node.global_position)
	if best == "":
		return false
	_free_node(best)
	_adopted[best] = true
	_reparent_rig(node)
	node.name = "Carcass_%s" % best
	_nodes[best] = node
	node.basis = _lie(best, false)   # the way it fell towards already, unless its record came after the fall began
	node.position = _scene_pos(best)
	return true

## { pose, yaw } the host gave the body a `creature` that dies at the scene position `at` leaves; {} for none.
func pose_near(creature: String, at: Vector3) -> Dictionary:
	var id := _unclaimed_near(creature, at, true)
	return { "pose": _carcasses[id]["pose"], "yaw": _carcasses[id]["yaw"] } if id != "" else {}

## The nearest body of a `creature` within ADOPT_RADIUS_M of the scene position `at` that has adopted no model ("").
## `fresh`: only one whose creature has just died.
func _unclaimed_near(creature: String, at: Vector3, fresh: bool = false) -> String:
	var best := ""
	var best_d := ADOPT_RADIUS_M
	for id in _carcasses:
		var c: Dictionary = _carcasses[id]
		if str(c["creature"]) != creature or _adopted.has(id) or is_skeleton(id) or (fresh and not _is_fresh(c)):
			continue
		var p := _origin.to_scene(c["position"] as Vector3)
		var d := Vector2(at.x - p.x, at.z - p.z).length()
		if d <= best_d:
			best_d = d
			best = id
	return best

## Rebase (Phase 63): shift every body node by `shift`; the records keep their world positions.
func shift_scene(shift: Vector3) -> void:
	_origin.add(shift)
	for id in _nodes:
		(_nodes[id] as Node3D).position += shift

## Move a rig under this slice. A Skeleton3D leaving the tree drops its internal PhysicalBoneSimulator3D
## without freeing it and makes a new one when it re-enters, so the dropped ones are freed here.
func _reparent_rig(node: Node3D) -> void:
	var sims: Array = []
	for sk in node.find_children("*", "Skeleton3D", true, false):
		for child in (sk as Node).get_children(true):
			if child is PhysicalBoneSimulator3D:
				sims.append(child)
	node.reparent(self, false)
	for sim in sims:
		if is_instance_valid(sim) and (sim as Node).get_parent() == null:
			(sim as Node).free()

func _free_node(id: String) -> void:
	var node: Node = _nodes.get(id, null)
	_nodes.erase(id)
	_pending.erase(id)
	_adopted.erase(id)
	_bones.erase(id)
	if node != null:
		node.free()
