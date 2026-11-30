const { defineEntity } = require('@newel/core')

// Phase 247 — ground cover: grass tufts and bushes drawn on natural ground, client-only (never synced, absent on the
// headless server). Per plant kind: which terrain materials it grows on, the biomes that carry it, a density per
// square metre, and the placement filters of GDVoxelTerrain's JarTerrainPopulator (slope range from the mesh normal,
// altitude band, scale range, whether it aligns to the surface normal). The runtime places by a pure function of
// (seed, tile) on the drawn mesh's surface; a dug, filled or flattened surface shows the dug-ground terrain material,
// which no kind lists, so nothing grows there.
//   Material rule: a kind lists only terrain materials (fabric/world/terrain_materials.js), never the rock, snow or
//   dug-ground materials, so nothing grows on rock, snow or a fresh dig.
//   Biome rule: a kind's biomes are real biomes whose flat ground resolves to one of the kind's terrain materials,
//   and none is underwater (a biome whose altitude ceiling is at or under sea level).
//   Level of detail: `lod` is the coarsest chunk detail the kind is drawn on ('full' = full-detail chunks only,
//   'coarse' = coarse chunks too); grass is 'full', bushes 'coarse'.
const DENSITY_MAX = 40          // plants per square metre: far past anything drawable, a typo guard
const SLOPE_MAX_DEGREES = 60    // no kind grows on ground steeper than this (cliffs are rock)
const SCALE_MAX = 4             // the largest scale factor a kind may be drawn at
const LODS = ['full', 'coarse']
const FORBIDDEN_MATERIALS = ['TerrainRock', 'TerrainSnow', 'TerrainSand']  // never carry cover

// materials: terrain materials it grows on; biomes: biomes carrying it; density: per m2 at the camera; slope: [min,
// max] degrees; altitude: [min, max] metres above sea level; scale: [min, max] factor; align: follows the surface normal.
const kind = (materials, biomes, density, { slope = [0, 35], altitude = [1.5, 1000], scale = [0.8, 1.3], align = true, lod = 'full' } = {}) =>
  ({ materials, biomes, density, slopeMinDegrees: slope[0], slopeMaxDegrees: slope[1], altitudeMinMetres: altitude[0], altitudeMaxMetres: altitude[1], scaleMin: scale[0], scaleMax: scale[1], alignToNormal: align, lod })

const KINDS = {
  GrassTuft:    kind(['TerrainGrass'], ['TemperateForest', 'TemperateGrassland', 'Taiga', 'Savanna'], 12, { slope: [0, 35], altitude: [1.5, 600], scale: [0.7, 1.2], align: true, lod: 'full' }),
  TallGrass:    kind(['TerrainGrass'], ['TemperateGrassland', 'Savanna'], 4, { slope: [0, 25], altitude: [1.5, 500], scale: [0.9, 1.5], align: true, lod: 'full' }),
  Bush:         kind(['TerrainGrass'], ['TemperateForest', 'TemperateGrassland', 'Taiga', 'Savanna'], 0.15, { slope: [0, 30], altitude: [1.5, 600], scale: [0.8, 1.4], align: false, lod: 'coarse' }),
  MossTuft:     kind(['TerrainMoss'], ['TwilightGrove'], 8, { slope: [0, 35], altitude: [1.5, 900], scale: [0.6, 1.1], align: true, lod: 'full' }),
  GlowBush:     kind(['TerrainMoss'], ['TwilightGrove'], 0.1, { slope: [0, 30], altitude: [1.5, 900], scale: [0.8, 1.3], align: false, lod: 'coarse' }),
}

function groundCoverData() {
  return JSON.parse(JSON.stringify({
    densityMax: DENSITY_MAX, slopeMaxDegrees: SLOPE_MAX_DEGREES, scaleMax: SCALE_MAX, lods: LODS, kinds: KINDS,
  }))
}

const ref = (e, f) => e && e.fields && e.fields[f] ? e.fields[f].defaultValue : undefined

function groundCoverRefs() {
  const biomes = require('../world/biomes')
  const world = require('../world/world').WorldSystem
  const tm = require('../world/terrain_materials').TERRAIN_MATERIALS
  const biomeRows = {}
  for (const [k, e] of Object.entries(biomes)) biomeRows[k] = { altitude: ref(e, 'altitude') || null }
  const materials = {}
  for (const [k, e] of Object.entries(tm)) materials[k] = { biomes: ref(e, 'biomes') || [], dugGround: ref(e, 'dugGround') === true, aboveSnowLine: ref(e, 'aboveSnowLine') === true }
  return { biomes: biomeRows, materials, seaLevel: ref(world, 'seaLevel'), maxHeight: ref(world, 'maxHeight') }
}

/** Problems with the ground cover table, as strings. */
function groundCoverProblems(d, refs) {
  const p = []
  const num = (v) => typeof v === 'number' && Number.isFinite(v)
  if (!d || typeof d !== 'object') return ['groundCover must be an object']
  if (!(num(d.densityMax) && d.densityMax > 0)) p.push('densityMax must be a number > 0')
  if (!(num(d.slopeMaxDegrees) && d.slopeMaxDegrees > 0 && d.slopeMaxDegrees < 90)) p.push('slopeMaxDegrees must be in (0, 90)')
  if (!(num(d.scaleMax) && d.scaleMax > 0)) p.push('scaleMax must be a number > 0')
  if (!Array.isArray(d.lods) || !d.lods.length) p.push('lods must be a non-empty list')
  if (!d.kinds || typeof d.kinds !== 'object' || !Object.keys(d.kinds).length) { p.push('kinds must be a non-empty object'); return p }
  for (const [name, k] of Object.entries(d.kinds)) {
    const at = `kinds.${name}`
    if (!k || typeof k !== 'object') { p.push(`${at} must be an object`); continue }
    if (!(num(k.density) && k.density > 0)) p.push(`${at}.density must be a number > 0, got ${k.density}`)
    else if (num(d.densityMax) && k.density > d.densityMax) p.push(`${at}.density ${k.density} is over densityMax ${d.densityMax}`)
    if (!(num(k.slopeMinDegrees) && num(k.slopeMaxDegrees) && k.slopeMinDegrees >= 0 && k.slopeMinDegrees < k.slopeMaxDegrees)) p.push(`${at}: slope range must be 0 <= min < max degrees`)
    else if (num(d.slopeMaxDegrees) && k.slopeMaxDegrees > d.slopeMaxDegrees) p.push(`${at}.slopeMaxDegrees ${k.slopeMaxDegrees} is over ${d.slopeMaxDegrees}: cliffs are rock`)
    if (!(num(k.altitudeMinMetres) && num(k.altitudeMaxMetres) && k.altitudeMinMetres < k.altitudeMaxMetres)) p.push(`${at}: altitude band must be min < max`)
    else if (num(refs.seaLevel) && k.altitudeMinMetres < refs.seaLevel) p.push(`${at}.altitudeMinMetres ${k.altitudeMinMetres} is under sea level ${refs.seaLevel}: nothing grows on the sea floor`)
    else if (num(refs.maxHeight) && k.altitudeMaxMetres > refs.maxHeight) p.push(`${at}.altitudeMaxMetres ${k.altitudeMaxMetres} is over the world height ${refs.maxHeight}`)
    if (!(num(k.scaleMin) && num(k.scaleMax) && k.scaleMin > 0 && k.scaleMin <= k.scaleMax)) p.push(`${at}: scale range must be 0 < min <= max`)
    else if (num(d.scaleMax) && k.scaleMax > d.scaleMax) p.push(`${at}.scaleMax ${k.scaleMax} is over ${d.scaleMax}`)
    if (typeof k.alignToNormal !== 'boolean') p.push(`${at}.alignToNormal must be a boolean`)
    if (!(d.lods || []).includes(k.lod)) p.push(`${at}.lod "${k.lod}" is not one of ${JSON.stringify(d.lods)}`)
    const mats = Array.isArray(k.materials) ? k.materials : []
    if (!mats.length) p.push(`${at}.materials must be a non-empty list`)
    for (const m of mats) {
      const row = refs.materials[m]
      if (!row) { p.push(`${at}: "${m}" is not a terrain material`); continue }
      if (FORBIDDEN_MATERIALS.includes(m)) p.push(`${at}: nothing grows on ${m}`)
      if (row.dugGround) p.push(`${at}: ${m} is the dug-ground material, nothing grows on a dig`)
      if (row.aboveSnowLine) p.push(`${at}: ${m} covers ground above the snow line, nothing grows there`)
    }
    const bs = Array.isArray(k.biomes) ? k.biomes : []
    if (!bs.length) p.push(`${at}.biomes must be a non-empty list`)
    for (const b of bs) {
      const row = refs.biomes[b]
      if (!row) { p.push(`${at}: unknown biome "${b}"`); continue }
      if (row.altitude && num(refs.seaLevel) && row.altitude.max <= refs.seaLevel) p.push(`${at}: underwater biome ${b} cannot carry ground cover`)
      if (!mats.some((m) => refs.materials[m] && refs.materials[m].biomes.includes(b))) p.push(`${at}: biome ${b}'s ground is none of the kind's materials ${JSON.stringify(mats)}`)
    }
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
    'Grass and bushes on natural ground: per plant kind the terrain materials and biomes it grows on, a density, a slope range, ' +
    'an altitude band, a scale range, whether it aligns to the surface normal and the coarsest chunk detail it is drawn at. Client-only.',
  goal: 'Natural ground is not bare: it carries grass and bushes by biome (Phase 247)',
  fields: {
    id:              { type: 'uuid', primaryKey: true },
    densityMax:      { type: 'decimal', description: 'Largest plants per square metre any kind may have', defaultValue: DENSITY_MAX },
    slopeMaxDegrees: { type: 'decimal', description: 'Steepest slope any kind may grow on', defaultValue: SLOPE_MAX_DEGREES },
    scaleMax:        { type: 'decimal', description: 'Largest scale factor any kind may be drawn at', defaultValue: SCALE_MAX },
    lods:            { type: 'json', description: 'Chunk detail levels a kind can be limited to, finest first', defaultValue: LODS },
    kinds:           { type: 'json', description: '{ <kind>: { materials, biomes, density per m2, slope/altitude/scale ranges, alignToNormal, lod } }', defaultValue: KINDS },
  },
})

module.exports = { DENSITY_MAX, FORBIDDEN_MATERIALS, groundCoverData, groundCoverRefs, groundCoverProblems, validateGroundCover, GroundCover }
