const { defineEntity } = require('@newel/core')

const RARITIES = ['common', 'uncommon', 'rare', 'epic', 'legendary']
const DURABILITY_STATES = ['pristine', 'worn', 'damaged', 'broken']

function itemStateMachine() {
  return {
    field: 'condition',
    initial: 'pristine',
    states: {
      pristine: 'Freshly crafted or repaired; full stat effectiveness',
      worn:     'Showing use; minor stat penalties apply',
      damaged:  'Significantly degraded; notable stat penalties; repair strongly advised',
      broken:   { description: 'Unusable; must be repaired at a workshop before use', terminal: false },
    },
    transitions: [
      { from: 'pristine', to: 'worn',    trigger: 'degrade' },
      { from: 'worn',     to: 'damaged', trigger: 'degrade' },
      { from: 'damaged',  to: 'broken',  trigger: 'degrade' },
      { from: 'broken',   to: 'pristine', trigger: 'repair' },
      { from: 'damaged',  to: 'pristine', trigger: 'repair' },
      { from: 'worn',     to: 'pristine', trigger: 'repair' },
    ],
  }
}

// Structured runtime repair spec consumed by CraftingSlice.repair() (src/crafting/).
// The prose `repair` behavior rules on each item carry the design intent; this
// json field is the single source of truth for in-game repair resolution — the
// required station, materials consumed, and skill guards (skill key + minimum
// tier). `materials`/`skillGuards` entries reference entity keys from
// GameData.ITEMS or GameData.MATERIALS and GameData.SKILLS respectively. Items
// whose prose repair rules reference unmodelled entities (e.g. the VoiditeEdge /
// VoidRuneTablet "refined voidite shard" + VoidTouched profession) omit this
// field and are deferred until those entities exist.
function repairData({ station = '', materials = [], skillGuards = [] }) {
  return {
    type: 'json',
    description:
      'Structured repair spec: required station, materials consumed on repair, and skill guards (skill key + minimum tier).',
    defaultValue: { station, materials, skillGuards },
  }
}

function consumableStateMachine() {
  return {
    field: 'condition',
    initial: 'pristine',
    states: {
      pristine: 'Full potency or freshness; ready for use',
      worn:     'Reduced potency; still usable',
      damaged:  'Significantly degraded; use with caution',
      broken:   { description: 'Spoiled or fully depleted; cannot be used or repaired', terminal: true },
    },
    transitions: [
      { from: 'pristine', to: 'worn',    trigger: 'degrade' },
      { from: 'worn',     to: 'damaged', trigger: 'degrade' },
      { from: 'damaged',  to: 'broken',  trigger: 'degrade' },
    ],
  }
}

// Equipment-visual fields attached to equippable items (docs/characters.md §6, §7,
// §10, §16, §17, §21, §35, §39). Separate from the item's inventory/economic
// fields — these describe how the item composes into a character's visual
// appearance. Non-equippable items (ingots, food, components) omit these.
function equipmentVisualFields({ slot, deformationMode, masks, hideRegions, attachments, minLodLevel, size, metalTone, emissionColor = 200, compatibleTags, defense = 0, outfit }) {
  return {
    equipmentSlot:   { type: 'string', description: 'Equipment slot — what is equipped (§6)', defaultValue: slot },
    deformationMode: { type: 'string', description: 'SKINNED | RIGID | HYBRID (§10)', defaultValue: deformationMode },
    masks:           { type: 'json', description: 'Color/mask regions present on the asset (§17)', defaultValue: masks },
    hideRegions:     { type: 'json', description: 'Body regions this item hides to prevent clipping (§16)', defaultValue: hideRegions },
    attachments:     { type: 'json', description: 'Attachment state → socket map (§7)', defaultValue: attachments },
    minLodLevel:     { type: 'integer', description: 'Coarsest LOD at which this part still renders (§35)', defaultValue: minLodLevel },
    size:            { type: 'json', description: 'Placeholder mesh extents [x, y, z]', defaultValue: size },
    metalTone:       { type: 'string', description: 'Metal tone for metal-mask regions (§21)', defaultValue: metalTone },
    emissionColor:   { type: 'integer', description: 'Palette index in the emission region (192–223) for emissive regions (§22)', defaultValue: emissionColor },
    compatibleTags:  { type: 'json', description: 'Semantic tags required to equip (§39)', defaultValue: compatibleTags },
    defense:         { type: 'integer', description: 'Defense contributed to the character window total while worn (Phase 47); the panel sums this field, never prose', defaultValue: defense },
    // Phase 405 — clothes redraw the wearer's body instead of hanging a model on it: models/characters/outfits/<outfit>_<body>.glb.raw.
    ...(outfit ? { outfit: { type: 'string', description: 'Outfit the wearer\'s body is drawn in while this is worn: models/characters/outfits/<outfit>_<body>.glb.raw', defaultValue: outfit } } : {}),
  }
}

// Phase 295 — an equipment item's category and traits (fabric/gameplay/equipment.js). What it can do in the world
// follows from them by the work table; no item declares a tool type.
//   traits: { <Trait>: { strength, grade? } }, strength 1.0 = the baseline of the item that did the job before.
function equipmentFields({ category, traits, tier }) {
  return {
    equipmentCategory: { type: 'string', description: 'Equipment category (Phase 295): knife, sword, axe, hammer, pick, shovel…', defaultValue: category },
    traits:            { type: 'json', description: 'Traits and strengths (Phase 295): { <Trait>: { strength, grade? } }; the working part\'s material may raise them', defaultValue: traits },
    tier:              { type: 'string', description: 'Gear tier (Phase 229, a skill tier): the highest ability or recipe tier this item allows (GearTiers)', defaultValue: tier },
  }
}

// Phase 295 — what a piece of armour takes off each damage type (Equipment.damageTypes): a share in [0, 1) of
// that type's part of a hit. The runtime applies it in Phase 296.
function protectionField({ slashing, blunt, piercing }) {
  return {
    protection: { type: 'json', description: 'Share of each damage type this piece takes off a hit (Phase 295): { slashing, blunt, piercing }', defaultValue: { slashing, blunt, piercing } },
  }
}

const { itemShape } = require('./shape')

module.exports = { itemShape, defineEntity, RARITIES, DURABILITY_STATES, itemStateMachine, consumableStateMachine, equipmentVisualFields, equipmentFields, protectionField, repairData }
