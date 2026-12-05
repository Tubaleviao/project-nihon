const { defineEntity, recipeData } = require('./shared')

// Phase 234 — the recipes for the boats: a raft at the carpentry bench (early), nails at the forge, and a boat at the
// carpentry bench once Boatbuilding is researched (later). The vehicle table (gameplay/vehicles.js) names each one.
module.exports = {

  // ─── RecipeRaft ───────────────────────────────────────────────────────────
  RecipeRaft: defineEntity({
    tags: ['recipe'],
    description: 'Lash six thornwood logs and three duskfiber ropes into a raft at a carpentry bench.',
    goal: 'The first vehicle: a raft crosses a lake before any metal work (Phase 234)',
    fields: {
      id:     { type: 'uuid', primaryKey: true },
      domain: { type: 'enum', values: ['smithing', 'alchemy', 'arcane', 'carpentry'], description: 'Crafting station required' },
      outputCount:  { type: 'integer', description: 'Number of output items produced per craft' },
      recipe: recipeData({
        domain: 'carpentry',
        station: 'carpentry bench',
        requiredTier: 'novice',
        inputs: [{ item: 'Thornwood', quantity: 6 }, { item: 'Duskfiber', quantity: 3 }],
        outputs: [{ item: 'Raft', quantity: 1 }],
        skillGuards: [{ skill: 'Carpentry', tier: 'novice' }],
      }),
    },
    relations: {
      inputThornwood: { name: 'inputThornwood', kind: 'hasOne', target: 'Thornwood' },
      inputDuskfiber: { name: 'inputDuskfiber', kind: 'hasOne', target: 'Duskfiber' },
      output:         { name: 'output',         kind: 'hasOne', target: 'Raft' },
    },
    behaviors: {
      craft: {
        description: 'Lash logs into a raft with duskfiber at a carpentry bench',
        rules: [
          'Requires Carpentry: Novice',
          'Requires a carpentry bench structure',
          'Six thornwood logs and three duskfiber ropes make one raft',
        ],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

  // ─── RecipeBoat ───────────────────────────────────────────────────────────
  RecipeBoat: defineEntity({
    tags: ['recipe'],
    description: 'Plank and nail a boat from twelve thornwood planks and eight ferrite nails at a carpentry bench.',
    goal: 'The boat: faster, carries four, needs deeper water. The vessel that crosses the sea once Boatbuilding is researched (Phase 234)',
    fields: {
      id:     { type: 'uuid', primaryKey: true },
      domain: { type: 'enum', values: ['smithing', 'alchemy', 'arcane', 'carpentry'], description: 'Crafting station required' },
      outputCount:  { type: 'integer', description: 'Number of output items produced per craft' },
      recipe: recipeData({
        domain: 'carpentry',
        station: 'carpentry bench',
        // Novice, not journeyman: the gear-tier validator caps requiredTier at the carpentry bench's tier. The journeyman
        // gate is the Carpentry skill guard below (the boat's vehicle tier matches it).
        requiredTier: 'novice',
        inputs: [{ item: 'ThornwoodPlank', quantity: 12 }, { item: 'FerriteNails', quantity: 8 }],
        outputs: [{ item: 'Boat', quantity: 1 }],
        skillGuards: [{ skill: 'Carpentry', tier: 'journeyman' }],
      }),
    },
    relations: {
      inputPlank:   { name: 'inputPlank',   kind: 'hasOne', target: 'ThornwoodPlank' },
      inputNails:   { name: 'inputNails',   kind: 'hasOne', target: 'FerriteNails' },
      output:       { name: 'output',       kind: 'hasOne', target: 'Boat' },
    },
    behaviors: {
      craft: {
        description: 'Plank the hull and drive the nails at a carpentry bench',
        rules: [
          'Requires Carpentry: Journeyman',
          'Requires a carpentry bench structure',
          'Requires the Boatbuilding technology (a Book or research)',
        ],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

  // ─── RecipeFerriteNails ───────────────────────────────────────────────────
  RecipeFerriteNails: defineEntity({
    tags: ['recipe'],
    description: 'Draw twelve ferrite nails from one ferrite ingot at a forge.',
    goal: 'The fastening a boat needs, made at the forge the smith already has (Phase 234)',
    fields: {
      id:     { type: 'uuid', primaryKey: true },
      domain: { type: 'enum', values: ['smithing', 'alchemy', 'arcane', 'carpentry'], description: 'Crafting station required' },
      outputCount:  { type: 'integer', description: 'Number of output items produced per craft' },
      recipe: recipeData({
        domain: 'smithing',
        station: 'forge',
        requiredTier: 'novice',
        inputs: [{ item: 'FerriteIngot', quantity: 1 }],
        outputs: [{ item: 'FerriteNails', quantity: 12 }],
        skillGuards: [{ skill: 'Smithing', tier: 'novice' }],
      }),
    },
    relations: {
      inputIngot: { name: 'inputIngot', kind: 'hasOne', target: 'FerriteIngot' },
      output:     { name: 'output',     kind: 'hasOne', target: 'FerriteNails' },
    },
    behaviors: {
      craft: {
        description: 'Cut and point nails from a ferrite ingot at a forge',
        rules: [
          'Requires Smithing: Novice',
          'Requires a forge structure',
          'One ferrite ingot makes twelve nails',
        ],
        auth: { roles: ['maintainer'] },
      },
    },
  }),
}
