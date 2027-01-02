const { defineEntity, RARITIES, DURABILITY_STATES, itemStateMachine, itemShape } = require('./shared')

// Phase 350 — light sources are items: crafted, carried, held and placed from the hotbar as station types
// (StationPlacement), their light in `Lights` (gameplay/lights.js).
function lightItem({ type, description, weight, archetype, parts, stackable }) {
  return defineEntity({
    tags: ['item', 'station'],
    description: `${description} Placed from the hotbar as a ${type}.`,
    goal: 'Something a player can do about the night (Phase 350)',
    fields: {
      id:        { type: 'uuid', primaryKey: true },
      condition: { type: 'enum', values: DURABILITY_STATES },
      weight:    { type: 'decimal', description: `kg per ${type}`, defaultValue: weight },
      rarity:    { type: 'enum', values: RARITIES, defaultValue: 'common' },
      stackable: { type: 'boolean', description: `Whether ${type}s share a slot`, defaultValue: stackable },
      shape: itemShape({ archetype, parts }),
      durability: { type: 'integer', description: 'Structural integrity', defaultValue: 100 },
    },
    stateMachine: itemStateMachine(),
    behaviors: {
      degrade: {
        description: `A ${type} does not wear while carried`,
        rules: [`Normal inventory storage never degrades a ${type}`],
        auth: { roles: ['maintainer'] },
      },
      repair: {
        description: `Re-join a worn ${type} at a carpentry bench`,
        rules: ['Requires a carpentry bench; no additional materials consumed'],
        auth: { roles: ['maintainer'] },
      },
    },
  })
}

module.exports = {
  Torch: lightItem({
    type: 'torch', weight: 0.5, stackable: true, archetype: 'torch', parts: { handle: 'Thornwood', head: 'Duskfiber' },
    description: 'A stick wrapped in oiled fibre. It burns for a while, in the hand or stood on the ground or a wall.',
  }),
  Campfire: lightItem({
    type: 'campfire', weight: 6.0, stackable: false, archetype: 'campfire', parts: { stones: 'Ashite', logs: 'Thornwood' },
    description: 'A ring of stones around stacked wood. Fed with branches or logs it burns, cooks and keeps night hunters off.',
  }),
  Lantern: lightItem({
    type: 'lantern', weight: 2.0, stackable: false, archetype: 'lantern', parts: { frame: 'Ferrite', glass: 'Aethermite' },
    description: 'A ferrite cage around a glowing aethermite core. It does not burn out.',
  }),
}
