const { defineEntity } = require('@newel/core')

// Phase 235 — roads. A road is a ground tile whose top voxel layer is a road material, laid with a shovel's `pave` work
// (a hold, timed `layingSeconds` of the surface) from a road item in the pack: the item is the material's block
// (made by `recipe`), spent one per tile. Walking on it multiplies the walking speed by `walkMultiplier`, riding by
// `mountMultiplier`, both read from the host's own voxel data; off road they are 1. Weather's factor (Phase 128)
// still applies on top. Laying a tile grows `skill` by `xp` times the xp of the work row `pave` (1 here), so a better surface teaches more. `durability` and `wearPerCrossing` are the traffic the surface
// takes before it must be re-laid (data only this phase: the runtime does not wear a road yet).
//   Rules (decidable): a multiplier is a number >= 1; a mount never gains more than a walker (mount <= walk) and the
//   tiers rise strictly (a higher tier is faster for both); each surface lays a distinct built material and names a
//   recipe that outputs exactly that material; `work` is a work of the equipment table a shovel can do; `skill` is
//   the skill of the work row `pave`; `wearPerCrossing` is a fraction of `durability`, so a road lasts at least
//   `MIN_CROSSINGS` crossings. Digging the loose ground a tile takes is at most `MAX_DIG_SHARE` of the time laying it
//   takes, for a novice with a shovel: laying is the work of a road, not filling the pack for it. Before Phase 370 a
//   dig gave 53 soil and the share was 1%; two soil for four tiles then made it 42%.
const MULTIPLIER_MAX = 3
const MAX_DIG_SHARE = 0.1
const MIN_CROSSINGS = 10
const WORK = 'pave'
// Refusals and notices (locale/ui.csv keys, shown to the player who tried to lay a road).
const KEYS = {
  noItem: 'road.no_item',        // nothing in the pack to lay
  notGround: 'road.not_ground',  // the aimed top layer is not natural ground or a road
  needsShovel: 'road.needs_shovel',
  laid: 'road.laid',
}

const row = (tier, material, walk, mount, recipe, xp, layingSeconds, durability, wearPerCrossing) =>
  ({ tier, material, walkMultiplier: walk, mountMultiplier: mount, recipe, skill: 'Building', xp, layingSeconds, durability, wearPerCrossing })
const SURFACES = {
  packed_dirt:  row(1, 'PackedDirt',  1.15, 1.10, 'RecipePackedDirt',  1, 1.0, 200,  0.02),
  gravel:       row(2, 'Gravel',      1.25, 1.20, 'RecipeGravel',      2, 1.5, 600,  0.02),
  stone_paving: row(3, 'StonePaving', 1.40, 1.35, 'RecipeStonePaving', 3, 2.0, 2000, 0.02),
}

function roadsData() {
  return JSON.parse(JSON.stringify({ work: WORK, multiplierMax: MULTIPLIER_MAX, minCrossings: MIN_CROSSINGS, keys: KEYS, surfaces: SURFACES }))
}

/** Seconds a novice with a stone shovel digs for one item of `material`; 0 for what no shovel cuts. */
function shovelSeconds(material) {
  const dig = require('./dig_brushes')
  const d = dig.digBrushesData()
  const b = d.brushes.StoneShovel
  if (!b.cuts.includes(material)) return 0
  const unit = d.unitVolume.overrides[material] || d.unitVolume.default
  return d.digSeconds * unit / dig.shapeVolume(b.shape, b.radius)
}

function roadsRefs() {
  const built = Object.keys(require('../world/materials/built'))
  const recipes = require('./recipes')
  const outputs = {}
  const digSeconds = {}   // recipe -> seconds a novice shovel digs for one of its output, in loose ground
  for (const [id, e] of Object.entries(recipes)) {
    const r = e && e.fields && e.fields.recipe && e.fields.recipe.defaultValue
    if (!r) continue
    outputs[id] = (r.outputs || []).map((o) => o.item)
    const made = (r.outputs || []).reduce((n, o) => n + o.quantity, 0)
    digSeconds[id] = (r.inputs || []).reduce((n, i) => n + i.quantity * shovelSeconds(i.item), 0) / made
  }
  const work = require('./work')
  return {
    materials: built, recipes: outputs, digSeconds,
    works: Object.keys(require('./equipment').WORK_TRAITS),
    skills: work.workRefs().skills,
    paveRow: work.workData().work.pave || null,
  }
}

/** Problems with the roads table, as strings. */
function roadsProblems(d, refs) {
  const p = []
  const num = (v) => typeof v === 'number' && Number.isFinite(v)
  if (!d || typeof d !== 'object') return ['roads must be an object']
  if (!refs.works.includes(d.work)) p.push(`work "${d.work}" is not a work of the equipment table`)
  if (!(num(d.multiplierMax) && d.multiplierMax > 1)) p.push('multiplierMax must be a number > 1')
  if (!(Number.isInteger(d.minCrossings) && d.minCrossings >= 1)) p.push('minCrossings must be an integer >= 1')
  const keys = d.keys && typeof d.keys === 'object' ? d.keys : {}
  for (const k of ['noItem', 'notGround', 'needsShovel', 'laid']) {
    if (typeof keys[k] !== 'string' || !/^[a-z_]+(\.[a-z_]+)+$/.test(keys[k])) p.push(`keys.${k} must be a dotted catalog key`)
    else if (refs.catalog) for (const [loc, set] of Object.entries(refs.catalog)) if (!set.has(keys[k])) p.push(`catalog ${loc} has no key ${keys[k]}`)
  }
  const s = d.surfaces && typeof d.surfaces === 'object' ? d.surfaces : {}
  const names = Object.keys(s)
  if (!names.length) p.push('surfaces must name at least one road surface')
  const seenMat = {}
  const seenTier = {}
  for (const name of names) {
    const at = `surfaces.${name}`
    const r = s[name]
    if (!r || typeof r !== 'object') { p.push(`${at} must be an object`); continue }
    if (!Number.isInteger(r.tier) || r.tier < 1) p.push(`${at}.tier must be an integer >= 1`)
    else if (seenTier[r.tier]) p.push(`${at}.tier ${r.tier} is already ${seenTier[r.tier]}'s: tiers are distinct`)
    else seenTier[r.tier] = name
    for (const k of ['walkMultiplier', 'mountMultiplier']) {
      if (!num(r[k])) p.push(`${at}.${k} must be a number`)
      else if (r[k] < 1) p.push(`${at}.${k} ${r[k]} is below 1: a road never slows travel`)
      else if (r[k] > d.multiplierMax) p.push(`${at}.${k} ${r[k]} is over multiplierMax ${d.multiplierMax}`)
    }
    if (num(r.walkMultiplier) && num(r.mountMultiplier) && r.mountMultiplier > r.walkMultiplier) p.push(`${at}.mountMultiplier ${r.mountMultiplier} is over walkMultiplier ${r.walkMultiplier}`)
    if (typeof r.material !== 'string' || !refs.materials.includes(r.material)) p.push(`${at}.material "${r.material}" is not a made material`)
    else if (seenMat[r.material]) p.push(`${at}.material ${r.material} is already ${seenMat[r.material]}'s`)
    else seenMat[r.material] = name
    if (!r.recipe || typeof r.recipe !== 'string') p.push(`${at} has no recipe: a road surface must be craftable`)
    else if (!refs.recipes[r.recipe]) p.push(`${at}.recipe "${r.recipe}" is not a recipe`)
    else if (!refs.recipes[r.recipe].includes(r.material)) p.push(`${at}.recipe ${r.recipe} does not make ${r.material}`)
    if (!refs.skills.includes(r.skill)) p.push(`${at}.skill "${r.skill}" is not a skill`)
    else if (refs.paveRow && r.skill !== refs.paveRow.skill) p.push(`${at}.skill ${r.skill} is not the skill of the pave work row (${refs.paveRow.skill})`)
    if (!(Number.isInteger(r.xp) && r.xp >= 1)) p.push(`${at}.xp must be an integer >= 1`)
    if (!(num(r.layingSeconds) && r.layingSeconds > 0)) p.push(`${at}.layingSeconds must be a number > 0`)
    const digging = (refs.digSeconds || {})[r.recipe]
    if (num(r.layingSeconds) && digging > r.layingSeconds * MAX_DIG_SHARE) p.push(`${at}: ${r.recipe} takes ${digging.toFixed(2)} s of digging a tile, over ${MAX_DIG_SHARE * 100}% of its ${r.layingSeconds} s of laying`)
    if (!(num(r.durability) && r.durability > 0)) p.push(`${at}.durability must be a number > 0`)
    if (!(num(r.wearPerCrossing) && r.wearPerCrossing > 0)) p.push(`${at}.wearPerCrossing must be a number > 0`)
    else if (num(r.durability) && r.durability > 0 && r.wearPerCrossing * d.minCrossings > r.durability) p.push(`${at}: ${r.wearPerCrossing} wear per crossing wears it out in under ${d.minCrossings} crossings`)
  }
  if (!refs.paveRow) p.push('the work table has no `pave` row')
  // A higher tier is faster, for both walkers and mounts.
  const byTier = names.filter((n) => s[n] && Number.isInteger(s[n].tier)).sort((a, b) => s[a].tier - s[b].tier)
  for (let i = 1; i < byTier.length; i++) {
    const lo = s[byTier[i - 1]], hi = s[byTier[i]]
    for (const k of ['walkMultiplier', 'mountMultiplier']) if (num(lo[k]) && num(hi[k]) && !(hi[k] > lo[k])) p.push(`surfaces.${byTier[i]}.${k} ${hi[k]} does not beat tier ${lo.tier}'s ${lo[k]}`)
  }
  return p
}

function validateRoads(d, refs) {
  const problems = roadsProblems(d, refs)
  if (problems.length) throw new Error('Roads are invalid:\n  ' + problems.join('\n  '))
}

const Roads = defineEntity({
  tags: ['world-system'],
  description:
    'Built paths: road surfaces (packed dirt, gravel, stone paving) laid on the ground with a shovel, each with a walking and a mount ' +
    'speed multiplier, a recipe, the Building xp it grants and the traffic wear it takes.',
  goal: 'A clan that wants its villages close builds roads between them (Phase 235)',
  fields: {
    id:             { type: 'uuid', primaryKey: true },
    work:           { type: 'string', description: 'The equipment work a tool needs to lay a road', defaultValue: WORK },
    multiplierMax:  { type: 'decimal', description: 'Largest speed multiplier any surface may have', defaultValue: MULTIPLIER_MAX },
    minCrossings:   { type: 'integer', description: 'A surface lasts at least this many crossings (durability / wearPerCrossing)', defaultValue: MIN_CROSSINGS },
    keys:           { type: 'json', description: 'Catalog keys of the road notices and refusals', defaultValue: KEYS },
    surfaces:       { type: 'json', description: '{ <surface>: { tier, material, walkMultiplier, mountMultiplier, recipe, skill, xp, layingSeconds, durability, wearPerCrossing } }', defaultValue: SURFACES },
  },
})

module.exports = { MULTIPLIER_MAX, KEYS, roadsData, roadsRefs, roadsProblems, validateRoads, Roads }
