class_name CreaturePopulation
extends RefCounted

## How many animals live in the world (Phase 361), read from the fabric's `CreaturePopulation` world system.
## Each species rolls its packs with its own `spawnChance` (`CreatureSlice.spawn_for_chunk`, `SpawnRoll`); this
## holds the host's global cap on live creatures, which was the code constant 512 in game_root since Phase 44.

## For a rig without generated resources.
const FALLBACK_CAP := 256
const FALLBACK_MAX_SPAWN_CHANCE := 0.35

static func _res() -> Resource:
	return GameData.WORLD_SYSTEMS.get("CreaturePopulation", null)

## The host's cap on live creature instances (`CreatureSlice.set_population_cap`).
static func cap() -> int:
	var res := _res()
	var v: Variant = res.get("populationCap") if res != null else null
	return int(v) if v != null else FALLBACK_CAP

## The ceiling the fabric validator holds every species' `spawnChance` under.
static func max_spawn_chance() -> float:
	var res := _res()
	var v: Variant = res.get("maxSpawnChance") if res != null else null
	return float(v) if v != null else FALLBACK_MAX_SPAWN_CHANCE
