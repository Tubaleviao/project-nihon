const { defineEntity, recipeData } = require('./shared')

// Phase 236 — the Barber's tools: scissors forged at a forge, one hair dye per colour family brewed at an alchemy
// bench. The Stylist Bench is built at a carpentry bench (recipes/stations.js).
const DOMAINS = ['smithing', 'alchemy', 'arcane', 'carpentry']
const relKey = (item) => 'input' + item

function barberRecipe({ output, count, domain, station, inputs, skill, description, rule }) {
  return defineEntity({
    tags: ['recipe'],
    description,
    goal: 'A look is changed by crafted tools (Phase 236)',
    fields: {
      id:     { type: 'uuid', primaryKey: true },
      domain: { type: 'enum', values: DOMAINS, description: 'Crafting station required' },
      outputCount:  { type: 'integer', description: 'Number of output items produced per craft' },
      recipe: recipeData({
        domain, station, requiredTier: 'novice',
        inputs: inputs.map(([item, quantity]) => ({ item, quantity })),
        outputs: [{ item: output, quantity: count }],
        skillGuards: [{ skill, tier: 'novice' }],
      }),
    },
    relations: {
      ...Object.fromEntries(inputs.map(([item]) => [relKey(item), { name: relKey(item), kind: 'hasOne', target: item }])),
      output: { name: 'output', kind: 'hasOne', target: output },
    },
    behaviors: {
      craft: {
        description: `Make it at a ${station}`,
        rules: [`Requires ${skill}: Novice`, `Requires a ${station} structure`, rule],
        auth: { roles: ['maintainer'] },
      },
    },
  })
}

const DYES = { NightHairDye: 'Duskfiber', ChestnutHairDye: 'Thornwood', GoldHairDye: 'Aethermite', EmberHairDye: 'Lumenfite', FrostHairDye: 'Snow', DuskHairDye: 'Grass' }

module.exports = {
  RecipeScissors: barberRecipe({
    output: 'Scissors', count: 1, domain: 'smithing', station: 'forge', skill: 'Smithing',
    inputs: [['FerriteIngot', 2], ['ThornwoodPlank', 1]],
    description: 'Forge a pair of shears from two ferrite ingots and set them in a thornwood grip.',
    rule: 'Two ferrite ingots and one thornwood plank yield one pair of scissors',
  }),
  ...Object.fromEntries(Object.keys(DYES).map((dye) => ['Recipe' + dye, barberRecipe({
    output: dye, count: 1, domain: 'alchemy', station: 'alchemy bench', skill: 'Alchemy',
    inputs: [['AethermiteDust', 1], ['Duskfiber', 1]],
    description: `Brew one flask of ${dye.replace('HairDye', '').toLowerCase()} hair dye from aethermite dust and duskfiber.`,
    rule: `One aethermite dust and one duskfiber yield one ${dye}`,
  })])),
}
