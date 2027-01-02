const { defineEntity } = require('@newel/core')

// Phase 350 — what gives light: radius (m), colour, energy, flicker (0..1 of the energy), whether it burns, the items
// that fuel a burning one (in-game hours each), and where it stands in for another station. A `refuel` light is placed
// unlit and fed by hand; a burning light that is not refuelled is its own fuel (the torch) and is used up.

const MAX_RADIUS = 24

const LIGHTS = {
  maxRadius: MAX_RADIUS,
  maxFuelHours: 48,  // a fire never holds more than this much burn time
  lights: {
    torch:    { item: 'Torch', radius: 8, color: [1.0, 0.62, 0.28], energy: 1.6, flicker: 0.18, height: 0.7, burns: true, refuel: false, fuel: { Torch: 6 } },
    campfire: { item: 'Campfire', radius: 12, color: [1.0, 0.55, 0.2], energy: 2.4, flicker: 0.28, height: 0.5, burns: true, refuel: true, fuel: { Branch: 1, Thornwood: 4 }, cooks: 'hearth', repels: true },
    lantern:  { item: 'Lantern', radius: 10, color: [0.75, 0.88, 1.0], energy: 1.8, flicker: 0, height: 0.8, burns: false, refuel: false, fuel: {} },
  },
}

function lightsData() { return JSON.parse(JSON.stringify(LIGHTS)) }

function lightsRefs() {
  return {
    items: Object.keys(require('./items')),
    stations: Object.entries(require('./stations').STATIONS.stations).map(([t, r]) => [t, r.placementItem]),
  }
}

function lightsProblems(d, refs) {
  const p = []
  if (!(d.maxRadius > 0 && d.maxRadius <= MAX_RADIUS)) p.push(`maxRadius must be in (0, ${MAX_RADIUS}]`)
  if (!(d.maxFuelHours > 0)) p.push('maxFuelHours must be above 0')
  const stations = new Map(refs.stations)
  const rows = Object.entries(d.lights || {})
  if (!rows.length) p.push('no light is declared')
  for (const [type, l] of rows) {
    if (!(l.radius > 0)) p.push(`${type}: has no radius`)
    else if (l.radius > d.maxRadius) p.push(`${type}: radius ${l.radius} is over the cap ${d.maxRadius}`)
    if (!(Array.isArray(l.color) && l.color.length === 3 && l.color.every((c) => c >= 0 && c <= 1))) p.push(`${type}: color must be three values in 0..1`)
    if (!(l.energy > 0)) p.push(`${type}: energy must be above 0`)
    if (!(l.flicker >= 0 && l.flicker <= 1)) p.push(`${type}: flicker must be in 0..1`)
    if (stations.get(type) !== l.item) p.push(`${type}: StationPlacement must place it from ${l.item}`)
    const fuel = Object.entries(l.fuel || {})
    if (l.burns && !fuel.length) p.push(`${type}: burns but no item fuels it`)
    if (!l.burns && (l.refuel || fuel.length)) p.push(`${type}: does not burn, so it takes no fuel`)
    for (const [item, hours] of fuel) {
      if (!refs.items.includes(item) && item !== 'Thornwood') p.push(`${type}: fuel "${item}" is not an item`)
      if (!(hours > 0 && hours <= d.maxFuelHours)) p.push(`${type}: fuel ${item} must burn for 0..${d.maxFuelHours} hours`)
    }
    if (l.burns && !l.refuel && !(l.fuel || {})[l.item]) p.push(`${type}: an unrefuelled burning light is its own fuel`)
  }
  return p
}

function validateLights(d, refs) {
  const problems = lightsProblems(d, refs)
  if (problems.length) throw new Error('Lights are invalid:\n  ' + problems.join('\n  '))
}

const Lights = defineEntity({
  tags: ['world-system'],
  description:
    'Light in the dark: torches burn out, a campfire burns while fed with branches or logs (and cooks, and keeps ' +
    'night hunters off), a lantern does not burn out. Burn time is in in-game hours of the world clock.',
  goal: 'Give the player something to do about the night (Phase 350)',
  fields: {
    id:           { type: 'uuid', primaryKey: true },
    maxFuelHours: { type: 'decimal', description: 'Most burn time a fire holds, in-game hours', defaultValue: LIGHTS.maxFuelHours },
    lights:       { type: 'json', description: '{ <station type>: { item, radius, color, energy, flicker, height, burns, refuel, fuel, cooks, repels } }', defaultValue: LIGHTS.lights },
  },
})

module.exports = { LIGHTS, Lights, lightsData, lightsRefs, lightsProblems, validateLights }
