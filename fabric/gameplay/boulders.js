const { defineEntity } = require('@newel/core')
const digBrushes = require('./dig_brushes')

// Phase 303 — rock at hand. Boulders are small natural rock outcrops on the ground (natural ground, never placed
// blocks: they mesh smooth and the pick's brush cuts them). Per biome: how many per hectare, how big, which host
// rock, and what share of them is Ferrite ore. Rocky mountains: above `rockyAboveMetres` a biome's topsoilDepth
// thins to zero, so high ground is host rock at the surface. Only a pick takes natural rock or ore (Phase 300's
// brushes already limit `cuts` of rock to the pick role; this table names the "needs a pick" notice key).
// The newcomer minimum (placed as natural-ground edits by the host the first time a newcomer spawns) is a ring round
// the spawn point: at least `minCount` boulders within `radiusMetres`.
//   Packing rule (decidable): the footprints of minCount boulders of the largest size (circle of diameter
//   `sizeMaxMetres`) fill at most `MAX_PACKING` of the ring's disc, so the minimum can always be laid out without overlap.
//   Tutorial rule (validated here, proved by tools/check_tutorial.js): the ring's radius is at most the mine_stone marker radius, so a newcomer
//   standing at the spawn point always has at least `minCount` boulders inside the marker's search radius.
//   sizeMaxMetres is a boulder's DIAMETER. The cap rule (sizeMaxMetres <= the dig brush radiusCap) is deliberately
//   conservative: a pick brush at the cap radius would cover the whole boulder in one cut, so no boulder is bigger
//   than one brush can take.
//   Water rule: a biome whose altitude ceiling is at or under sea level has density 0 and rockyAboveMetres null.
//   The rocky rule is altitude-only (the spec allows relief or altitude; relief is not modelled here).
// Host rock per biome mirrors OreField.host_material (GDScript BIOME_BIAS); the runtime PR's tests keep them equal.
const DENSITY_MAX = 200         // boulders per hectare: far past anything natural, a typo guard
const MAX_PACKING = 0.25        // share of a disc the largest boulders' footprints may fill
const NEWCOMER = { minCount: 6, minOreCount: 2, radiusMetres: 30 } // minOreCount: of those, at least this many are Ferrite (the pick, forge and later steps need it)
const ORE = 'Ferrite'
const NEEDS_PICK_KEY = 'hold.needs_pick' // locale/ui.csv: shown instead of a work bar on rock with hands or a shovel
const ROCK_FAMILIES = ['stone', 'metal']

// density: boulders per hectare (10,000 m2); size: metres (diameter); oreShare: 0..1 of boulders that are ore;
// rockyAboveMetres: world Y above which topsoilDepth is 0 (null = never rocky); host: a natural stone material.
const row = (density, oreShare, host, rockyAboveMetres, sizeMinMetres = 0.5, sizeMaxMetres = 1.5) =>
  ({ density, sizeMinMetres, sizeMaxMetres, oreShare, host, rockyAboveMetres })
const BIOMES = {
  TemperateForest:    row(6,  0.15, 'Ashite',    600),
  TemperateGrassland: row(8,  0.15, 'Ashite',    600),
  VolcanicBadlands:   row(20, 0.30, 'Ashite',    300),
  TwilightGrove:      row(8,  0.20, 'Lumenfite', 400),
  VoidRift:           row(12, 0.25, 'Ashite',    300),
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
    newcomer: NEWCOMER, biomes: BIOMES,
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
  // Which brushes cut rock, and the role of each (hands, pick, shovel).
  const brushRoles = {}
  for (const [name, b] of Object.entries(db.brushes)) brushRoles[name] = { role: dbRefs.roles[name] || 'hands', cuts: b.cuts }
  return {
    biomes: rows, rock, stone, brushRoles,
    brushRadiusCap: db.radiusCap,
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
  const n = d.newcomer || {}
  const bs = d.biomes && typeof d.biomes === 'object' ? d.biomes : {}
  if (!d.biomes || typeof d.biomes !== 'object') p.push('biomes must be an object')
  for (const [name, b] of Object.entries(bs)) {
    const at = `biomes.${name}`
    if (!refs.biomes[name]) { p.push(`${at}: unknown biome`); continue }
    if (!b || typeof b !== 'object') { p.push(`${at} must be an object`); continue }
    if (!(num(b.density) && b.density >= 0)) p.push(`${at}.density must be a number >= 0, got ${b.density}`)
    else if (b.density > d.densityMax) p.push(`${at}.density ${b.density} is over densityMax ${d.densityMax}`)
    const sizeOk = num(b.sizeMinMetres) && b.sizeMinMetres > 0 && num(b.sizeMaxMetres) && b.sizeMaxMetres > 0
    if (!sizeOk) p.push(`${at}: sizeMinMetres and sizeMaxMetres must be numbers > 0`)
    else {
      if (b.sizeMinMetres > b.sizeMaxMetres) p.push(`${at}: sizeMinMetres ${b.sizeMinMetres} is over sizeMaxMetres ${b.sizeMaxMetres}`)
      // A boulder is natural ground the pick's brush cuts: its largest size may not pass the dig brush radius cap.
      if (b.sizeMaxMetres > refs.brushRadiusCap) p.push(`${at}.sizeMaxMetres ${b.sizeMaxMetres} is over the dig brush radius cap ${refs.brushRadiusCap}`)
    }
    if (!(num(b.oreShare) && b.oreShare >= 0 && b.oreShare <= 1)) p.push(`${at}.oreShare must be in [0, 1], got ${b.oreShare}`)
    if (!refs.stone.includes(b.host)) p.push(`${at}.host "${b.host}" is not a natural stone material`)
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
    // Largest boulder any newcomer-ground biome can place; the footprint is a disc of that diameter.
    const sizes = Object.entries(bs).filter(([k, b]) => b && num(b.sizeMaxMetres) && (!refs.groundBiomes || refs.groundBiomes.includes(k))).map(([, b]) => b.sizeMaxMetres)
    const big = sizes.length ? Math.max(...sizes) : 0
    const foot = n.minCount * Math.PI * (big / 2) ** 2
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
    'Natural rock at hand: small boulders on the ground per biome (density per hectare, size range, host rock, ore share), ' +
    'a minimum count round a newcomer spawn, and the altitude above which a biome has no topsoil. Only a pick takes rock or ore.',
  goal: 'A new player finds rock to mine without digging a pit to a vein (Phase 303)',
  fields: {
    id:           { type: 'uuid', primaryKey: true },
    densityMax:   { type: 'decimal', description: 'Largest boulders per hectare any biome may have', defaultValue: DENSITY_MAX },
    maxPacking:   { type: 'decimal', description: 'Share of the newcomer ring the minimum count of largest boulders may cover', defaultValue: MAX_PACKING },
    oreMaterial:  { type: 'string', description: 'The ore a boulder\'s ore share is made of', defaultValue: ORE },
    needsPickKey: { type: 'string', description: 'Catalog key shown when hands or a shovel hold on rock or ore', defaultValue: NEEDS_PICK_KEY },
    newcomer:     { type: 'json', description: '{ minCount, minOreCount, radiusMetres }: at least minCount boulders (minOreCount of them Ferrite) within radiusMetres of a newcomer spawn point', defaultValue: NEWCOMER },
    biomes:       { type: 'json', description: '{ <biome>: { density per hectare, sizeMinMetres, sizeMaxMetres, oreShare 0..1, host stone, rockyAboveMetres|null } }', defaultValue: BIOMES },
  },
})

module.exports = { DENSITY_MAX, NEEDS_PICK_KEY, bouldersData, bouldersRefs, bouldersProblems, validateBoulders, Boulders }
