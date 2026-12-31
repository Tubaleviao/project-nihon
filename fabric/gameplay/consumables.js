const { defineEntity } = require('@newel/core')

// Phase 341 — what eating and drinking do. Balance lives here; the host applies it (`ConsumableRules`, `ConsumableSlice`).
//
// `effects`   edible item -> { use, effect, broken }.
//             use     'eat' or 'drink'.
//             effect  { kind: 'heal', amount }                        health at once,
//                     { kind: 'heal_over_time', amount, seconds }     health spread over seconds, or
//                     { kind: 'regen', factor, seconds }              a factor on the Phase 159 rest regeneration.
//             broken  'refused' (spoiled food) or { kind: 'poison', amount, seconds } (AlchemyPotion's broken rule).
// `cooldowns` seconds before another item with the same effect kind works, one shared clock per kind. No effect outlasts
//             its clock: the host runs one effect of a kind at a time, so a second item would end the first unpaid.
// `withoutEffect`  recipe -> why its own effect does nothing yet. All potion recipes make the one AlchemyPotion item,
//             so a flask from any of them heals until the system its recipe names exists.
const CONSUMABLES = {
  effects: {
    FieldRations:  { use: 'eat',   effect: { kind: 'heal_over_time', amount: 20, seconds: 20 }, broken: 'refused' },
    RiverTrout:    { use: 'eat',   effect: { kind: 'heal', amount: 4 }, broken: 'refused' },
    LakeCarp:      { use: 'eat',   effect: { kind: 'heal', amount: 5 }, broken: 'refused' },
    SeaMackerel:   { use: 'eat',   effect: { kind: 'heal', amount: 5 }, broken: 'refused' },
    Sunwheat:      { use: 'eat',   effect: { kind: 'heal', amount: 4 }, broken: 'refused' }, // Phase 338
    Marrowroot:    { use: 'eat',   effect: { kind: 'heal', amount: 8 }, broken: 'refused' },
    Duskbean:      { use: 'eat',   effect: { kind: 'heal', amount: 6 }, broken: 'refused' },
    CookedFish:    { use: 'eat',   effect: { kind: 'heal', amount: 18 }, broken: 'refused' },
    AlchemyPotion: { use: 'drink', effect: { kind: 'heal', amount: 40 }, broken: { kind: 'poison', amount: 10, seconds: 10 } },
  },
  cooldowns: { heal: 15, heal_over_time: 30, regen: 60 },
  withoutEffect: {
    RecipeStaminaPotion: 'no stamina system at runtime',
    RecipeVoidResistPotion: 'no void damage type to resist at runtime',
  },
}
const KINDS = ['heal', 'heal_over_time', 'regen']
const HEARTH = 'hearth'
const USES = ['eat', 'drink']
const isObj = (v) => v !== null && typeof v === 'object' && !Array.isArray(v)
const positive = (v) => typeof v === 'number' && Number.isFinite(v) && v > 0

const consumablesData = () => JSON.parse(JSON.stringify(CONSUMABLES))

/** The fabric's edible items (food.js and the fish of fishing.js), the recipes that brew a potion and the cooking ones. */
function consumablesRefs() {
  const fishing = require('./fishing')
  const fish = Object.values(fishing).filter(isObj).flatMap((t) => Object.values(t)).filter((w) => isObj(w) && Array.isArray(w.catches))
    .flatMap((w) => w.catches.map((c) => c.item))
  const produce = Object.entries(require('./items/farming')).filter(([, e]) => e.fields.shape.defaultValue.archetype === 'produce').map(([k]) => k)
  const recipes = require('./recipes')
  const potions = Object.entries(recipes).filter(([, e]) => {
    const r = e && e.fields && e.fields.recipe && e.fields.recipe.defaultValue
    return r && (r.outputs || []).some((o) => o.item === 'AlchemyPotion')
  }).map(([k]) => k)
  const cooking = Object.fromEntries(Object.entries(recipes).map(([k, e]) => [k, e && e.fields && e.fields.recipe && e.fields.recipe.defaultValue])
    .filter(([, r]) => r && r.domain === 'cooking').map(([k, r]) => [k, r.station]))
  return { cooking, edible: [...new Set([...Object.keys(require('./items/food')), ...fish, ...produce])], potionRecipes: potions }
}

function consumablesProblems(data, refs) {
  const p = []
  const effects = isObj(data.effects) ? data.effects : {}
  for (const item of refs.edible) if (!effects[item]) p.push(`${item} is edible but has no effect`)
  for (const [item, row] of Object.entries(effects)) {
    if (!refs.edible.includes(item)) p.push(`${item} has an effect but is not edible`)
    if (!USES.includes(row.use)) p.push(`${item}: use must be one of ${USES.join(', ')}`)
    const e = isObj(row.effect) ? row.effect : {}
    if (!KINDS.includes(e.kind)) { p.push(`${item}: effect kind must be one of ${KINDS.join(', ')}`); continue }
    if (e.kind !== 'regen' && !positive(e.amount)) p.push(`${item}: amount must be above 0`)
    if (e.kind === 'regen' && !(positive(e.factor) && e.factor > 1)) p.push(`${item}: factor must be above 1`)
    if (e.kind !== 'heal' && !positive(e.seconds)) p.push(`${item}: seconds must be above 0`)
    if (!positive((data.cooldowns || {})[e.kind])) p.push(`${item}: no cooldown for "${e.kind}"`)
    const clock = (data.cooldowns || {})[e.kind]
    if (positive(e.seconds) && positive(clock) && e.seconds > clock) p.push(`${item}: lasts ${e.seconds} s, longer than the ${clock} s cooldown of "${e.kind}"`)
    const b = row.broken
    if (b !== 'refused' && !(isObj(b) && b.kind === 'poison' && positive(b.amount) && positive(b.seconds))) {
      p.push(`${item}: broken must be 'refused' or a poison with an amount and seconds`)
    } else if (isObj(b) && positive(clock) && b.seconds > clock) {
      p.push(`${item}: its poison lasts ${b.seconds} s, longer than the ${clock} s cooldown of "${e.kind}"`)
    }
  }
  for (const [recipe, station] of Object.entries(refs.cooking || {})) {
    if (station !== HEARTH) p.push(`${recipe} cooks at "${station}"; a cooking recipe's station is the ${HEARTH}`)
  }
  for (const [recipe, why] of Object.entries(data.withoutEffect || {})) {
    if (!refs.potionRecipes.includes(recipe)) p.push(`withoutEffect names ${recipe}, which brews no potion`)
    if (typeof why !== 'string' || why.trim() === '') p.push(`${recipe}: withoutEffect needs a reason`)
  }
  return p
}

function validateConsumables(data = consumablesData(), refs = consumablesRefs()) {
  const p = consumablesProblems(data, refs)
  if (p.length) throw new Error(`consumables: ${p.join('; ')}`)
}

const Consumables = defineEntity({
  tags: ['world-system'],
  description:
    'What eating and drinking do: the effect of each edible item on health, the cooldown each kind of effect shares, and ' +
    'what a spoiled or broken one does. The host checks the item, the cooldown and the character, and applies the effect.',
  goal: 'A catch, a ration or a potion is worth carrying (Phase 341)',
  fields: {
    id:            { type: 'uuid', primaryKey: true },
    effects:       { type: 'json', description: '{ <item>: { use, effect: { kind, amount, factor, seconds }, broken } }', defaultValue: CONSUMABLES.effects },
    cooldowns:     { type: 'json', description: '{ <effect kind>: seconds before another item of that kind works }', defaultValue: CONSUMABLES.cooldowns },
    withoutEffect: { type: 'json', description: '{ <potion recipe>: why its own effect does nothing yet }', defaultValue: CONSUMABLES.withoutEffect },
  },
})

module.exports = { Consumables, CONSUMABLES, consumablesData, consumablesRefs, consumablesProblems, validateConsumables }
