const { defineEntity } = require('@newel/core')

// Phase 234 — boats. A raft and a boat are placeable vehicles: placed on water deeper than their draft, owned by the
// player who placed them (structure ownership, Phase 205), boarded through the mount flow (Phase 216) and driven by
// the host. This table holds what each one can do; the items (items/vehicles.js) and their recipes and technologies
// (recipes/vehicles.js, technology/index.js) hold what it is made of and how it is unlocked.
//
// SPEEDS         metres per second, like the runtime (src/player/player_slice.gd SPEED 4.5, SWIM_SPEED_FACTOR 0.6).
// SWIM_SPEED     swimming is the player's base speed times SWIM_SPEED_FACTOR; a vehicle must be faster than it.
// VEHICLES       { <id>: { item, recipe, technology, tier, waterSpeed, seats, durability, draftMetres, wearPerKm } }.
//                The draft is the depth of water the vehicle needs; ground shallower than it beaches (stops) it.
//                wearPerKm is the durability lost per kilometre crossed.
// OWNERSHIP      'structure': the placer owns the vehicle (Phase 205).
// INPUT          'mount': driven through the Phase 216 mount flow, host-authoritative.
// BEACH          'stop': ground shallower than the draft stops the vehicle.
// PICK_UP        'item': picking a vehicle up returns its item, keeping its durability.
// PERSIST        what is saved with the world: position, heading, durability and owner.
// REFUSALS       the locale keys the host refuses with; the client renders them in the reader's locale.

const SWIM_SPEED_FACTOR = 0.6
const BOARD_REACH_RANGE = [0, 8]
const SEATS_RANGE = [1, 8]
const WATER_SPEED_MAX = 15
const DRAFT_MAX = 3
const LOCALE_KEY = /^[a-z_]+\.[a-z_.]+$/
const REQUIRED_REFUSALS = ['too_shallow', 'on_land', 'full', 'out_of_reach', 'not_owner', 'occupied']

// The player's base speed, read from the player entity so the swimming speed follows it.
function swimSpeed() {
  const base = require('./player').PlayerCharacter.fields.baseSpeed.defaultValue
  return Math.round(base * SWIM_SPEED_FACTOR * 100) / 100
}

const VEHICLES = {
  raft: { item: 'Raft', recipe: 'RecipeRaft', technology: 'TechBasicCarpentry', tier: 'novice',
          waterSpeed: 3.6, seats: 2, durability: 200, draftMetres: 0.3, wearPerKm: 2 },
  boat: { item: 'Boat', recipe: 'RecipeBoat', technology: 'TechBoatbuilding', tier: 'journeyman',
          waterSpeed: 6.0, seats: 4, durability: 800, draftMetres: 0.8, wearPerKm: 1 },
}

const LABELS = { board: 'vehicle.board', disembark: 'vehicle.disembark', pick_up: 'vehicle.pick_up', seats: 'vehicle.seats', durability: 'vehicle.durability' }

const REFUSALS = {
  too_shallow:  'vehicle.refuse.too_shallow',
  on_land:      'vehicle.refuse.on_land',
  full:         'vehicle.refuse.full',
  out_of_reach: 'vehicle.refuse.out_of_reach',
  not_owner:    'vehicle.refuse.not_owner',
  occupied:     'vehicle.refuse.occupied',
}

const OWNERSHIP = 'structure'
const INPUT = 'mount'
const BEACH = 'stop'
const PICK_UP = 'item'
const PERSIST = ['position', 'heading', 'durability', 'owner']
const BOARD_REACH_METRES = 4

function vehiclesData() {
  return JSON.parse(JSON.stringify({
    swimSpeed: swimSpeed(),
    boardReachMetres: BOARD_REACH_METRES,
    ownership: OWNERSHIP,
    input: INPUT,
    beach: BEACH,
    pickUp: PICK_UP,
    persist: PERSIST.slice(),
    vehicles: VEHICLES,
    labels: LABELS,
    refusals: REFUSALS,
  }))
}

const def = (e, field) => (e && e.fields && e.fields[field] ? e.fields[field].defaultValue : undefined)

// The fabric's items, recipes, technologies and tiers, in the plain shape the validator reads.
function vehiclesRefs() {
  const { SKILL_TIERS } = require('./skills/shared')
  const items = require('./items')
  const recipes = require('./recipes')
  const technology = require('./technology')
  const itemRefs = {}
  for (const [k, e] of Object.entries(items)) if (e && e.tags) itemRefs[k] = { tags: e.tags, durability: def(e, 'durability') }
  const recipeRefs = {}
  for (const [k, e] of Object.entries(recipes)) {
    const r = def(e, 'recipe')
    if (r) recipeRefs[k] = r
  }
  const techRefs = {}
  for (const [k, e] of Object.entries(technology)) {
    const t = def(e, 'tech')
    if (t) techRefs[k] = { unlocks: t.unlocks || [], requires: t.requires || [] }
  }
  return { items: itemRefs, recipes: recipeRefs, techs: techRefs, tiers: SKILL_TIERS.slice() }
}

// The highest skill-guard tier of a recipe, by the order of the tiers list (undefined when it has no guards).
function highestGuardTier(recipe, tiers) {
  let top
  for (const g of recipe.skillGuards || []) {
    if (top === undefined || tiers.indexOf(g.tier) > tiers.indexOf(top)) top = g.tier
  }
  return top
}

const isObj = (v) => v !== null && typeof v === 'object' && !Array.isArray(v)
const isNum = (v) => typeof v === 'number' && Number.isFinite(v)

function vehiclesProblems(d, refs) {
  const p = []
  if (!isNum(d.swimSpeed) || d.swimSpeed <= 0) p.push(`swimSpeed must be a positive number, got ${d.swimSpeed}`)
  if (!isObj(d.vehicles) || Object.keys(d.vehicles).length === 0) p.push('vehicles must name at least one vehicle')
  const owners = new Map()
  for (const [id, v] of Object.entries(isObj(d.vehicles) ? d.vehicles : {})) {
    if (!/^[a-z][a-z0-9_]*$/.test(id)) p.push(`${id}: vehicle id must be lower_snake`)
    if (!isObj(v)) { p.push(`${id}: vehicle must be an object`); continue }
    if (!Number.isInteger(v.seats) || v.seats < SEATS_RANGE[0] || v.seats > SEATS_RANGE[1]) {
      p.push(`${id}: seats must be an integer from ${SEATS_RANGE[0]} to ${SEATS_RANGE[1]}, got ${v.seats}`)
    }
    if (!isNum(v.waterSpeed)) p.push(`${id}: waterSpeed must be a number, got ${v.waterSpeed}`)
    else {
      if (isNum(d.swimSpeed) && v.waterSpeed <= d.swimSpeed) p.push(`${id}: waterSpeed must be faster than swimming (${d.swimSpeed} m/s)`)
      if (v.waterSpeed > WATER_SPEED_MAX) p.push(`${id}: waterSpeed must be at most ${WATER_SPEED_MAX} m/s, got ${v.waterSpeed}`)
    }
    if (!Number.isInteger(v.durability) || v.durability <= 0) p.push(`${id}: durability must be a positive integer, got ${v.durability}`)
    if (!isNum(v.draftMetres) || v.draftMetres <= 0 || v.draftMetres > DRAFT_MAX) {
      p.push(`${id}: draftMetres must be above 0 and at most ${DRAFT_MAX}, got ${v.draftMetres}`)
    }
    if (!isNum(v.wearPerKm) || v.wearPerKm < 0) p.push(`${id}: wearPerKm must be 0 or more, got ${v.wearPerKm}`)
    if (!refs.tiers.includes(v.tier)) p.push(`${id}: tier must be one of ${refs.tiers.join(', ')}, got ${v.tier}`)
    const item = refs.items[v.item]
    if (!item) p.push(`${id}: item "${v.item}" is not an item`)
    else {
      if (!(item.tags || []).includes('vehicle')) p.push(`${id}: item "${v.item}" is not tagged vehicle`)
      if (item.durability !== undefined && v.durability !== item.durability) {
        p.push(`${id}: durability ${v.durability} does not match item ${v.item} (${item.durability})`)
      }
    }
    const recipe = refs.recipes[v.recipe]
    if (!recipe) p.push(`${id}: recipe "${v.recipe}" does not exist`)
    else {
      if (!(recipe.outputs || []).some((o) => o.item === v.item)) p.push(`${id}: recipe ${v.recipe} does not output ${v.item}`)
      const top = highestGuardTier(recipe, refs.tiers)
      if (top && v.tier !== top) p.push(`${id}: tier ${v.tier} does not match recipe ${v.recipe}'s highest skill guard (${top})`)
    }
    const tech = refs.techs[v.technology]
    if (!tech) p.push(`${id}: technology "${v.technology}" does not exist`)
    else if (!tech.unlocks.includes(v.recipe)) p.push(`${id}: technology ${v.technology} does not unlock ${v.recipe}`)
    if (owners.has(v.item)) p.push(`${id} and ${owners.get(v.item)} share item ${v.item}: one item is one vehicle`)
    else owners.set(v.item, id)
  }
  for (const item of Object.keys(refs.items)) {
    if (refs.items[item].tags.includes('vehicle') && !owners.has(item)) p.push(`${item} is tagged vehicle but has no row`)
  }
  if (!isNum(d.boardReachMetres) || d.boardReachMetres <= BOARD_REACH_RANGE[0] || d.boardReachMetres > BOARD_REACH_RANGE[1]) {
    p.push(`boardReachMetres must be above ${BOARD_REACH_RANGE[0]} and at most ${BOARD_REACH_RANGE[1]}, got ${d.boardReachMetres}`)
  }
  if (d.ownership !== 'structure') p.push(`ownership must be "structure" (the placer owns it), got ${d.ownership}`)
  if (d.input !== 'mount') p.push(`input must be "mount" (the Phase 216 mount flow), got ${d.input}`)
  if (d.beach !== 'stop') p.push(`beach must be "stop" (shallow ground stops it), got ${d.beach}`)
  if (d.pickUp !== 'item') p.push(`pickUp must be "item" (picking it up returns the item), got ${d.pickUp}`)
  const persist = Array.isArray(d.persist) ? d.persist : []
  for (const f of ['position', 'heading', 'durability', 'owner']) {
    if (!persist.includes(f)) p.push(`persist must include ${f}`)
  }
  for (const [k, v] of Object.entries(isObj(d.labels) ? d.labels : {})) {
    if (typeof v !== 'string' || !LOCALE_KEY.test(v)) p.push(`labels.${k} ${JSON.stringify(v)} is not a locale key`)
  }
  if (!isObj(d.labels)) p.push('labels must be { label: locale key }')
  if (!isObj(d.refusals)) p.push('refusals must be { reason: locale key }')
  else {
    for (const [k, v] of Object.entries(d.refusals)) {
      if (typeof v !== 'string' || !LOCALE_KEY.test(v)) p.push(`refusals.${k} ${JSON.stringify(v)} is not a locale key`)
    }
    for (const k of REQUIRED_REFUSALS) {
      if (!Object.hasOwn(d.refusals, k)) p.push(`refusals has no ${k}: every refusal needs a key`)
    }
  }
  return p
}

function validateVehicles(d, refs) {
  const problems = vehiclesProblems(d, refs)
  if (problems.length) throw new Error('Vehicles are invalid:\n  ' + problems.join('\n  '))
}

const Vehicles = defineEntity({
  tags: ['world-system'],
  description:
    'Boats (Phase 234): a raft (early, two seats, wood and fibre) and a boat (later, four seats, planks and nails). ' +
    'A vehicle is placed on water deeper than its draft, owned by the player who placed it, boarded through the mount ' +
    'flow and driven by the host. Ground shallower than its draft stops it. Speeds are metres per second; swimming is ' +
    'the player\'s base speed times ' + SWIM_SPEED_FACTOR + ', and a vehicle must be faster than that. Picking a ' +
    'vehicle up returns its item with its durability.',
  goal: 'Cross lakes, rivers and the sea without walking the shore',
  fields: {
    id:               { type: 'uuid', primaryKey: true },
    swimSpeed:        { type: 'decimal', description: 'Swimming speed, m/s: the player\'s base speed times the swim factor', defaultValue: swimSpeed() },
    boardReachMetres: { type: 'decimal', description: 'How near a player must be to board, metres', defaultValue: BOARD_REACH_METRES },
    vehicles:         { type: 'json', description: '{ <id>: { item, recipe, technology, tier, waterSpeed, seats, durability, draftMetres, wearPerKm } }', defaultValue: VEHICLES },
    labels:           { type: 'json', description: 'Locale keys for the board, disembark, pick-up, seats and durability labels', defaultValue: LABELS },
    refusals:         { type: 'json', description: 'Locale keys the host refuses with: too_shallow, on_land, full, out_of_reach, not_owner, occupied', defaultValue: REFUSALS },
    ownership:        { type: 'string', description: 'Who owns a placed vehicle: "structure" (the placer, Phase 205)', defaultValue: OWNERSHIP },
    input:            { type: 'string', description: 'How a player drives it: "mount" (the Phase 216 mount flow, host-authoritative)', defaultValue: INPUT },
    beach:            { type: 'string', description: 'Shallow ground: "stop" (the vehicle stops at the shore)', defaultValue: BEACH },
    pickUp:           { type: 'string', description: 'Picking it up: "item" (returns the item, keeping its durability)', defaultValue: PICK_UP },
    persist:          { type: 'json', description: 'What is saved with the world: position, heading, durability, owner', defaultValue: PERSIST },
  },
  behaviors: {
    board: {
      description: 'A player boards a seat of a placed vehicle',
      rules: [
        'Refused beyond boardReachMetres (refusals.out_of_reach)',
        'Refused when every seat is taken (refusals.full)',
      ],
      auth: { roles: ['maintainer'] },
    },
    disembark: {
      description: 'A rider leaves the vehicle',
      rules: [
        'Leaves only onto shore or shallow water next to the vehicle; otherwise the vehicle stays where it is',
      ],
      auth: { roles: ['maintainer'] },
    },
    pickUp: {
      description: 'The owner picks a placed vehicle up and gets its item back with its durability',
      rules: [
        'Refused for a non-owner (refusals.not_owner)',
        'Refused while anyone is aboard (refusals.occupied)',
      ],
      auth: { roles: ['maintainer'] },
    },
    place: {
      description: 'Place a vehicle item on water',
      rules: [
        'Refused on land (refusals.on_land)',
        'Refused on water shallower than the draft (refusals.too_shallow)',
      ],
      auth: { roles: ['maintainer'] },
    },
    drive: {
      description: 'The host moves a vehicle with its rider\'s input',
      rules: [
        'The client never reports the vehicle\'s position; the host moves it and sends the result',
        'Ground shallower than the draft stops the vehicle (beach)',
        'A vehicle wears by wearPerKm per kilometre crossed',
      ],
      auth: { roles: ['maintainer'] },
    },
  },
})

module.exports = {
  SWIM_SPEED_FACTOR, BOARD_REACH_RANGE, SEATS_RANGE, WATER_SPEED_MAX, DRAFT_MAX, REQUIRED_REFUSALS, VEHICLES, LABELS, REFUSALS,
  OWNERSHIP, INPUT, BEACH, PICK_UP, PERSIST, BOARD_REACH_METRES,
  swimSpeed, vehiclesData, vehiclesRefs, vehiclesProblems, validateVehicles, Vehicles,
}
