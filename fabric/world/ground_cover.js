const { defineEntity } = require('@newel/core')

// Phase 247 — ground cover: the grass tufts and bushes drawn on natural ground. Client-only decoration: the
// placement is a pure function of (seed, tile) so every client grows the same tufts, nothing is synced and a
// headless server builds none. Each kind carries the placement filters of GDVoxelTerrain's JarTerrainPopulator:
//
// - `materials`: terrain materials (fabric/world/terrain_materials.js) the kind grows on, read from the drawn
//   vertex's dominant weight. Rock, snow, mud, sand and dug soil are simply not listed, so nothing grows on them
//   (a Phase 300 dig shows the `dugGround` material, which no kind lists).
// - `biomes`: { biome: tufts per 100 m2 }; a biome not listed grows none.
// - `slopeMin`/`slopeMax`: degrees from flat taken from the mesh normal.
// - `altitudeMin`/`altitudeMax`: metres above sea level.
// - `scaleMin`/`scaleMax`: size range of one plant.
// - `alignToNormal`: grass leans with the surface, bushes stay upright.
// - `detail`: the finest mesh levels of detail the kind grows on; 'full' = full-detail chunks only, 'coarse' = coarse too.
// - `windSway`: amplitude (metres at the tip) of the vertex-shader sway.
// - `meshKey`: the placeholder mesh the pool draws, generated in code (no art needed).
const TILE_METRES = 2        // placement tile: one candidate plant per kind per tile, thinned by density
const CELL_TILES = 8         // tiles per streamed cell edge (cells are what the pool fills around the camera)
const DENSITY_MAX = 400      // tufts per 100 m2: a typo guard (one candidate per 2 m tile caps real density at 25)
const FADE = { baseMetres: 60, minMetres: 20, maxMetres: 160, falloff: 0.5 } // density multiplier at the fade edge = falloff

const GRASSY = ['TerrainGrass', 'TerrainMoss']
const kind = (o) => ({ slopeMin: 0, slopeMax: 30, altitudeMin: 0, altitudeMax: 700, scaleMin: 0.7, scaleMax: 1.3,
  alignToNormal: true, detail: 'full', windSway: 0.05, ...o })
const KINDS = {
  GrassTuft: kind({
    materials: GRASSY, detail: 'full', alignToNormal: true, windSway: 0.08, meshKey: 'tuft',
    biomes: { TemperateForest: 14, TemperateGrassland: 22, Taiga: 8, Savanna: 12, TwilightGrove: 10 },
    slopeMax: 30, altitudeMax: 700, scaleMin: 0.6, scaleMax: 1.2,
  }),
  Bush: kind({
    materials: GRASSY, detail: 'coarse', alignToNormal: false, windSway: 0.03, meshKey: 'bush',
    biomes: { TemperateForest: 3, TemperateGrassland: 1, Taiga: 2, Savanna: 2, TwilightGrove: 4 },
    slopeMax: 35, altitudeMax: 800, scaleMin: 0.8, scaleMax: 1.8,
  }),
}

function groundCoverData() {
  return JSON.parse(JSON.stringify({ tileMetres: TILE_METRES, cellTiles: CELL_TILES, densityMax: DENSITY_MAX, fade: FADE, kinds: KINDS }))
}

// refs: { biomes: [names], terrainMaterials: { name: { dugGround } }, seaLevel, maxHeight }
function groundCoverRefs() {
  const biomes = require('./biomes')
  const tm = require('./terrain_materials').TERRAIN_MATERIALS
  const world = require('./world').WorldSystem
  const f = (e, k) => e && e.fields && e.fields[k] ? e.fields[k].defaultValue : undefined
  const terrainMaterials = {}
  for (const [k, e] of Object.entries(tm)) terrainMaterials[k] = { dugGround: f(e, 'dugGround') === true }
  return { biomes: Object.keys(biomes), terrainMaterials, seaLevel: f(world, 'seaLevel'), maxHeight: f(world, 'maxHeight') }
}

/** Problems with the ground cover table, as strings. */
function groundCoverProblems(d, refs) {
  const p = []
  const num = (v) => typeof v === 'number' && Number.isFinite(v)
  if (!d || typeof d !== 'object') return ['groundCover must be an object']
  if (!(num(d.tileMetres) && d.tileMetres > 0)) p.push('tileMetres must be a number > 0')
  if (!(Number.isInteger(d.cellTiles) && d.cellTiles >= 1)) p.push('cellTiles must be an integer >= 1')
  if (!(num(d.densityMax) && d.densityMax > 0)) p.push('densityMax must be a number > 0')
  const f = d.fade || {}
  if (!(num(f.minMetres) && num(f.maxMetres) && num(f.baseMetres) && f.minMetres > 0 && f.minMetres <= f.baseMetres && f.baseMetres <= f.maxMetres)) p.push('fade needs 0 < minMetres <= baseMetres <= maxMetres')
  if (!(num(f.falloff) && f.falloff > 0 && f.falloff <= 1)) p.push('fade.falloff must be in (0, 1]')
  const kinds = d.kinds && typeof d.kinds === 'object' ? d.kinds : {}
  if (!Object.keys(kinds).length) p.push('kinds must name at least one plant kind')
  for (const [name, k] of Object.entries(kinds)) {
    const at = `kinds.${name}`
    if (!k || typeof k !== 'object') { p.push(`${at} must be an object`); continue }
    if (!Array.isArray(k.materials) || !k.materials.length) p.push(`${at}.materials must be a non-empty list of terrain materials`)
    else for (const m of k.materials) {
      if (!refs.terrainMaterials[m]) p.push(`${at}: "${m}" is not a terrain material`)
      else if (refs.terrainMaterials[m].dugGround) p.push(`${at}: "${m}" is the dug-ground material, nothing grows on a dig`)
    }
    if (!k.biomes || typeof k.biomes !== 'object') p.push(`${at}.biomes must be an object`)
    else for (const [b, v] of Object.entries(k.biomes)) {
      if (!refs.biomes.includes(b)) p.push(`${at}: unknown biome "${b}"`)
      else if (!(num(v) && v >= 0)) p.push(`${at}.biomes.${b} must be a number >= 0`)
      else if (v > d.densityMax) p.push(`${at}.biomes.${b} ${v} is over densityMax ${d.densityMax}`)
    }
    if (!(num(k.slopeMin) && num(k.slopeMax) && k.slopeMin >= 0 && k.slopeMax <= 90 && k.slopeMin < k.slopeMax)) p.push(`${at}: slope range must satisfy 0 <= slopeMin < slopeMax <= 90`)
    if (!(num(k.altitudeMin) && num(k.altitudeMax) && k.altitudeMin < k.altitudeMax)) p.push(`${at}: altitudeMin must be under altitudeMax`)
    else if (refs.seaLevel !== undefined && k.altitudeMin < refs.seaLevel) p.push(`${at}.altitudeMin ${k.altitudeMin} is under sea level ${refs.seaLevel}`)
    else if (refs.maxHeight !== undefined && k.altitudeMax > refs.maxHeight) p.push(`${at}.altitudeMax ${k.altitudeMax} is over the world height ${refs.maxHeight}`)
    if (!(num(k.scaleMin) && num(k.scaleMax) && k.scaleMin > 0 && k.scaleMin <= k.scaleMax)) p.push(`${at}: scale range must satisfy 0 < scaleMin <= scaleMax`)
    if (typeof k.alignToNormal !== 'boolean') p.push(`${at}.alignToNormal must be a boolean`)
    if (!['full', 'coarse'].includes(k.detail)) p.push(`${at}.detail must be "full" or "coarse"`)
    if (!(num(k.windSway) && k.windSway >= 0 && k.windSway <= 0.5)) p.push(`${at}.windSway must be in [0, 0.5] metres`)
    if (typeof k.meshKey !== 'string' || !k.meshKey) p.push(`${at}.meshKey must be a non-empty string`)
  }
  return p
}

function validateGroundCover(d, refs) {
  const problems = groundCoverProblems(d, refs)
  if (problems.length) throw new Error('Ground cover is invalid:\n  ' + problems.join('\n  '))
}

const GroundCover = defineEntity({
  tags: ['world-system'],
  description:
    'Grass tufts and bushes on natural ground: per kind the terrain materials, biome densities, slope and altitude bands, ' +
    'scale range, surface alignment, level of detail and wind sway; plus the placement tile and the draw fade distances. Client-only.',
  goal: 'Natural ground is not bare: grass and bushes grow where the biome says (Phase 247)',
  fields: {
    id:         { type: 'uuid', primaryKey: true },
    tileMetres: { type: 'decimal', description: 'Edge of a placement tile in metres', defaultValue: TILE_METRES },
    cellTiles:  { type: 'integer', description: 'Tiles per streamed cell edge', defaultValue: CELL_TILES },
    densityMax: { type: 'decimal', description: 'Largest tufts per 100 m2 any biome may have', defaultValue: DENSITY_MAX },
    fade:       { type: 'json', description: '{ baseMetres, minMetres, maxMetres, falloff }: draw distance (scaled by the graphics option) and the density share left at its edge', defaultValue: FADE },
    kinds:      { type: 'json', description: '{ <kind>: { materials, biomes {biome: per 100 m2}, slopeMin/Max, altitudeMin/Max, scaleMin/Max, alignToNormal, detail, windSway, meshKey } }', defaultValue: KINDS },
  },
})

module.exports = { TILE_METRES, groundCoverData, groundCoverRefs, groundCoverProblems, validateGroundCover, GroundCover }
