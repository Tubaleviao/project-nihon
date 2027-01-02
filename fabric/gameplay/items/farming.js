const { defineEntity, RARITIES, DURABILITY_STATES, itemStateMachine, consumableStateMachine, repairData, itemShape, equipmentFields } = require('./shared')

// Phase 338 — farming. The stone hoe is what the `till` work asks for (Equipment.workTraits: a hoe, never bare hands).
// Seeds come from wild plants (LooseItems.seeds) and from a ripe crop; the produce is food (Consumables). Which seed
// grows into what, where and how fast is the crop table (../farming.js).
function seeds({ material, crop, description }) {
  return defineEntity({
    tags: ['item'],
    description,
    goal: `Planted in tilled soil, grows into ${crop} (Phase 338)`,
    fields: {
      id:        { type: 'uuid', primaryKey: true },
      condition: { type: 'enum', values: DURABILITY_STATES },
      weight:    { type: 'decimal', description: 'kg per handful', defaultValue: 0.05 },
      rarity:    { type: 'enum', values: RARITIES, defaultValue: 'common' },
      stackable: { type: 'boolean', description: 'True; seeds stack', defaultValue: true },
      shape: itemShape({ archetype: 'seeds', parts: { body: material } }),
      durability: { type: 'integer', description: 'Seeds keep; nothing wears them', defaultValue: 100 },
    },
    relations: {},
    stateMachine: consumableStateMachine(),
    behaviors: {
      degrade: {
        description: 'Seeds kept in the wet spoil slowly, like any food',
        rules: ['Dry seeds keep; spoiled seeds do not sprout'],
        auth: { roles: ['maintainer'] },
      },
      plant: {
        description: 'Plant in a tilled spot of a biome and soil the crop grows in',
        rules: ['The host checks the spot, the biome and the seed in the hand', 'One seed is spent per spot'],
        auth: { roles: ['maintainer'] },
      },
    },
  })
}

function produce({ material, weight, description, archetype = 'produce' }) {
  return defineEntity({
    tags: ['item'],
    description,
    goal: 'The harvest of a tended field: food a farmer eats or trades (Phase 338)',
    fields: {
      id:        { type: 'uuid', primaryKey: true },
      condition: { type: 'enum', values: DURABILITY_STATES },
      weight:    { type: 'decimal', description: 'kg per unit', defaultValue: weight },
      rarity:    { type: 'enum', values: RARITIES, defaultValue: 'common' },
      stackable: { type: 'boolean', description: 'True; produce stacks', defaultValue: true },
      shape: itemShape({ archetype, parts: archetype === 'produce' ? { body: material, leaf: 'Grass' } : { core: material, frame: material } }),
      durability: { type: 'integer', description: 'Freshness; hits 0 when spoiled', defaultValue: 100 },
    },
    relations: {},
    stateMachine: consumableStateMachine(),
    behaviors: {
      degrade: {
        description: 'Produce spoils over real time, like any food',
        rules: ['A cold-cellar structure halves the spoiling rate', 'Spoiled produce cannot be eaten'],
        auth: { roles: ['maintainer'] },
      },
    },
  })
}

module.exports = {
  // ─── StoneHoe ─────────────────────────────────────────────────────────────
  StoneHoe: defineEntity({
    tags: ['item'],
    description: 'A flat stone blade set across a long branch. Breaks grass and soil into a bed for seeds.',
    goal: 'The first farming tool: the hoe the till work asks for (Phase 338)',
    fields: {
      id:        { type: 'uuid', primaryKey: true },
      condition: { type: 'enum', values: DURABILITY_STATES },
      weight:    { type: 'decimal', description: 'kg; affects carry capacity', defaultValue: 1.4 },
      rarity:    { type: 'enum', values: RARITIES, defaultValue: 'common' },
      stackable: { type: 'boolean', description: 'Whether multiple instances stack in inventory', defaultValue: false },
      shape: itemShape({ archetype: 'hoe', parts: { head: 'Ashite', handle: 'Thornwood' } }),
      durability: { type: 'integer', description: 'Remaining durability points before condition degrades', defaultValue: 80 },
      ...equipmentFields({ category: 'hoe', traits: { Blunt: { strength: 2, grade: 'light' } }, tier: 'novice' }),
      repair: repairData({
        station: 'carpentry bench',
        materials: [{ item: 'LooseStone', quantity: 1 }],
        skillGuards: [{ skill: 'Carpentry', tier: 'novice' }],
      }),
    },
    relations: {},
    stateMachine: itemStateMachine(),
    behaviors: {
      degrade: {
        description: 'Lose durability when tilling',
        rules: ['At 0 durability the item transitions to broken'],
        auth: { roles: ['maintainer'] },
      },
      repair: {
        description: 'Restore durability at a carpentry bench',
        rules: ['Requires Carpentry: Novice', 'Consumes 1 LooseStone per repair'],
        auth: { roles: ['maintainer'] },
      },
      till: {
        description: 'Till a spot of soil in reach',
        rules: ['The host checks the ground, the reach and the claim', 'One point of wear per tilled spot'],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

  SunwheatSeeds:   seeds({ material: 'Sand', crop: 'Sunwheat', description: 'A handful of pale grain shaken from wild grass.' }),
  MarrowrootSeeds: seeds({ material: 'Soil', crop: 'Marrowroot', description: 'Small dark seeds from the forest floor.' }),
  DuskbeanSeeds:   seeds({ material: 'Duskfiber', crop: 'Duskbean', description: 'Violet beans, dry enough to plant.' }),

  Sunwheat:   produce({ material: 'Sand', weight: 0.2, description: 'A sheaf of golden ears. Chewed raw it fills a little.' }),
  Marrowroot: produce({ material: 'Thornwood', weight: 0.4, description: 'A thick, sweet root that keeps a traveller going.' }),
  Duskbean:   produce({ material: 'Duskfiber', weight: 0.2, description: 'Plump violet pods from the twilight groves.' }),

  // Phase 352 — what kept animals give (the `husbandry` blocks of the temperate creatures).
  Truffle: produce({ material: 'Soil', weight: 0.2, description: 'A knobbed, earthy truffle a kept boar roots up.' }),
  BisonWool: produce({ material: 'Duskfiber', weight: 0.4, description: 'A thick tuft of bison wool, combed from a kept animal.', archetype: 'orb' }), // not food
  HawkEgg: produce({ material: 'Ashite', weight: 0.1, description: 'A speckled egg a kept ridge hawk lays.' }),
}
