extends Node
## Farming slice (Phase 338) — the tilled spots and what grows on them. The host tills a spot of soil for a player with
## a hoe in the hand, plants the seed they hold and gives the harvest; it reads where the player stands, the ground, the
## land and the pack itself and refuses with a code in REASONS (`farm.refused.<code>` in the catalog). A crop's stage is
## computed from the planting time and the world clock (`FarmingRules.stage_at`), so nothing runs per frame for growth.
## A client keeps only the view the host sends it (`apply_view`).
##
## A spot is a square of `spotMetres`, named by its integer cell ("sx:sz"), so it is exact however far from the origin.
## The cell is canonical across the world seam (`canonical`), so one piece of ground has one name from either side.
## Tilling changes no terrain: a recorded chunk stays as it is, and a dig, fill or block on a spot removes the spot.

const Gathered := preload("res://src/chat/gathered.gd")
const FarmingRules := preload("res://src/world/farming_rules.gd")
const WorkSkills := preload("res://src/character/work_skills.gd")
const SeamWrap := preload("res://src/terrain/seam_wrap.gd")
const TerrainSlice := preload("res://src/terrain/terrain_slice.gd")

const REASONS := ["not_host", "bad_args", "no_player", "blocked", "rate", "busy", "far", "no_hoe", "not_soil",
	"foreign_circle", "newcomer_ground", "not_owner", "occupied", "tilled", "tilled_level", "too_many", "not_tilled", "planted", "no_seed", "wrong_biome",
	"no_crop", "unripe", "full"]
const BUCKET := 32   # spots per side of a lookup bucket
const MAX_CELL := 1000000000
## Metres above or below the ground a farmer may stand and still reach a spot.
const REACH_Y := 3.0
## Metres of height within which the ground of a cell is the bed tilled there, and not a floor above or below it.
const BED_Y := 0.5
const REACH_SLACK_M := 0.75   # a client's own position runs a little ahead of the host's record of it

var registry: Object = null
var is_host: bool = true
## `(pid) -> Array` [x, y, z] of the player as 64-bit floats, empty when unknown.
var position_of: Callable = Callable()
## `(cell: Vector2i, near_y: float) -> Dictionary` { material, y, biome } of the ground at a spot, the surface nearest
## the height `near_y` (the farmer's feet), {} for none.
var ground_of: Callable = Callable()
## `(pid, cell, y) -> String` "" or why that player may not work this land ("foreign_circle", "newcomer_ground", "not_owner").
var land_refusal: Callable = Callable()
## `(cell: Vector2i, y: float) -> bool`: something placed stands on the spot.
var occupied: Callable = Callable()
## `(pid) -> bool`: down, aboard a vehicle or riding.
var blocked_for: Callable = Callable()
## `() -> float` the world clock in in-game days.
var days: Callable = Callable()
## Test seams: `() -> float` monotonic seconds, and `() -> float` in [0, 1).
var mono_sec: Callable = Callable()
var roll: Callable = Callable()

## cell -> { y, crop ("" = bare), planted (days), owner, biome, material }; on a client { y, crop, stage }.
var _spots: Dictionary = {}
var _buckets: Dictionary = {}
var _owned: Dictionary = {}
var _work: Dictionary = {}
var _last: Dictionary = {}
var _rng := RandomNumberGenerator.new()

func _ready() -> void:
	_rng.randomize()
	if not GameBus.farm_intent.is_connected(_on_intent):
		GameBus.farm_intent.connect(_on_intent)

func _exit_tree() -> void:
	if GameBus.farm_intent.is_connected(_on_intent):
		GameBus.farm_intent.disconnect(_on_intent)

func _now() -> float:
	return float(mono_sec.call()) if mono_sec.is_valid() else Time.get_ticks_msec() / 1000.0

func _roll() -> float:
	return float(roll.call()) if roll.is_valid() else _rng.randf()

func _days() -> float:
	return float(days.call()) if days.is_valid() else 0.0

static func cell_at(x: float, z: float) -> Vector2i:
	var m := FarmingRules.spot_metres()
	return canonical(Vector2i(floori(x / m), floori(z / m)))

## Metres round the world.
static func lap() -> float:
	return TerrainSlice.circumference_chunks() * TerrainSlice.CHUNK_METERS

## The one name of a cell: its x wrapped round the world seam.
static func canonical(cell: Vector2i) -> Vector2i:
	return Vector2i(SeamWrap.wrap_i(cell.x, roundi(lap() / FarmingRules.spot_metres())), cell.y)

## The cell in an intent's `args` (whole numbers `sx`, `sz`), or null.
static func cell_of(args: Dictionary) -> Variant:
	var out: Array = []
	for k: String in ["sx", "sz"]:
		var v: Variant = args.get(k, null)
		if not (v is int or v is float) or not is_finite(float(v)) or absf(float(v)) > MAX_CELL or float(v) != floorf(float(v)):
			return null
		out.append(int(v))
	return canonical(Vector2i(out[0], out[1]))

func count() -> int:
	return _spots.size()

## `{ crop, stage, ripe, y }` of a spot, {} when it is not tilled.
func spot_at(cell: Vector2i) -> Dictionary:
	if not _spots.has(cell):
		return {}
	var s: Dictionary = _spots[cell]
	var stage := _stage(s)
	return { "crop": s["crop"], "stage": stage, "ripe": FarmingRules.is_ripe(str(s["crop"]), stage), "y": s["y"] }

## The spot `cell` as `spot_at`, for a farmer whose height is `near_y`: {} when its bed lies out of `REACH_Y` above or
## below them (a field under a roof, or at the foot of a cliff), as the host refuses it.
func spot_in_reach(cell: Vector2i, near_y: float) -> Dictionary:
	var s := spot_at(cell)
	return s if not s.is_empty() and absf(float(s["y"]) - near_y) <= REACH_Y else {}

func _stage(s: Dictionary) -> int:
	if str(s["crop"]) == "":
		return 0
	return int(s["stage"]) if s.has("stage") else FarmingRules.stage_at(str(s["crop"]), float(s["planted"]), _days())

## `{ cell: [y, crop, stage] }` of the spots within `radius` metres of (x, z), on both sides of the world seam.
func view_near(x: float, z: float, radius: float) -> Dictionary:
	var out := {}
	var round_world := lap()
	var at := SeamWrap.wrap_f(x, round_world)
	_collect_near(out, at, z, radius)
	if at + radius >= round_world * 0.5:
		_collect_near(out, at - round_world, z, radius)
	elif at - radius < -round_world * 0.5:
		_collect_near(out, at + round_world, z, radius)
	return out

func _collect_near(out: Dictionary, x: float, z: float, radius: float) -> void:
	var m := FarmingRules.spot_metres()
	var a := Vector2i(floori((x - radius) / m), floori((z - radius) / m))
	var b := Vector2i(floori((x + radius) / m), floori((z + radius) / m))
	for bx in range(floori(a.x / float(BUCKET)), floori(b.x / float(BUCKET)) + 1):
		for bz in range(floori(a.y / float(BUCKET)), floori(b.y / float(BUCKET)) + 1):
			for cell: Vector2i in _buckets.get(Vector2i(bx, bz), {}):
				var dx := (cell.x + 0.5) * m - x
				var dz := (cell.y + 0.5) * m - z
				if dx * dx + dz * dz <= radius * radius:
					var s: Dictionary = _spots[cell]
					out[cell] = [float(s["y"]), str(s["crop"]), _stage(s)]

# --- the host's actions ------------------------------------------------------------------------------------

## Do `action` ("till", "plant" or "harvest") at `cell` for `pid`. Returns "" or a REASONS code.
func act(action: String, pid: String, cell: Variant) -> String:
	if not is_host:
		return "not_host"
	if not (cell is Vector2i) or not action in ["till", "plant", "harvest"]:
		return "bad_args"
	if pid == "" or registry == null:
		return "no_player"
	var now := _now()
	if _last.has(pid) and now - float(_last[pid]) < FarmingRules.cooldown():
		return "rate"
	_last[pid] = now
	if _work.has(pid):
		return "busy"
	var inv: Object = registry.get_inventory(pid) if registry.has_method("get_inventory") else null
	var why := _common_refusal(pid, inv, cell, action)
	if why != "":
		return why
	match action:
		"till":
			why = _till_refusal(pid, inv, cell)
			if why == "":
				_work[pid] = { "cell": cell, "remaining": FarmingRules.till_seconds() }
			return why
		"plant":
			return _plant(pid, inv, cell)
	return _harvest(pid, inv, cell)

## What any action needs. The height reached for is the bed's, or for a till the ground the farmer stands by: a cell
## names a column, so a bed on another floor of it says nothing about the ground here.
func _common_refusal(pid: String, inv: Object, cell: Vector2i, action: String) -> String:
	var here: Array = position_of.call(pid) if position_of.is_valid() else []
	if inv == null or here.size() != 3:
		return "no_player"
	if blocked_for.is_valid() and bool(blocked_for.call(pid)):
		return "blocked"
	var m := FarmingRules.spot_metres()
	var dx := SeamWrap.delta_f((cell.x + 0.5) * m, float(here[0]), lap())
	var dz := (cell.y + 0.5) * m - float(here[2])
	if sqrt(dx * dx + dz * dz) > FarmingRules.reach() + REACH_SLACK_M:
		return "far"
	var y := float(_spots[cell]["y"]) if action != "till" and _spots.has(cell) else NAN
	if is_nan(y):
		var g := _ground(pid, cell)
		y = float(g.get("y", here[1]))
	if absf(y - float(here[1])) > REACH_Y:
		return "far"
	return str(land_refusal.call(pid, cell, y)) if land_refusal.is_valid() else ""

## The ground of `cell` at the level `pid` stands on (a floor under a roof, not the roof).
func _ground(pid: String, cell: Vector2i) -> Dictionary:
	var here: Array = position_of.call(pid) if position_of.is_valid() else []
	return ground_of.call(cell, float(here[1])) if ground_of.is_valid() and here.size() == 3 else {}

func _till_refusal(pid: String, inv: Object, cell: Vector2i) -> String:
	if str(inv.held_for_work(FarmingRules.till_work())) == "":
		return "no_hoe"
	var ground := _ground(pid, cell)
	var bed_here: bool = _spots.has(cell) and absf(float(ground.get("y", _spots[cell]["y"])) - float(_spots[cell]["y"])) <= BED_Y
	if bed_here:
		return "tilled"
	if not FarmingRules.tillable(str(ground.get("material", ""))):
		return "not_soil"
	if _spots.has(cell):
		return "tilled_level"   # one bed a column: the field above or below keeps it
	if occupied.is_valid() and bool(occupied.call(cell, float(ground.get("y", 0.0)))):
		return "occupied"
	if int(_owned.get(pid, 0)) >= FarmingRules.max_spots(true) or _spots.size() >= FarmingRules.max_spots(false):
		return "too_many"
	return ""

## A till whose time ran out: every check again (the farmer may have walked off, the ground may be gone).
func _finish_till(pid: String, cell: Vector2i) -> String:
	var inv: Object = registry.get_inventory(pid)
	var why := _common_refusal(pid, inv, cell, "till")
	if why == "":
		why = _till_refusal(pid, inv, cell)
	if why != "":
		return why
	var hoe := str(inv.held_for_work(FarmingRules.till_work()))
	var g := _ground(pid, cell)
	_put(cell, { "y": float(g["y"]), "crop": "", "planted": _days(), "owner": pid, "biome": str(g.get("biome", "")), "material": str(g["material"]) })
	if inv.has_method("use_item"):
		inv.use_item(hoe, "till")
	return ""

func _plant(pid: String, inv: Object, cell: Vector2i) -> String:
	var seed_item := str(inv.held_item())
	var crop := FarmingRules.crop_of_seed(seed_item)
	if crop == "":
		return "no_seed"
	if not _spots.has(cell):
		return "not_tilled"
	var s: Dictionary = _spots[cell]
	if str(s["crop"]) != "":
		return "planted"
	if not FarmingRules.grows_in(crop, str(s["biome"]), str(s["material"])):
		return "wrong_biome"
	if not inv.consume_items({ seed_item: 1 }):
		return "no_seed"
	s["crop"] = crop
	s["planted"] = _days()
	return ""

func _harvest(pid: String, inv: Object, cell: Vector2i) -> String:
	var s: Dictionary = _spots.get(cell, {})
	var crop := str(s.get("crop", ""))
	if crop == "":
		return "no_crop"
	if not FarmingRules.is_ripe(crop, _stage(s)):
		return "unripe"
	var skill := WorkSkills.bonus_skill("farm", "yield")
	var tier := str(registry.get_skill_tier(pid, skill)) if skill != "" and registry.has_method("get_skill_tier") else ""
	var factor := WorkSkills.bonus_factor(skill, tier) if skill != "" else 1.0
	var got := FarmingRules.harvest_of(crop, factor, _roll(), _roll(), _roll())
	if inv.has_method("can_add_items") and not inv.can_add_items(got):
		return "full"   # the crop stays: nothing is lost to a full pack
	for item: String in got:
		inv.add_item(item, int(got[item]))
	s["crop"] = ""
	s["planted"] = _days()   # the bed stays tilled, and bare from now
	WorkSkills.grant(registry, pid, WorkSkills.gather_row("crop"))
	Gathered.tell(pid, "farm", got)
	return ""

## Advance the tills under way (`delta` real seconds) and forget cooldowns that are over.
func tick(delta: float) -> void:
	if not is_host:
		return
	var now := _now()
	for k: String in _last.keys():
		if now - float(_last[k]) >= FarmingRules.cooldown():
			_last.erase(k)
	for pid: String in _work.keys():
		var w: Dictionary = _work[pid]
		w["remaining"] = float(w["remaining"]) - delta
		if float(w["remaining"]) <= 0.0:
			_work.erase(pid)
			GameBus.farm_resolved.emit(pid, "till", _finish_till(pid, w["cell"]))

## Drop the spots nobody tended for `fallowDays`: bare since then, or ripe since then.
func sweep() -> void:
	var now := _days()
	for cell: Vector2i in _spots.keys():
		var s: Dictionary = _spots[cell]
		var since := float(s["planted"])
		if str(s["crop"]) != "":
			since += FarmingRules.last_stage(str(s["crop"])) * float(FarmingRules.crop(str(s["crop"])).get("stageDays", 0.0))
		if now - since >= FarmingRules.fallow_days():
			_drop(cell)

## Host: the ground of `tile` (half-metre voxel tile) changed between `bottom` and `top`: a spot on it is gone.
func on_ground_edited(tile: Vector2i, tile_metres: float, bottom: float, top: float) -> void:
	var cell := cell_at((tile.x + 0.5) * tile_metres, (tile.y + 0.5) * tile_metres)
	if is_host and _spots.has(cell):
		var y := float(_spots[cell]["y"])
		if bottom <= y + BED_Y and top >= y - BED_Y:
			_drop(cell)

func clear_all() -> void:
	_spots.clear()
	_buckets.clear()
	_owned.clear()
	_work.clear()

static func _bucket(cell: Vector2i) -> Vector2i:
	return Vector2i(floori(cell.x / float(BUCKET)), floori(cell.y / float(BUCKET)))

func _put(cell: Vector2i, s: Dictionary) -> void:
	_drop(cell)
	_spots[cell] = s
	var b := _bucket(cell)
	if not _buckets.has(b):
		_buckets[b] = {}
	_buckets[b][cell] = true
	var owner_pid := str(s.get("owner", ""))
	if owner_pid != "":
		_owned[owner_pid] = int(_owned.get(owner_pid, 0)) + 1

func _drop(cell: Vector2i) -> void:
	if not _spots.has(cell):
		return
	var owner_pid := str(_spots[cell].get("owner", ""))
	if _owned.has(owner_pid):
		_owned[owner_pid] = int(_owned[owner_pid]) - 1
		if int(_owned[owner_pid]) <= 0:
			_owned.erase(owner_pid)
	_spots.erase(cell)
	var b := _bucket(cell)
	(_buckets[b] as Dictionary).erase(cell)
	if (_buckets[b] as Dictionary).is_empty():
		_buckets.erase(b)

func _on_intent(action: String, args: Dictionary, player_id: String) -> void:
	if not is_host:
		return
	# A local (host-own) intent carries no id: it is the machine's own player.
	var pid := player_id
	if pid == "" and registry != null:
		pid = str(registry.local_player_id)
	var why := act(action, pid, cell_of(args))
	if why != "" or action != "till":   # an accepted till answers when its time is up
		GameBus.farm_resolved.emit(pid, action, why)

# --- save and sync -----------------------------------------------------------------------------------------

## `{ "sx:sz": [y, crop, planted, owner, biome, material] }`.
func to_data() -> Dictionary:
	var out := {}
	for cell: Vector2i in _spots:
		var s: Dictionary = _spots[cell]
		out["%d:%d" % [cell.x, cell.y]] = [s["y"], s["crop"], s["planted"], s["owner"], s["biome"], s["material"]]
	return out

## Host load: the saved spots, a malformed one or one of a crop the fabric no longer has left out.
func from_data(data: Variant) -> void:
	clear_all()
	if not (data is Dictionary):
		return
	for key: Variant in data:
		var at := str(key).split(":")
		var row: Variant = data[key]
		if at.size() != 2 or not at[0].is_valid_int() or not at[1].is_valid_int() or not (row is Array) or (row as Array).size() != 6:
			continue
		if not _number(row[0]) or not _number(row[2]) or not (row[1] is String) or (row[1] != "" and FarmingRules.crop(row[1]).is_empty()):
			continue
		if _spots.size() >= FarmingRules.max_spots(false):
			break
		_put(canonical(Vector2i(int(at[0]), int(at[1]))), { "y": float(row[0]), "crop": row[1], "planted": float(row[2]), "owner": str(row[3]),
			"biome": str(row[4]), "material": str(row[5]) })

static func _number(v: Variant) -> bool:
	return (v is float or v is int) and is_finite(float(v))

## Client: the host's change to this player's view: `set` [[sx, sz, y, crop, stage]…], `gone` [[sx, sz]…], and `reset`
## when it replaces everything held.
func apply_view(data: Dictionary) -> void:
	if is_host:
		return
	if data.get("reset", false) == true:
		clear_all()
	var gone: Variant = data.get("gone", [])
	for g: Variant in (gone if gone is Array else []):
		if g is Array and g.size() == 2 and _number(g[0]) and _number(g[1]):
			_drop(Vector2i(int(g[0]), int(g[1])))
	var added: Variant = data.get("set", [])
	for r: Variant in (added if added is Array else []):
		if not (r is Array) or r.size() != 5 or not (_number(r[0]) and _number(r[1]) and _number(r[2]) and _number(r[4])) or not (r[3] is String):
			continue
		if r[3] != "" and FarmingRules.crop(r[3]).is_empty():
			continue
		var cell := Vector2i(int(r[0]), int(r[1]))
		if _spots.has(cell) or _spots.size() < FarmingRules.max_spots(false):
			_put(cell, { "y": float(r[2]), "crop": r[3], "stage": clampi(int(r[4]), 0, FarmingRules.last_stage(r[3])) })
