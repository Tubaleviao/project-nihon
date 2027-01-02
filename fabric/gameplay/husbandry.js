const { defineEntity } = require('@newel/core')

// Phase 352 — keeping animals. What a species eats, gives and how it breeds is the `husbandry` block on the creature
// (fabric/world/creatures); this table holds the rules every kept animal shares. Hours are in-game hours of the world
// clock. A `companion` species is owned and breeds; a `yield` species (the GlimmerFox) stays wild and gives its produce
// to whoever feeds it, at the same interval.

const RULES = {
  stayRadius: 4,   // metres a staying animal wanders from where it was told
  reach: 4,        // metres to feed, collect from or command an animal, and between two parents
  gapSeconds: 0.3, // between two husbandry actions of one player
  perOwner: 12,    // tame animals one player keeps
  perClan: 32,     // tame animals a clan keeps
  total: 128,      // tame animals a world keeps
  youngScale: 0.5, // a young one is drawn this large
}

// Items only a living animal gives: no entity and no carcass drop names them.
const PRODUCE_ONLY = ['glimmer_fur_tuft']

const data = () => JSON.parse(JSON.stringify(RULES))

/** Every creature's tame result and husbandry block, and the items. */
function husbandryRefs() {
  const creatures = require('../world/creatures')
  const rows = {}
  const items = new Set([...Object.keys(require('./items')), ...PRODUCE_ONLY])
  for (const [k, e] of Object.entries(creatures)) {
    const f = (e && e.fields) || {}
    for (const d of (f.drops && f.drops.defaultValue) || []) items.add(d.item) // what a carcass gives is an item too
    rows[k] = { tame: f.tame ? f.tame.defaultValue : null, husbandry: f.husbandry ? f.husbandry.defaultValue : null }
  }
  return JSON.parse(JSON.stringify({ creatures: rows, items: [...items], temperate: Object.keys(require('../world/creatures/temperate')) }))
}

const positive = (v) => Number.isFinite(v) && v > 0

function husbandryProblems(d, refs) {
  const p = []
  for (const k of ['stayRadius', 'reach', 'gapSeconds', 'youngScale']) if (!positive(d[k])) p.push(`${k} must be above 0`)
  for (const k of ['perOwner', 'perClan', 'total']) if (!(Number.isInteger(d[k]) && d[k] >= 2)) p.push(`${k} must be an integer of 2 or more`)
  let kept = 0
  for (const [name, c] of Object.entries(refs.creatures)) {
    const h = c.husbandry
    if (!h) continue
    if (!c.tame) { p.push(`${name}: has husbandry but cannot be tamed`); continue }
    if (!(h.produce || []).length) p.push(`${name}: husbandry gives nothing`)
    for (const e of [...(h.produce || []), ...(h.food || [])]) {
      if (!refs.items.includes(e.item)) p.push(`${name}: "${e.item}" is not an item`)
      if (!(Number.isInteger(e.quantity) && e.quantity > 0)) p.push(`${name}: ${e.item} quantity must be a positive integer`)
    }
    if (!positive(h.intervalHours)) p.push(`${name}: intervalHours must be above 0`)
    if (c.tame.result !== 'companion') continue
    if (refs.temperate.includes(name)) kept++
    if (!(h.food || []).length) p.push(`${name}: an owned animal needs a food`)
    for (const k of ['breedCooldownHours', 'growthHours']) if (!positive(h[k])) p.push(`${name}: ${k} must be above 0`)
  }
  if (kept < 3) p.push('at least three temperate creatures must be kept for husbandry')
  return p
}

function validateHusbandry(d, refs) {
  const problems = husbandryProblems(d, refs)
  if (problems.length) throw new Error('Husbandry is invalid:\n  ' + problems.join('\n  '))
}

const Husbandry = defineEntity({
  tags: ['world-system'],
  description:
    'Keeping animals: a tame animal stays or follows, a fed one gives its produce at its interval and two fed adults ' +
    'of a kind have a young one. Caps bound how many a player, a clan and a world keep.',
  goal: 'Let a settlement keep animals as it grows plants (Phase 352)',
  fields: {
    id:    { type: 'uuid', primaryKey: true },
    rules: { type: 'json', description: '{ stayRadius, reach, gapSeconds, perOwner, perClan, total, youngScale }', defaultValue: RULES },
  },
})

module.exports = { RULES, Husbandry, husbandryData: data, husbandryRefs, husbandryProblems, validateHusbandry }
