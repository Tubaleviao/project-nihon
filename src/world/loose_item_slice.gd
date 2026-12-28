extends Node
## Phase 261 — loose stones and branches: small pickable props on the ground, denser inside a newcomer ground and
## sparse elsewhere. Placement is a pure function of (world seed, 4 m tile), like trees, so no world-gen change and
## no `WORLDGEN_VERSION` bump: every peer computes the same items. The host keeps which were taken and regrows
## them after the fabric's delay, so a ground never runs dry for the next newcomer.
##
##   IN  : loose_pick_requested(id, player_id)  — a pick-up intent (the interact key)
##         loose_picked(id, regrow_at)          — host → client state
##         loose_regrown(id)                    — host → client state
##   OUT : loose_pick_requested                 — client → host
##         loose_picked / loose_regrown         — host authoritative
const ClientInput := preload("res://src/networking/client_input.gd")   # Phase 397
const Gathered := preload("res://src/chat/gathered.gd")
const NewcomerGrounds := preload("res://src/world/newcomer_grounds.gd")
const StoneTools := preload("res://src/world/stone_tools.gd")
const SpawnFinder := preload("res://src/world/spawn_finder.gd")
const TerrainSlice := preload("res://src/terrain/terrain_slice.gd")
const LooseTable := preload("res://src/world/loose_table.gd")
const Diag := preload("res://src/core/diag.gd")
const DrawnGround := preload("res://src/terrain/drawn_ground.gd")
const WorldShape := preload("res://src/terrain/world_shape.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")

const TILE := 4.0
## Items closer than this to the local player are drawn.
const DRAW_RADIUS := 48.0
const MAX_TILE := 20000000   # an id naming a tile past the planet is refused
const KINDS := [StoneTools.BRANCH, StoneTools.LOOSE_STONE]
## #646 — loose items gathered by hand as plants: picking one is foraging (Foraging XP, the tier's yield bonus).
const FORAGED_KINDS := [StoneTools.BRANCH]
const WorkSkills := preload("res://src/character/work_skills.gd")
## Phase 279/311 — picking up is the `interact` input action, handled by the player's InteractInput (E by default; bare, Alt+letter is a window).
const InputLabels := preload("res://src/ui/input_labels.gd")
## A remote pick is checked against the peer's last reported position, which trails the body by a report
## interval: this much is allowed over the fabric's pick reach.
const REMOTE_REACH_SLACK := 4.0
## A player picks at most one item per this many seconds (the host refuses faster intents).
const PICK_COOLDOWN := 0.25
## Most taken entries a join snapshot carries (and a client adopts).
const MAX_SYNCED_TAKEN := 4096

var world_seed: int = 0
## When set, its world seed is the one used (the seed can change after wiring: a loaded save, a menu world).
var terrain_slice: Node = null
var is_authoritative: bool = true
var render_visuals: bool = true
## `() -> Vector3`: the local player's position (reach for the local actor, the interact key, the drawn ring).
var local_position: Callable = Callable()
## `(Vector2) -> float`: the ground height.
var height_fn: Callable = Callable()
## The time one continuation may spend reading drawn heights (tests set it to prove the stop).
var draw_budget_us := DRAW_BUDGET_US
## `() -> Vector3`: the scene origin offset (what `DrawnGround` reads the drawn ground against).
var origin_fn: Callable = Callable()
## Phase 305: the drawn height of each item read so far (by id), the surfaces of the redraw in hand, its origin and time budget.
var _draw_y: Dictionary = {}
var _surfaces: Array = []
var _origin := Vector3.ZERO
var _budget_end_us := 0
var _more_to_read := false
## The items a redraw left on the generator's height for lack of budget: [multimesh, index, id, xz, basis, dx, dz]. A
## continuation reads only these and moves their instances, instead of redoing the whole redraw (grouping every
## item and walking every drawn surface again cost ~6 ms a frame on top of the reads while walking).
var _unread: Array = []
## Every instance the last redraw placed, `[multimesh, index, id, xz, basis, dx, dz]`: a surface drawn under a player
## standing still re-reads only these instances' heights (`_reread_ground`) instead of redrawing them all.
var _drawn: Array = []
var _since_continue := 0.0
const DRAW_BUDGET_US := 2000   # the drawn-height reads of one redraw or continuation; the rest go on CONTINUE_SECONDS later
## Perf: tile -> `_tile_entry` (an empty dictionary for a tile with no item), for `_tile_cache_seed` and `_tile_cache_fn`.
var _tile_cache: Dictionary = {}
var _tile_cache_seed := 0
var _tile_cache_fn: Callable = Callable()
const TILE_CACHE_MAX := 16384
var inventory_slice: Node = null
var player_registry: Node = null
## `() -> float`: the clock the regrow deadline uses (wall-clock seconds).
var clock: Callable = Callable()

## id -> regrow_at (unix seconds) of every item picked and not yet regrown.
var _taken: Dictionary = {}
## Phase 318: tile id -> regrowth generation (absent = 0), kept in the save and synced, so a regrown item lies at a new spot.
var _gens: Dictionary = {}
## #836 — eviction order of `_gens`: `_gen_order` holds `[id, seq]` in the order each tile got a generation (read from
## `_gen_head`); `_gen_seq` maps a held id to its seq, so an entry erased or re-added since is skipped. O(1) amortised.
var _gen_order: Array = []
var _gen_head := 0
var _gen_seq: Dictionary = {}
var _gen_next_seq := 0
var tree_slice: Node = null
var _trees_seen := -1
var _since_trees := 0.0
## The tree version is checked this often (s), not every frame.
const TREES_CHECK_S := 0.5
# Density can be 0.003 in a sparse biome, so the search is long; each try is one hash, run once per regrowth on the host.
const MAX_REDRAWS := 4096
const MAX_GENS := 8192
## Highest generation either side keeps (host search, client apply and load all clamp to it).
const MAX_GEN := 1000000
## Regrowths computed per tick: a host that wakes with thousands expired spreads the searches over frames.
const MAX_REGROW_PER_TICK := 16
## actor -> unix seconds of their last accepted pick (the host's rate limit).
var _last_pick: Dictionary = {}
var _root: Node3D = null
var _mmis: Dictionary = {}
var _drawn_from := Vector2(INF, INF)
## A ground surface was drawn since the last redraw (Phase 305): the items are redrawn on it, throttled.
var _ground_stale := false
var _since_redraw := 0.0
const REDRAW_MIN_SECONDS := 1.0
## A redraw that ran out of its time budget goes on after this long.
## #836: the version of the placement rule (the "loose3" hash keys). A save records it beside `looseTaken`; tile ids
## are the same in every version, so a save from an older one keeps its taken tiles taken until their regrow time.
const PLACEMENT_VERSION := 3
const CONTINUE_SECONDS := 0.0   # next frame (#789): a continuation re-reads only the missing items, within DRAW_BUDGET_US

func _ready() -> void:
	GameBus.loose_pick_requested.connect(_on_pick_requested)
	GameBus.loose_picked.connect(_on_picked)
	GameBus.loose_regrown.connect(_on_regrown)
	GameBus.loose_gen_synced.connect(apply_gen)
	GameBus.loose_pick_intent.connect(_on_pick_intent)

## Wire the slice to the running game (`root` is the GameRoot): the world, the pack, the registry, the network.
func attach(root: Node) -> void:
	terrain_slice = root._terrain
	tree_slice = root._tree
	height_fn = root._terrain.get_height_at   # logical: existence, reach and grounds never depend on what is drawn
	origin_fn = func() -> Vector3: return root._voxel._origin.value
	_connect_ground()   # redraw on the new mesh
	inventory_slice = root._inventory
	player_registry = root._registry
	networking = root._networking
	local_position = func() -> Vector3: return root._player.get_position()
	local_exact = func() -> Dictionary: return root._player.get_world_pos()
	scene_position = func() -> Vector3: return root._player.get_scene_position()
	render_visuals = not root._is_server

## Phase 305: a surface was drawn, so the items near it are drawn again on the new mesh.
## Chunks stream in a few per frame, and one redraw reads the drawn surface under every item, so a redraw per
## signal cost ~100 ms a frame while walking: the signal only marks the items stale, and `_process` redraws them
## at most every REDRAW_MIN_SECONDS.
## A surface clear of the drawn items' circle changes none of them: it leaves them as they are (chunks keep streaming
## round a player standing still, and a full redraw a second for each far one put the craft step over budget).
func _on_ground_drawn(surface: Node) -> void:
	if not (surface is Node3D) or not origin_fn.is_valid():
		_ground_stale = true
		_draw_y.clear()
		return
	var rect := DrawnGround.logical_rect(surface as Node3D, origin_fn.call())   # empty while the surface is still being indexed
	if not rect.has_area():
		return   # still indexing: its own signal follows once it is
	# The kept heights under it go whatever the reach: `_draw_y` also holds items left behind (`redraw` clears it
	# only past 4× the drawn count), and a height kept from the old mesh would stand when the player walks back.
	for id in _draw_y.keys():
		if rect.has_point((_draw_y[id] as Dictionary)["xz"]):
			_draw_y.erase(id)
	var reach := DRAW_RADIUS + 8.0
	if is_finite(_drawn_from.x) and not rect.intersects(Rect2(_drawn_from - Vector2(reach, reach), Vector2(reach, reach) * 2.0)):
		return
	_ground_stale = true

func _connect_ground() -> void:
	if not GameBus.ground_drawn.is_connected(_on_ground_drawn):
		GameBus.ground_drawn.connect(_on_ground_drawn)

## #786: connected where `_exit_tree` disconnects, so a slice removed and added again still redraws on a new mesh.
func _enter_tree() -> void:
	if origin_fn.is_valid():
		_connect_ground()
		_ground_stale = true   # the surfaces may have changed while it was out of the tree

func _exit_tree() -> void:
	if GameBus.ground_drawn.is_connected(_on_ground_drawn):
		GameBus.ground_drawn.disconnect(_on_ground_drawn)

## The networking slice: a client forwards its pick-up intent through it, the host broadcasts what it resolved.
var networking: Node = null
## `() -> Dictionary`: the local player's exact world position `{ chunk, local }` (drawing far from the origin).
var local_exact: Callable = Callable()
## `() -> Vector3`: the local player's body in scene space (the drawn items are placed relative to it).
var scene_position: Callable = Callable()

func _process(delta: float) -> void:
	if is_authoritative:
		tick()
	_since_trees += delta
	if _since_trees >= TREES_CHECK_S and render_visuals and tree_slice != null and "changes" in tree_slice:
		_since_trees = 0.0
		var v := int(tree_slice.changes.version)
		if v != _trees_seen:
			# Phase 318: trees streamed in or out, so which branch spots lie beside one changed (#836: a version
			# counter, so a tree in and a tree out in one frame still shows; only the tiles near those chunks go).
			_trees_seen = v
			var changed: Variant = tree_slice.changes.take()
			if changed == null:
				_tile_cache.clear()
			else:
				_drop_tiles_near(changed)
			_ground_stale = true
	if render_visuals and local_position.is_valid():
		_since_redraw += delta
		_since_continue += delta
		var p: Vector3 = local_position.call()
		if Vector2(p.x, p.z).distance_to(_drawn_from) > 8.0:
			redraw()
		elif _ground_stale and _since_redraw >= REDRAW_MIN_SECONDS:
			_reread_ground()
		elif _more_to_read and _since_continue >= CONTINUE_SECONDS:
			_continue_reads()

# ---------------------------------------------------------------------------
# Placement (pure)
# ---------------------------------------------------------------------------

static func tile_id(tx: int, tz: int) -> String:
	return "%d:%d" % [tx, tz]

## The tile an id names, or null for a malformed or out-of-range id.
static func parse_id(id: String) -> Variant:
	var parts := id.split(":")
	if parts.size() != 2 or not parts[0].is_valid_int() or not parts[1].is_valid_int():
		return null
	var tx := int(parts[0])
	var tz := int(parts[1])
	if absi(tx) > MAX_TILE or absi(tz) > MAX_TILE:
		return null
	return Vector2i(tx, tz)

## The jitter (metres past the tile's south-west corner) of the item on tile (tx, tz) at generation `gen`. Pure, and the
## same offset `placed_item` draws at, so a biome looked up at corner + jitter is the biome the item stands in.
static func jitter_of(seed_v: int, tx: int, tz: int, gen: int) -> Vector2:
	var j := hash([seed_v, tx, tz, "loose3_xz", gen])
	return Vector2(0.5 + float(posmod(j & 0xFFFF, 300)) / 100.0, 0.5 + float(posmod((j >> 16) & 0xFFFF, 300)) / 100.0)

## Phase 318 — the item on tile (tx, tz) at regrowth generation `gen`, drawn from the biome's loose-item table. A branch
## lies only where `tree_near.call(xz)` says a tree stands within the table's radius. Generation 0 is the world's first
## item; each regrowth draws a fresh hash (position and kind), so no spot repeats. Pure given its arguments.
static func placed_item(seed_v: int, tx: int, tz: int, gen: int, biome: String, tree_near: Callable) -> Dictionary:
	var cx := (float(tx) + 0.5) * TILE
	var cz := (float(tz) + 0.5) * TILE
	var r := NewcomerGrounds.rule()
	var grounds := float(r["looseDensityInside"]) if NewcomerGrounds.inside(seed_v, cx, cz) else float(r["looseDensityOutside"])
	var row := LooseTable.row(biome)
	var density := grounds * float(row["density"])
	if density <= 0.0:
		return {}
	var h := hash([seed_v, tx, tz, "loose3", gen])
	if float(posmod(h, 10000)) / 10000.0 >= density:
		return {}
	var jit := jitter_of(seed_v, tx, tz, gen)
	var jx := jit.x
	var jz := jit.y
	var xz := Vector2(float(tx) * TILE + jx, float(tz) * TILE + jz)
	var w_stone := maxf(0.0, float(row["stone"]))
	var w_branch := maxf(0.0, float(row["branch"]))
	var total := w_stone + w_branch
	if total <= 0.0:
		return {}
	# The kind is rolled against the full table, so it never depends on which trees are streamed in; a branch with no
	# tree beside it is then no item (the tile is empty until a tree is in reach), never a stone in its place.
	var roll := float(posmod(hash([seed_v, tx, tz, "loose3_kind", gen]), 10000)) / 10000.0 * total
	var kind: String = StoneTools.LOOSE_STONE if roll < w_stone else StoneTools.BRANCH
	if kind == StoneTools.BRANCH and not (tree_near.is_valid() and bool(tree_near.call(xz))):
		return {}
	return { "id": tile_id(tx, tz), "kind": kind, "xz": xz, "tile": Vector2i(tx, tz), "jitter": Vector2(jx, jz), "gen": gen }

## Whether a branch can lie at `xz` (#836): the chunk there grows trees, by the tree slice's own roll
## (`tree_count_for`, pure in the world seed, the chunk and the biome), so the host and a client agree whatever trees each
## has streamed in, felled or cleared. True with no tree slice wired (a rig with no trees at all).
func _tree_near(xz: Vector2) -> bool:
	if tree_slice == null or not tree_slice.has_method("tree_count_for"):
		return true
	var chunk := Vector2i(floori(xz.x / TerrainSlice.CHUNK_METERS), floori(xz.y / TerrainSlice.CHUNK_METERS))
	return int(tree_slice.tree_count_for(chunk, _biome_at(xz))) > 0

func _biome_at(xz: Vector2) -> String:
	if terrain_slice != null and terrain_slice.has_method("get_biome_at"):
		return str(terrain_slice.get_biome_at(xz))
	return ""

## The item now on a tile for this world: its current generation, its biome and the trees around it.
func _item_now(seed_v: int, tx: int, tz: int) -> Dictionary:
	var gen := int(_gens.get(tile_id(tx, tz), 0))
	return placed_item(seed_v, tx, tz, gen, _biome_of(seed_v, tx, tz, gen), _tree_near)

## The biome at the item's jittered position on tile (tx, tz) at generation `gen` (the place it is drawn and picked).
func _biome_of(seed_v: int, tx: int, tz: int, gen: int) -> String:
	return _biome_at(Vector2(float(tx) * TILE, float(tz) * TILE) + jitter_of(seed_v, tx, tz, gen))

## Host: the generation a regrowing tile moves to: the next one that holds an item (at most MAX_REDRAWS tries).
func _next_gen(id: String) -> int:
	var t: Variant = parse_id(id)
	var g := int(_gens.get(id, 0))
	if t == null:
		return g
	var seed_v := _seed()
	for i in MAX_REDRAWS:
		if g >= MAX_GEN:
			break
		g += 1
		# #836: branch existence is deterministic (`_tree_near`), so the next generation is judged as the tile will be.
		var biome := _biome_of(seed_v, (t as Vector2i).x, (t as Vector2i).y, g)
		if not placed_item(seed_v, (t as Vector2i).x, (t as Vector2i).y, g, biome, _tree_near).is_empty():
			break
	return g

## The world seed in force; the grounds' centres for it are found once (cached) before any placement is asked.
func _seed() -> int:
	var sd := world_seed
	if terrain_slice != null and terrain_slice.has_method("get_world_seed"):
		sd = int(terrain_slice.get_world_seed())
	if height_fn.is_valid():
		SpawnFinder.prime_grounds(sd, height_fn)
	return sd

## Whether the item stands on dry land (a pure function of the terrain).
func _dry(xz: Vector2) -> bool:
	return not height_fn.is_valid() or float(height_fn.call(xz)) >= WorldShape.sea_level() + 0.5

## The item named by `id` when it exists in this world (taken or not), else an empty dictionary.
func record_of(id: String) -> Dictionary:
	var t: Variant = parse_id(id)
	if t == null:
		return {}
	var it := _item_now(_seed(), (t as Vector2i).x, (t as Vector2i).y)
	if it.is_empty() or not _dry(it["xz"]):
		return {}
	return it

func is_taken(id: String) -> bool:
	return _taken.has(id)

## Every untaken item within `radius` of `centre` (world XZ).
func items_near(centre: Vector2, radius: float) -> Array:
	return _entries_near(centre, radius).map(func(e: Dictionary) -> Dictionary: return e["it"])

## `items_near` as tile-cache entries `{ it, h, dry, look }` (see `_tile_entry`).
func _entries_near(centre: Vector2, radius: float) -> Array:
	var out: Array = []
	var seed_v := _seed()
	_check_tile_cache(seed_v)
	var t0 := Vector2i(floori((centre.x - radius) / TILE), floori((centre.y - radius) / TILE))
	var t1 := Vector2i(floori((centre.x + radius) / TILE), floori((centre.y + radius) / TILE))
	for tx in range(t0.x, t1.x + 1):
		for tz in range(t0.y, t1.y + 1):
			var e := _tile_entry(seed_v, tx, tz)
			if e.is_empty() or not bool(e["dry"]):
				continue
			var it: Dictionary = e["it"]
			if _taken.has(it["id"]) or (it["xz"] as Vector2).distance_to(centre) > radius:
				continue
			out.append(e)
	return out

## Perf: a tile's generated item `it` with its logical ground height `h`, whether it is `dry`, and its drawn `look`
## (filled by the first redraw), cached; an empty dictionary for a tile with no item. The item and the height are pure
## functions of the seed and the generator (a recorded chunk never changes), and a redraw asks ~600 tiles of which a
## step of 8 m changes about one row, so recomputing every hash and height each time cost ~12 ms a redraw.
func _tile_entry(seed_v: int, tx: int, tz: int) -> Dictionary:
	var key := Vector2i(tx, tz)
	var hit: Variant = _tile_cache.get(key, null)
	if hit != null:
		return hit
	var it := _item_now(seed_v, tx, tz)
	var e: Dictionary = {}
	if not it.is_empty():
		var h := float(height_fn.call(it["xz"])) if height_fn.is_valid() else NAN
		e = { "it": it, "h": h, "dry": is_nan(h) or h >= WorldShape.sea_level() + 0.5, "look": {} }
	if _tile_cache.size() >= TILE_CACHE_MAX:
		_tile_cache.clear()
	_tile_cache[key] = e
	return e

## #836 — drop the cached tiles a changed tree chunk can reach: a branch lies within the branch radius of a tree, so a
## tile whose centre is within the chunk expanded by that radius (and one tile, for the jitter) may have changed.
func _drop_tiles_near(chunks: Array) -> void:
	var reach := LooseTable.branch_radius() + TILE
	for c in chunks:
		var cc: Vector2i = c
		var x0 := floori((float(cc.x) * TerrainSlice.CHUNK_METERS - reach) / TILE)
		var x1 := floori((float(cc.x + 1) * TerrainSlice.CHUNK_METERS + reach) / TILE)
		var z0 := floori((float(cc.y) * TerrainSlice.CHUNK_METERS - reach) / TILE)
		var z1 := floori((float(cc.y + 1) * TerrainSlice.CHUNK_METERS + reach) / TILE)
		for tx in range(x0, x1 + 1):
			for tz in range(z0, z1 + 1):
				_tile_cache.erase(Vector2i(tx, tz))

## Drop the tile cache when the seed or the height function it was filled with changed.
func _check_tile_cache(seed_v: int) -> void:
	if seed_v != _tile_cache_seed or height_fn != _tile_cache_fn:
		_tile_cache.clear()
		_tile_cache_seed = seed_v
		_tile_cache_fn = height_fn

## The nearest untaken item within the pick reach of `centre`, or an empty dictionary.
func nearest_pickable(centre: Vector2) -> Dictionary:
	var reach := float(NewcomerGrounds.rule()["pickReachMetres"])
	var best: Dictionary = {}
	var best_d := INF
	for it in items_near(centre, reach):
		var d := (it["xz"] as Vector2).distance_to(centre)
		if d < best_d:
			best = it
			best_d = d
	return best

# ---------------------------------------------------------------------------
# Host authority
# ---------------------------------------------------------------------------

func _now() -> float:
	return float(clock.call()) if clock.is_valid() else Time.get_unix_time_from_system()

func inventory_for(player_id: String) -> Node:
	if player_id != "" and player_registry != null and player_registry.has_method("get_inventory"):
		var inv: Node = player_registry.get_inventory(player_id)
		if inv != null:
			return inv
	return inventory_slice

## Host: `player_id` (`""` = this machine's own player) picks item `id` up. The reach of a remote player is checked
## by the networking arm against `record_of(id)["xz"]`; the local player's is checked here.
func pick(id: String, player_id: String = "") -> Dictionary:
	if not is_authoritative:
		return { "success": false, "reason": "not_authoritative" }
	var it := record_of(id)
	if it.is_empty():
		return { "success": false, "reason": "no_item" }
	if _taken.has(id):
		return { "success": false, "reason": "taken" }
	if _now() - float(_last_pick.get(player_id, -INF)) < PICK_COOLDOWN:
		return { "success": false, "reason": "rate_limited" }
	if player_id == "" and local_position.is_valid():
		var p: Vector3 = local_position.call()
		if Vector2(p.x, p.z).distance_to(it["xz"]) > float(NewcomerGrounds.rule()["pickReachMetres"]) + 1.0:
			return { "success": false, "reason": "out_of_reach" }
	var inv := inventory_for(player_id)
	var kind := str(it["kind"])
	var foraged := is_foraged(kind)
	var regrow_at := _now() + float(NewcomerGrounds.rule()["looseRegrowSeconds"])
	# #646: a plant gathered by hand gives the Foraging tier's yield (rolled from the host's own seeded hash).
	var units := WorkSkills.forage_units(player_registry, player_id, 1, forage_roll(id, regrow_at)) if foraged else 1
	if inv == null or not inv.has_method("add_item"):
		return { "success": false, "reason": "no_inventory" }
	var grown := units
	if not inv.add_item(kind, units):
		# A bonus unit that does not fit must not cost the pick: take the base unit when only it fits.
		if units <= 1 or not inv.add_item(kind, 1):
			return { "success": false, "reason": "no_inventory" }
		units = 1
	_taken[id] = regrow_at
	_last_pick[player_id] = _now()
	if foraged:
		WorkSkills.grant(player_registry, player_id, WorkSkills.gather_row("plant"))   # #646 — foraging grows Foraging
	# Phase 338: wild plants shed seeds; one that does not fit is told as lost, like a bonus unit.
	var got := { kind: units }
	var lost := { kind: grown - units }
	var seeds := LooseTable.seeds_of(_biome_at(it["xz"]), id, regrow_at)
	for seed_item: String in seeds:
		(got if inv.add_item(seed_item, int(seeds[seed_item])) else lost)[seed_item] = int(seeds[seed_item])
	_push_inventory(player_id, inv)
	Gathered.tell(player_id, "pickup", got, lost)   # Phase 372: a bonus unit that did not fit is said
	GameBus.loose_picked.emit(id, regrow_at)
	_broadcast_state({ "type": "loose_picked", "id": id, "regrow_at": regrow_at })
	if render_visuals:
		redraw()
	return { "success": true, "reason": "", "item": it["kind"], "units": units }

## #646 — true for a loose item gathered by hand as a plant (a pick is a forage).
static func is_foraged(kind: String) -> bool:
	return FORAGED_KINDS.has(kind)

## #646 — the yield roll of one forage, in [0, 1): a pure function of the item and the pick's regrow time, so the
## host decides it and nothing a client sends moves it.
static func forage_roll(id: String, regrow_at: float) -> float:
	return float(posmod(hash([id, regrow_at, "forage"]), 10000)) / 10000.0

func _push_inventory(player_id: String, inv: Node) -> void:
	if player_id == "":
		return
	if player_registry != null and "local_player_id" in player_registry and player_id == str(player_registry.local_player_id):
		return
	if inv.has_method("get_contents"):
		GameBus.inventory_synced.emit(player_id, inv.get_contents(), inv.get_durability_data())

## Host: regrow every item whose deadline has passed.
func tick() -> void:
	if _taken.is_empty():
		return
	var now := _now()
	var done := 0
	for id in _taken.keys():
		if now >= float(_taken[id]):
			if done >= MAX_REGROW_PER_TICK:
				break
			done += 1
			_taken.erase(id)
			var g := _next_gen(id)
			var forgotten := _set_gen(id, g)
			if forgotten != "":
				# The oldest tile went back to generation 0: tell the clients so they draw it where the host does.
				_broadcast_state({ "type": "loose_gen", "id": forgotten, "gen": 0 })
			GameBus.loose_regrown.emit(id)
			_broadcast_state({ "type": "loose_regrown", "id": id, "gen": g })
			if render_visuals:
				redraw()

# ---------------------------------------------------------------------------
# Bus handlers
# ---------------------------------------------------------------------------

func _on_pick_requested(id: String, player_id: String) -> void:
	if is_authoritative:
		var res := pick(id, player_id)
		if not bool(res["success"]):
			ClientInput.warn("loose_pick", "[Loose] pick of %s by '%s' refused: %s" % [ClientInput.clip(id), player_id, str(res["reason"])])
			_tell(player_id, "hud.loose.refused." + str(res["reason"]))
	elif networking != null and networking._role == networking.Role.CLIENT:
		# The actor is dropped on purpose: the host binds it to the connection (a client naming one is only a claim).
		networking._broadcast({ "type": "loose_pick_intent", "id": id })

## Host: a client's intent from `peer`. An item the host does not have, or one out of the peer's reach, is dropped.
func _on_pick_intent(peer: int, id: String) -> void:
	if not is_authoritative or networking == null:
		return
	var actor: String = networking._actor_id(peer)
	if actor == "":
		networking._refuse_unhandshaked(peer, "loose_pick_intent")
		return
	var it := record_of(id)
	if it.is_empty():
		_tell(actor, "hud.loose.refused.no_item")
		return
	var xz: Vector2 = it["xz"]
	var y := float(height_fn.call(xz)) if height_fn.is_valid() else 0.0
	# The fabric's pick reach (plus the report lag), the same rule the local player has: never the 60 m edit reach.
	var reach := float(NewcomerGrounds.rule()["pickReachMetres"]) + REMOTE_REACH_SLACK
	if networking._within_reach(peer, Vector3(xz.x, y, xz.y), reach):
		GameBus.loose_pick_requested.emit(id, actor)
	else:
		ClientInput.warn("loose_reach", "[Loose] pick intent for %s from peer %d is out of reach — dropped" % [ClientInput.clip(id), peer])
		_tell(actor, "hud.loose.refused.out_of_reach")

## A keyed line for `player_id` alone ("" = this machine's player, named by its id: an empty target is a
## line the hosting networking slice broadcasts to every client).
func _tell(player_id: String, key: String) -> void:
	var target := player_id
	if target == "" and player_registry != null and "local_player_id" in player_registry:
		target = str(player_registry.local_player_id)
	GameBus.system_message.emit(key, [], target)

func _broadcast_state(msg: Dictionary) -> void:
	if is_authoritative and networking != null and networking._role == networking.Role.HOST:
		networking._broadcast(msg)

func _on_picked(id: String, regrow_at: float) -> void:
	if is_authoritative:
		return
	if parse_id(id) == null or not is_finite(regrow_at):
		return
	_taken[id] = regrow_at
	if render_visuals:
		redraw()

## Returns the id of a tile whose generation was forgotten to make room ("" when none).
func _set_gen(id: String, g: int) -> String:
	var forgotten := ""
	if g <= 0:
		_gens.erase(id)
		_gen_seq.erase(id)
	else:
		if not _gens.has(id):
			# Full: forget the oldest tile (its item returns to generation 0) rather than refuse the newest.
			if _gens.size() >= MAX_GENS:
				forgotten = _evict_oldest_gen()
			_enqueue_gen(id)
		_gens[id] = g
	_tile_cache.erase(parse_id(id))
	return forgotten

func _enqueue_gen(id: String) -> void:
	if _gen_order.size() >= 2 * MAX_GENS:
		# Drop the dead entries (erased or re-added ids) so the queue stays bounded.
		var live: Array = []
		for i in range(_gen_head, _gen_order.size()):
			var e: Array = _gen_order[i]
			if _gen_seq.get(e[0], -1) == e[1]:
				live.append(e)
		_gen_order = live
		_gen_head = 0
	_gen_next_seq += 1
	_gen_seq[id] = _gen_next_seq
	_gen_order.append([id, _gen_next_seq])

## The oldest held tile's id, now forgotten (its generation dropped), or "" when the queue holds none.
func _evict_oldest_gen() -> String:
	while _gen_head < _gen_order.size():
		var entry: Array = _gen_order[_gen_head]
		_gen_head += 1
		var id: String = entry[0]
		if _gen_seq.get(id, -1) != entry[1]:
			continue   # erased or re-added since: not the oldest any more
		_gen_seq.erase(id)
		_gens.erase(id)
		_tile_cache.erase(parse_id(id))
		return id
	# #844: the queue ran dry while the table is still full (its entries were dropped as dead, or the table was filled
	# around the queue): evict any stored key so the table never grows past MAX_GENS.
	_gen_order = []
	_gen_head = 0
	for key in _gens:
		var id: String = key
		_gen_seq.erase(id)
		_gens.erase(id)
		_tile_cache.erase(parse_id(id))
		return id
	return ""

## Client: the host's regrowth generation of a tile (from a `loose_regrown` message), before the regrown signal.
func apply_gen(id: String, g: Variant) -> void:
	if is_authoritative or parse_id(id) == null or not (g is int or g is float):
		return
	_set_gen(id, clampi(int(g), 0, MAX_GEN))
	# #836: the tile's item may have changed (an evicted tile comes back at generation 0). Marking the drawn position
	# unknown makes the next frame's check redraw the items, not just re-read their heights.
	if render_visuals:
		_drawn_from = Vector2(INF, INF)

func _on_regrown(id: String) -> void:
	if is_authoritative:
		return
	_taken.erase(id)
	if render_visuals:
		redraw()

# ---------------------------------------------------------------------------
# Join sync
# ---------------------------------------------------------------------------

## Host: the taken items for a join snapshot (id -> regrow_at), at most MAX_SYNCED_TAKEN of them.
func taken_data() -> Dictionary:
	var out := {}
	for id in _taken:
		if out.size() >= MAX_SYNCED_TAKEN:
			break
		out[id] = _taken[id]
	return out

## Host: the generation per tile, for a join snapshot and the save (at most MAX_GENS).
func gens_data() -> Dictionary:
	return _gens.duplicate()

## Adopt a saved or synced generation table (malformed entries are dropped); on a client only before the taken list.
func load_gens(data: Variant) -> void:
	_gens.clear()
	_gen_order = []
	_gen_head = 0
	_gen_seq.clear()
	_tile_cache.clear()
	if not (data is Dictionary):
		return
	for id in data:
		if _gens.size() >= MAX_GENS:
			break
		var g: Variant = data[id]
		if id is String and parse_id(id) != null and (g is int or g is float) and int(g) > 0:
			if not _gens.has(id):
				_enqueue_gen(id)
			_gens[id] = clampi(int(g), 1, MAX_GEN)

## Client: adopt the host's taken items from a join snapshot (malformed entries are dropped).
func apply_taken(data: Variant) -> void:
	if is_authoritative or not (data is Dictionary):
		return
	_adopt_taken(data, -INF)

## Host: the taken items of a saved world record (follow-up #634), so a restart does not regrow every picked
## item at once. Entries whose regrow time has passed are dropped; the rest keep their deadline.
func load_taken(data: Variant) -> void:
	if not is_authoritative or not (data is Dictionary):
		return
	_adopt_taken(data, _now())

func _adopt_taken(data: Dictionary, after: float) -> void:
	_taken.clear()
	for id in data:
		if _taken.size() >= MAX_SYNCED_TAKEN:
			break
		var at: Variant = data[id]
		if id is String and parse_id(id) != null and (at is float or at is int) and is_finite(float(at)) and float(at) > after:
			_taken[id] = float(at)
	if render_visuals:
		redraw()

# ---------------------------------------------------------------------------
# Visuals (one MultiMesh, rebuilt around the local player)
# ---------------------------------------------------------------------------

## The items are placed relative to the body: the instance is at the body's scene X/Z and each item at its exact
## world offset from the body (tile and jitter in 64-bit floats), so they land right however far from the origin
## the player is and whatever rebase shifted the scene (`shift_scene` moves the instance with the world).
func redraw() -> void:
	if not render_visuals or not local_position.is_valid() or not is_inside_tree():
		return
	var p: Vector3 = local_position.call()
	_drawn_from = Vector2(p.x, p.z)
	_ground_stale = false
	_since_redraw = 0.0
	_since_continue = 0.0
	_unread = []
	_drawn = []
	var entries := _entries_near(_drawn_from, DRAW_RADIUS)
	if _draw_y.size() > 4 * maxi(entries.size(), 64):
		_draw_y.clear()   # items left behind
	_surfaces = []
	if origin_fn.is_valid() and height_fn.is_valid():
		_origin = origin_fn.call()
		_surfaces = DrawnGround.surfaces_near(get_tree(), _origin, _drawn_from, DRAW_RADIUS + 8.0)
	_more_to_read = false
	# The body's exact world X/Z as 64-bit floats (a Vector3 is 32-bit: metres apart at 20,000 km).
	var ax := float(p.x)
	var az := float(p.z)
	if local_exact.is_valid():
		var wp: Dictionary = local_exact.call()
		ax = float((wp["chunk"] as Vector2i).x) * WorldPos.CHUNK_METERS + float((wp["local"] as Vector3).x)
		az = float((wp["chunk"] as Vector2i).y) * WorldPos.CHUNK_METERS + float((wp["local"] as Vector3).z)
	var anchor: Vector3 = scene_position.call() if scene_position.is_valid() else p
	if _root == null:
		_root = Node3D.new()
		_root.top_level = true
		add_child(_root)
	_root.global_position = Vector3(anchor.x, 0.0, anchor.z)
	# Group the items by (kind, variant): one MultiMesh per group, its mesh from the kind's model.
	var groups: Dictionary = {}
	var variants: Dictionary = {}   # kind -> variant_keys(kind), asked once per redraw
	for e in entries:
		var it: Dictionary = e["it"]
		var kind0 := str(it["kind"])
		if not variants.has(kind0):
			variants[kind0] = variant_keys(kind0)
		var n_variants := (variants[kind0] as Array).size()
		var look: Dictionary = e["look"]
		if look.is_empty() or int(look["count"]) != n_variants:
			look = look_at_tile(it["tile"], kind0, n_variants)
			look["count"] = n_variants
			e["look"] = look   # kept in the tile cache
		var gk := "%s#%d" % [it["kind"], look["variant"]]
		if not groups.has(gk):
			groups[gk] = []
		groups[gk].append([it, look, float(e["h"])])
	for gk in _mmis.keys():
		if not groups.has(gk):
			(_mmis[gk] as MultiMeshInstance3D).multimesh.instance_count = 0
	_budget_end_us = Time.get_ticks_usec() + DRAW_BUDGET_US
	for gk in groups.keys():
		var list: Array = groups[gk]
		var kind: String = list[0][0]["kind"]
		var mmi: MultiMeshInstance3D = _mmis.get(gk, null)
		if mmi == null:
			mmi = MultiMeshInstance3D.new()
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_colors = true
			var model := loose_mesh((variants[kind] as Array)[int(list[0][1]["variant"])], kind)
			mm.mesh = model if model != null else fallback_box()
			mmi.set_meta("fallback", model == null)
			mmi.multimesh = mm
			_root.add_child(mmi)
			_mmis[gk] = mmi
		var mm2: MultiMesh = mmi.multimesh
		mm2.instance_count = list.size()
		for i in list.size():
			var it: Dictionary = list[i][0]
			var look: Dictionary = list[i][1]
			var xz: Vector2 = it["xz"]
			var t: Vector2i = it["tile"]
			var jit: Vector2 = it["jitter"]
			var dx := float(t.x) * TILE + float(jit.x) - ax
			var dz := float(t.y) * TILE + float(jit.y) - az
			var id := str(it["id"])
			var basis := Basis(Vector3.UP, float(look["yaw"])).scaled(Vector3.ONE * float(look["scale"]))
			var bb: AABB = mm2.mesh.get_aabb()
			var foot := foot_of(basis, bb)
			var centre := foot_centre_of(basis, bb)
			var lift := seat_lift(basis, bb)
			var y := _item_y(id, xz, p.y, float(list[i][2]), foot, centre)
			mm2.set_instance_transform(i, Transform3D(basis, Vector3(dx, y + lift, dz)))
			var rec := [mm2, i, id, xz, basis, dx, dz, foot, lift, centre]   # REC_SIZE fields, see `_continue_reads`
			_drawn.append(rec)
			if not _draw_y.has(id) and not _surfaces.is_empty():
				_unread.append(rec)
			mm2.set_instance_color(i, _fallback_color(kind) if mmi.get_meta("fallback", false) else Color.WHITE)

## Perf: a surface was drawn under the items while the player stood still. The items, their looks and their places
## are unchanged, only the heights the new mesh dropped from `_draw_y` are stale: re-read those, within the time
## budget, instead of a full redraw (~600 tiles regrouped and every transform rewritten each second the chunks
## round the player kept streaming put the craft and fight steps over their frame budget).
func _reread_ground() -> void:
	if _drawn.is_empty() or not origin_fn.is_valid() or not height_fn.is_valid():
		redraw()
		return
	_ground_stale = false
	_since_redraw = 0.0
	_origin = origin_fn.call()
	_surfaces = DrawnGround.surfaces_near(get_tree(), _origin, _drawn_from, DRAW_RADIUS + 8.0)
	if _surfaces.is_empty():
		_unread = []
		_more_to_read = false
		return
	_unread = _drawn.filter(func(e: Array) -> bool: return not _draw_y.has(str(e[2])))
	_continue_reads()

## A drawn record, as `redraw` appends it to `_drawn` (and `_unread`): `[multimesh, instance, id, xz, basis, dx, dz,
## foot, lift, centre]`. #914: every record carries all ten; there is no shorter legacy form to fall back on.
const REC_SIZE := 10

## Read the drawn height of the items the last redraw left unread, within the time budget, and move their instances.
func _continue_reads() -> void:
	_since_continue = 0.0
	_more_to_read = false
	if not height_fn.is_valid():
		_unread = []   # #801: nothing to read the drawn ground against
		return
	_budget_end_us = Time.get_ticks_usec() + draw_budget_us
	var left: Array = []
	for e in _unread:
		if Time.get_ticks_usec() > _budget_end_us:
			left.append(e)   # over budget: not even the generator's height is asked, the instance stands where it is
			continue
		var mm: MultiMesh = e[0]
		var id: String = e[2]
		var y := _item_y(id, e[3], 0.0, NAN, e[7], e[9])
		if not _draw_y.has(id):
			left.append(e)
			continue
		if int(e[1]) < mm.instance_count:
			mm.set_instance_transform(int(e[1]), Transform3D(e[4], Vector3(float(e[5]), y + float(e[8]), float(e[6]))))
	_unread = left
	_more_to_read = not _unread.is_empty()

## The y an item is drawn at (Phase 305): the drawn ground when a mesh is there, else the generator. Reading the
## drawn surface costs ~0.6 ms an item, so the heights are kept per item until a surface is drawn, and a redraw
## reads at most DRAW_BUDGET_US of them: the rest stand on the generator's height until the next redraw.
## `foot` is half the footprint's long axis and `centre` the footprint's middle off the item's origin (both scene xz,
## from `foot_of` / `foot_centre_of`); the footprint is sampled at `xz + centre` and its two ends.
## #914: the ends are read from the drawn mesh only where the drawn centre differs from the generator's by more than
## CENTRE_MATCH (a dig, a placed block, a mesh not yet in step): elsewhere the drawn ground follows the generator,
## so the ends are asked of the generator, which costs nothing like a mesh read. One drawn read per item then, not three.
func _item_y(id: String, xz: Vector2, fallback: float, known_logical: float = NAN, foot: Vector2 = Vector2.ZERO,
		centre: Vector2 = Vector2.ZERO) -> float:
	if not height_fn.is_valid():
		return fallback
	if _draw_y.has(id):
		return float((_draw_y[id] as Dictionary)["y"])
	var logical := known_logical if not is_nan(known_logical) else float(height_fn.call(xz))
	if _surfaces.is_empty() or Time.get_ticks_usec() > _budget_end_us:
		if not _surfaces.is_empty():
			_more_to_read = true
		return logical
	var mid := xz + centre
	var mid_logical := logical if centre == Vector2.ZERO else float(height_fn.call(mid))
	var h := DrawnGround.height_in(_surfaces, _origin, mid)
	_last_end_reads = 0
	if not is_nan(h) and foot != Vector2.ZERO:   # Phase 354: the lowest sample under the footprint, so a slope is touched at both ends
		var drawn_ends := absf(h - mid_logical) > CENTRE_MATCH
		for sgn: float in [-1.0, 1.0]:
			var at := mid + foot * sgn
			var h2: float
			if drawn_ends:
				h2 = DrawnGround.height_in(_surfaces, _origin, at)
				_last_end_reads += 1
			else:
				h2 = float(height_fn.call(at)) + (h - mid_logical)   # the generator's slope, on the drawn centre's level
			if not is_nan(h2):
				h = minf(h, h2)
	var y := h if not is_nan(h) and absf(h - logical) <= 16.0 else logical   # a mesh far off the ground (an overhang) is not it
	_draw_y[id] = { "xz": xz, "y": y }
	return y

## #914 — metres: a drawn centre this close to the generator's height has its footprint's ends read from the generator.
const CENTRE_MATCH := 0.05
## How many footprint ends the last `_item_y` read from the drawn mesh (0 or 2; the suite checks the saving).
var _last_end_reads := 0

## Phase 354: seat depth, m: an instance's lowest point sits this far under the lowest drawn ground under it.
const SEAT_SINK := 0.03

## Half of the mesh's long horizontal axis, in scene xz, after the instance's basis (the footprint's two ends).
static func foot_of(basis: Basis, bb: AABB) -> Vector2:
	var axis := Vector3.RIGHT if bb.size.x >= bb.size.z else Vector3.BACK
	var half: Vector3 = basis * (axis * maxf(bb.size.x, bb.size.z) * 0.5)
	return Vector2(half.x, half.z)

## #914 — the middle of the mesh's footprint off the instance's origin, in scene xz, after its basis: zero for a mesh
## centred on its origin, the AABB centre's offset for an off-centre model, so the footprint's ends fall under the mesh.
static func foot_centre_of(basis: Basis, bb: AABB) -> Vector2:
	var c: Vector3 = basis * (bb.position + bb.size * 0.5)
	return Vector2(c.x, c.z)

## Height added to the seated ground y so the mesh's bottom ends SEAT_SINK under it.
static func seat_lift(basis: Basis, bb: AABB) -> float:
	return -bb.position.y * basis.y.length() - SEAT_SINK

## The multimesh instances now drawn, by "kind#variant" (tests read the meshes through these).
func drawn_multimeshes() -> Dictionary:
	var out := {}
	for gk in _mmis.keys():
		var mm: MultiMesh = (_mmis[gk] as MultiMeshInstance3D).multimesh
		if mm.instance_count > 0:
			out[gk] = mm
	return out

static func _fallback_color(kind: String) -> Color:
	return Color(0.45, 0.32, 0.18) if kind == StoneTools.BRANCH else Color(0.55, 0.55, 0.58)

## Deterministic look of the item on a tile: yaw, scale jitter (0.85-1.15) and variant index into
## `variant_keys` (host and client agree; the pick-up ray uses the logical position, not this).
static func look_at_tile(tile: Vector2i, kind: String, variant_count: int) -> Dictionary:
	var h := hash([tile.x, tile.y, kind, "loose_look"])
	var yaw := float(posmod(h & 0xFFFF, 36000)) / 36000.0 * TAU
	var sc := LooseTable.base_scale(kind) * (LOOK_SCALE_MIN + float(posmod((h >> 16) & 0xFFFF, 1000)) / 999.0 * (LOOK_SCALE_MAX - LOOK_SCALE_MIN))
	var v := posmod(hash([tile.x, tile.y, kind, "loose_variant"]), maxi(variant_count, 1))
	return { "yaw": yaw, "scale": sc, "variant": v }

const LOOK_SCALE_MIN := 0.85
const LOOK_SCALE_MAX := 1.15
const MAX_VARIANTS := 2

## Model keys usable for a kind: the base key first, then each `_v<n>` variant key that the
## manifest lists (an absent variant is never picked). Keys are listed even if the base is missing
## (the box fallback then draws every variant slot alike), so the base always comes first.
static func variant_keys(kind: String) -> Array:
	var out: Array = [AssetOverlay.item_model_key(kind)]
	for n in range(1, MAX_VARIANTS + 1):
		var key := "models/items/%s_v%d.glb.raw" % [kind, n]
		if AssetOverlay.has_key("meshes", key):
			out.append(key)
	return out

static var _loose_meshes: Dictionary = {}

## The mesh for a model key, or the box (flagged via `fallback` meta by the caller) when the key
## does not load. The box's material uses vertex colours so the two kinds still differ.
static func loose_mesh(key: String, kind: String) -> Mesh:
	if _loose_meshes.has(key):
		return _loose_meshes[key]
	var mesh: Mesh = null
	if AssetOverlay.has_key("meshes", key):
		mesh = AssetOverlay.load_mesh(key)
	if mesh == null:
		Diag.warn("[LooseItem] no usable model %s; using a box" % key)
	_loose_meshes[key] = mesh
	return mesh

static func fallback_box() -> BoxMesh:
	var box := BoxMesh.new()
	box.size = Vector3(0.35, 0.18, 0.35)
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	box.material = mat
	return box

## A rebase moved the scene by `shift`: the drawn instance moves with it (the items keep their world places).
func shift_scene(shift: Vector3) -> void:
	if _root != null:
		_root.global_position += shift
