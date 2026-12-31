#!/usr/bin/env node
// Phase 341 — proves the consumables validator catches bad data, and that the shipped table passes.
//   node tools/check_consumables.js
'use strict'
const c = require('../fabric/gameplay/consumables')

const refs = c.consumablesRefs()
let failed = 0
function expect(label, change, pattern) {
  const data = c.consumablesData()
  const r = JSON.parse(JSON.stringify(refs))
  change(data, r)
  const problems = c.consumablesProblems(data, r)
  const ok = pattern === null ? problems.length === 0 : problems.some((p) => pattern.test(p))
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok ? '' : ' — ' + JSON.stringify(problems)}`)
  if (!ok) failed++
}

expect('the shipped table is valid', () => {}, null)
expect('an edible item with no effect fails', (d) => { delete d.effects.RiverTrout }, /RiverTrout is edible but has no effect/)
expect('an effect on a non-edible item fails', (d) => { d.effects.Forge = d.effects.RiverTrout }, /Forge has an effect but is not edible/)
expect('a zero duration fails', (d) => { d.effects.FieldRations.effect.seconds = 0 }, /FieldRations: seconds must be above 0/)
expect('an unknown effect kind fails', (d) => { d.effects.RiverTrout.effect.kind = 'fly' }, /effect kind must be one of/)
expect('a kind with no cooldown fails', (d) => { delete d.cooldowns.heal }, /no cooldown for "heal"/)
expect('a broken potion with no poison fails', (d) => { d.effects.AlchemyPotion.broken = {} }, /broken must be/)
expect('an effect longer than its cooldown fails', (d) => { d.effects.FieldRations.effect.seconds = d.cooldowns.heal_over_time + 1 }, /FieldRations: lasts 31 s, longer than the 30 s cooldown/)
expect('an effect as long as its cooldown passes', (d) => { d.effects.FieldRations.effect.seconds = d.cooldowns.heal_over_time }, null)
expect('a poison longer than the cooldown its potion starts fails', (d) => { d.effects.AlchemyPotion.broken.seconds = d.cooldowns.heal + 1 }, /AlchemyPotion: its poison lasts 16 s/)
expect('a potion without an effect needs a reason', (d) => { d.withoutEffect.RecipeStaminaPotion = '' }, /needs a reason/)
expect('a cooking recipe away from the hearth fails', (d, r) => { r.cooking.RecipeCookedTrout = 'forge' }, /RecipeCookedTrout cooks at "forge"/)
process.exit(failed ? 1 : 0)
