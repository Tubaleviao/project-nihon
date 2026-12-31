const { defineEntity } = require('@newel/core')
const work = require('./work')

// Phase 300 — tools decide the brush. A dig is one brush op (shape, radius, the materials it cuts) instead of one
// 0.5 m x 0.5 m x 0.125 m slab; the held item picks the brush, bare hands have the smallest. The host recomputes the
// brush from this table and the worker's Mining skill and ignores any shape or radius a client sends.
// Radius grows with skill by `skillRadiusPerTier` per Mining tier, never past `radiusCap`. A brush radius under
// `minRadius` is the old single slab. Yield is volume over `unitVolume` (one slab by default, so recipe and trade
// quantities keep their meaning), with optional per-material overrides.
const RADIUS_CAP = 1.5          // metres: the largest brush any tool and skill can reach
const SKILL_RADIUS_PER_TIER = 0.05
const BLEND = 0.25              // default smooth-blend k in metres
const MIN_RADIUS = 0.25         // below this a dig is the single slab (one tile)
// Mirrors VoxelConsts TILE_SIZE x TILE_SIZE x STEP_HEIGHT (src/terrain/voxel_consts.gd); fabric holds no such constants.
const UNIT_VOLUME = 0.5 * 0.5 * 0.125 // 0.03125 m3
// Phase 370 — loose ground is counted by the shovelful, not by the slab: a stone shovel's novice dig in flat ground cuts
// about 53 slabs (1.66 m3), so 1.5 m3 an item gives 1 item a dig and the largest brush (1.5 m) about 9. Digging, filling,
// placing and dismantling all count by this unit, so a volume dug always pays for the same volume put back.
const LOOSE_UNIT_VOLUME = 1.5
// Phase 402 — one log is several slabs: 0.25 m3, eight slabs, so three walls and a roof (256 slabs) are 32 logs. Placing,
// dismantling and repairing count by it. Wood is no ground: a brush never cuts it.
const WOOD_UNIT_VOLUME = 0.25
// Phase 370 — the most items of one material one dig may give, by tool category: at the brush's own radius (`novice`) and at
// `radiusCap` (`cap`), the volume of the whole shape over the material's unit volume. A radius or unit change past it fails.
const MAX_ITEMS_PER_DIG = {
  hands:  { novice: 1,  cap: 10 },
  shovel: { novice: 2,  cap: 10 },
  pick:   { novice: 17, cap: 453 },
}
const DIG_SECONDS = 1.0         // one brush dig takes this long at novice Mining, whatever the tool (2026-11-28: owner);
                                // Mining tiers speed it up, the tool only sets the size
const SHAPES = ['sphere', 'cylinder', 'box']
// Phase 301 — ground ops. Every tool digs; the shovel also fills, flattens and smooths, a pick and bare hands do not
// (the host refuses an op the held tool's `ops` lacks). Fill spends carried loose ground by volume at the dig's unit
// volume, so `fillMaterials` are natural loose terrain materials a dig yields as items (there is no Gravel material
// yet; one in the soil family joins `fillable` by itself, then lists here). Grass and Snow are covers a dig yields as
// Soil, never carried, so they are not fillable.
const OPS = ['dig', 'fill', 'flatten', 'smooth']
const SHAPING_OPS = ['fill', 'flatten', 'smooth']
// Spend order: when the pack holds several loose materials, a fill spends them in `fillMaterials` order (first listed
// first). A fill spends at the same unit volume as the dig's yield (`unitVolume`, overrides included), so a filled
// volume costs what digging it out yields.
const FILL_MATERIALS = ['Soil', 'Sand']
const SHAPE_SECONDS = 1.0       // one fill, flatten or smooth hold at novice Mining; Mining tiers divide it like a dig
const FLATTEN_TOLERANCE_STEPS = 1 // flatten leaves every column within this many STEP_HEIGHT of the target plane
const SMOOTH_MAX_STEPS = 1      // most STEP_HEIGHT steps one smooth hold moves a column top (relaxation limit)

/** Built (placed) materials: never part of a natural dig, so no brush cuts them. */
function builtMaterials() { return Object.keys(require('../world/materials/built')) }

/** Names of the natural materials (a future gravel material in the soil family would join the lists automatically) of the given families, from the material files so new ones join by themselves. */
function materialsOf(families) {
  const built = new Set(builtMaterials())
  return Object.keys(work.FAMILIES).filter((m) => families.includes(work.FAMILIES[m]) && !built.has(m))
}

/** Digging tool items: every item whose equipment category is a pick or a shovel. */
const DIG_CATEGORIES = ['pick', 'shovel']
function diggingItems() {
  const items = require('./items')
  const out = {}
  for (const [k, e] of Object.entries(items)) {
    const c = e && e.fields && e.fields.equipmentCategory && e.fields.equipmentCategory.defaultValue
    if (DIG_CATEGORIES.includes(c)) out[k] = c
  }
  return out
}

/** Loose natural ground a player can carry and put back: soil family minus the covers (Grass, Snow). */
function fillableMaterials() { return materialsOf(['soil']).filter((m) => !['Grass', 'Snow'].includes(m)) }

function brushesTable() {
  const soft = materialsOf(['soil'])
  const hard = materialsOf(['soil', 'stone', 'metal'])
  const byCategory = {
    shovel: { shape: 'sphere', radius: 0.75, cuts: soft, ops: [...OPS] },
    pick:   { shape: 'sphere', radius: 0.5,  cuts: hard, ops: ['dig'] },
  }
  const out = { hands: { shape: 'sphere', radius: 0.35, cuts: soft, ops: ['dig'] } }
  for (const [item, cat] of Object.entries(diggingItems())) out[item] = { ...byCategory[cat], cuts: [...byCategory[cat].cuts], ops: [...byCategory[cat].ops] }
  return out
}

/** { default, overrides }: every loose (soil family) material counts by the shovelful, every wood by the log (Phase 402). */
function unitVolumeTable() {
  const by = (families, v) => materialsOf(families).map((m) => [m, v])
  return { default: UNIT_VOLUME, overrides: Object.fromEntries([...by(['soil'], LOOSE_UNIT_VOLUME), ...by(['wood'], WOOD_UNIT_VOLUME)]) }
}

/** Volume in m3 of a whole brush shape of radius `r` (a cylinder and a box are 2r tall, as `DigBrush` cuts them). */
function shapeVolume(shape, r) {
  if (shape === 'box') return 8 * r ** 3
  if (shape === 'cylinder') return 2 * Math.PI * r ** 3
  return (4 / 3) * Math.PI * r ** 3
}

function digBrushesData() {
  return JSON.parse(JSON.stringify({
    radiusCap: RADIUS_CAP, skillRadiusPerTier: SKILL_RADIUS_PER_TIER, blend: BLEND, minRadius: MIN_RADIUS, digSeconds: DIG_SECONDS,
    fillMaterials: [...FILL_MATERIALS], shapeSeconds: SHAPE_SECONDS, smoothMaxSteps: SMOOTH_MAX_STEPS, flattenToleranceSteps: FLATTEN_TOLERANCE_STEPS,
    brushes: brushesTable(), unitVolume: unitVolumeTable(), maxItemsPerDig: MAX_ITEMS_PER_DIG,
  }))
}

function digBrushesRefs() {
  const biomes = require('../world/biomes')
  const biomeSoil = [...new Set(Object.values(biomes)
    .map((e) => e && e.fields && e.fields.soilMaterial && e.fields.soilMaterial.defaultValue).filter(Boolean))]
  return {
    // Natural terrain materials only: what a natural column can yield. Built (Concrete, Steel, Leyframe) and wood
    // (trees, not ground) are never dug as terrain. Host rock per biome is chosen at runtime by OreField.host_material
    // (GDScript-only BIOME_BIAS, a transcription of the biome prose), so coverage is checked against every natural
    // stone and metal: any host rock or vein material is one of them.
    natural: materialsOf(['soil', 'stone', 'metal']),
    wood: materialsOf(['wood']),
    soft: materialsOf(['soil']),
    fillable: fillableMaterials(),
    rock: materialsOf(['stone', 'metal']),
    biomeSoil,
    roles: { hands: 'hands', ...diggingItems() },
    diggingItems: Object.keys(diggingItems()),
  }
}

const BRUSH_KEYS = ['shape', 'radius', 'cuts', 'ops']
const isObj = (v) => v !== null && typeof v === 'object' && !Array.isArray(v)

/** Problems with the dig-brush table, as strings. */
function digBrushesProblems(d, refs) {
  const p = []
  const pos = (v) => typeof v === 'number' && Number.isFinite(v) && v > 0
  if (!isObj(d)) return ['dig brushes must be an object']
  if (!pos(d.radiusCap)) p.push('radiusCap must be a number > 0')
  if (!pos(d.skillRadiusPerTier)) p.push('skillRadiusPerTier must be a number > 0')
  if (!(typeof d.blend === 'number' && Number.isFinite(d.blend) && d.blend >= 0)) p.push('blend must be a finite number >= 0')
  if (!pos(d.minRadius)) p.push('minRadius must be a number > 0')
  else if (pos(d.radiusCap) && d.minRadius >= d.radiusCap) p.push('minRadius must be under radiusCap')
  if (!pos(d.digSeconds)) p.push('digSeconds must be a number > 0')
  if (!pos(d.shapeSeconds)) p.push('shapeSeconds must be a number > 0')
  if (!(Number.isInteger(d.smoothMaxSteps) && d.smoothMaxSteps >= 1 && d.smoothMaxSteps <= 4)) p.push('smoothMaxSteps must be an integer from 1 to 4')
  if (!(Number.isInteger(d.flattenToleranceSteps) && d.flattenToleranceSteps >= 1 && d.flattenToleranceSteps <= 4)) p.push('flattenToleranceSteps must be an integer from 1 to 4')
  const fillMats = Array.isArray(d.fillMaterials) ? d.fillMaterials : []
  if (!Array.isArray(d.fillMaterials) || !fillMats.length) p.push('fillMaterials must list at least one material')
  const fillSeen = new Set()
  for (const m of fillMats) {
    if (fillSeen.has(m)) p.push(`fillMaterials lists "${m}" twice`)
    fillSeen.add(m)
    if (!refs.natural.includes(m)) p.push(`fillMaterials "${m}" is not a natural terrain material`)
    else if (!refs.fillable.includes(m)) p.push(`fillMaterials "${m}" is not loose ground a player can carry`)
  }
  const brushes = isObj(d.brushes) ? d.brushes : {}
  if (!isObj(d.brushes)) p.push('brushes must be an object')
  if (!brushes.hands) p.push('brushes.hands is missing: bare hands dig too')
  for (const [name, b] of Object.entries(brushes)) {
    if (!isObj(b)) { p.push(`brushes.${name} must be an object`); continue }
    const role = name === 'hands' ? 'hands' : refs.roles[name]
    if (name !== 'hands' && !refs.diggingItems.includes(name)) p.push(`brushes.${name} is not a digging tool item`)
    for (const k of Object.keys(b)) if (!BRUSH_KEYS.includes(k)) p.push(`brushes.${name}.${k} is not a brush key`)
    if (!SHAPES.includes(b.shape)) p.push(`brushes.${name}.shape "${b.shape}" is not one of ${SHAPES.join(', ')}`)
    if (!pos(b.radius)) p.push(`brushes.${name}.radius must be > 0`)
    else if (b.radius > d.radiusCap) p.push(`brushes.${name}.radius ${b.radius} is over radiusCap ${d.radiusCap}`)
    else if (pos(d.minRadius) && b.radius < d.minRadius) p.push(`brushes.${name}.radius ${b.radius} is under minRadius ${d.minRadius}`)
    if (!Array.isArray(b.ops)) p.push(`brushes.${name}.ops must be a list`)
    else {
      const ops = new Set()
      for (const op of b.ops) {
        if (!OPS.includes(op)) p.push(`brushes.${name}.ops "${op}" is not one of ${OPS.join(', ')}`)
        else if (ops.has(op)) p.push(`brushes.${name}.ops lists "${op}" twice`)
        ops.add(op)
      }
      if (!ops.has('dig')) p.push(`brushes.${name}.ops must include dig: every tool digs`)
      for (const op of SHAPING_OPS) {
        if (ops.has(op) && role !== 'shovel') p.push(`brushes.${name}.ops "${op}" is beyond ${role ? (role === 'hands' ? 'bare hands' : 'a ' + role) : 'an unknown tool'} (shaping is a shovel's)`)
        if (role === 'shovel' && !ops.has(op)) p.push(`brushes.${name}.ops must include ${op}: the shovel shapes the ground`)
      }
    }
    if (!Array.isArray(b.cuts) || !b.cuts.length) { p.push(`brushes.${name}.cuts must list at least one material`); continue }
    const allowed = role === 'pick' ? refs.natural : refs.soft
    const seen = new Set()
    for (const m of b.cuts) {
      if (seen.has(m)) p.push(`brushes.${name}.cuts lists "${m}" twice`)
      seen.add(m)
      if (!refs.natural.includes(m)) p.push(`brushes.${name}.cuts "${m}" is not a natural terrain material`)
      else if (!allowed.includes(m)) p.push(`brushes.${name}.cuts "${m}" is beyond a ${role} (${role === 'pick' ? 'soil, stone, metal' : 'soft ground only'})`)
    }
    // Coverage: everything a natural column can yield is dug by every tool of the right role.
    const need = role === 'pick' ? [...refs.biomeSoil, ...refs.rock] : refs.biomeSoil
    for (const m of need) if (!seen.has(m)) p.push(`brushes.${name}.cuts misses "${m}", which natural ground yields`)
  }
  for (const item of refs.diggingItems) if (!brushes[item]) p.push(`${item} is a digging tool with no brush`)
  const uv = isObj(d.unitVolume) ? d.unitVolume : {}
  if (!pos(uv.default)) p.push('unitVolume.default must be > 0')
  for (const [m, v] of Object.entries(uv.overrides || {})) {
    if (!refs.natural.includes(m) && !refs.wood.includes(m)) p.push(`unitVolume.overrides.${m} is not a natural terrain material or a wood`)
    if (!pos(v)) p.push(`unitVolume.overrides.${m} must be > 0`)
  }
  // Phase 370 — no dig floods the pack: the whole brush over the unit volume stays under its category's cap.
  const caps = isObj(d.maxItemsPerDig) ? d.maxItemsPerDig : {}
  for (const role of ['hands', ...DIG_CATEGORIES]) {
    const c = caps[role]
    if (!isObj(c) || !pos(c.novice) || !pos(c.cap)) p.push(`maxItemsPerDig.${role} must be { novice, cap }, numbers > 0`)
  }
  for (const [name, b] of Object.entries(brushes)) {
    const cap = caps[name === 'hands' ? 'hands' : refs.roles[name]]
    if (!isObj(b) || !Array.isArray(b.cuts) || !isObj(cap)) continue
    for (const [at, r] of [['novice', b.radius], ['cap', d.radiusCap]]) {
      for (const m of b.cuts) {
        const items = shapeVolume(b.shape, r) / ((uv.overrides || {})[m] ?? uv.default)
        if (items > cap[at]) p.push(`brushes.${name} gives ${items.toFixed(1)} ${m} a dig at ${r} m, over maxItemsPerDig ${cap[at]} (${at})`)
      }
    }
  }
  return p
}

function validateDigBrushes(d, refs) {
  const problems = digBrushesProblems(d, refs)
  if (problems.length) throw new Error('Dig brushes are invalid:\n  ' + problems.join('\n  '))
}

const DigBrushes = defineEntity({
  tags: ['world-system'],
  description:
    'Which brush a dig makes: bare hands and each shovel or pick have a shape, a radius and the materials they cut; ' +
    'Mining skill grows the radius up to a cap; the rim is blended; yield is removed volume over a unit volume per material.',
  goal: 'A dig moves a shovelful, not a slab, and the tool decides what it can cut (Phase 300)',
  fields: {
    id:                 { type: 'uuid', primaryKey: true },
    radiusCap:          { type: 'decimal', description: 'Largest brush radius in metres, skill growth included', defaultValue: RADIUS_CAP },
    skillRadiusPerTier: { type: 'decimal', description: 'Metres of brush radius added per Mining skill tier', defaultValue: SKILL_RADIUS_PER_TIER },
    blend:              { type: 'decimal', description: 'Default smooth-blend k in metres for the rim of a dig', defaultValue: BLEND },
    minRadius:          { type: 'decimal', description: 'Under this radius a dig is the single slab (one tile)', defaultValue: MIN_RADIUS },
    digSeconds:         { type: 'decimal', description: 'Work time of one brush dig in seconds at novice Mining, any tool (the tool sets the size); Mining tiers divide it (Phase 274)', defaultValue: DIG_SECONDS },
    fillMaterials:      { type: 'json', description: 'Loose natural materials a fill can spend from the pack, by volume at the unit volume (Phase 301)', defaultValue: FILL_MATERIALS },
    shapeSeconds:       { type: 'decimal', description: 'Work time of one fill, flatten or smooth hold in seconds at novice Mining; Mining tiers divide it (Phase 301)', defaultValue: SHAPE_SECONDS },
    smoothMaxSteps:     { type: 'integer', description: 'Most STEP_HEIGHT steps one smooth hold moves a column top toward its neighbours mean (Phase 301)', defaultValue: SMOOTH_MAX_STEPS },
    flattenToleranceSteps: { type: 'integer', description: 'Flatten leaves every column within this many STEP_HEIGHT steps of the target plane (Phase 301)', defaultValue: FLATTEN_TOLERANCE_STEPS },
    brushes:            { type: 'json', description: '{ hands | <tool item>: { shape: sphere|cylinder|box, radius, cuts: [material], ops: [dig|fill|flatten|smooth] } }', defaultValue: brushesTable() },
    unitVolume:         { type: 'json', description: '{ default: m3 per yielded unit, overrides: { <material>: m3 } }', defaultValue: unitVolumeTable() },
    maxItemsPerDig:     { type: 'json', description: 'Most items of one material one dig may give, by tool category: { hands | pick | shovel: { novice (the brush radius), cap (radiusCap) } } (Phase 370)', defaultValue: MAX_ITEMS_PER_DIG },
  },
})

module.exports = { RADIUS_CAP, SHAPES, OPS, digBrushesData, digBrushesRefs, digBrushesProblems, validateDigBrushes, DigBrushes }
