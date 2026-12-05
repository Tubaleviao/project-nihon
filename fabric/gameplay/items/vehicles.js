const { defineEntity, RARITIES, DURABILITY_STATES, itemStateMachine, itemShape } = require('./shared')

// Phase 234 — boats. A raft (wood and fibre, carpentry, early tier) and a boat (planks and nails, later tier) are
// items carried in the pack and placed on water from the hotbar. The vehicle table (gameplay/vehicles.js) holds
// their speed, seats, durability and draft; the items hold what they are made of and how they are carried.
// FerriteNails is the fastening a boat needs (a component, like FerriteIngot).

module.exports = {

  // ─── Raft ─────────────────────────────────────────────────────────────────
  Raft: defineEntity({
    tags: ['item', 'vehicle'],
    description:
      'A log raft lashed with duskfiber. Placed on water deeper than its draft; carries two. ' +
      'Slower than a boat, and it wears as it crosses.',
    goal: 'The first way across a lake or river without walking the shore (Phase 234)',
    fields: {
      id:        { type: 'uuid', primaryKey: true },
      condition: { type: 'enum', values: DURABILITY_STATES },
      weight:    { type: 'decimal', description: 'kg per raft', defaultValue: 40.0 },
      rarity:    { type: 'enum', values: RARITIES, defaultValue: 'common' },
      stackable: { type: 'boolean', description: 'False; one raft per slot', defaultValue: false },
      shape: itemShape({ archetype: 'bed', parts: { frame: 'Thornwood', mattress: 'Duskfiber' } }),
      durability: { type: 'integer', description: 'Structural integrity', defaultValue: 200 },
    },
    relations: {
      thornwood: { name: 'thornwood', kind: 'hasOne', target: 'Thornwood' },
      duskfiber: { name: 'duskfiber', kind: 'hasOne', target: 'Duskfiber' },
    },
    stateMachine: itemStateMachine(),
    behaviors: {
      degrade: {
        description: 'A raft does not wear while carried; it wears only as it crosses water',
        rules: ['Normal inventory storage never degrades a raft'],
        auth: { roles: ['maintainer'] },
      },
      repair: {
        description: 'Re-lash a worn raft at a carpentry bench',
        rules: ['Requires a carpentry bench; no additional materials consumed'],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

  // ─── Boat ─────────────────────────────────────────────────────────────────
  Boat: defineEntity({
    tags: ['item', 'vehicle'],
    description:
      'A planked, nailed boat. Faster than a raft, carries four, and needs deeper water than a raft does. ' +
      'Placed on water from the hotbar; its owner can pick it up again.',
    goal: 'Cross the big lakes and the sea faster and carry a crew (Phase 234)',
    fields: {
      id:        { type: 'uuid', primaryKey: true },
      condition: { type: 'enum', values: DURABILITY_STATES },
      weight:    { type: 'decimal', description: 'kg per boat', defaultValue: 120.0 },
      rarity:    { type: 'enum', values: RARITIES, defaultValue: 'common' },
      stackable: { type: 'boolean', description: 'False; one boat per slot', defaultValue: false },
      shape: itemShape({ archetype: 'chest', parts: { box: 'Thornwood', band: 'Ferrite' } }),
      durability: { type: 'integer', description: 'Structural integrity', defaultValue: 800 },
    },
    relations: {
      thornwood: { name: 'thornwood', kind: 'hasOne', target: 'Thornwood' },
      ferrite:   { name: 'ferrite',   kind: 'hasOne', target: 'Ferrite' },
    },
    stateMachine: itemStateMachine(),
    behaviors: {
      degrade: {
        description: 'A boat does not wear while carried; it wears only as it crosses water',
        rules: ['Normal inventory storage never degrades a boat'],
        auth: { roles: ['maintainer'] },
      },
      repair: {
        description: 'Re-plank and re-nail a worn boat at a carpentry bench',
        rules: ['Requires a carpentry bench; no additional materials consumed'],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

  // ─── FerriteNails ─────────────────────────────────────────────────────────
  FerriteNails: defineEntity({
    tags: ['item'],
    description: 'Short ferrite nails drawn from an ingot. The fastening for planked wooden work such as a boat.',
    goal: 'A stackable smithing component that lets carpentry fasten planks to a hull (Phase 234)',
    fields: {
      id:        { type: 'uuid', primaryKey: true },
      condition: { type: 'enum', values: DURABILITY_STATES },
      weight:    { type: 'decimal', description: 'kg per nail', defaultValue: 0.05 },
      rarity:    { type: 'enum', values: RARITIES, defaultValue: 'common' },
      stackable: { type: 'boolean', description: 'True; stacks up to 100 per slot', defaultValue: true },
      shape: itemShape({ archetype: 'ingot', parts: { body: 'Ferrite' } }),
      durability: { type: 'integer', description: 'Structural integrity', defaultValue: 50 },
    },
    relations: {
      ferrite: { name: 'ferrite', kind: 'hasOne', target: 'Ferrite' },
    },
    stateMachine: itemStateMachine(),
    behaviors: {
      degrade: {
        description: 'Nails do not wear while carried',
        rules: ['Normal inventory storage never degrades nails'],
        auth: { roles: ['maintainer'] },
      },
      repair: {
        description: 'Nails are not repaired; a bent one is replaced',
        rules: ['Repair is not offered for nails'],
        auth: { roles: ['maintainer'] },
      },
    },
  }),
}
