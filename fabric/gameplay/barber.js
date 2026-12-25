// Phase 236 — the Barber: changing a hair style or colour after creation. A style needs scissors in the pack (they
// wear by `scissorsWear` per cut), a colour the dye of its colour family (one dye is used up per change), and both a
// placed Stylist Bench within station reach (Phase 375: one place to change the look). The styles and colours are the creation screen's (Phase 181), so
// no new art is drawn. The runtime reads this through GameData.WORLD_SYSTEMS["Barber"] (BarberRules).
//
// BARBER       { scissors, station, stationItem, scissorsWear, dyes: { <DyeItem>: { colors: [palette index] } } }
// `colors`     the hair colours (palette indices of CreationRules' hairColors) this dye paints; a dye's colours are its
//              colour family, and every creation colour is painted by exactly one dye.
const BARBER = {
  scissors: 'Scissors',
  station: 'stylist bench',
  stationItem: 'StylistBench',
  scissorsWear: 1,
  dyes: {
    NightHairDye:    { colors: [33, 37] },
    ChestnutHairDye: { colors: [41, 45] },
    GoldHairDye:     { colors: [49, 53] },
    EmberHairDye:    { colors: [58, 62] },
    FrostHairDye:    { colors: [129, 133] },
    DuskHairDye:     { colors: [138, 151] },
  },
}

const REFUSALS = ['needs_scissors', 'needs_dye', 'needs_stylist_bench', 'unknown_style', 'unknown_color', 'wrong_gender', 'rate']

const barberData = () => JSON.parse(JSON.stringify(BARBER))

/** The fabric facts the validator reads: creation hair colours and styles, the items, and the station table. */
function barberRefs() {
  const creation = require('./characters/creation')
  const cd = creation.creationData()
  const items = require('./items')
  const st = require('./stations').stationsData()
  return {
    hairColors: [...cd.hairColors],
    items: Object.fromEntries(Object.entries(items).map(([k, e]) => [k, (e.tags || [])])),
    stations: st.stations,
  }
}

function barberProblems(d, refs) {
  const p = []
  if (!refs.items[d.scissors]) p.push(`Barber.scissors "${d.scissors}" is not an item`)
  if (!refs.items[d.stationItem]) p.push(`Barber.stationItem "${d.stationItem}" is not an item`)
  const st = (refs.stations || {})[d.station]
  if (!st) p.push(`Barber.station "${d.station}" is not a placeable station type (no stylist bench station)`)
  else if (st.placementItem !== d.stationItem) p.push(`Barber.station "${d.station}" is placed with "${st.placementItem}", not "${d.stationItem}"`)
  if (!(Number.isInteger(d.scissorsWear) && d.scissorsWear > 0)) p.push('Barber.scissorsWear must be a positive integer')
  const painted = new Map()
  for (const [dye, row] of Object.entries(d.dyes || {})) {
    if (!refs.items[dye]) p.push(`Barber.dyes.${dye} is not an item`)
    if (!Array.isArray(row.colors) || row.colors.length === 0) p.push(`Barber.dyes.${dye} paints no colour`)
    for (const c of row.colors || []) {
      if (!refs.hairColors.includes(c)) p.push(`Barber.dyes.${dye} colour ${c} is not a creation colour`)
      if (painted.has(c)) p.push(`Barber.dyes.${dye} colour ${c} is already painted by ${painted.get(c)}`)
      painted.set(c, dye)
    }
  }
  for (const c of refs.hairColors) if (!painted.has(c)) p.push(`Barber: creation colour ${c} has no dye`)
  return p
}

function validateBarber(d, refs) {
  const p = barberProblems(d, refs)
  if (p.length) throw new Error('Barber validation failed:\n  ' + p.join('\n  '))
}

const { defineEntity } = require('@newel/core')

const Barber = defineEntity({
  tags: ['world-system'],
  description:
    'Changing a hair style or colour after creation: a style with scissors, a colour with the dye of ' +
    'its colour family, both at a placed Stylist Bench. The host checks the item and the bench in reach and updates the look.',
  goal: 'A look is changed by crafted tools, never by a free menu (Phase 236)',
  fields: {
    id:    { type: 'uuid', primaryKey: true },
    rules: { type: 'json', description: 'Barber table: { scissors, station, stationItem, scissorsWear, dyes } (validated at fabric load)', defaultValue: BARBER },
  },
  behaviors: {
    restyle: {
      description: 'Change the hair style to another the creation screen offers',
      rules: ['Needs scissors in the pack and a Stylist Bench within station reach', 'The scissors wear by one'],
      auth: { roles: ['maintainer'] },
    },
    dye: {
      description: 'Change the hair colour to one the creation screen offers',
      rules: ['Needs the dye of the colour\'s family in the pack and a Stylist Bench within station reach', 'One dye is used up'],
      auth: { roles: ['maintainer'] },
    },
  },
})

module.exports = { BARBER, REFUSALS, Barber, barberData, barberRefs, barberProblems, validateBarber }
