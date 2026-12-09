extends RefCounted

## Phase 44 / 318 — the trees each biome grows (species, wood, and the fallback density). Kept apart from
## tree_slice.gd so that file stays under the line cap; TreeSlice re-exports it as TREES_BY_BIOME.
## Tree species per biome, transcribed from the fabric biome prose
## (fabric/world/biomes/*.js): the temperate forest prose calls Thornwood "the
## dominant wood source at weight 0.8", the grassland "rare; only isolated copses
## at weight 0.1", and the twilight grove has "Duskwood trees dominate the
## canopy". A biome absent from this table grows no trees — the volcanic
## badlands prose grants no conventional wood. `per_chunk` is the FALLBACK density
## (dominant → 8 trees, isolated copses → 2) used only when no fabric is wired; the
## live density is the biome entity's `treeDensity` (Phase 44), read via `density_for`.
const BY_BIOME: Dictionary = {
	"TemperateForest":    { "species": "Thornwood", "wood": "Thornwood", "per_chunk": 8 },
	"TemperateGrassland": { "species": "Thornwood", "wood": "Thornwood", "per_chunk": 2 },
	"TwilightGrove":      { "species": "Duskwood",  "wood": "Duskfiber", "per_chunk": 8 },
	"Taiga":              { "species": "Thornwood", "wood": "Thornwood", "per_chunk": 5 },
	"Savanna":            { "species": "Thornwood", "wood": "Thornwood", "per_chunk": 1 },
	"Desert":             { "species": "Scrubwood", "wood": "Thornwood", "per_chunk": 1 },   # Phase 318: a sparse dry tree
}
