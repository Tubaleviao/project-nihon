extends RefCounted
## Phase 318 — the fabric's per-biome loose-item table (`LooseItems` world system): a density factor and a weight per
## kind (stone, branch) for each biome, and the radius around a tree inside which a branch may lie. Pure functions;
## `LooseItemSlice` draws the item of a tile from it.

const FALLBACK := {
	"branchRadiusMetres": 12.0,
	"scale": { "LooseStone": 1.5, "Branch": 1.5 },
	"biomes": {
		"TemperateForest": { "density": 1.0, "stone": 0.3, "branch": 0.7 },
		"TemperateGrassland": { "density": 1.0, "stone": 0.5, "branch": 0.5 },
		"Desert": { "density": 0.15, "stone": 0.0, "branch": 1.0 },
	},
}
const DEFAULT_ROW := { "density": 1.0, "stone": 0.5, "branch": 0.5 }

static var _table: Dictionary = {}
static var _from: Variant = null

static func table() -> Dictionary:
	var res: Resource = GameData.WORLD_SYSTEMS.get("LooseItems", null)
	if not _table.is_empty() and _from == res:
		return _table
	var out: Dictionary = FALLBACK.duplicate(true)
	if res != null:
		var r: Variant = res.get("branchRadiusMetres")
		if r != null:
			out["branchRadiusMetres"] = float(r)
		var sc: Variant = res.get("scale")
		if sc is Dictionary:
			out["scale"] = sc
		var b: Variant = res.get("biomes")
		if b is Dictionary:
			out["biomes"] = b
	_table = out
	_from = res
	return out

## Phase 338 — the seeds picking `id` up in `biome` turns up, `{ seed: 1 }`: each row of the fabric's `seeds` rolled on
## its own from a hash of the item and the pick's regrow time, so the host decides it and nothing a client sends moves it.
static func seeds_of(biome: String, id: String, regrow_at: float) -> Dictionary:
	var res: Resource = GameData.WORLD_SYSTEMS.get("LooseItems", null)
	var by_biome: Variant = res.get("seeds") if res != null else null
	var out := {}
	if by_biome is Dictionary:
		for row: Dictionary in (by_biome as Dictionary).get(biome, []):
			if float(posmod(hash([id, regrow_at, "seed", row["item"]]), 10000)) / 10000.0 < float(row["chance"]):
				out[str(row["item"])] = 1
	return out

static func branch_radius() -> float:
	return float(table()["branchRadiusMetres"])

## The row of `biome` ({ density, stone, branch }); an unknown biome (or "" when no terrain is wired) gets a mixed row.
static func row(biome: String) -> Dictionary:
	var b: Dictionary = table()["biomes"]
	if b.has(biome) and b[biome] is Dictionary:
		return b[biome]
	return DEFAULT_ROW

## Base drawn scale of a kind (fabric `LooseItems.scale`); the renderer's jitter goes on top.
static func base_scale(kind: String) -> float:
	var sc: Dictionary = table()["scale"]
	return float(sc.get(kind, 1.0))

static func clear_cache() -> void:
	_table = {}
	_from = null
