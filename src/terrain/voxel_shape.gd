extends RefCounted
## Phase 301 — fill, flatten and smooth on the run columns: the host's plan and execution, and the apply every peer
## shares, beside Phase 300's dig (`VoxelDig`, whose fabric table, yield and remainders it reuses). `GroundShaping`
## is the pure geometry.
##
## Trust: a client names only the op kind and the aim. The host refuses an op the held tool's fabric brush does not
## list (`brushes.<tool>.ops`: the shovel all of them, picks and bare hands none), and recomputes shape, radius,
## cuts, the flatten plane and the fill material from its own tool, skill tier, pack and runs. Each completed work
## hold (`WorkHost`, `shapeSeconds` over the Mining skill speed) is one op.
##
## Fill spend: the added volume is paid in the first of the fabric's `fillMaterials` (in its order) the pack can pay
## for whole, at `VoxelDig.unit_cells` per unit, through the player's dig remainder (`dig_remainder`, a fraction of
## a unit in hand): a fill of `c` cells costs `c / unit_cells` units, the remainder pays first and whole items make up
## the rest, the change going back into the remainder. So many small fills cost what one big fill does, and a dig's
## leftover fraction pays part of a later fill. Too little in the pack refuses the fill (nothing changed or spent)
## and tells the player (`notice.ground_fill_short`); the work hold is refused up front for it too. The fill is
## taken from the pack before the tool wears, and given back if the tool then fails, so a refusal costs nothing.
##
## Flatten fill: the ground the same op cuts pays first, with the slabs saved before, then whole items from the pack; only
## what the fill left of the cut is banked (`fund_of`, `_pay`). So levelling a slope costs nothing it did not lack, and
## one op never both takes an item of a material out of the pack and puts one in. As far as that pays: when no fill material pays the whole fill, the one paying the most cells
## (fabric order on a tie) fills the lowest cells first (`GroundShaping.lowest_cells`, ties in walk order) and the
## wire names the count (`<Material>:<cells>`), so every peer keeps the same cells; the player is told the rest
## was short.
##
## Where: an op whose adds reach a newcomer ground's claim zone (`NewcomerGrounds.in_claim_zone`, as block
## placement) or another clan's circle (`foreign_circle_at`), or that changes a column holding a block of a
## structure the actor may not edit (`may_edit`: never fill under or cut beside another's floor), is refused
## whole on the host with `structure_resolved` ("shape", reason) and never reaches the wire.
##
## Flatten plane: the first flatten hold sets it (the aimed step); later holds by the same player reuse it while
## they aim within `FLATTEN_REACH_MM` of the plane's last centre (in 3D) and come within `FLATTEN_KEEP_MSEC` of the
## last flatten; otherwise the hold starts a new plane. It is host memory per player (a restart forgets it, so does
## the player leaving, and an entry past `FLATTEN_KEEP_MSEC` is pruned whenever a plane is noted). A client keeps
## the host's plane only once the host confirms its flatten. A flatten whose pack cannot pay the fill still cuts
## what is above the plane (and says so).
##
## The wire: one `block_changed` with action `shape`, `position` the op centre and `material`
## `kind|shape|radius_mm|k_mm|tool|cx,cy,cz|deplete|fill` (`encode` / `decode`): `deplete` as the dig's,
## `fill` the item material the added spans are made of ("" for a smooth, or a flatten that added nothing; a
## flatten paid in part `<Material>:<cells>`). A filled span is a tile-log op `{ "op": "add", "bottom", "top",
## "material": "", "fill": "<Material>" }`; a smooth tags each moved cell with the giver's material the same way.

const Gathered := preload("res://src/chat/gathered.gd")
const DigBrush := preload("res://src/terrain/dig_brush.gd")
const GroundShaping := preload("res://src/terrain/ground_shaping.gd")
const VoxelDig := preload("res://src/terrain/voxel_dig.gd")
const TerrainSlice := preload("res://src/terrain/terrain_slice.gd")
const WorkTime := preload("res://src/core/work_time.gd")
const WorkSkills := preload("res://src/character/work_skills.gd")
const EditRemesh := preload("res://src/terrain/edit_remesh.gd")
const VoxelConsts := preload("res://src/terrain/voxel_consts.gd")
const I18n := preload("res://src/core/i18n.gd")
const NewcomerGrounds := preload("res://src/world/newcomer_grounds.gd")

const OPS := GroundShaping.OPS
const FLATTEN_REACH_MM := 6000
const FLATTEN_KEEP_MSEC := 30000
const MAX_WIRE_LEN := 512
const EPS := 1.0e-9
const MAX_WIRE_CELLS := 1 << 20

var s: Node   # the VoxelSlice
var e: RefCounted   # its VoxelEdit
var d: RefCounted   # its VoxelDig
## player id -> { plane: mm, centre: [x, y, z] mm, at: msec } (see the header).
var _planes: Dictionary = {}
var clock_msec: Callable = func() -> int: return Time.get_ticks_msec()

func _init(slice: Node, edit: RefCounted, dig: RefCounted) -> void:
	s = slice
	e = edit
	d = dig

# --- the fabric ------------------------------------------------------------------

## The ground ops brush `tool_name` can do (`["dig"]` when the fabric lists none).
static func ops_of(tool_name: String) -> Array:
	var v: Variant = VoxelDig.brush_of(tool_name).get("ops", ["dig"])
	return v if v is Array else ["dig"]

static func can(tool_name: String, kind: String) -> bool:
	return OPS.has(kind) and ops_of(tool_name).has(kind)

static func fill_materials() -> Array:
	var v: Variant = VoxelDig._fab("fillMaterials", [])
	return v if v is Array else []

## Phase 301 review — the materials a filled or moved span may be tagged with: the fabric's `fillMaterials` and what
## a brush that smooths cuts (the soft natural ground a shovel moves). Never an ore, so a log or region file that
## names one cannot turn ground into it (`VoxelEdit._normalise_ops`).
static func taggable() -> Dictionary:
	var out: Dictionary = {}
	for m in fill_materials():
		out[str(m)] = true
	for t in VoxelDig.brushes():
		if ops_of(str(t)).has("smooth"):
			out.merge(VoxelDig.cuts_of(str(t)))
	return out

static func _int_fab(key: String, fallback: int) -> int:
	return int(VoxelDig._fab(key, fallback))

## The brush tool `inventory` holds for ground work ("hands" when none of the fabric's).
static func held_brush(inventory: Node) -> String:
	var t := WorkTime.held_tool(inventory, "dig")
	return t if VoxelDig.brushes().has(t) else "hands"

# --- wire ---------------------------------------------------------------------------

static func encode(kind: String, op: Dictionary, tool_name: String, deplete: Variant, fill: String, cells: int = -1) -> String:
	var dig := VoxelDig.encode(op, tool_name, deplete)
	return "%s|%s|%s" % [kind, dig, fill if cells < 0 or fill == "" else "%s:%d" % [fill, cells]]

## `{ kind, op, tool, deplete, fill, cells }` (`deplete` null = estimate it; `cells` -1 = every added cell), or `{}`
## for a string that is not a well-formed, bounded op a fabric brush can do with a fill material the fabric lists.
static func decode(text: String) -> Dictionary:
	if text.length() > MAX_WIRE_LEN:
		return {}
	var parts := text.split("|")
	if parts.size() != 8 or not OPS.has(parts[0]):
		return {}
	var kind := parts[0]
	var dig := VoxelDig.decode("|".join(parts.slice(1, 7)))
	if dig.is_empty() or not can(str(dig["tool"]), kind):
		return {}
	var fill := parts[7]
	var cells := -1
	if fill.contains(":"):
		var fc := fill.split(":")
		if kind != "flatten" or fc.size() != 2 or not fc[1].is_valid_int() or str(int(fc[1])) != fc[1] \
				or int(fc[1]) < 1 or int(fc[1]) > MAX_WIRE_CELLS:
			return {}   # only a flatten is paid in part, by a canonical positive count
		fill = fc[0]
		cells = int(fc[1])
		if fill == "":
			return {}   # a count names what it is of
	if fill != "" and not fill_materials().has(fill):
		return {}
	if (kind == "fill") != (fill != "") and kind != "flatten":
		return {}   # a fill names what it is made of; a smooth spends nothing
	return { "kind": kind, "op": dig["op"], "tool": dig["tool"], "deplete": dig["deplete"], "fill": fill, "cells": cells }

# --- plan --------------------------------------------------------------------------

## The op a `kind` hold at the aim makes for `player_id`, from this machine's own held tool, tier and runs:
## `{ kind, op, tool }`, or `{}` when the tool cannot do it (or the brush is below the fabric's minimum, a closed
## site). Only `world_pos`, `normal` and `exact` come from the caller.
func plan(kind: String, world_pos: Vector3, normal: Vector3, player_id: String, exact: Dictionary = {}) -> Dictionary:
	if not OPS.has(kind) or VoxelDig.brushes().is_empty():
		return {}
	var tool_name := held_brush(e.inventory_for(player_id))
	if not can(tool_name, kind):
		return {}
	var brush := VoxelDig.brush_of(tool_name)
	var radius: float = minf(float(brush["radius"]) + float(VoxelDig._fab("skillRadiusPerTier", 0.0)) * d.tier_index(player_id),
		float(VoxelDig._fab("radiusCap", 1.5)))
	if radius < float(VoxelDig._fab("minRadius", 0.25)):
		return {}
	var x: float = world_pos.x
	var z: float = world_pos.z
	if exact.has("chunk") and exact.has("local"):
		var c: Vector2i = exact["chunk"]
		var l: Vector3 = exact["local"]
		x = float(c.x) * s.CHUNK_SIZE * s.TILE_SIZE + l.x
		z = float(c.y) * s.CHUNK_SIZE * s.TILE_SIZE + l.z
	if TerrainSlice.in_closed_site(Vector2(x, z)):
		return {}
	var op := GroundShaping.aim_op(kind, str(brush["shape"]), Vector3(x, world_pos.y, z), normal, roundi(radius * 1000.0),
		roundi(float(VoxelDig._fab("blend", 0.25)) * 1000.0))
	if kind == "flatten":
		op["centre"][1] = plane_for(player_id, op)
	return { "kind": kind, "op": op, "tool": tool_name }

## The flatten plane a hold with `op` (centred on its aim) uses for `player_id`: the kept one (see the header), else
## the aim's own step.
func plane_for(player_id: String, op: Dictionary) -> int:
	var st: Dictionary = _planes.get(player_id, {})
	var c: Array = op["centre"]
	if st.is_empty() or int(clock_msec.call()) - int(st["at"]) > FLATTEN_KEEP_MSEC:
		return int(c[1])
	var sc: Array = st["centre"]
	var dx := float(c[0]) - float(sc[0])
	var dy := float(c[1]) - float(st["plane"])
	var dz := float(c[2]) - float(sc[2])
	if sqrt(dx * dx + dy * dy + dz * dz) > FLATTEN_REACH_MM:
		return int(c[1])
	return int(st["plane"])

func note_plane(player_id: String, op: Dictionary) -> void:
	var now := int(clock_msec.call())
	for pid in _planes.keys():
		if now - int(_planes[pid]["at"]) > FLATTEN_KEEP_MSEC:
			_planes.erase(pid)   # a plane no hold can keep any more
	_planes[player_id] = { "plane": int(op["centre"][1]), "centre": (op["centre"] as Array).duplicate(), "at": now }

func forget_plane(player_id: String) -> void:
	_planes.erase(player_id)

# --- the runs the op reads ------------------------------------------------------------

## Every run (natural and placed) of the tiles the op's bounds reach, outside closed sites, as `GroundShaping` columns.
func columns_for(op: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	var b := DigBrush.bounds(op)
	for tx in range(b[0], b[1] + 1):
		for tz in range(b[2], b[3] + 1):
			if TerrainSlice.in_closed_site(Vector2((tx + 0.5) * s.TILE_SIZE, (tz + 0.5) * s.TILE_SIZE)):
				continue
			var runs: Array = []
			for run in s.get_runs_at_tile(Vector2i(tx, tz)):
				runs.append([roundi(float(run["bottom"]) * 1000.0), roundi(float(run["top"]) * 1000.0),
					str((run as Dictionary).get("material", "")) == ""])
			if runs.is_empty():
				continue
			runs.sort_custom(func(a, b2): return int(a[0]) < int(b2[0]))
			out[Vector2i(tx, tz)] = runs
	return out

## The ground's answer for a cell: `{ material, vein, fill }` (`fill` the filled material, "" for plain ground).
func _classify(tx: int, tz: int, bottom_mm: int) -> Dictionary:
	var span := { "bottom": float(bottom_mm) / 1000.0, "top": float(bottom_mm + DigBrush.STEP_MM) / 1000.0 }
	var y: Dictionary = e._natural_yield(Vector2i(tx, tz), span)
	return { "material": str(y["material"]), "vein": y["vein"], "fill": str(y.get("fill", "")) }

## The op over this peer's runs: `{ removes: [[tx, tz, spans]], volume, veins, adds: [[tx, tz, bottom, top, fill]],
## added }` (`added` the cells the adds hold). `fill` is the material a fill or flatten adds; "" drops a flatten's
## adds (nothing paid), "?" keeps them unnamed (counting what a fill would cost).
func preview(kind: String, op: Dictionary, tool_name: String, fill: String) -> Dictionary:
	var memo: bool = e.begin_fill_memo()
	var out := _preview(kind, op, tool_name, fill)
	e.end_fill_memo(memo)
	return out

func _preview(kind: String, op: Dictionary, tool_name: String, fill: String) -> Dictionary:
	var cols := columns_for(op)
	var ceiling_mm := roundi(VoxelConsts.build_ceiling() * 1000.0)
	var out: Dictionary = { "removes": [], "volume": {}, "veins": {}, "adds": [] }
	match kind:
		"fill":
			for a in GroundShaping.fill(op, cols, ceiling_mm):
				out["adds"].append([a[0], a[1], a[2], a[3], fill])
		"flatten":
			var f := GroundShaping.flatten(op, cols, _classify, VoxelDig.cuts_of(tool_name), 2 * int(op["radius"]))
			out["removes"] = f["removes"]
			out["volume"] = f["volume"]
			out["veins"] = f["veins"]
			if fill != "":
				for a in f["adds"]:
					out["adds"].append([a[0], a[1], a[2], a[3], fill])
		"smooth":
			var sm := GroundShaping.smooth(op, cols, _classify, VoxelDig.cuts_of(tool_name),
				clampi(_int_fab("smoothMaxSteps", 1), 1, 4), ceiling_mm)
			out["removes"] = sm["removes"]
			out["adds"] = sm["adds"]
	var added := 0
	for a in out["adds"]:
		added += (int(a[3]) - int(a[2])) / DigBrush.STEP_MM
	out["added"] = added
	return out

static func is_empty_result(result: Dictionary) -> bool:
	return (result["removes"] as Array).is_empty() and (result["adds"] as Array).is_empty()

## `result` with its adds made of `fill` ("" drops them), keeping only the lowest `cells` of them when `cells` >= 0.
static func _named(result: Dictionary, fill: String, cells: int = -1) -> Dictionary:
	var out := result.duplicate()
	var adds: Array = []
	if fill != "":
		for a in result["adds"]:
			adds.append([a[0], a[1], a[2], a[3], fill])
	if cells >= 0 and cells < int(result["added"]):
		adds = GroundShaping.lowest_cells(adds, cells)
	out["adds"] = adds
	out["added"] = 0 if fill == "" else (mini(cells, int(result["added"])) if cells >= 0 else int(result["added"]))
	return out

## `{ tile, bottom, top }` of the change the ack carries: the centre tile's (else the first changed tile's).
func span_of(op: Dictionary, result: Dictionary) -> Dictionary:
	var c: Array = op["centre"]
	var want := Vector2i(floori(float(c[0]) / DigBrush.TILE_MM), floori(float(c[2]) / DigBrush.TILE_MM))
	var all: Array = []
	for t in result["removes"]:
		var spans: PackedInt32Array = t[2]
		all.append([Vector2i(t[0], t[1]), spans[0], spans[spans.size() - 1]])
	for a in result["adds"]:
		all.append([Vector2i(a[0], a[1]), int(a[2]), int(a[3])])
	if all.is_empty():
		return {}
	var pick: Array = all[0]
	for x in all:
		if x[0] == want:
			pick = x
			break
	return { "tile": pick[0], "bottom": float(pick[1]) / 1000.0, "top": float(pick[2]) / 1000.0 }

## Every tile key the op may write: the tiles it changes and the anchor of each vein it reaches.
func keys_of(result: Dictionary) -> Array:
	var keys: Array = []
	for t in result["removes"] + result["adds"]:
		var k: String = s._tile_key(Vector2i(t[0], t[1]))
		if not keys.has(k):
			keys.append(k)
	for id in result["veins"]:
		var k: String = s._tile_key(result["veins"][id]["vein"]["anchor"])
		if not keys.has(k):
			keys.append(k)
	return keys

# --- the spend ----------------------------------------------------------------------

## What a flatten may fill with before it opens the pack, in items by material: the remainders and the whole items its own
## cut yields (`y`, `VoxelDig.yield_of`'s).
static func fund_of(y: Dictionary) -> Dictionary:
	var out: Dictionary = (y["remainders"] as Dictionary).duplicate()
	for m in y["units"]:
		out[m] = float(out.get(m, 0.0)) + float(y["units"][m])
	return out

## How `cells` of fill are paid from `inventory` with `rem` items of each material in hand (a part of one, or a flatten's
## `fund_of`): `{ material, need, left, remainder, cells }`, `need` the items the pack gives, `left` the whole items the
## cut has over and `remainder` the part of one (the first fill material, in fabric order, the pack can pay for whole), or `{}` when none can. With `partial`,
## when none pays whole, the one paying the most cells (fabric order on a tie), `cells` then what it pays; `{}`
## when none pays a cell.
func spend_plan(inventory: Node, rem: Dictionary, cells: int, partial: bool = false) -> Dictionary:
	var best: Dictionary = {}
	for m in fill_materials():
		var uc := VoxelDig.unit_cells(str(m))
		var have := float(rem.get(m, 0.0))
		var count := 0
		if inventory != null and inventory.has_method("get_item_count"):
			count = int(inventory.get_item_count(str(m)))
		var pay := _pay(str(m), cells, have, uc)
		if int(pay["need"]) == 0 or count >= int(pay["need"]):
			return pay
		var most := mini(int(floorf((float(count) + have) * uc + 1.0e-6)), cells)
		if partial and most > int(best.get("cells", 0)):
			best = _pay(str(m), most, have, uc)
	return best

static func _pay(m: String, cells: int, have: float, uc: float) -> Dictionary:
	var cost := float(cells) / uc
	var need := maxi(int(ceilf(cost - have - EPS)), 0)
	var over := maxf(have + float(need) - cost, 0.0)
	var left := int(floorf(over + EPS))
	return { "material": m, "need": need, "left": left, "remainder": clampf(over - float(left), 0.0, 1.0 - EPS), "cells": cells }

# --- where ---------------------------------------------------------------------------

## Phase 301 review — "" when `player_id` may make the change `result`, else why not (a `StructureSlice` /
## placement reason): an add in a newcomer ground's claim zone or a foreign clan's circle, or any change in a
## column holding a block of a structure the actor may not edit. Host-side; see the header.
func refusal(player_id: String, result: Dictionary) -> String:
	var seed_v: int = s._world_seed()
	var st: Node = s.structures
	for a in result["adds"]:
		var xz := Vector2((float(a[0]) + 0.5) * s.TILE_SIZE, (float(a[1]) + 0.5) * s.TILE_SIZE)
		if NewcomerGrounds.in_claim_zone(seed_v, xz.x, xz.y):
			return "newcomer_ground"
		if st != null and st.has_method("foreign_circle_at") and int(st.foreign_circle_at(player_id, xz)) != 0:
			return "foreign_circle"
	if st == null or not st.has_method("structure_at"):
		return ""
	var seen: Dictionary = {}
	for t in result["removes"] + result["adds"]:
		var tile := Vector2i(t[0], t[1])
		if seen.has(tile):
			continue
		seen[tile] = true
		for run in s.get_runs_at_tile(tile):
			if str((run as Dictionary).get("material", "")) == "":
				continue
			var y := float(run["bottom"])
			while y < float(run["top"]) - EPS:
				var sid := int(st.structure_at(tile, y + s.STEP_HEIGHT * 0.5))
				if sid != 0 and not st.may_edit(player_id, sid):
					return "not_owner"
				y += s.STEP_HEIGHT
	return ""

func _refuse(player_id: String, reason: String) -> void:
	GameBus.structure_resolved.emit(player_id, "shape", false, reason)

# --- work time -------------------------------------------------------------------------

## What a `kind` hold at the aim would do, untouched: `{ material, key, seconds, plan }`, or `{}` when the held tool
## cannot do it or nothing would change. `seconds` is the fabric's `shapeSeconds` over the Mining skill speed.
func work_target(kind: String, world_pos: Vector3, normal: Vector3, player_id: String, exact: Dictionary = {}) -> Dictionary:
	var p := plan(kind, world_pos, normal, player_id, exact)
	if p.is_empty():
		return {}
	var result := preview(kind, p["op"], str(p["tool"]), "?")
	if is_empty_result(result):
		return {}
	# Phase 301 review — no hold is timed for an op the host will refuse: a fill the pack cannot pay, or ground
	# where the player may not shape.
	if kind == "fill" and spend_plan(e.inventory_for(player_id), d._remainders_of(player_id), int(result["added"])).is_empty():
		_short(player_id)
		return {}
	var why := refusal(player_id, result)
	if why != "":
		_refuse(player_id, why)
		return {}
	var material := ""
	for m in result["volume"]:
		if material == "" or int(result["volume"][m]) > int(result["volume"][material]):
			material = str(m)
	if material == "":
		var fm := fill_materials()
		material = str(fm[0]) if not fm.is_empty() else "Soil"
	var seconds := float(VoxelDig._fab("shapeSeconds", 1.0)) / maxf(WorkTime.skill_speed("dig", WorkTime.worker_tier(s.player_registry, player_id, "dig")), 0.01)
	var c: Array = p["op"]["centre"]
	var key := "shape:%s:%d,%d,%d,%d" % [kind, c[0], c[1], c[2], int(p["op"]["radius"])]
	return { "material": material, "key": key, "seconds": seconds, "plan": key + "|" + str(p["tool"]) }

# --- execution ----------------------------------------------------------------------------

## Host: the op `p` (`plan`'s) for `player_id`. `{ success, kind, units, spent, player_id }`: `units` what a flatten's
## cut banked after its fill, `spent` `{ material: items }` what the fill took from the pack. Order: every check, then the fill
## out of the pack, then the tool's wear (the fill given back if the tool fails), then the change.
func execute(p: Dictionary, normal: Vector3, player_id: String) -> Dictionary:
	var kind: String = p["kind"]
	var op: Dictionary = p["op"]
	var tool_name: String = p["tool"]
	var fail := { "success": false, "kind": kind, "player_id": player_id }
	var result := preview(kind, op, tool_name, "?")
	if is_empty_result(result):
		return fail
	var why := refusal(player_id, result)
	if why != "":
		_refuse(player_id, why)
		return fail
	var inventory: Node = e.inventory_for(player_id)
	var rem: Dictionary = d._remainders_of(player_id)
	var rem_before := rem.duplicate()
	var deplete: Dictionary = {}
	var y_units: Dictionary = {}
	var cuts := not (result["removes"] as Array).is_empty()
	var cut_volume: Dictionary = {}
	var fund := rem   # what pays the fill before the pack does
	if cuts and kind == "flatten":
		var y: Dictionary = d.yield_of(result, rem)
		rem = y["remainders"]
		fund = fund_of(y)
		deplete = y["deplete"]
		y_units = y["units"]
		cut_volume = (result["volume"] as Dictionary).duplicate()   # `_named` rewrites `result` below
	var fill := ""
	var cells := -1
	var spent: Dictionary = {}
	if int(result["added"]) > 0 and kind != "smooth":
		var sp := spend_plan(inventory, fund, int(result["added"]), kind == "flatten")
		if not sp.is_empty() and int(sp["need"]) > 0:
			# Phase 370: the rest of the item is credited before the item leaves the pack, so its box stays on the bar.
			var before: Dictionary = d._remainders_of(player_id)
			var credited := before.duplicate()
			credited[sp["material"]] = float(sp["remainder"])
			d._store_remainders(player_id, credited)
			if not inventory.consume_items({ sp["material"]: int(sp["need"]) }):
				sp = {}
			d._store_remainders(player_id, before if sp.is_empty() else credited)
		if sp.is_empty():
			_short(player_id)
			if kind == "fill" or not cuts:
				return fail   # nothing spent yet
		else:
			fill = str(sp["material"])
			rem[fill] = float(sp["remainder"])
			if y_units.has(fill):
				y_units[fill] = int(sp["left"])
			if int(sp["need"]) > 0:
				spent[fill] = int(sp["need"])
			if int(sp["cells"]) < int(result["added"]):
				cells = int(sp["cells"])
				_short(player_id)   # a flatten filled as far as the cut and the pack paid
	if kind != "smooth":
		result = _named(result, fill, cells)
	if is_empty_result(result) or (tool_name != "hands" and inventory != null and inventory.has_method("use_item") \
			and not inventory.use_item(tool_name, "dig")):
		for m in spent:
			inventory.add_item(str(m), int(spent[m]))   # the fill back: a refused op costs nothing
		if not spent.is_empty():   # after the items, so the bar's box is never left with neither
			var back: Dictionary = d._remainders_of(player_id)
			back.erase(fill)
			if rem_before.has(fill):
				back[fill] = rem_before[fill]
			d._store_remainders(player_id, back)
		return fail
	var units := _bank_all(inventory, player_id, y_units, cut_volume, _centre_m(op))
	for m in y_units:
		if int(y_units[m]) <= 0 or units.has(m) or VoxelDig.unit_cells(str(m)) <= 1.0:
			continue
		# Nothing fitted: the slabs saved before stay. A fill of the same material took none of them, as the cut had a
		# whole item over.
		rem[m] = float(rem_before.get(m, 0.0))
	_apply(op, result, deplete, e._edit_level(player_id), true)
	if kind == "flatten":
		note_plane(player_id, op)
	s._push_inventory(player_id)
	d._store_remainders(player_id, rem)   # after the pack: a client's box must not see neither
	var span := span_of(op, result)
	GameBus.block_edit_resolved.emit(span["tile"], float(span["top"]))
	GameBus.block_span_edited.emit(span["tile"], float(span["bottom"]), float(span["top"]))   # #913 review
	GameBus.block_edit_span.emit(span["tile"], float(span["bottom"]), float(span["top"]))
	GameBus.block_changed.emit("shape", _centre_m(op), normal, encode(kind, op, tool_name, deplete, fill, cells))
	return { "success": true, "kind": kind, "units": units, "spent": spent, "player_id": player_id }

static func _centre_m(op: Dictionary) -> Vector3:
	var c: Array = op["centre"]
	return Vector3(c[0], c[1], c[2]) * 0.001

func _short(player_id: String) -> void:
	GameBus.system_message.emit("notice.ground_fill_short", [I18n.ref("item", fill_materials())], player_id)

## Bank a flatten's cut as a dig banks it; the units banked per material.
func _bank_all(inventory: Node, player_id: String, units: Dictionary, volume: Dictionary, at: Vector3) -> Dictionary:
	var out: Dictionary = {}
	var dropped := {}
	for m in units:
		var qty: int = int(units[m])
		var cells := int(volume.get(m, 0))
		if qty <= 0 and VoxelDig.has_room(inventory, str(m)):
			d._worked(player_id, str(m), VoxelDig.slabs_worked(str(m), cells, 0, 0))
		if qty <= 0 or inventory == null or not inventory.has_method("add_item"):
			continue
		var banked: int = d._bank(inventory, str(m), qty)
		dropped[m] = qty - banked
		if banked < qty and not s._is_remote_actor(player_id):
			GameBus.inventory_full.emit()
		if banked > 0:
			out[m] = banked
			GameBus.block_mined.emit(str(m), banked, at)
		d._worked(player_id, str(m), VoxelDig.slabs_worked(str(m), cells, qty, banked))
	Gathered.tell(player_id, "dig", out, dropped)   # Phase 372
	return out

## Append the op's spans to the logs: every removed span, then every added one (a filled span names its `fill`), and
## record the depletion. Host and client share it; `commit` adds the host-only dirty marks and settling.
func _apply(op: Dictionary, result: Dictionary, deplete: Dictionary, level: int, commit: bool = false) -> void:
	var chunks: Dictionary = {}
	var touched: Array = []
	var edited: Array = []
	var own_chunk: Vector2i = s._tile_to_chunk(Vector2i(floori(float(op["centre"][0]) / DigBrush.TILE_MM), floori(float(op["centre"][2]) / DigBrush.TILE_MM)))
	for t in result["removes"]:
		var tile := Vector2i(t[0], t[1])
		var spans: PackedInt32Array = t[2]
		for i in range(0, spans.size(), 2):
			e._append_edit(tile, { "op": "remove", "bottom": float(spans[i]) / 1000.0, "top": float(spans[i + 1]) / 1000.0 }, false)
			edited.append([tile, float(spans[i]) / 1000.0, float(spans[i + 1]) / 1000.0])
		if not touched.has(tile):
			touched.append(tile)
	for a in result["adds"]:
		var tile := Vector2i(a[0], a[1])
		var add := { "op": "add", "bottom": float(a[2]) / 1000.0, "top": float(a[3]) / 1000.0, "material": "" }
		if str(a[4]) != "" and str(a[4]) != "?":
			add["fill"] = str(a[4])
		e._append_edit(tile, add, false)
		edited.append([tile, float(a[2]) / 1000.0, float(a[3]) / 1000.0])
		if not touched.has(tile):
			touched.append(tile)
	for tile in touched:
		e._compact_if_long(tile)
		if commit:
			s._mark_dirty(tile)
			s._settle_note(tile)
		for c in s._touched_chunks(tile):
			chunks[c] = true
	for id in deplete:
		var vein: Dictionary = (result["veins"][id]["vein"]) if result["veins"].has(id) else s._vein_from_id(str(id))
		if vein.is_empty():
			continue
		s._record_depletion(vein, int(deplete[id]))
		if commit:
			s._mark_dirty(vein["anchor"])
	for c in chunks:
		s._rebuild_chunk(c, level if c == own_chunk else mini(level, EditRemesh.NEIGHBOUR))
	if commit and not edited.is_empty():
		GameBus.ground_tiles_edited.emit(edited)   # Phase 338

## A peer applying the host's `shape` change: decoded, bounded, the geometry recomputed on this peer's runs.
## `{ applied, tile, new_h, pos, material }` like `_apply_edit`.
func apply_wire(position: Vector3, _normal: Vector3, text: String, level: int) -> Dictionary:
	var w := decode(text)
	if w.is_empty():
		return { "applied": false }
	var op: Dictionary = w["op"]
	var c: Array = op["centre"]
	var dx := float(c[0]) - float(position.x) * 1000.0
	var dy := float(c[1]) - float(position.y) * 1000.0
	var dz := float(c[2]) - float(position.z) * 1000.0
	var slack := 2000.0 + float(op["radius"]) + (absf(position.x) + absf(position.y) + absf(position.z)) * 2.4e-4
	if sqrt(dx * dx + dy * dy + dz * dz) > slack:
		return { "applied": false }
	var result := wire_result(w)
	if is_empty_result(result):
		return { "applied": false }
	var deplete: Dictionary = w["deplete"] if w["deplete"] is Dictionary else d.estimate_deplete(result)
	_apply(op, result, deplete, level)
	var span := span_of(op, result)
	return { "applied": true, "tile": span["tile"], "new_h": s.column_top_at_tile(span["tile"]),
		"pos": Vector3(float(c[0]) * 0.001, float(span["top"]), float(c[2]) * 0.001), "material": text }

## A decoded wire op over this peer's runs.
func wire_result(w: Dictionary) -> Dictionary:
	var kind: String = w["kind"]
	var result := preview(kind, w["op"], str(w["tool"]), "?")
	return result if kind == "smooth" else _named(result, str(w["fill"]), int(w.get("cells", -1)))

func wire_keys(text: String) -> Array:
	var w := decode(text)
	return [] if w.is_empty() else keys_of(wire_result(w))

func wire_span(text: String) -> Dictionary:
	var w := decode(text)
	return {} if w.is_empty() else span_of(w["op"], wire_result(w))

## Tile keys to watch for a host `shape` change: the op's bounds, and what it writes on this peer's runs.
func wire_watch(text: String) -> Array:
	var w := decode(text)
	if w.is_empty():
		return []
	var keys: Array = d.bound_keys(w["op"])
	for k in keys_of(wire_result(w)):
		if not keys.has(k):
			keys.append(k)
	return keys
