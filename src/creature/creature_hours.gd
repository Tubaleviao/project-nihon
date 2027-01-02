extends RefCounted
## Phase 348 — creatures keep hours, the host's side. Scales a chunk's pack roll by the sun over it, and every
## `SWEEP_SECONDS`: sends a wild creature whose hours are over to cover (despawned at once with no player within
## `HIDE_RADIUS`, else it flees and goes once out of that radius), and re-rolls a streamed chunk whose hours open.
## Never per frame, and never from anything a client says.

const Rules := preload("res://src/creature/activity_rules.gd")
const TerrainSlice := preload("res://src/terrain/terrain_slice.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")
const NewcomerGrounds := preload("res://src/world/newcomer_grounds.gd")

const SWEEP_SECONDS := 5.0
## The interest radius (`NetworkingSlice.AOI_RADIUS`): past it nobody sees a creature.
const HIDE_RADIUS := 96.0
## A chunk re-rolls for its new hours only with every player at least this far from its centre.
const REOPEN_DISTANCE := 32.0
## A multiplier is remembered in steps of this size; a chunk re-rolls when one of them climbs.
const LEVEL_STEP := 0.25

var _slice: Node
var _accum := 0.0
## Streamed chunk -> { creature_id: level } as of its last roll.
var streamed: Dictionary = {}

func _init(slice: Node) -> void:
	_slice = slice

## The sun's elevation over `chunk` by the host's clock; NAN without a clock (an isolated rig).
func elevation(chunk: Vector2i) -> float:
	var clock: RefCounted = _slice.world_clock
	return NAN if clock == null else clock.sun_elevation_at(TerrainSlice.latitude_of(chunk.y))

func multiplier(res: Resource, chunk: Vector2i) -> float:
	var elev := elevation(chunk)
	return 1.0 if is_nan(elev) else Rules.multiplier(Rules.activity_of(res), elev)

## Whether this wild creature is outside its hours. Companions and mounts (both tamed) and the newcomer ground's
## creatures (Phase 261: the first hunt is never short of one) keep no hours.
func closed(inst: Dictionary) -> bool:
	if str(inst.get("tamed_by", "")) != "":
		return false
	var chunk: Vector2i = inst.get("chunk", Vector2i.ZERO)
	if multiplier(_slice.creature_table.get(str(inst.get("creature_id", "")), null), chunk) > 0.0:
		return false
	var m := WorldPos.CHUNK_METERS
	return not NewcomerGrounds.inside(_slice._world_seed(), (float(chunk.x) + 0.5) * m, (float(chunk.y) + 0.5) * m)

## The alert-radius factor of one live creature (its chunk's sun).
func aggro_factor(inst: Dictionary) -> float:
	var res: Resource = _slice.creature_table.get(str(inst.get("creature_id", "")), null)
	if res == null:
		return 1.0
	var elev := elevation(inst.get("chunk", Vector2i.ZERO))
	return 1.0 if is_nan(elev) else Rules.aggro_factor(Rules.activity_of(res), int(res.get("aggressionLevel")), elev)

func note_spawned(chunk: Vector2i) -> void:
	streamed[chunk] = _levels(chunk)

func note_despawned(chunk: Vector2i) -> void:
	streamed.erase(chunk)

func _levels(chunk: Vector2i) -> Dictionary:
	var out := {}
	if is_nan(elevation(chunk)):
		return out
	for creature_id in _slice.creature_table:
		out[creature_id] = ceili(multiplier(_slice.creature_table[creature_id], chunk) / LEVEL_STEP)
	return out

func tick(delta: float) -> void:
	_accum += delta
	if _accum >= SWEEP_SECONDS:
		_accum = 0.0
		sweep()

func sweep() -> void:
	if _slice.world_clock == null or not _slice.is_authoritative:
		return
	var players: Dictionary = _slice.player_positions.call() if _slice.player_positions.is_valid() else {}
	_retire(players)
	_reopen(players)

static func _nearest(players: Dictionary, at: Vector3) -> float:
	var best := INF
	for id in players:
		var p: Vector3 = players[id]
		best = minf(best, Vector2(p.x - at.x, p.z - at.z).length())
	return best

func _retire(players: Dictionary) -> void:
	for iid in _slice._instances.keys():
		var inst: Dictionary = _slice._instances[iid]
		if inst["state"] == "dead":
			continue
		if not closed(inst):
			inst.erase("retiring")
		elif _nearest(players, inst["position"]) > HIDE_RADIUS:
			_slice.despawn_instance(iid)
			GameBus.creature_retired.emit(iid)
		else:
			inst["retiring"] = true   # the AI walks it to cover (a fight in progress is finished first)

func _reopen(players: Dictionary) -> void:
	var m := WorldPos.CHUNK_METERS
	for chunk in streamed.keys():
		var now := _levels(chunk)
		var before: Dictionary = streamed[chunk]
		var rose := false
		for id in now:
			if int(now[id]) > int(before.get(id, 0)):
				rose = true
		if not rose:
			# Hours that closed are remembered at once, so their next opening is seen.
			streamed[chunk] = now
			continue
		if _nearest(players, Vector3((float(chunk.x) + 0.5) * m, 0.0, (float(chunk.y) + 0.5) * m)) >= REOPEN_DISTANCE:
			_slice.spawn_for_chunk(chunk)   # records the new levels
