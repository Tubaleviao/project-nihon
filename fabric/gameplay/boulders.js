const { defineEntity } = require('@newel/core')
const digBrushes = require('./dig_brushes')

// Phase 303 — rock at hand. Boulders are small natural rock outcrops on the ground (natural ground, never placed
// blocks: they mesh smooth and the pick's brush cuts them). Per biome: how many per hectare, which host stone, and
// what share of them is Ferrite ore and what share plain stone; how big and what shape is per kind (Phase 360). Rocky mountains: above `rockyAboveMetres` a biome's topsoilDepth
// thins to zero, so high ground is host rock at the surface. Only a pick takes natural rock or ore (Phase 300's
// brushes already limit `cuts` of rock to the pick role; this table names the "needs a pick" notice key).
// The newcomer minimum (placed as natural-ground edits by the host the first time a newcomer spawns) is a ring round
// the spawn point: at least `minCount` boulders within `radiusMetres`.
//   Packing rule (decidable): the footprints of minCount boulders of the largest kind (a disc reaching that kind's
//   `sizeMaxMetres / 2` times its shape's `shapeReach`, plus half the 0.5 m gap the scatter keeps between boulders) fill
//   at most `MAX_PACKING` of the ring's disc, so the minimum can always be laid out without overlap.
//   Tutorial rule (validated here, proved by tools/check_tutorial.js): the ring's radius is at most the mine_stone marker radius, so a newcomer
//   standing at the spawn point always has at least `minCount` boulders inside the marker's search radius.
//   sizeMaxMetres is a boulder's DIAMETER. The cap rule: a kind's largest footprint reach (sizeMaxMetres / 2 x its
//   shape's `shapeReach`) and its tallest top (sizeMaxMetres x heightRatio + jagSteps steps) are each at most the dig
//   brush radiusCap, so a pick brush at the cap radius covers the whole boulder in one cut.
// Phase 360 — two kinds of boulder, each with its own size range, height and shape (`kinds`): Ferrite ore
//   (`ore`, bigger, blocky and jagged) and plain stone (`stone`, the biome's host rock, rounder). Each biome gives
//   each kind its share (`oreShare` + `stoneShare` = 1). The two shapes must differ, so they read apart at a glance;
//   their colour comes from the terrain materials whose `fills` name them (fabric/world/terrain_materials.js).
//   Water rule: a biome whose altitude ceiling is at or under sea level has density 0 and rockyAboveMetres null.
//   The rocky rule is altitude-only (the spec allows relief or altitude; relief is not modelled here).
// `host` is the plain stone a biome's stone boulders are made of (Phase 360: BouldersRules.stone_material). It is not
// OreField.host_material, the rock a deep dig yields, which is Ferrite in most biomes: before Phase 360 the scatter used
// that, so almost every boulder was ore.
const DENSITY_MAX = 200         // boulders per hectare: far past anything natural, a typo guard
const MAX_PACKING = 0.25        // share of a disc the largest boulders' footprints may fill
const NEWCOMER = { minCount: 6, minOreCount: 2, radiusMetres: 30 } // minOreCount: of those, at least this many are Ferrite (the pick, forge and later steps need it)
const ORE = 'Ferrite'
const NEEDS_PICK_KEY = 'hold.needs_pick' // locale/ui.csv: shown instead of a work bar on rock with hands or a shovel
const ROCK_FAMILIES = ['stone', 'metal']
const SHAPES = ['round', 'blocky']
// How far each shape's footprint reaches, in radii: a round boulder is a disc; a blocky one a superellipse
// |x|^4 + |y|^4 = 1, whose diagonal reaches 2^0.25 = 1.189 radii (BouldersRules.reach reads this).
const SHAPE_REACH = { round: 1.0, blocky: 1.19 }
const STEP_HEIGHT = 0.125       // metres: mirrors VoxelConsts.STEP_HEIGHT (one jag step); fabric holds no such constants
const JAG_MAX = 4               // steps (0.125 m each) a blocky boulder's top may jag up or down: a typo guard
// sizes in metres (diameter); heightRatio: height = size x heightRatio; jagSteps: per-tile seeded jag of the top.
const KINDS = {
  ore:   { sizeMinMetres: 1.4, sizeMaxMetres: 2.5, heightRatio: 0.55, shape: 'blocky', jagSteps: 1 },
  stone: { sizeMinMetres: 0.5, sizeMaxMetres: 1.5, heightRatio: 0.6,  shape: 'round',  jagSteps: 0 },
}

// density: boulders per hectare (10,000 m2); oreShare / stoneShare: 0..1 of boulders that are ore / plain stone
// (summing to 1; the scatter rolls ore at oreShare / (oreShare + stoneShare)); rockyAboveMetres: world Y above which topsoilDepth is 0 (null = never rocky); host: a natural stone material.
const row = (density, oreShare, host, rockyAboveMetres) =>
  ({ density, oreShare, stoneShare: Math.round((1 - oreShare) * 1000) / 1000, host, rockyAboveMetres })
const BIOMES = {
  TemperateForest:    row(6,  0.15, 'Ashite',    600),
  TemperateGrassland: row(8,  0.15, 'Ashite',    600),
  VolcanicBadlands:   row(20, 0.30, 'Ashite',    700),
  TwilightGrove:      row(8,  0.20, 'Lumenfite', 900),
  VoidRift:           row(12, 0.25, 'Ashite',    900),
  Ocean:              row(0,  0,    'Ashite',    null),
  Beach:              row(1,  0.05, 'Ashite',    null),
  Desert:             row(10, 0.20, 'Ashite',    500),
  Tundra:             row(10, 0.15, 'Ashite',    150),
  Alpine:             row(25, 0.20, 'Ashite',    250),
  Taiga:              row(8,  0.15, 'Ashite',    500),
  Savanna:            row(6,  0.15, 'Ashite',    600),
}

function bouldersData() {
  return JSON.parse(JSON.stringify({
    densityMax: DENSITY_MAX, maxPacking: MAX_PACKING, oreMaterial: ORE, needsPickKey: NEEDS_PICK_KEY,
    newcomer: NEWCOMER, kinds: KINDS, shapeReach: SHAPE_REACH, biomes: BIOMES,
  }))
}

const ref = (e, f) => e && e.fields && e.fields[f] ? e.fields[f].defaultValue : undefined

function bouldersRefs() {
  const biomes = require('../world/biomes')
  const world = require('../world/world').WorldSystem
  const work = require('./work')
  const built = new Set(Object.keys(require('../world/materials/built')))
  const rows = {}
  for (const [k, e] of Object.entries(biomes)) rows[k] = { altitude: ref(e, 'altitude') || null }
  const db = digBrushes.digBrushesData()
  const dbRefs = digBrushes.digBrushesRefs()
  const rock = Object.keys(work.FAMILIES).filter((m) => ROCK_FAMILIES.includes(work.FAMILIES[m]) && !built.has(m))
  const stone = rock.filter((m) => work.FAMILIES[m] === 'stone')
  // Phase 360: block materials some terrain material draws as a natural-ground fill (`fills`).
  const filled = new Set()
  for (const m of Object.values(require('../world/terrain_materials').TERRAIN_MATERIALS)) for (const f of ref(m, 'fills') || []) filled.add(f)
  // Which brushes cut rock, and the role of each (hands, pick, shovel).
  const brushRoles = {}
  for (const [name, b] of Object.entries(db.brushes)) brushRoles[name] = { role: dbRefs.roles[name] || 'hands', cuts: b.cuts }
  return {
    biomes: rows, rock, stone, brushRoles, filled, stepHeight: STEP_HEIGHT,
    brushRadiusCap: db.radiusCap, shapes: SHAPES, jagMax: JAG_MAX,
    seaLevel: ref(world, 'seaLevel'), maxHeight: ref(world, 'maxHeight'),
    // Phase 262 newcomer ground: the resource radius around a spawn point bounds the ring.
    groundResourceRadius: require('./newcomer_grounds').newcomerGroundsData().resourceRadiusMetres,
    // Phase 261 grounds sit in these biomes only: the newcomer ring's boulders come from them.
    groundBiomes: require('./newcomer_grounds').newcomerGroundsData().biomes,
    // Radius of the tutorial's mine_stone marker (lazy: tutorial.js reads boulders.js at call time too).
    tutorialMarkerRadius: ((require('./tutorial').STEPS.find((s) => s.id === 'mine_stone') || {}).marker || {}).radiusMetres,
  }
}

/** Problems with the boulders table, as strings. */
function bouldersProblems(d, refs) {
  const p = []
  const num = (v) => typeof v === 'number' && Number.isFinite(v)
  if (!d || typeof d !== 'object') return ['boulders must be an object']
  if (!(num(d.densityMax) && d.densityMax > 0)) p.push('densityMax must be a number > 0')
  if (!(num(d.maxPacking) && d.maxPacking > 0 && d.maxPacking <= 0.5)) p.push('maxPacking must be in (0, 0.5]')
  if (!refs.rock.includes(d.oreMaterial)) p.push(`oreMaterial "${d.oreMaterial}" is not a natural rock or ore material`)
  if (typeof d.needsPickKey !== 'string' || !/^[a-z_]+(\.[a-z_]+)+$/.test(d.needsPickKey)) p.push('needsPickKey must be a dotted catalog key')
  if (refs.catalog) for (const [loc, keys] of Object.entries(refs.catalog)) if (!keys.has(d.needsPickKey)) p.push(`catalog ${loc} has no key ${d.needsPickKey}`)
  // Only a pick takes natural rock or ore: no brush of another role cuts any rock material.
  for (const [name, b] of Object.entries(refs.brushRoles || {})) {
    if (b.role !== 'pick') for (const m of b.cuts) if (refs.rock.includes(m)) p.push(`brush ${name} (${b.role}) cuts ${m}: only a pick takes natural rock or ore`)
  }
  // Phase 360 — the two kinds: sizes under the cap, a known shape, and shapes that differ.
  const shapes = refs.shapes || SHAPES
  const sr = d.shapeReach && typeof d.shapeReach === 'object' ? d.shapeReach : {}
  for (const sh of shapes) if (!(num(sr[sh]) && sr[sh] >= 1)) p.push(`shapeReach.${sh} must be a number >= 1`)
  if (num(sr.blocky) && sr.blocky < Math.pow(2, 0.25) - 0.005) p.push(`shapeReach.blocky ${sr.blocky} is under 2^0.25: a blocky corner would reach past it`)
  const filled = refs.filled
  if (filled && !filled.has(d.oreMaterial)) p.push(`oreMaterial "${d.oreMaterial}" is in no terrain material's fills: an ore boulder would be drawn as dug soil`)
  const ks = d.kinds && typeof d.kinds === 'object' ? d.kinds : {}
  if (!d.kinds || typeof d.kinds !== 'object') p.push('kinds must be an object')
  for (const k of Object.keys(ks)) if (!['ore', 'stone'].includes(k)) p.push(`kinds.${k}: unknown kind (ore or stone)`)
  for (const k of ['ore', 'stone']) {
    const b = ks[k]
    const at = `kinds.${k}`
    if (!b || typeof b !== 'object') { p.push(`${at} is missing`); continue }
    const sizeOk = num(b.sizeMinMetres) && b.sizeMinMetres > 0 && num(b.sizeMaxMetres) && b.sizeMaxMetres > 0
    if (!sizeOk) p.push(`${at}: sizeMinMetres and sizeMaxMetres must be numbers > 0`)
    else {
      if (b.sizeMinMetres > b.sizeMaxMetres) p.push(`${at}: sizeMinMetres ${b.sizeMinMetres} is over sizeMaxMetres ${b.sizeMaxMetres}`)
      // A boulder is natural ground the pick's brush cuts: one brush at the cap radius takes the whole of it.
      const reach = (b.sizeMaxMetres / 2) * (num(sr[b.shape]) ? sr[b.shape] : 1)
      if (reach > refs.brushRadiusCap + 1e-9) p.push(`${at}.sizeMaxMetres ${b.sizeMaxMetres} (${b.shape}) reaches ${reach.toFixed(3)} m, over the dig brush radius cap ${refs.brushRadiusCap}`)
      const top = b.sizeMaxMetres * (num(b.heightRatio) ? b.heightRatio : 0) + (Number.isInteger(b.jagSteps) ? b.jagSteps : 0) * (refs.stepHeight || STEP_HEIGHT)
      if (top > refs.brushRadiusCap + 1e-9) p.push(`${at}: its tallest top ${top.toFixed(3)} m is over the dig brush radius cap ${refs.brushRadiusCap}`)
    }
    if (!(num(b.heightRatio) && b.heightRatio > 0 && b.heightRatio <= 1)) p.push(`${at}.heightRatio must be in (0, 1], got ${b.heightRatio}`)
    if (!(refs.shapes || SHAPES).includes(b.shape)) p.push(`${at}.shape "${b.shape}" is not one of ${(refs.shapes || SHAPES).join(', ')}`)
    if (!(Number.isInteger(b.jagSteps) && b.jagSteps >= 0 && b.jagSteps <= (refs.jagMax || JAG_MAX))) p.push(`${at}.jagSteps must be an integer in 0..${refs.jagMax || JAG_MAX}, got ${b.jagSteps}`)
  }
  if (ks.ore && ks.stone && ks.ore.shape === ks.stone.shape) p.push(`kinds.ore and kinds.stone share the shape "${ks.ore.shape}": the two must look different`)
  const n = d.newcomer || {}
  const bs = d.biomes && typeof d.biomes === 'object' ? d.biomes : {}
  if (!d.biomes || typeof d.biomes !== 'object') p.push('biomes must be an object')
  for (const [name, b] of Object.entries(bs)) {
    const at = `biomes.${name}`
    if (!refs.biomes[name]) { p.push(`${at}: unknown biome`); continue }
    if (!b || typeof b !== 'object') { p.push(`${at} must be an object`); continue }
    if (!(num(b.density) && b.density >= 0)) p.push(`${at}.density must be a number >= 0, got ${b.density}`)
    else if (b.density > d.densityMax) p.push(`${at}.density ${b.density} is over densityMax ${d.densityMax}`)
    if (!(num(b.oreShare) && b.oreShare >= 0 && b.oreShare <= 1)) p.push(`${at}.oreShare must be in [0, 1], got ${b.oreShare}`)
    if (!(num(b.stoneShare) && b.stoneShare >= 0 && b.stoneShare <= 1)) p.push(`${at}.stoneShare must be in [0, 1], got ${b.stoneShare}`)
    else if (num(b.oreShare) && Math.abs(b.oreShare + b.stoneShare - 1) > 1e-6) p.push(`${at}: oreShare ${b.oreShare} and stoneShare ${b.stoneShare} must sum to 1`)
    if (!refs.stone.includes(b.host)) p.push(`${at}.host "${b.host}" is not a natural stone material`)
    else if (filled && b.density > 0 && !filled.has(b.host)) p.push(`${at}.host "${b.host}" is in no terrain material's fills: its stone boulders would be drawn as dug soil`)
    const alt0 = refs.biomes[name].altitude
    if (alt0 && alt0.max <= refs.seaLevel) {
      if (b.density !== 0) p.push(`${at}: underwater biome must have density 0, got ${b.density}`)
      if (b.rockyAboveMetres !== null) p.push(`${at}: underwater biome must have rockyAboveMetres null`)
    }
    if (b.rockyAboveMetres !== null) {
      const r = b.rockyAboveMetres, alt = refs.biomes[name].altitude
      if (!(num(r) && r > refs.seaLevel && r < refs.maxHeight)) p.push(`${at}.rockyAboveMetres must be null or in (${refs.seaLevel}, ${refs.maxHeight}), got ${r}`)
      else if (alt && !(r < alt.max)) p.push(`${at}.rockyAboveMetres ${r} is above the biome's altitude ceiling ${alt.max}: no ground would be rocky`)
      else if (alt && r < alt.min) p.push(`${at}.rockyAboveMetres ${r} is below the biome's altitude floor ${alt.min}: the whole biome would be bare rock`)
    }
  }
  for (const k of Object.keys(refs.biomes)) if (!bs[k]) p.push(`biomes.${k} is missing`)
  // Newcomer minimum.
  if (!(Number.isInteger(n.minCount) && n.minCount >= 1)) p.push('newcomer.minCount must be an integer >= 1')
  if (!(num(n.radiusMetres) && n.radiusMetres > 0)) p.push('newcomer.radiusMetres must be a number > 0')
  else if (n.radiusMetres > refs.groundResourceRadius) p.push(`newcomer.radiusMetres ${n.radiusMetres} is over the newcomer ground's resource radius ${refs.groundResourceRadius}`)
  if (!(Number.isInteger(n.minOreCount) && n.minOreCount >= 1)) p.push('newcomer.minOreCount must be an integer >= 1')
  else if (Number.isInteger(n.minCount) && n.minOreCount > n.minCount) p.push(`newcomer.minOreCount ${n.minOreCount} is over minCount ${n.minCount}`)
  // Tutorial rule: a newcomer at the spawn point has the ring inside the mine_stone marker's search radius.
  if (num(n.radiusMetres) && num(refs.tutorialMarkerRadius) && n.radiusMetres > refs.tutorialMarkerRadius) p.push(`newcomer.radiusMetres ${n.radiusMetres} is over the tutorial mine_stone marker radius ${refs.tutorialMarkerRadius}`)
  // The ring's boulders come from the newcomer grounds' biomes: they must hold boulders, some of them ore.
  for (const g of refs.groundBiomes || []) {
    const b = bs[g]
    if (b && num(b.density) && !(b.density > 0)) p.push(`biomes.${g}: a newcomer ground biome needs density > 0`)
    if (b && num(b.oreShare) && !(b.oreShare > 0)) p.push(`biomes.${g}: a newcomer ground biome needs oreShare > 0 for the ring's ore`)
  }
  if (Number.isInteger(n.minCount) && num(n.radiusMetres) && n.radiusMetres > 0) {
    // Largest footprint of either kind the ring can place: its reach plus half the scatter's 0.5 m gap.
    const reaches = Object.values(ks).filter((b) => b && num(b.sizeMaxMetres)).map((b) => (b.sizeMaxMetres / 2) * (num(sr[b.shape]) ? sr[b.shape] : 1) + 0.25)
    const footR = reaches.length ? Math.max(...reaches) : 0
    const big = +(footR * 2).toFixed(2)
    const foot = n.minCount * Math.PI * footR ** 2
    const disc = Math.PI * n.radiusMetres ** 2
    if (num(d.maxPacking) && foot > d.maxPacking * disc) p.push(`newcomer.minCount ${n.minCount} boulders of ${big} m cover ${foot.toFixed(1)} m2, over ${d.maxPacking} of the ${disc.toFixed(1)} m2 within ${n.radiusMetres} m: the ring cannot hold them`)
  }
  return p
}

function validateBoulders(d, refs) {
  const problems = bouldersProblems(d, refs)
  if (problems.length) throw new Error('Boulders are invalid:\n  ' + problems.join('\n  '))
}

const Boulders = defineEntity({
  tags: ['world-system'],
  description:
    'Natural rock at hand: boulders on the ground per biome (density per hectare, host rock, ore and stone shares), ' +
    'two kinds with their own size range and shape (Ferrite ore bigger and blocky, plain stone rounder), ' +
    'a minimum count round a newcomer spawn, and the altitude above which a biome has no topsoil. Only a pick takes rock or ore.',
  goal: 'A new player finds rock to mine without digging a pit to a vein (Phase 303)',
  fields: {
    id:           { type: 'uuid', primaryKey: true },
    densityMax:   { type: 'decimal', description: 'Largest boulders per hectare any biome may have', defaultValue: DENSITY_MAX },
    maxPacking:   { type: 'decimal', description: 'Share of the newcomer ring the minimum count of largest boulders may cover', defaultValue: MAX_PACKING },
    oreMaterial:  { type: 'string', description: 'The ore a boulder\'s ore share is made of', defaultValue: ORE },
    needsPickKey: { type: 'string', description: 'Catalog key shown when hands or a shovel hold on rock or ore', defaultValue: NEEDS_PICK_KEY },
    newcomer:     { type: 'json', description: '{ minCount, minOreCount, radiusMetres }: at least minCount boulders (minOreCount of them Ferrite) within radiusMetres of a newcomer spawn point', defaultValue: NEWCOMER },
    shapeReach:   { type: 'json', description: '{ round|blocky: radii }: how far each boulder shape\'s footprint reaches from its centre (Phase 360)', defaultValue: SHAPE_REACH },
    kinds:        { type: 'json', description: '{ ore|stone: { sizeMinMetres, sizeMaxMetres, heightRatio, shape round|blocky, jagSteps } }: each kind\'s size range (diameter), height and shape (Phase 360)', defaultValue: KINDS },
    biomes:       { type: 'json', description: '{ <biome>: { density per hectare, oreShare 0..1, stoneShare 0..1 (summing to 1), host stone, rockyAboveMetres|null } }', defaultValue: BIOMES },
  },
})

module.exports = { DENSITY_MAX, KINDS, SHAPES, NEEDS_PICK_KEY, bouldersData, bouldersRefs, bouldersProblems, validateBoulders, Boulders }
