extends RefCounted
## Phase 402 — the playtest bot's shelter chapter (part of the `tutorial` step): the bed set down near home, the hammer and
## the logs put in the bottom bar and selected, three walls and a roof built by the player's own inputs (the pointer, N, R
## and the left click) and the bed sheltered. `tutorial_wall_ghost.png` is the first wall's ghost, before its click, and
## `tutorial_shelter.png` the finished shelter. `bot` is the PlaytestBot.

const VoxelSlice := preload("res://src/terrain/voxel_slice.gd")
const ShelterRule := preload("res://src/world/shelter_rule.gd")
const BuildPlacer := preload("res://src/player/build_placer.gd")
const Tower := preload("res://src/tests/playtest_tower.gd")

const HAMMER := "StoneHammer"
const WOOD := "Thornwood"
const LOGS := 40
## The pieces, as tiles from the bed's: the back wall, the two sides, then the roof aimed at the back wall's inner face.
const BACK := Vector2i(1, -3)
const SIDES := [Vector2i(3, 1), Vector2i(-2, 1)]
## The ground the shelter and the body need, in tiles round the bed, how uneven it may be, and how far from home it is
## looked for.
const REACH := 4
const MAX_SPREAD_M := 1.0
const SEARCH_M := 40
## Metres south of the bed the body stands, looking north.
const STAND_M := 3.0

var bot: Node

func _init(playtest_bot: Node) -> void:
	bot = playtest_bot

## The flattest ground near the body for a shelter, clear of stations and of water: `{ tile, spread }`, {} for none.
func _site() -> Dictionary:
	var v: Node = bot._root._voxel
	var here := Tower.tile_of(Vector2(bot._player_pos().x, bot._player_pos().z))
	var taken: Array = bot._root._station.get_all_stations().map(func(s: Dictionary) -> Vector3: return s["position"])
	var best := {}
	var n := int(float(SEARCH_M) / VoxelSlice.TILE_SIZE)
	for dx in range(-n, n + 1, 4):
		for dz in range(-n, n + 1, 4):
			var t := here + Vector2i(dx, dz)
			var at := Vector3((float(t.x) + 0.5) * VoxelSlice.TILE_SIZE, 0.0, (float(t.y) + 0.5) * VoxelSlice.TILE_SIZE)
			if taken.any(func(p: Vector3) -> bool: return Vector2(p.x - at.x, p.z - at.z).length() < 6.0):
				continue
			var lo := INF
			var hi := -INF
			for x in range(-REACH, REACH + 1):
				for z in range(-REACH, REACH + 4):
					var q := t + Vector2i(x, z)
					if not bot._root._chunk_manager.is_chunk_built(v._tile_to_chunk(q)):
						hi = INF
						break
					var top: float = v.column_top_at_tile(q)
					lo = minf(lo, top)
					hi = maxf(hi, top)
				if hi - lo > MAX_SPREAD_M:
					break
			if hi - lo <= MAX_SPREAD_M and hi - lo < float(best.get("spread", INF)):
				best = { "tile": t, "spread": hi - lo }
	return best

func _frames(n: int) -> void:
	for _i in n:
		await bot.get_tree().process_frame

## Put the pointer on `point` and wait for the player's aim to follow. Whether the aim is on `tile` with the face `normal`.
func _aim(point: Vector3, tile: Vector2i, normal: Vector3) -> bool:
	var p: Node = bot._root._player
	var hit := func() -> bool:
		if not p._aimed_block_hit or not (p._aimed_block_normal as Vector3).is_equal_approx(normal):
			return false
		return bot._root._voxel._resolve_edit_tile("mine", p._aimed_block_pos, normal, p._aimed_block_exact)["tile"] == tile
	for _try in 20:
		Input.warp_mouse(p._camera.unproject_position(point + p._origin.value))
		await _frames(3)
		if hit.call():
			return true
	return false

func _click() -> void:
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = bot.get_viewport().get_mouse_position()
	Input.parse_input_event(press)
	var release := press.duplicate()
	release.pressed = false
	Input.parse_input_event(release)

## Turn the ghost to `piece` and `rotation` with the player's keys.
func _pick(piece: String, rotation: int) -> bool:
	var pl: BuildPlacer = bot._root._player._build_placer
	for _i in 6:
		if pl.piece == piece:
			break
		bot._tap(BuildPlacer.PIECE_KEY)
		await _frames(2)
	for _i in 4:
		if pl.rotation == rotation:
			break
		bot._tap(BuildPlacer.TURN_KEY)
		await _frames(2)
	return pl.piece == piece and pl.rotation == rotation

## Aim, read the ghost, click, and wait for the cells the ghost showed. "" once they stand.
func _build(piece: String, rotation: int, point: Vector3, tile: Vector2i, normal: Vector3, shot: String = "") -> String:
	var p: Node = bot._root._player
	var pl: BuildPlacer = p._build_placer
	if not await _pick(piece, rotation):
		return "%s: the keys left the ghost at %s turned %d" % [piece, pl.piece, pl.rotation]
	if not await _aim(point, tile, normal):
		return "%s: the pointer is not on %s (aim %s, face %s)" % [piece, str(tile), str(p._aimed_block_pos), str(p._aimed_block_normal)]
	await _frames(2)
	if not pl.showing() or pl.ghost == null or not pl.ghost.visible or pl.refusal != "":
		return "%s: no placeable ghost (%s)" % [piece, pl.refusal]
	if shot != "":
		await bot._screenshot(shot)
	var cells: Array = pl.answer["cells"]
	_click()
	var v: Node = bot._root._voxel
	var stands := func() -> bool:
		return cells.all(func(sp: Array) -> bool:
			var y := (float(int(sp[1]) + int(sp[2])) - 0.5) * VoxelSlice.VoxelConsts.STEP_HEIGHT
			return v.VoxelRuns.runs_cover_y(v.get_runs_at_tile(sp[0]), y))
	return "" if await bot._until(stands, 3.0) else "%s: the click built nothing (%s)" % [piece, str(bot._structure_refusals.slice(-1))]

## The whole chapter from a made bed: "" when the bed is sheltered, else why not.
func run() -> String:
	var clock: RefCounted = bot._root._clock
	var was: float = clock.time_days
	clock.time_days = floorf(was) + 0.4   # the steps run at midnight; the ghost and the shelter are shot by day
	var why := await _chapter()
	clock.time_days = was
	return why

func _chapter() -> String:
	var root: Node = bot._root
	var inv: Node = root._inventory
	var v: Node = root._voxel
	bot._teleport_to(bot._home["chunk"], bot._home["local"])
	await bot._settle_unharmed()
	var found := {}
	var look := func() -> bool:
		found.merge(_site(), true)
		return not found.is_empty()
	if not await bot._until(look, 15.0):
		return "no level ground within %d m of home" % SEARCH_M
	var bed_tile: Vector2i = found["tile"]
	var top: float = v.column_top_at_tile(bed_tile)
	var centre := Tower.exact_xyz(Tower.tile_exact(bed_tile, top))
	var stand := Tower.tile_exact(bed_tile + Vector2i(0, int(STAND_M / VoxelSlice.TILE_SIZE)), top)
	bot._teleport_to(stand["chunk"], stand["local"])
	await bot._settle_unharmed()
	root._player._pivot.global_rotation.y = 0.0   # north: the camera behind the body, over the bed
	await _frames(20)
	# The bed, from the bottom bar.
	var ui: Node = root._ui
	ui.clear_window_focus()
	var stood: int = bot._placed.size()
	ui.hotbar.assign(0, "Bed")
	bot._tap(KEY_1)
	await _frames(3)
	if not await _aim(centre, bed_tile, Vector3.UP):
		return "the pointer is not on the bed's spot"
	_click()
	if not await bot._until(func() -> bool: return bot._placed.size() > stood, 3.0):
		return "the bed was not placed (%s)" % str(root._station.placement_blocker("bed", root._station.snap_to_grid(root._player._station_target())))
	var bed: Vector3 = root._station.get_station(str(bot._placed.back()[0]))["position"]
	bed_tile = Tower.tile_of(Vector2(bed.x, bed.z))
	# The hammer in hand, then the logs: both boxes selected with their keys.
	inv.add_item(HAMMER, 1)
	inv.add_item(WOOD, LOGS)
	ui.hotbar.assign(0, HAMMER)
	bot._tap(KEY_1)
	if not await bot._until(func() -> bool: return str(inv.held_for_work("build")) == HAMMER, 3.0):
		return "the hammer is not in the hand"
	ui.hotbar.assign(1, WOOD)
	bot._tap(KEY_2)
	if not await bot._until(func() -> bool: return BuildPlacer.has_hammer(v, inv) and BuildPlacer.material_of(v) == WOOD, 3.0):
		return "the logs are not selected with the hammer in hand"
	var had: int = inv.get_item_count(WOOD)
	for wall: Array in [[BACK, 0, "tutorial_wall_ghost"], [SIDES[0], 1, ""], [SIDES[1], 1, ""]]:
		var t: Vector2i = bed_tile + wall[0]
		var why := await _build("wall", wall[1], Tower.exact_xyz(Tower.tile_exact(t, v.column_top_at_tile(t))), t, Vector3.UP, wall[2])
		if why != "":
			return why
	var back: Vector2i = bed_tile + BACK
	var face := Tower.exact_xyz(Tower.tile_exact(back, v.column_top_at_tile(back) - 0.6)) + Vector3(0, 0, VoxelSlice.TILE_SIZE * 0.5)
	var roof := await _build("roof", 0, face, back, Vector3(0, 0, 1))
	if roof != "":
		return roof
	if not ShelterRule.is_sheltered(bed, v.get_runs_at_tile):
		return "three walls and a roof do not shelter the bed (%s)" % str(ShelterRule.checklist(bed, v.get_runs_at_tile))
	var spent: int = had - int(inv.get_item_count(WOOD))
	if not await bot._until(func() -> bool: return root._tutorial_wiring.slice.history.any(func(e: Dictionary) -> bool: return str(e["kind"]) == "shelter_complete"), 5.0):
		var tw: RefCounted = root._tutorial_wiring
		return "the tutorial never saw the shelter (bed %s of %s, step done %s, %d events)" % [str(tw._bed), str(bed), str(tw.slice.is_done("build_shelter")), tw.slice.history.size()]
	await bot._screenshot("tutorial_shelter")
	print("[Playtest] shelter: a bed, three walls and a roof for %d logs on ground uneven by %.2f m" % [spent, float(found["spread"])])
	inv.consume_items({ WOOD: int(inv.get_item_count(WOOD)), HAMMER: int(inv.get_item_count(HAMMER)) })
	return ""
