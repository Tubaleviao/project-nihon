const { defineEntity, recipeData } = require('./shared')

// Phase 235 — road surfaces (fabric/gameplay/roads.js). Each recipe yields the road material's block item, which a
// shovel's `pave` work lays on the ground's top voxel layer. Dirt is packed by hand from soil (one item of soil is a
// whole shovel dig since Phase 370, so it tamps into many tiles: `MAX_DIG_SHARE` in roads.js); gravel is broken
// stone at a carpentry bench; paving is dressed ashite at a masonry bench (unlocked with concrete).

function roadRecipe({ output, domain, station, requiredTier, guard, inputs, quantity, description, rule, goal }) {
  const relations = { output: { name: 'output', kind: 'hasOne', target: output } }
  for (const i of inputs) relations['input' + i.item] = { name: 'input' + i.item, kind: 'hasOne', target: i.item }
  return defineEntity({
    tags: ['recipe'],
    description,
    goal,
    fields: {
      id:     { type: 'uuid', primaryKey: true },
      domain: { type: 'enum', values: ['smithing', 'alchemy', 'arcane', 'carpentry'], description: 'Crafting station required' },
      outputCount:  { type: 'integer', description: 'Number of output items produced per craft' },
      recipe: recipeData({
        domain, station, requiredTier, inputs,
        outputs: [{ item: output, quantity }],
        skillGuards: [{ skill: 'Carpentry', tier: guard }],
      }),
    },
    relations,
    behaviors: {
      craft: {
        description,
        rules: [`Requires Carpentry: ${guard[0].toUpperCase() + guard.slice(1)}`, station ? `Requires a ${station} structure` : 'Needs no station', rule],
        auth: { roles: ['maintainer'] },
      },
    },
  })
}

module.exports = {
  RecipePackedDirt: roadRecipe({
    output: 'PackedDirt', domain: 'carpentry', station: '', requiredTier: 'novice', guard: 'novice',
    inputs: [{ item: 'Soil', quantity: 1 }], quantity: 12,
    description: 'Tamp one soil into twelve tiles of packed dirt, by hand.',
    rule: 'One soil yields twelve packed dirt',
    goal: 'The first road: packed dirt from soil, no station (Phase 235)',
  }),
  RecipeGravel: roadRecipe({
    output: 'Gravel', domain: 'carpentry', station: 'carpentry bench', requiredTier: 'novice', guard: 'novice',
    inputs: [{ item: 'LooseStone', quantity: 3 }], quantity: 4,
    description: 'Break three loose stones into four tiles of gravel at a carpentry bench.',
    rule: 'Three loose stones yield four gravel',
    goal: 'The second road: gravel from stones (Phase 235)',
  }),
  RecipeStonePaving: roadRecipe({
    output: 'StonePaving', domain: 'carpentry', station: 'masonry bench', requiredTier: 'apprentice', guard: 'journeyman',
    inputs: [{ item: 'AshiteBlock', quantity: 2 }], quantity: 4,
    description: 'Dress two ashite blocks into four paving stones at a masonry bench.',
    rule: 'Two ashite blocks yield four stone paving',
    goal: 'The fastest road: stone paving from dressed stone (Phase 235)',
  }),
}
