const { defineEntity } = require('@newel/core')

// Phase 318 — loose stones and branches by biome. Each biome has a loose-item table: a weight per kind (stone,
// branch), so a bare-rock biome favours stones and a forest favours branches. A branch lies only within
// `branchRadiusMetres` of a tree (it fell from one), so a biome that grows no trees has branch weight 0. The
// newcomer grounds (Phase 261) stay a multiplier on the density. A taken item regrows at a new spot: the runtime
// keeps a per-tile counter in the save and draws the next position and kind from it.

const KINDS = ['stone', 'branch']

const LOOSE = {
  branchRadiusMetres: 12,       // a branch lies within this of a tree
  // Phase 354: base drawn scale per kind (the renderer's 0.85-1.15 jitter goes on top); no size constant in code
  scale: { LooseStone: 1.5, Branch: 1.5 },
  // weight per kind and a biome density factor (1 = the base density of the newcomer grounds table)
  biomes: {
    TemperateForest:    { density: 1.0,  stone: 0.3,  branch: 0.7 },
    TemperateGrassland: { density: 1.0,  stone: 0.5,  branch: 0.5 },
    VolcanicBadlands:   { density: 0.6,  stone: 1.0,  branch: 0 },
    TwilightGrove:      { density: 1.0,  stone: 0.3,  branch: 0.7 },
    VoidRift:           { density: 0.1,  stone: 1.0,  branch: 0 },
    Ocean:              { density: 0,    stone: 0,    branch: 0 },
    Beach:              { density: 0.3,  stone: 1.0,  branch: 0 },
    Desert:             { density: 0.15, stone: 0,    branch: 1.0 }, // branches only beside the sparse dry trees
    Tundra:             { density: 0.3,  stone: 1.0,  branch: 0 },
    Alpine:             { density: 0.8,  stone: 1.0,  branch: 0 },
    Taiga:              { density: 1.0,  stone: 0.4,  branch: 0.6 },
    Savanna:            { density: 0.7,  stone: 0.5,  branch: 0.5 },
  },
}

function looseItemsData() {
  return JSON.parse(JSON.stringify(LOOSE))
}

/** Biome keys and their tree density, in the plain shape the validator reads. */
function looseItemsRefs() {
  const biomes = require('../world/biomes')
  const rows = {}
  for (const [k, e] of Object.entries(biomes)) {
    const f = (e && e.fields) || {}
    if (f.treeDensity) rows[k] = { treeDensity: Number(f.treeDensity.defaultValue) }
  }
  return { biomes: rows }
}

/** Problems with the table, as strings. */
function looseItemsProblems(d, refs) {
  const p = []
  if (!(d.branchRadiusMetres > 0 && d.branchRadiusMetres <= 32)) p.push('branchRadiusMetres must be in (0, 32]')
  for (const k of ['LooseStone', 'Branch']) if (!(d.scale && d.scale[k] >= 0.5 && d.scale[k] <= 4)) p.push(`scale.${k} must be in [0.5, 4]`)
  const table = d.biomes || {}
  for (const b of Object.keys(refs.biomes)) {
    const row = table[b]
    if (!row) { p.push(`${b} has no loose-item table`); continue }
    if (!(row.density >= 0 && row.density <= 1)) p.push(`${b}: density must be in 0..1`)
    for (const k of KINDS) if (!(row[k] >= 0)) p.push(`${b}: ${k} weight must be >= 0`)
    if (row.branch > 0 && !(refs.biomes[b].treeDensity > 0)) p.push(`${b}: branch weight ${row.branch} in a biome with no tree species`)
    if (row.density > 0 && !(KINDS.reduce((s, k) => s + (row[k] || 0), 0) > 0)) p.push(`${b}: density > 0 but every weight is 0`)
  }
  for (const b of Object.keys(table)) if (!refs.biomes[b]) p.push(`${b} is not a biome`)
  return p
}

function validateLooseItems(d, refs) {
  const problems = looseItemsProblems(d, refs)
  if (problems.length) throw new Error('Loose items are invalid:\n  ' + problems.join('\n  '))
}

const LooseItems = defineEntity({
  tags: ['world-system'],
  description:
    'Loose stones and branches on the ground by biome: a weight per kind, a density factor, and branches only near trees.',
  goal: 'Stones and branches lie where the land would drop them, differ by biome and never return to the same spot (Phase 318)',
  fields: {
    id:                 { type: 'uuid', primaryKey: true },
    branchRadiusMetres: { type: 'decimal', description: 'A branch lies within this of a tree, m', defaultValue: LOOSE.branchRadiusMetres },
    scale:              { type: 'json', description: 'Base drawn scale per loose kind (the renderer jitter goes on top)', defaultValue: LOOSE.scale },
    biomes:             { type: 'json', description: 'Per biome: density factor and weight per loose kind', defaultValue: LOOSE.biomes },
  },
})

module.exports = { LooseItems, looseItemsData, looseItemsRefs, looseItemsProblems, validateLooseItems, KINDS }
