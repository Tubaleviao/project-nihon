const { defineEntity } = require('@newel/core')

// Phase 338 — farming. With a hoe in the hand (Equipment.workTraits.till: a hoe, never bare hands) E on soil in reach
// tills one spot; with a seed in the hand E on a tilled spot plants it. A crop's stage is a function of the world clock:
// `stage = floor((now - plantedAt) / stageDays)`, capped at the last, so nothing runs per frame. A ripe crop gives its
// produce (the Farming tier raises it) and seeds, and grows Farming (WorkSkills.gather.crop).
//   tillWork  the Equipment.workTraits key tilling needs
//   reach     metres from the farmer to the spot
//   cooldown  seconds between two farming actions of one player
//   tillSeconds seconds of work one tilled spot takes
//   spotMetres the side of one spot: a spot holds one crop
//   fallowDays in-game days an untended spot (bare, or ripe and not harvested) lasts
//   spotsPerPlayer, spotsTotal  how many spots one player, and a world, may keep tilled
//   tillable  the ground materials a hoe can work
//   crops     { <Crop>: { seed, produce, stages, stageDays, biomes, soils, yield: [min, max], seeds: [min, max] } }
//             stageDays: in-game days of each stage before the last, the ripe one
const STAGES = ['sprout', 'leaf', 'bloom', 'ripe']

const CROPS = {
  Sunwheat:   { seed: 'SunwheatSeeds',   produce: 'Sunwheat',   stages: STAGES, stageDays: 0.5,  biomes: ['TemperateGrassland', 'TemperateForest', 'Savanna'], soils: ['Grass', 'Soil'], yield: [2, 4], seeds: [1, 2] },
  Marrowroot: { seed: 'MarrowrootSeeds', produce: 'Marrowroot', stages: STAGES, stageDays: 0.75, biomes: ['TemperateForest', 'Taiga'], soils: ['Grass', 'Soil'], yield: [1, 3], seeds: [1, 2] },
  Duskbean:   { seed: 'DuskbeanSeeds',   produce: 'Duskbean',   stages: STAGES, stageDays: 1.0,  biomes: ['TwilightGrove', 'Savanna'], soils: ['Grass', 'Soil'], yield: [2, 5], seeds: [1, 3] },
}

function farmingData() {
  return JSON.parse(JSON.stringify({ tillWork: 'till', reach: 4, cooldown: 0.5, tillSeconds: 1, spotMetres: 1, fallowDays: 60, spotsPerPlayer: 64, spotsTotal: 4096, tillable: ['Grass', 'Soil'], crops: CROPS }))
}

/** What the crop table is checked against: items, biomes, soil materials, the till work, the seed sources, the skill row. */
function farmingRefs() {
  const items = require('./items')
  const { consumablesData } = require('./consumables')
  const eq = require('./equipment').equipmentData()
  const rows = {}
  for (const [k, e] of Object.entries(items)) {
    const f = (e && e.fields) || {}
    rows[k] = { stackable: !!(f.stackable && f.stackable.defaultValue), archetype: f.shape && f.shape.defaultValue && f.shape.defaultValue.archetype }
  }
  return {
    items: rows,
    biomes: Object.keys(require('../world/biomes')),
    soils: Object.keys(require('../world/materials/soils')),
    works: eq.workTraits,
    wild: require('./loose_items').looseItemsData().seeds,
    edible: Object.keys(consumablesData().effects),
    gather: require('./work').workData().work.gather,
  }
}

const range = (v) => Array.isArray(v) && v.length === 2 && v.every(Number.isInteger) && v[0] >= 1 && v[1] >= v[0]

/** Problems with the crop table, as strings. */
function farmingProblems(d, refs) {
  const p = []
  const till = refs.works[d.tillWork]
  if (!till) p.push(`tillWork "${d.tillWork}" is not an Equipment work`)
  else if (till.bareHands || !(till.ways || []).length || !till.ways.every((w) => w.category === 'hoe')) p.push(`work ${d.tillWork} must need the hoe category, never bare hands`)
  for (const k of ['reach', 'cooldown', 'tillSeconds', 'spotMetres', 'fallowDays', 'spotsPerPlayer', 'spotsTotal']) if (!(d[k] > 0)) p.push(`${k} must be above 0`)
  for (const s of d.tillable || []) if (!refs.soils.includes(s)) p.push(`tillable: ${s} is not a soil material`)
  if (!(d.tillable || []).length) p.push('tillable is empty')
  if (!refs.gather.crop || refs.gather.crop.skill !== 'Farming') p.push('WorkSkills.gather.crop must grow Farming')
  const seedsSeen = new Map()
  for (const [id, c] of Object.entries(d.crops || {})) {
    if (!(c.biomes || []).length) p.push(`${id} has no biome`)
    for (const b of c.biomes || []) if (!refs.biomes.includes(b)) p.push(`${id}: ${b} is not a biome`)
    if (!(c.soils || []).length) p.push(`${id} has no soil`)
    for (const s of c.soils || []) if (!(d.tillable || []).includes(s)) p.push(`${id}: soil ${s} cannot be tilled`)
    if (!(typeof c.stageDays === 'number' && Number.isFinite(c.stageDays) && c.stageDays > 0)) p.push(`${id}: stageDays must be above 0`)
    if (!Array.isArray(c.stages) || c.stages.length < 2 || new Set(c.stages).size !== c.stages.length) p.push(`${id}: stages must list at least two different names`)
    if (!range(c.yield)) p.push(`${id}: yield must be integers [min, max] with 1 <= min <= max`)
    if (!range(c.seeds)) p.push(`${id}: seeds must be integers [min, max] with 1 <= min <= max`)
    for (const [field, kind] of [['seed', 'seeds'], ['produce', 'produce']]) {
      const it = refs.items[c[field]]
      if (!it) p.push(`${id}: ${field} ${c[field]} is not an item`)
      else if (!it.stackable || it.archetype !== kind) p.push(`${id}: ${field} ${c[field]} must be a stacking ${kind} item`)
    }
    if (seedsSeen.has(c.seed)) p.push(`${id}: seed ${c.seed} already grows ${seedsSeen.get(c.seed)}`)
    seedsSeen.set(c.seed, id)
    if (!refs.edible.includes(c.produce)) p.push(`${id}: produce ${c.produce} is not food (Consumables.effects)`)
    // A seed is found where its crop grows, so a farmer can always start.
    const sources = Object.entries(refs.wild || {}).filter(([, list]) => list.some((s) => s.item === c.seed && s.chance > 0)).map(([b]) => b)
    if (!sources.some((b) => (c.biomes || []).includes(b))) p.push(`${id}: seed ${c.seed} has no source in a biome that grows it`)
  }
  if (!Object.keys(d.crops || {}).length) p.push('crops is empty')
  for (const [k, it] of Object.entries(refs.items)) if (it.archetype === 'seeds' && !seedsSeen.has(k)) p.push(`${k} is a seed no crop grows from`)
  return p
}

function validateFarming(d, refs) {
  const problems = farmingProblems(d, refs)
  if (problems.length) throw new Error('Farming is invalid:\n  ' + problems.join('\n  '))
}

const data = farmingData()
const Crops = defineEntity({
  tags: ['world-system'],
  description:
    'Farming: a hoe tills soil, a seed planted there grows by the world clock through its stages, and a ripe crop is ' +
    'harvested for food and seeds. Each crop grows only in its own biomes.',
  goal: 'Let a settlement feed itself from land it tends (Phase 338)',
  fields: {
    id:         { type: 'uuid', primaryKey: true },
    tillWork:   { type: 'string', description: 'The Equipment.workTraits work tilling needs', defaultValue: data.tillWork },
    reach:      { type: 'decimal', description: 'Metres from the farmer to the spot', defaultValue: data.reach },
    cooldown:   { type: 'decimal', description: 'Seconds between two farming actions of one player', defaultValue: data.cooldown },
    spotMetres: { type: 'decimal', description: 'Side of one spot in metres; a spot holds one crop', defaultValue: data.spotMetres },
    tillSeconds: { type: 'decimal', description: 'Seconds of work one tilled spot takes', defaultValue: data.tillSeconds },
    fallowDays: { type: 'decimal', description: 'In-game days an untended spot lasts', defaultValue: data.fallowDays },
    spotsPerPlayer: { type: 'integer', description: 'Tilled spots one player may keep', defaultValue: data.spotsPerPlayer },
    spotsTotal: { type: 'integer', description: 'Tilled spots a world may keep', defaultValue: data.spotsTotal },
    tillable:   { type: 'json', description: 'Ground materials a hoe can work', defaultValue: data.tillable },
    crops:      { type: 'json', description: '{ <Crop>: { seed, produce, stages, stageDays, biomes, soils, yield, seeds } }', defaultValue: data.crops },
  },
})

module.exports = { STAGES, farmingData, farmingRefs, farmingProblems, validateFarming, Crops }
