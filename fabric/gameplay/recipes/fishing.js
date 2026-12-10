const { defineEntity, recipeData } = require('./shared')

module.exports = {
  // ─── RecipeWoodenRod ──────────────────────────────────────────────────────
  // Phase 322 — the early-tier rod: branches and fibre at the carpentry bench.
  RecipeWoodenRod: defineEntity({
    tags: ['recipe'],
    description: 'Trim two branches into a shaft and string it with duskfiber: a wooden fishing rod.',
    goal: 'A rod a newcomer can make once the carpentry bench stands (Phase 322)',
    fields: {
      id:     { type: 'uuid', primaryKey: true },
      domain: { type: 'enum', values: ['smithing', 'alchemy', 'arcane', 'carpentry'], description: 'Crafting station required' },
      outputCount:  { type: 'integer', description: 'Number of output items produced per craft' },
      recipe: recipeData({
        domain: 'carpentry',
        station: 'carpentry bench',
        requiredTier: 'novice',
        inputs: [{ item: 'Branch', quantity: 2 }, { item: 'Duskfiber', quantity: 1 }],
        outputs: [{ item: 'WoodenRod', quantity: 1 }],
        skillGuards: [{ skill: 'Carpentry', tier: 'novice' }],
      }),
    },
    relations: {
      inputBranch:    { name: 'inputBranch',    kind: 'hasOne', target: 'Branch' },
      inputDuskfiber: { name: 'inputDuskfiber', kind: 'hasOne', target: 'Duskfiber' },
      output:         { name: 'output',         kind: 'hasOne', target: 'WoodenRod' },
    },
    behaviors: {
      craft: {
        description: 'Trim and string a rod at a carpentry bench',
        rules: ['Requires Carpentry: Novice', 'Requires a carpentry bench structure', 'Two branches and one duskfiber yield one wooden rod'],
        auth: { roles: ['maintainer'] },
      },
    },
  }),
}
