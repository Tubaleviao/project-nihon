const { defineEntity } = require('@newel/core')

// Phase 322 — fishing. With a rod in the hand (Equipment.workTraits.fish: a rod, never bare hands), E on water within
// `reach` casts; after a host-chosen wait the host rolls a catch from the water kind's table and the Fishing tier,
// adds it to the pack and grants Fishing XP (WorkSkills.gather.fish). Water kinds follow Hydrology: a river is a
// traced river, a lake a static lake, the sea the ocean biome's water.
//   waters  { <river|lake|sea>: { wait: [minSeconds, maxSeconds], catches: [{ item, weight, quantity: [min, max] }] } }
//   rodWork the work name the cast needs (an Equipment.workTraits key)
//   reach   metres from the angler to the water cell
//   cooldown seconds between two casts of one player (the rate limit every work intent has)
const WATER_KINDS = ['river', 'lake', 'sea']
const ROD_WORK = 'fish'
const REACH = 6
const COOLDOWN = 1.5

const WATERS = {
  river: { wait: [4, 9],  catches: [{ item: 'RiverTrout', weight: 1, quantity: [1, 1] }] },
  lake:  { wait: [5, 11], catches: [{ item: 'LakeCarp', weight: 3, quantity: [1, 1] }, { item: 'RiverTrout', weight: 1, quantity: [1, 1] }] },
  sea:   { wait: [6, 13], catches: [{ item: 'SeaMackerel', weight: 1, quantity: [1, 2] }] },
}

function fishingData() {
  return JSON.parse(JSON.stringify({ waterKinds: WATER_KINDS, rodWork: ROD_WORK, reach: REACH, cooldown: COOLDOWN, waters: WATERS }))
}

/** The fabric's items (key -> { edible, stackable }), the work names and the Fishing skill's gather row. */
function fishingRefs() {
  const items = require('./items')
  const equipment = require('./equipment')
  const work = require('./work')
  const rows = {}
  for (const [k, e] of Object.entries(items)) {
    const f = (e && e.fields) || {}
    rows[k] = { stackable: !!(f.stackable && f.stackable.defaultValue) }
    rows[k].archetype = f.shape && f.shape.defaultValue && f.shape.defaultValue.archetype
    rows[k].works = (f.works && f.works.defaultValue) || {}
  }
  const eq = equipment.equipmentData()
  return { items: rows, works: Object.keys(eq.workTraits), workWays: eq.workTraits, gather: work.workData().work.gather }
}

/** Problems with the fishing tables against the fabric, as strings. */
function fishingProblems(d, refs) {
  const p = []
  if (!(d.waterKinds || []).length) p.push('waterKinds is empty')
  if (!refs.works.includes(d.rodWork)) p.push(`rodWork "${d.rodWork}" is not an Equipment work`)
  else {
    const w = refs.workWays[d.rodWork]
    if (w.bareHands) p.push(`fishing way ${d.rodWork} allows bare hands: a cast needs a rod`)
    if (!(w.ways || []).length || !w.ways.every((way) => way.category === 'rod')) p.push(`fishing way ${d.rodWork} must need the rod category`)
  }
  if (!(d.reach > 0)) p.push('reach must be above 0')
  if (!(d.cooldown > 0)) p.push('cooldown must be above 0')
  const g = (refs.gather || {}).fish
  if (!g || g.skill !== 'Fishing') p.push('WorkSkills.gather.fish must grow Fishing')
  for (const k of d.waterKinds || []) if (!(k in (d.waters || {}))) p.push(`waters.${k} is missing: every water kind has a catch table`)
  for (const [k, row] of Object.entries(d.waters || {})) {
    const at = `waters.${k}`
    if (!(d.waterKinds || []).includes(k)) { p.push(`${at}: "${k}" is not a water kind`); continue }
    const wait = row.wait
    if (!(Array.isArray(wait) && wait.length === 2 && wait[0] > 0 && wait[1] >= wait[0])) p.push(`${at}.wait must be [min, max] seconds with 0 < min <= max`)
    if (!(row.catches || []).length) p.push(`${at} has no catches`)
    const seen = new Set()
    for (const c of row.catches || []) {
      const it = refs.items[c.item]
      if (!it) { p.push(`${at}: catch ${c.item} is not an item`); continue }
      if (seen.has(c.item)) p.push(`${at}: catch ${c.item} is listed twice`)
      seen.add(c.item)
      if (it.archetype !== 'fish') p.push(`${at}: catch ${c.item} is not a fish`)
      if (!it.stackable) p.push(`${at}: catch ${c.item} must stack`)
      if (!(c.weight > 0)) p.push(`${at}: catch ${c.item} needs a weight above 0`)
      const q = c.quantity
      if (!(Array.isArray(q) && q.length === 2 && Number.isInteger(q[0]) && q[0] >= 1 && Number.isInteger(q[1]) && q[1] >= q[0])) p.push(`${at}: catch ${c.item} quantity must be integers [min, max] with 1 <= min <= max`)
    }
  }
  // A fish item belongs to some water kind, and a fishing way with no rod item cannot be cast.
  const caught = new Set(Object.values(d.waters || {}).flatMap((r) => (r.catches || []).map((c) => c.item)))
  for (const [k, it] of Object.entries(refs.items)) {
    if (it.archetype === 'fish' && !caught.has(k)) p.push(`${k} is a fish no water kind gives`)
  }
  if (!Object.values(refs.items).some((it) => it.works && it.works[d.rodWork] > 0)) p.push(`no item can do ${d.rodWork}: nothing to cast with`)
  return p
}

function validateFishing(d, refs) {
  const problems = fishingProblems(d, refs)
  if (problems.length) throw new Error('Fishing is invalid:\n  ' + problems.join('\n  '))
}

const Fishing = defineEntity({
  tags: ['world-system'],
  description:
    'Casting a rod at open water: the work a cast needs, how far it reaches, the wait and the catch table of each water kind ' +
    '(river, lake, sea). The host validates every cast and rolls the catch; the Fishing tier raises the expected catch.',
  goal: 'Give the rivers, lakes and sea something to take from them, and the gathering category a Fishing skill (Phase 322)',
  fields: {
    id:         { type: 'uuid', primaryKey: true },
    waterKinds: { type: 'json', description: 'The kinds of water a cast can target', defaultValue: WATER_KINDS },
    rodWork:    { type: 'string', description: 'The Equipment work a cast needs (rod only, no bare hands)', defaultValue: ROD_WORK },
    reach:      { type: 'decimal', description: 'Metres from the angler to the water cell', defaultValue: REACH },
    cooldown:   { type: 'decimal', description: 'Seconds between two casts of one player', defaultValue: COOLDOWN },
    waters:     { type: 'json', description: '{ <water kind>: { wait: [min, max] seconds, catches: [{ item, weight, quantity: [min, max] }] } }', defaultValue: WATERS },
  },
})

module.exports = { WATER_KINDS, WATERS, fishingData, fishingRefs, fishingProblems, validateFishing, Fishing }
