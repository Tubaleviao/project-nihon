const { defineEntity, recipeData } = require('./shared')

module.exports = {
  // ─── RecipeStoneHoe ───────────────────────────────────────────────────────
  // Phase 338 — the early-tier hoe, at the carpentry bench like the wooden rod.
  RecipeStoneHoe: defineEntity({
    tags: ['recipe'],
    description: 'Bind a flat stone across a long branch: a stone hoe.',
    goal: 'A hoe a newcomer can make once the carpentry bench stands (Phase 338)',
    fields: {
      id:     { type: 'uuid', primaryKey: true },
      domain: { type: 'enum', values: ['smithing', 'alchemy', 'arcane', 'carpentry'], description: 'Crafting station required' },
      outputCount:  { type: 'integer', description: 'Number of output items produced per craft' },
      recipe: recipeData({
        domain: 'carpentry',
        station: 'carpentry bench',
        requiredTier: 'novice',
        inputs: [{ item: 'Branch', quantity: 2 }, { item: 'LooseStone', quantity: 1 }],
        outputs: [{ item: 'StoneHoe', quantity: 1 }],
        skillGuards: [{ skill: 'Carpentry', tier: 'novice' }],
      }),
    },
    relations: {
      inputBranch: { name: 'inputBranch', kind: 'hasOne', target: 'Branch' },
      inputStone:  { name: 'inputStone',  kind: 'hasOne', target: 'LooseStone' },
      output:      { name: 'output',      kind: 'hasOne', target: 'StoneHoe' },
    },
    behaviors: {
      craft: {
        description: 'Bind a hoe at a carpentry bench',
        rules: ['Requires Carpentry: Novice', 'Requires a carpentry bench structure', 'Two branches and one stone yield one stone hoe'],
        auth: { roles: ['maintainer'] },
      },
    },
  }),
}
