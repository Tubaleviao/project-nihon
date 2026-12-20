const { defineEntity, RARITIES, DURABILITY_STATES, itemStateMachine, consumableStateMachine, itemShape } = require('./shared')

// Phase 236 — what the Barber (gameplay/barber.js) needs: scissors (wear by one a cut) and one hair dye per colour
// family (used up on a change). The Stylist Bench is a station item (items/furniture.js).
const DYE_LIQUID = { NightHairDye: 'Duskfiber', ChestnutHairDye: 'Thornwood', GoldHairDye: 'Aethermite', EmberHairDye: 'Lumenfite', FrostHairDye: 'Snow', DuskHairDye: 'Grass' }

const dye = (key, liquid) => defineEntity({
  tags: ['item'],
  description: `A sealed flask of ${liquid.toLowerCase()}-tinted hair dye. Painting the hair with it uses it up.`,
  goal: 'The colour half of the Barber: one dye per colour family (Phase 236)',
  fields: {
    id:        { type: 'uuid', primaryKey: true },
    condition: { type: 'enum', values: DURABILITY_STATES },
    weight:    { type: 'decimal', description: 'kg per flask', defaultValue: 0.2 },
    rarity:    { type: 'enum', values: RARITIES, defaultValue: 'common' },
    stackable: { type: 'boolean', description: 'True; stacks in the pack', defaultValue: true },
    shape: itemShape({ archetype: 'potion', parts: { glass: 'Sand', liquid } }),
    durability: { type: 'integer', description: 'Potency', defaultValue: 100 },
  },
  relations: {},
  stateMachine: consumableStateMachine(),
  behaviors: {
    degrade: {
      description: 'A dye does not wear while carried',
      rules: ['Normal inventory storage never degrades a dye'],
      auth: { roles: ['maintainer'] },
    },
  },
})

module.exports = {
  Scissors: defineEntity({
    tags: ['item'],
    description: 'Ferrite shears. They cut hair into another style at a Stylist Bench and dull with each cut.',
    goal: 'The style half of the Barber: worn by one a cut (Phase 236)',
    fields: {
      id:        { type: 'uuid', primaryKey: true },
      condition: { type: 'enum', values: DURABILITY_STATES },
      weight:    { type: 'decimal', description: 'kg; affects carry capacity', defaultValue: 0.2 },
      rarity:    { type: 'enum', values: RARITIES, defaultValue: 'common' },
      stackable: { type: 'boolean', description: 'False; each pair wears on its own', defaultValue: false },
      shape: itemShape({ archetype: 'shard', parts: { body: 'Ferrite' } }),
      durability: { type: 'integer', description: 'Cuts left before the scissors are worn out', defaultValue: 30 },
    },
    relations: {
      ferrite:   { name: 'ferrite',   kind: 'hasOne', target: 'Ferrite' },
    },
    stateMachine: itemStateMachine(),
    behaviors: {
      degrade: {
        description: 'Each haircut wears the scissors by one',
        rules: ['A change of hair style at a Stylist Bench uses one durability point'],
        auth: { roles: ['maintainer'] },
      },
      repair: {
        description: 'Whet the shears at a forge',
        rules: ['Repair costs one ferrite ingot'],
        auth: { roles: ['maintainer'] },
      },
    },
  }),
  ...Object.fromEntries(Object.entries(DYE_LIQUID).map(([k, l]) => [k, dye(k, l)])),
}
