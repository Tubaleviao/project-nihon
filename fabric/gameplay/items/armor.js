const { defineEntity, RARITIES, DURABILITY_STATES, itemStateMachine, equipmentVisualFields, repairData, itemShape, protectionField, equipmentFields } = require('./shared')

module.exports = {

  // ─── FerriteHelmet ────────────────────────────────────────────────────────
  FerriteHelmet: defineEntity({
    tags: ['item'],
    description:
      'Simple open-faced helmet shaped from ferrite plate. ' +
      'Offers reliable head protection against blunt and slashing attacks at early-game cost.',
    goal: 'Entry-level head armour; accessible to any player who reaches Smithing: Novice',
    fields: {
      id:        { type: 'uuid', primaryKey: true },
      condition: { type: 'enum', values: DURABILITY_STATES },
      weight:    { type: 'decimal', description: 'kg', defaultValue: 2.1 },
      rarity:    { type: 'enum', values: RARITIES, defaultValue: 'common' },
      stackable: { type: 'boolean', description: 'Always false for armour pieces', defaultValue: false },
      shape: itemShape({ archetype: 'helmet', parts: { shell: 'Ferrite', trim: 'Ferrite' } }),
      durability: { type: 'integer', description: 'Remaining durability points before condition degrades', defaultValue: 120 },
      ...protectionField({ slashing: 0.3, blunt: 0.3, piercing: 0.15 }),
      repair: repairData({
        station: 'forge',
        materials: [{ item: 'FerriteIngot', quantity: 1 }],
        skillGuards: [{ skill: 'Smithing', tier: 'novice' }],
      }),
      ...equipmentVisualFields({
        slot: 'Head',
        defense: 4,
        deformationMode: 'RIGID',
        masks: { primary: true, secondary: true, accent: true, metal: true, emission: false, wear: true },
        hideRegions: ['Hair'],
        attachments: { equipped: 'socket_head', stored: 'socket_back' },
        minLodLevel: 2,
        size: [0.34, 0.34, 0.34],
        metalTone: 'ferrite',
        compatibleTags: ['humanoid', 'can_wear_helmet'],
      }),
    },
    relations: {
      ferrite: { name: 'ferrite', kind: 'hasOne', target: 'Ferrite' },
    },
    stateMachine: itemStateMachine(),
    behaviors: {
      degrade: {
        description: 'Condition worsens when struck in combat',
        rules: ['Critical hits degrade armour two condition steps instead of one'],
        auth: { roles: ['maintainer'] },
      },
      repair: {
        description: 'Hammer back to shape at a forge',
        rules: ['Requires one ferrite ingot; Smithing: Novice'],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

  // ─── VeilsteelChestplate ──────────────────────────────────────────────────
  VeilsteelChestplate: defineEntity({
    tags: ['item'],
    description:
      'Full torso armour forged from veilsteel plates over a ferrite under-layer. ' +
      'Exceptional physical protection; its anti-magic properties passively drain spell effects applied to the wearer.',
    goal: 'Signature mid-tier armour for Warriors; counters mage-heavy group compositions',
    fields: {
      id:        { type: 'uuid', primaryKey: true },
      condition: { type: 'enum', values: DURABILITY_STATES },
      weight:    { type: 'decimal', description: 'kg', defaultValue: 9.8 },
      rarity:    { type: 'enum', values: RARITIES, defaultValue: 'uncommon' },
      stackable: { type: 'boolean', description: 'Always false for armour pieces', defaultValue: false },
      shape: itemShape({ archetype: 'chestplate', parts: { plate: 'Veilsteel', under: 'Ferrite' } }),
      durability: { type: 'integer', description: 'Remaining durability points before condition degrades', defaultValue: 250 },
      ...protectionField({ slashing: 0.45, blunt: 0.4, piercing: 0.35 }),
      repair: repairData({
        station: 'master forge',
        materials: [{ item: 'VeilsteelIngot', quantity: 1 }, { item: 'FerriteIngot', quantity: 1 }],
        skillGuards: [{ skill: 'Smithing', tier: 'journeyman' }],
      }),
      ...equipmentVisualFields({
        slot: 'Chest',
        defense: 10,
        deformationMode: 'HYBRID',
        masks: { primary: true, secondary: true, accent: true, metal: true, emission: false, wear: true },
        hideRegions: ['BodyChest', 'BodyShoulders'],
        attachments: { equipped: 'socket_chest', stored: 'socket_back' },
        minLodLevel: 2,
        size: [0.70, 0.55, 0.42],
        metalTone: 'veilsteel',
        compatibleTags: ['humanoid', 'has_hands'],
      }),
    },
    relations: {
      veilsteel: { name: 'veilsteel', kind: 'hasOne', target: 'Veilsteel' },
      ferrite:   { name: 'ferrite',   kind: 'hasOne', target: 'Ferrite' },
    },
    stateMachine: itemStateMachine(),
    behaviors: {
      degrade: {
        description: 'Condition worsens when struck in combat',
        rules: [
          'Void-damage attacks bypass physical resistance and degrade veilsteel at double rate',
          'Standard physical strikes degrade at half the rate of ferrite armour',
        ],
        auth: { roles: ['maintainer'] },
      },
      repair: {
        description: 'Reforge at a master forge',
        rules: [
          'Requires Smithing: Journeyman',
          'Repair costs one veilsteel ingot and one ferrite ingot',
        ],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

  // ─── NoviceTunic ──────────────────────────────────────────────────────────
  // Phase 180 — the starting outfit. Phase 262: no longer given (the starting kit is empty); it is sewn at a
  // carpentry bench (RecipeNoviceTunic), and a new character has a plain shirt and shorts on (Phase 405).
  // Worn, it dresses the whole body: vest, belt, neckerchief, gloves, trousers and shoes (`outfit`).
  NoviceTunic: defineEntity({
    tags: ['item'],
    description:
      'Plain woven tunic with a belted waist, sewn from duskfiber at a carpentry bench. ' +
      'Barely armour at all; it marks a newcomer and is replaced as soon as anything better is made.',
    goal: 'A cheap first garment anyone can sew; nobody is handed one (NoPayToWin, no class kits, Phase 262)',
    fields: {
      id:        { type: 'uuid', primaryKey: true },
      condition: { type: 'enum', values: DURABILITY_STATES },
      weight:    { type: 'decimal', description: 'kg', defaultValue: 0.8 },
      rarity:    { type: 'enum', values: RARITIES, defaultValue: 'common' },
      stackable: { type: 'boolean', description: 'Always false for armour pieces', defaultValue: false },
      shape: itemShape({ archetype: 'chestplate', parts: { plate: 'Duskfiber', under: 'Duskfiber' } }),
      durability: { type: 'integer', description: 'Remaining durability points before condition degrades', defaultValue: 60 },
      ...protectionField({ slashing: 0.05, blunt: 0.05, piercing: 0.05 }),
      repair: repairData({
        station: 'carpentry bench',
        materials: [{ item: 'Duskfiber', quantity: 1 }],
        skillGuards: [{ skill: 'Carpentry', tier: 'novice' }],
      }),
      ...equipmentVisualFields({
        slot: 'Chest',
        defense: 1,
        deformationMode: 'SKINNED',
        masks: { primary: true, secondary: true, accent: true, metal: false, emission: false, wear: true },
        hideRegions: ['BodyChest'],
        attachments: { equipped: 'socket_chest', stored: 'socket_back' },
        minLodLevel: 2,
        size: [0.62, 0.50, 0.36],
        metalTone: 'none',
        compatibleTags: ['humanoid'],
        outfit: 'novice',
      }),
    },
    relations: {
      duskfiber: { name: 'duskfiber', kind: 'hasOne', target: 'Duskfiber' },
    },
    stateMachine: itemStateMachine(),
    behaviors: {
      degrade: {
        description: 'Condition worsens when struck in combat',
        rules: ['Wears out faster than any crafted armour'],
        auth: { roles: ['maintainer'] },
      },
      repair: {
        description: 'Patch the weave at a crafting bench',
        rules: ['Requires one duskfiber strand per condition tier restored', 'Carpentry: Novice'],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

  // ─── DuskfiberCloak ───────────────────────────────────────────────────────
  DuskfiberCloak: defineEntity({
    tags: ['item'],
    description:
      'Hooded cloak woven from duskfiber bast. Provides minimal physical protection but grants ' +
      'a passive stealth bonus in low-light conditions and dampens magical signature detection.',
    goal: 'Light armour option for Pathfinders and stealth-focused players; tradeoff: protection for concealment',
    fields: {
      id:        { type: 'uuid', primaryKey: true },
      condition: { type: 'enum', values: DURABILITY_STATES },
      weight:    { type: 'decimal', description: 'kg', defaultValue: 0.6 },
      rarity:    { type: 'enum', values: RARITIES, defaultValue: 'uncommon' },
      stackable: { type: 'boolean', description: 'Always false for armour pieces', defaultValue: false },
      shape: itemShape({ archetype: 'cloak', parts: { body: 'Duskfiber', trim: 'Duskfiber' } }),
      durability: { type: 'integer', description: 'Remaining durability points before condition degrades', defaultValue: 80 },
      ...protectionField({ slashing: 0.1, blunt: 0.05, piercing: 0.05 }),
      repair: repairData({
        station: 'carpentry bench',
        materials: [{ item: 'Duskfiber', quantity: 2 }],
        skillGuards: [{ skill: 'Carpentry', tier: 'apprentice' }],
      }),
      ...equipmentVisualFields({
        slot: 'Cape',
        defense: 2,
        deformationMode: 'SKINNED',
        masks: { primary: true, secondary: false, accent: false, metal: false, emission: false, wear: true },
        hideRegions: [],
        attachments: { equipped: 'socket_cape', stored: 'socket_back' },
        minLodLevel: 2,
        size: [0.70, 0.90, 0.14],
        metalTone: 'none',
        compatibleTags: ['has_back_socket'],
      }),
    },
    relations: {
      duskfiber: { name: 'duskfiber', kind: 'hasOne', target: 'Duskfiber' },
    },
    stateMachine: itemStateMachine(),
    behaviors: {
      degrade: {
        description: 'Condition worsens from physical damage and prolonged exposure to fire or acid',
        rules: ['Fire damage instantly jumps condition from worn to broken'],
        auth: { roles: ['maintainer'] },
      },
      repair: {
        description: 'Re-weave tears at a crafting bench',
        rules: [
          'Requires two duskfiber strands per condition tier restored',
          'Carpentry: Apprentice',
        ],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

  // ─── FerriteShield ────────────────────────────────────────────────────────
  FerriteShield: defineEntity({
    tags: ['item'],
    description:
      'Round shield of ferrite-plated hardwood. Blocks melee and missile strikes ' +
      'at the cost of mobility; the standard off-hand defence for early-game fighters.',
    goal: 'Provide an entry-level off-hand defensive option for shield-wielding characters',
    fields: {
      id:        { type: 'uuid', primaryKey: true },
      condition: { type: 'enum', values: DURABILITY_STATES },
      weight:    { type: 'decimal', description: 'kg', defaultValue: 5.5 },
      rarity:    { type: 'enum', values: RARITIES, defaultValue: 'common' },
      stackable: { type: 'boolean', description: 'Always false for shields', defaultValue: false },
      shape: itemShape({ archetype: 'shield', parts: { face: 'Ferrite', rim: 'Ferrite' } }),
      durability: { type: 'integer', description: 'Remaining durability points before condition degrades', defaultValue: 180 },
      ...protectionField({ slashing: 0.35, blunt: 0.35, piercing: 0.3 }),
      ...equipmentFields({ category: 'shield', traits: { Blunt: { strength: 1.0, grade: 'heavy' } }, tier: 'apprentice' }),
      repair: repairData({
        station: 'forge',
        materials: [{ item: 'FerriteIngot', quantity: 1 }],
        skillGuards: [{ skill: 'Smithing', tier: 'novice' }],
      }),
      ...equipmentVisualFields({
        slot: 'OffHand',
        defense: 6,
        deformationMode: 'RIGID',
        masks: { primary: true, secondary: false, accent: true, metal: true, emission: false, wear: true },
        hideRegions: [],
        attachments: { equipped: 'socket_shield', stored: 'socket_back' },
        minLodLevel: 2,
        size: [0.55, 0.75, 0.08],
        metalTone: 'ferrite',
        compatibleTags: ['has_hands', 'can_wield_weapon'],
      }),
    },
    relations: {
      ferrite: { name: 'ferrite', kind: 'hasOne', target: 'Ferrite' },
    },
    stateMachine: itemStateMachine(),
    behaviors: {
      degrade: {
        description: 'Condition worsens as the shield absorbs blows',
        rules: ['Blocking heavy or void attacks degrades the shield at double rate'],
        auth: { roles: ['maintainer'] },
      },
      repair: {
        description: 'Re-plate and re-band the shield at a forge',
        rules: ['Requires one ferrite ingot; Smithing: Novice'],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

}
