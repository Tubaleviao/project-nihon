const { defineEntity, RARITIES, DURABILITY_STATES, itemStateMachine, consumableStateMachine, repairData, itemShape, equipmentFields } = require('./shared')

// Phase 322 — fishing. A wooden rod (the `rod` equipment category, held in the main hand) is what the `fish` work
// asks for (Equipment.workTraits: a rod, never bare hands); the fish are edible items, one set per water kind of
// Fishing.waters. A fish stacks, spoils like any food and is the input of the cooking rules food items share.
function fish({ archetype = 'fish', material, weight, description, goal, rarity = 'common' }) {
  return defineEntity({
    tags: ['item'],
    description,
    goal,
    fields: {
      id:        { type: 'uuid', primaryKey: true },
      condition: { type: 'enum', values: DURABILITY_STATES },
      weight:    { type: 'decimal', description: 'kg per fish', defaultValue: weight },
      rarity:    { type: 'enum', values: RARITIES, defaultValue: rarity },
      stackable: { type: 'boolean', description: 'True; fish stack', defaultValue: true },
      shape: itemShape({ archetype, parts: { body: material } }),
      durability: { type: 'integer', description: 'Freshness; hits 0 when spoiled', defaultValue: 100 },
    },
    relations: {},
    stateMachine: consumableStateMachine(),
    behaviors: {
      degrade: {
        description: 'Fish spoil over real time, like any food',
        rules: ['A cold-cellar structure halves the spoiling rate', 'A spoiled fish cannot be eaten'],
        auth: { roles: ['maintainer'] },
      },
    },
  })
}

module.exports = {

  // ─── WoodenRod ────────────────────────────────────────────────────────────
  WoodenRod: defineEntity({
    tags: ['item'],
    description: 'A thornwood shaft with a duskfiber line. Cast at open water to land a fish; no use against anything else.',
    goal: 'The first fishing tool: the rod the fish work asks for (Phase 322)',
    fields: {
      id:        { type: 'uuid', primaryKey: true },
      condition: { type: 'enum', values: DURABILITY_STATES },
      weight:    { type: 'decimal', description: 'kg; affects carry capacity', defaultValue: 0.6 },
      rarity:    { type: 'enum', values: RARITIES, defaultValue: 'common' },
      stackable: { type: 'boolean', description: 'Whether multiple instances stack in inventory', defaultValue: false },
      shape: itemShape({ archetype: 'rod', parts: { limb: 'Thornwood', line: 'Duskfiber' } }),
      durability: { type: 'integer', description: 'Remaining durability points before condition degrades', defaultValue: 60 },
      ...equipmentFields({ category: 'rod', traits: { Blunt: { strength: 2, grade: 'light' } }, tier: 'novice' }),
      repair: repairData({
        station: 'carpentry bench',
        materials: [{ item: 'Branch', quantity: 1 }],
        skillGuards: [{ skill: 'Carpentry', tier: 'novice' }],
      }),
    },
    relations: {
      thornwood: { name: 'thornwood', kind: 'hasOne', target: 'Thornwood' },
      duskfiber: { name: 'duskfiber', kind: 'hasOne', target: 'Duskfiber' },
    },
    stateMachine: itemStateMachine(),
    behaviors: {
      degrade: {
        description: 'Reduce durability with each cast',
        rules: ['Each cast consumes one durability point'],
        auth: { roles: ['maintainer'] },
      },
      repair: {
        description: 'Re-string and straighten the rod at a carpentry bench',
        rules: ['Requires Carpentry: Novice', 'Repair costs one branch per condition tier restored'],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

  RiverTrout: fish({
    material: 'Grass', weight: 0.8,
    description: 'A quick, silver-flanked fish of running water. Edible, and good cooked.',
    goal: 'The river catch (Phase 322)',
  }),
  LakeCarp: fish({
    material: 'Sand', weight: 1.4,
    description: 'A heavy, slow fish of still lakes. Edible, and the commonest catch of a lake.',
    goal: 'The lake catch (Phase 322)',
  }),
  SeaMackerel: fish({
    material: 'Snow', weight: 0.9, rarity: 'uncommon',
    description: 'A banded fish of the open sea. Edible; the sea gives it only to a rod cast from the shore.',
    goal: 'The sea catch (Phase 322)',
  }),
}
