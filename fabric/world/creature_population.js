const { defineEntity } = require('@newel/core')

// Phase 361 — how many animals live in the world. Each creature rolls a pack per chunk of its biome with its own
// `spawnChance` (fabric/world/creatures/*.js); this table holds the host's global cap on live creatures (it was the
// code constant CreatureSlice used since Phase 44) and the ceiling every species' chance must stay under, so the
// owner's "animals are met too often" (playtest 2026-12-17) cannot creep back by one species at a time.

const POPULATION = {
  populationCap: 256,     // live creature instances on a host at once (was 512 before Phase 361, halved with the chances)
  maxSpawnChance: 0.35,   // no species rolls a pack in more than this share of its biome's chunks (was 0.6 for most)
}

function creaturePopulationData() {
  return JSON.parse(JSON.stringify(POPULATION))
}

/** Every creature's spawn fields, in the plain shape the validator reads. */
function creaturePopulationRefs() {
  const creatures = require('./creatures')
  const rows = {}
  for (const [k, e] of Object.entries(creatures)) {
    const f = (e && e.fields) || {}
    // A creature is any entity with a biome or a pack size: one without spawnChance would spawn with no roll at all.
    if (!f.spawnChance && !f.spawnCount && !f.biome) continue
    rows[k] = {
      chance: f.spawnChance ? Number(f.spawnChance.defaultValue) : NaN,
      density: f.spawnDensity ? Number(f.spawnDensity.defaultValue) : NaN,
      count: f.spawnCount ? Number(f.spawnCount.defaultValue) : NaN,
    }
  }
  return { creatures: rows }
}

/** Problems with the table and the creatures' spawn fields, as strings. */
function creaturePopulationProblems(d, refs) {
  const p = []
  if (!(Number.isInteger(d.populationCap) && d.populationCap >= 16)) p.push('populationCap must be an integer >= 16')
  if (!(d.maxSpawnChance > 0 && d.maxSpawnChance <= 1)) p.push('maxSpawnChance must be in (0, 1]')
  const rows = Object.entries(refs.creatures || {})
  if (!rows.length) p.push('no creature has spawn fields')
  for (const [k, r] of rows) {
    if (Number.isNaN(r.chance)) p.push(`${k}: has no spawnChance`)
    else if (!(r.chance > 0 && r.chance <= 1)) p.push(`${k}: spawnChance ${r.chance} must be in (0, 1]`)
    else if (r.chance > d.maxSpawnChance) p.push(`${k}: spawnChance ${r.chance} is above maxSpawnChance ${d.maxSpawnChance}`)
    if (!(r.density >= 0 && r.density <= 1)) p.push(`${k}: spawnDensity ${r.density} must be in 0..1`)
    if (!(Number.isInteger(r.count) && r.count >= 1)) p.push(`${k}: spawnCount ${r.count} must be an integer >= 1`)
  }
  return p
}

function validateCreaturePopulation(d, refs) {
  const problems = creaturePopulationProblems(d, refs)
  if (problems.length) throw new Error('Creature population is invalid:\n  ' + problems.join('\n  '))
}

const CreaturePopulation = defineEntity({
  tags: ['world-system'],
  description:
    'How many animals live in the world: the host\'s cap on live creatures and the ceiling on every species\' ' +
    'per-chunk spawn chance.',
  goal: 'Animals are met now and then, not at every step (Phase 361)',
  fields: {
    id:             { type: 'uuid', primaryKey: true },
    populationCap:  { type: 'integer', description: 'Live creature instances a host keeps at once; a pack past it waits', defaultValue: POPULATION.populationCap },
    maxSpawnChance: { type: 'decimal', description: 'Ceiling on every creature\'s spawnChance, 0 to 1', defaultValue: POPULATION.maxSpawnChance },
  },
})

module.exports = { CreaturePopulation, creaturePopulationData, creaturePopulationRefs, creaturePopulationProblems, validateCreaturePopulation }
