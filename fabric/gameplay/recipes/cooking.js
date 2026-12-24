const { defineEntity, recipeData } = require('./shared')

// Phase 341 — cooking. A raw fish laid over the hearth's coals becomes a cooked one, whatever water it came from.
// The hearth is the settlement's (Settlement.hearthStation); `Consumables` rejects a cooking recipe at any other station.
const DOMAINS = ['smithing', 'alchemy', 'arcane', 'carpentry', 'cooking']

function cooked(fish, word) {
  return defineEntity({
    tags: ['recipe'],
    description: `Roast a ${word} over a hearth until the skin crisps.`,
    goal: 'A catch is worth carrying home to the hearth (Phase 341)',
    fields: {
      id:     { type: 'uuid', primaryKey: true },
      domain: { type: 'enum', values: DOMAINS, description: 'Crafting station required' },
      outputCount:  { type: 'integer', description: 'Number of output items produced per craft' },
      recipe: recipeData({
        domain: 'cooking',
        station: 'hearth',
        requiredTier: 'novice',
        inputs: [{ item: fish, quantity: 1 }],
        outputs: [{ item: 'CookedFish', quantity: 1 }],
        skillGuards: [],
      }),
    },
    relations: {
      input:  { name: 'input',  kind: 'hasOne', target: fish },
      output: { name: 'output', kind: 'hasOne', target: 'CookedFish' },
    },
    behaviors: {
      craft: {
        description: 'Roast one fish at a hearth',
        rules: ['Requires a hearth', 'One raw fish yields one cooked fish'],
        auth: { roles: ['maintainer'] },
      },
    },
  })
}

module.exports = {
  RecipeCookedTrout:    cooked('RiverTrout', 'river trout'),
  RecipeCookedCarp:     cooked('LakeCarp', 'lake carp'),
  RecipeCookedMackerel: cooked('SeaMackerel', 'sea mackerel'),
}
