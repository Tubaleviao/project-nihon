const { defineEntity } = require('@newel/core')

const TECH_STATES = ['locked', 'researching', 'unlocked']

function technologyStateMachine() {
  return {
    field: 'status',
    initial: 'locked',
    states: {
      locked:      'Prerequisites not yet met; technology is not visible in the research interface',
      researching: 'Player or guild has committed resources; research progresses over time',
      unlocked:    { description: 'Research complete; all associated recipes and abilities are available', terminal: true },
    },
    transitions: [
      { from: 'locked',      to: 'researching', trigger: 'beginResearch' },
      { from: 'researching', to: 'unlocked',    trigger: 'completeResearch' },
    ],
  }
}

// Structured runtime technology data consumed by TechnologySlice
// (src/technology/). The relations/behaviors carry the graph view used by the
// bible/wiki generators; this json field is the single source of truth for
// in-game research resolution — recipe unlocks, prerequisite technologies,
// research duration (seconds), and the material cost consumed on beginResearch.
function techData(tech) {
  return {
    type: 'json',
    description:
      'Structured technology data: recipe unlocks, prerequisite technologies, research duration (seconds), and material cost consumed to begin research.',
    defaultValue: tech,
  }
}

/** Phase 203 — research is per player: throws if a tech still names a settlement research site or material source. */
function validateSettlementRefs() {
  const problems = []
  for (const [key, entity] of Object.entries(module.exports)) {
    const tech = entity && entity.fields && entity.fields.tech && entity.fields.tech.defaultValue
    if (!tech) continue
    for (const f of ['researchSite', 'materialSource']) if (f in tech) problems.push(`${key}.${f}: research is per player and shared only by writing (Phase 203)`)
  }
  if (problems.length) throw new Error('Technology settlement references are invalid:\n  ' + problems.join('\n  '))
}

const { RULES, MAX_RESEARCH_COST, ResearchPointRule, validateRules, validateCosts } = require('./research_points')

module.exports = {

  validateSettlementRefs,

  ResearchPointRule,

  // ─── TechBasicSmithing ────────────────────────────────────────────────────
  TechBasicSmithing: defineEntity({
    tags: ['technology'],
    description:
      'Foundational metalworking knowledge. Unlocks the forge structure, ferrite smelting, ' +
      'and all Smithing: Novice recipes. Every civilization needs this first.',
    goal: 'Root node of the smithing tree; accessible to all players from the opening hours',
    fields: {
      id:     { type: 'uuid', primaryKey: true },
      status: { type: 'enum', values: TECH_STATES },
      researchCost: { type: 'integer', description: 'Research points spent to begin research (Phase 124); earned by the ResearchPointRule table', defaultValue: 0 },
      tier:   { type: 'integer', description: 'Technology tree tier (1 = root)' },
      tech: techData({
        unlocks: ['RecipeFerriteIngot', 'RecipeFerriteShortSword', 'RecipeFerritePick', 'RecipeSkinningKnife', 'RecipeBoneSaw', 'RecipeLockpick', 'RecipeScissors', 'RecipeForge', 'RecipeFerriteHammer', 'RecipeFerriteNails'],
        requires: [],
        researchDuration: 10,
        researchMaterials: [{ item: 'Ferrite', quantity: 4 }],
      }),
    },
    relations: {
      unlocksRecipeForge: { name: 'unlocksRecipeForge', kind: 'hasOne', target: 'RecipeForge' },
      unlocksRecipeFerriteIngot:     { name: 'unlocksRecipeFerriteIngot',     kind: 'hasOne', target: 'RecipeFerriteIngot' },
      unlocksRecipeFerriteShortSword: { name: 'unlocksRecipeFerriteShortSword', kind: 'hasOne', target: 'RecipeFerriteShortSword' },
      unlocksRecipeFerritePick:      { name: 'unlocksRecipeFerritePick',      kind: 'hasOne', target: 'RecipeFerritePick' },
      unlocksRecipeSkinningKnife:    { name: 'unlocksRecipeSkinningKnife',    kind: 'hasOne', target: 'RecipeSkinningKnife' },
      unlocksRecipeBoneSaw:          { name: 'unlocksRecipeBoneSaw',          kind: 'hasOne', target: 'RecipeBoneSaw' },
      unlocksRecipeLockpick:         { name: 'unlocksRecipeLockpick',         kind: 'hasOne', target: 'RecipeLockpick' },
      unlocksRecipeScissors:         { name: 'unlocksRecipeScissors',         kind: 'hasOne', target: 'RecipeScissors' },
      unlocksRecipeFerriteHammer:    { name: 'unlocksRecipeFerriteHammer',    kind: 'hasOne', target: 'RecipeFerriteHammer' },
      unlocksRecipeFerriteNails:     { name: 'unlocksRecipeFerriteNails',     kind: 'hasOne', target: 'RecipeFerriteNails' },
    },
    stateMachine: technologyStateMachine(),
    behaviors: {
      beginResearch: {
        description: 'Commit resources to researching basic smithing',
        rules: [
          'No prerequisites required',
          'Research is per player and can be done anywhere; it is shared only by writing a Book (Phase 203)',
        ],
        auth: { roles: ['maintainer'] },
      },
      completeResearch: {
        description: 'Finish research and unlock all basic smithing recipes',
        rules: ['Research cost fully paid; all related recipes become craftable'],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

  // ─── TechMasterForge ──────────────────────────────────────────────────────
  TechMasterForge: defineEntity({
    tags: ['technology'],
    description:
      'Advanced forge construction and temperature-control techniques. ' +
      'Unlocks the master forge structure and veilsteel recipes. ' +
      'Requires basic smithing and a supply of raw ashite ore.',
    goal: 'Mid-tier smithing unlock; drives cross-biome supply chains (volcanic ashite to temperate smiths)',
    fields: {
      id:     { type: 'uuid', primaryKey: true },
      status: { type: 'enum', values: TECH_STATES },
      researchCost: { type: 'integer', description: 'Research points spent to begin research (Phase 124); earned by the ResearchPointRule table', defaultValue: 5 },
      tier:   { type: 'integer', description: 'Technology tree tier' },
      tech: techData({
        unlocks: ['RecipeVeilsteelIngot', 'RecipeVeilsteelLongsword', 'RecipeVeilsteelChestplate', 'RecipeAshiteBlock', 'RecipeRefinedVoiditeShard', 'RecipeMasonryBench', 'RecipeMasterForge', 'RecipeVeilsteelHammer'],
        requires: ['TechBasicSmithing'],
        researchDuration: 45,
        researchMaterials: [{ item: 'Ashite', quantity: 20 }],
      }),
    },
    relations: {
      unlocksRecipeMasterForge: { name: 'unlocksRecipeMasterForge', kind: 'hasOne', target: 'RecipeMasterForge' },
      unlocksRecipeMasonryBench: { name: 'unlocksRecipeMasonryBench', kind: 'hasOne', target: 'RecipeMasonryBench' },
      requiresTechBasicSmithing:        { name: 'requiresTechBasicSmithing',        kind: 'hasOne', target: 'TechBasicSmithing' },
      unlocksRecipeVeilsteelIngot:      { name: 'unlocksRecipeVeilsteelIngot',      kind: 'hasOne', target: 'RecipeVeilsteelIngot' },
      unlocksRecipeVeilsteelLongsword:  { name: 'unlocksRecipeVeilsteelLongsword',  kind: 'hasOne', target: 'RecipeVeilsteelLongsword' },
      unlocksRecipeVeilsteelChestplate: { name: 'unlocksRecipeVeilsteelChestplate', kind: 'hasOne', target: 'RecipeVeilsteelChestplate' },
      unlocksRecipeAshiteBlock:         { name: 'unlocksRecipeAshiteBlock',         kind: 'hasOne', target: 'RecipeAshiteBlock' },
      unlocksRecipeRefinedVoiditeShard: { name: 'unlocksRecipeRefinedVoiditeShard', kind: 'hasOne', target: 'RecipeRefinedVoiditeShard' },
      unlocksRecipeVeilsteelHammer:     { name: 'unlocksRecipeVeilsteelHammer',     kind: 'hasOne', target: 'RecipeVeilsteelHammer' },
    },
    stateMachine: technologyStateMachine(),
    behaviors: {
      beginResearch: {
        description: 'Commit resources to master forge research',
        rules: [
          'Requires TechBasicSmithing: unlocked',
          'Requires Smithing: Journeyman',
          'Requires twenty raw ashite ore from the researcher\'s own pack',
        ],
        auth: { roles: ['maintainer'] },
      },
      completeResearch: {
        description: 'Finish research; master forge blueprint and veilsteel recipes become available',
        rules: ['Research cost fully paid'],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

  // ─── TechStoneTools ───────────────────────────────────────────────────────
  // Phase 260 — discovered, not researched (`discovery`): a player who has held every input of its recipes
  // (a branch and a loose stone, at any time, not necessarily together) knows it. No points, no materials,
  // no prerequisite, no book.
  TechStoneTools: defineEntity({
    tags: ['technology'],
    description:
      'Lashing a stone to a branch. Discovered the moment a player has held both a branch and a loose stone: ' +
      'the stone axe, pick, shovel, knife and hammer need no station and no research.',
    goal: 'Root of everything: the first tools a newcomer makes with bare hands (Phase 260)',
    fields: {
      id:     { type: 'uuid', primaryKey: true },
      status: { type: 'enum', values: TECH_STATES },
      researchCost: { type: 'integer', description: 'Research points spent to begin research (Phase 124); earned by the ResearchPointRule table', defaultValue: 0 },
      tier:   { type: 'integer', description: 'Technology tree tier (1 = root)' },
      tech: techData({
        unlocks: ['RecipeStoneAxe', 'RecipeStonePick', 'RecipeStoneShovel', 'RecipeStoneKnife', 'RecipeStoneHammer', 'RecipeCarpentryBench'],
        requires: [],
        researchDuration: 0,
        researchMaterials: [],
        discovery: true,
      }),
    },
    relations: {
      unlocksRecipeCarpentryBench: { name: 'unlocksRecipeCarpentryBench', kind: 'hasOne', target: 'RecipeCarpentryBench' },
      unlocksRecipeStoneAxe:    { name: 'unlocksRecipeStoneAxe',    kind: 'hasOne', target: 'RecipeStoneAxe' },
      unlocksRecipeStonePick:   { name: 'unlocksRecipeStonePick',   kind: 'hasOne', target: 'RecipeStonePick' },
      unlocksRecipeStoneShovel: { name: 'unlocksRecipeStoneShovel', kind: 'hasOne', target: 'RecipeStoneShovel' },
      unlocksRecipeStoneKnife:  { name: 'unlocksRecipeStoneKnife',  kind: 'hasOne', target: 'RecipeStoneKnife' },
      unlocksRecipeStoneHammer: { name: 'unlocksRecipeStoneHammer', kind: 'hasOne', target: 'RecipeStoneHammer' },
    },
    stateMachine: technologyStateMachine(),
    behaviors: {
      beginResearch: {
        description: 'Never begun by hand: a discovery technology is found by holding its inputs',
        rules: ['Discovery: nothing to research'],
        auth: { roles: ['maintainer'] },
      },
      completeResearch: {
        description: 'Discovered once the player has held every input of its recipes; the player is told',
        rules: ['Every input held at least once, at any time', 'A notice names the technology and what it makes'],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

  // ─── TechBasicCarpentry ───────────────────────────────────────────────────
  TechBasicCarpentry: defineEntity({
    tags: ['technology'],
    description:
      'Foundation woodworking knowledge. Unlocks the carpentry bench, plank milling, ' +
      'and basic wood-component recipes.',
    goal: 'Root node of the carpentry tree; parallel to basic smithing for wood-primary builds',
    fields: {
      id:     { type: 'uuid', primaryKey: true },
      status: { type: 'enum', values: TECH_STATES },
      researchCost: { type: 'integer', description: 'Research points spent to begin research (Phase 124); earned by the ResearchPointRule table', defaultValue: 0 },
      tier:   { type: 'integer', description: 'Technology tree tier (1 = root)' },
      tech: techData({
        unlocks: ['RecipeThornwoodPlank', 'RecipeCarpenterAxe', 'RecipeWaystone', 'RecipeBed', 'RecipeChest', 'RecipeDoor', 'RecipeSign', 'RecipeArrow', 'RecipeRaft', 'RecipeWoodenRod', 'RecipeStoneHoe', 'RecipeCookedTrout', 'RecipeCookedCarp', 'RecipeCookedMackerel'],
        requires: [],
        researchDuration: 10,
        researchMaterials: [{ item: 'Thornwood', quantity: 4 }],
      }),
    },
    relations: {
      unlocksRecipeThornwoodPlank: { name: 'unlocksRecipeThornwoodPlank', kind: 'hasOne', target: 'RecipeThornwoodPlank' },
      unlocksRecipeCarpenterAxe:   { name: 'unlocksRecipeCarpenterAxe',   kind: 'hasOne', target: 'RecipeCarpenterAxe' },
      unlocksRecipeWaystone:       { name: 'unlocksRecipeWaystone',       kind: 'hasOne', target: 'RecipeWaystone' },
      unlocksRecipeBed:            { name: 'unlocksRecipeBed',            kind: 'hasOne', target: 'RecipeBed' },
      unlocksRecipeChest:          { name: 'unlocksRecipeChest',          kind: 'hasOne', target: 'RecipeChest' },
      unlocksRecipeDoor:           { name: 'unlocksRecipeDoor',           kind: 'hasOne', target: 'RecipeDoor' },
      unlocksRecipeArrow:          { name: 'unlocksRecipeArrow',          kind: 'hasOne', target: 'RecipeArrow' },
      unlocksRecipeSign:           { name: 'unlocksRecipeSign',           kind: 'hasOne', target: 'RecipeSign' },
      unlocksRecipeRaft:           { name: 'unlocksRecipeRaft',           kind: 'hasOne', target: 'RecipeRaft' },
      unlocksRecipeStoneHoe:       { name: 'unlocksRecipeStoneHoe',       kind: 'hasOne', target: 'RecipeStoneHoe' },
      unlocksRecipeWoodenRod:      { name: 'unlocksRecipeWoodenRod',      kind: 'hasOne', target: 'RecipeWoodenRod' },
      unlocksRecipeCookedTrout: { name: 'unlocksRecipeCookedTrout', kind: 'hasOne', target: 'RecipeCookedTrout' },
      unlocksRecipeCookedCarp: { name: 'unlocksRecipeCookedCarp', kind: 'hasOne', target: 'RecipeCookedCarp' },
      unlocksRecipeCookedMackerel: { name: 'unlocksRecipeCookedMackerel', kind: 'hasOne', target: 'RecipeCookedMackerel' },
    },
    stateMachine: technologyStateMachine(),
    behaviors: {
      beginResearch: {
        description: 'Commit resources to basic carpentry research',
        rules: ['No prerequisites; requires a stockpile of thornwood logs'],
        auth: { roles: ['maintainer'] },
      },
      completeResearch: {
        description: 'Finish research and unlock carpentry bench blueprint and wood recipes',
        rules: ['Research cost fully paid'],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

  // ─── TechBoatbuilding ─────────────────────────────────────────────────────
  // Phase 234 — the boat: planked and nailed, once carpentry and smithing are both known.
  TechBoatbuilding: defineEntity({
    tags: ['technology'],
    description:
      'Planking a hull and driving ferrite nails into it. Unlocks the boat, which carries four and needs deeper water ' +
      'than a raft.',
    goal: 'Later-tier water travel: a boat crosses the big lakes and the sea (Phase 234)',
    fields: {
      id:     { type: 'uuid', primaryKey: true },
      status: { type: 'enum', values: TECH_STATES },
      researchCost: { type: 'integer', description: 'Research points spent to begin research (Phase 124); earned by the ResearchPointRule table', defaultValue: 4 },
      tier:   { type: 'integer', description: 'Technology tree tier (above both prerequisites)' },
      tech: techData({
        unlocks: ['RecipeBoat'],
        requires: ['TechBasicCarpentry', 'TechBasicSmithing'],
        researchDuration: 30,
        researchMaterials: [{ item: 'ThornwoodPlank', quantity: 6 }, { item: 'FerriteNails', quantity: 10 }],
      }),
    },
    relations: {
      unlocksRecipeBoat:               { name: 'unlocksRecipeBoat',               kind: 'hasOne', target: 'RecipeBoat' },
      requiresTechBasicCarpentry:      { name: 'requiresTechBasicCarpentry',      kind: 'hasOne', target: 'TechBasicCarpentry' },
      requiresTechBasicSmithing:       { name: 'requiresTechBasicSmithing',       kind: 'hasOne', target: 'TechBasicSmithing' },
    },
    stateMachine: technologyStateMachine(),
    behaviors: {
      beginResearch: {
        description: 'Commit planks and nails to boatbuilding research',
        rules: ['Requires Basic Carpentry and Basic Smithing unlocked', 'Requires planks and ferrite nails in the pack'],
        auth: { roles: ['maintainer'] },
      },
      completeResearch: {
        description: 'Finish research and unlock the boat recipe',
        rules: ['Research cost fully paid'],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

  // ─── TechTextileWeaving ───────────────────────────────────────────────────
  TechTextileWeaving: defineEntity({
    tags: ['technology'],
    description:
      'Fiber processing and loom construction techniques. ' +
      'Unlocks duskfiber weaving and the cloak recipe. Depends on basic carpentry for the loom frame.',
    goal: 'Textile branch of carpentry tree; enables light-armour and stealth-build gear',
    fields: {
      id:     { type: 'uuid', primaryKey: true },
      status: { type: 'enum', values: TECH_STATES },
      researchCost: { type: 'integer', description: 'Research points spent to begin research (Phase 124); earned by the ResearchPointRule table', defaultValue: 3 },
      tier:   { type: 'integer', description: 'Technology tree tier' },
      tech: techData({
        unlocks: ['RecipeDuskfiberCloak'],
        requires: ['TechBasicCarpentry'],
        researchDuration: 30,
        researchMaterials: [{ item: 'Duskfiber', quantity: 8 }],
      }),
    },
    relations: {
      requiresTechBasicCarpentry:  { name: 'requiresTechBasicCarpentry',  kind: 'hasOne', target: 'TechBasicCarpentry' },
      unlocksRecipeDuskfiberCloak: { name: 'unlocksRecipeDuskfiberCloak', kind: 'hasOne', target: 'RecipeDuskfiberCloak' },
    },
    stateMachine: technologyStateMachine(),
    behaviors: {
      beginResearch: {
        description: 'Commit resources to textile weaving research',
        rules: [
          'Requires TechBasicCarpentry: unlocked',
          'Requires a duskfiber supply (Twilight Grove access)',
        ],
        auth: { roles: ['maintainer'] },
      },
      completeResearch: {
        description: 'Finish research; loom blueprint and duskfiber recipes become available',
        rules: ['Research cost fully paid'],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

  // ─── TechArcaneForging ────────────────────────────────────────────────────
  TechArcaneForging: defineEntity({
    tags: ['technology'],
    description:
      'Magical metallurgy principles. Unlocks the arcane forge structure and all arcane crafting recipes ' +
      'including aethermite shard imbuing and the aethermite bow.',
    goal: 'Bridge technology linking the smithing and magic trees; requires both paths to unlock',
    fields: {
      id:     { type: 'uuid', primaryKey: true },
      status: { type: 'enum', values: TECH_STATES },
      researchCost: { type: 'integer', description: 'Research points spent to begin research (Phase 124); earned by the ResearchPointRule table', defaultValue: 8 },
      tier:   { type: 'integer', description: 'Technology tree tier' },
      tech: techData({
        unlocks: ['RecipeEnchantedAethermiteShard', 'RecipeAethermiteBow', 'RecipeLumenfiteOrb', 'RecipeArcaneForge'],
        requires: ['TechBasicSmithing', 'TechAlchemy'],
        researchDuration: 60,
        researchMaterials: [{ item: 'Aethermite', quantity: 8 }],
      }),
    },
    relations: {
      unlocksRecipeArcaneForge: { name: 'unlocksRecipeArcaneForge', kind: 'hasOne', target: 'RecipeArcaneForge' },
      requiresTechBasicSmithing:            { name: 'requiresTechBasicSmithing',            kind: 'hasOne', target: 'TechBasicSmithing' },
      requiresTechAlchemy:                  { name: 'requiresTechAlchemy',                  kind: 'hasOne', target: 'TechAlchemy' },
      unlocksRecipeEnchantedAethermiteShard: { name: 'unlocksRecipeEnchantedAethermiteShard', kind: 'hasOne', target: 'RecipeEnchantedAethermiteShard' },
      unlocksRecipeAethermiteBow:           { name: 'unlocksRecipeAethermiteBow',           kind: 'hasOne', target: 'RecipeAethermiteBow' },
      unlocksRecipeLumenfiteOrb:            { name: 'unlocksRecipeLumenfiteOrb',            kind: 'hasOne', target: 'RecipeLumenfiteOrb' },
    },
    stateMachine: technologyStateMachine(),
    behaviors: {
      beginResearch: {
        description: 'Commit resources to arcane forging research',
        rules: [
          'Requires TechBasicSmithing: unlocked',
          'Requires TechAlchemy: unlocked',
          'Requires Arcane Forging: Apprentice',
        ],
        auth: { roles: ['maintainer'] },
      },
      completeResearch: {
        description: 'Finish research; arcane forge blueprint and arcane recipes become available',
        rules: ['Research cost fully paid'],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

  // ─── TechAlchemy ──────────────────────────────────────────────────────────
  TechAlchemy: defineEntity({
    tags: ['technology'],
    description:
      'Basic alchemical knowledge. Unlocks the alchemy bench and foundational potion recipes ' +
      'including health and stamina potions.',
    goal: 'Root node of the alchemy tree; independent of smithing, can be researched in parallel',
    fields: {
      id:     { type: 'uuid', primaryKey: true },
      status: { type: 'enum', values: TECH_STATES },
      researchCost: { type: 'integer', description: 'Research points spent to begin research (Phase 124); earned by the ResearchPointRule table', defaultValue: 2 },
      tier:   { type: 'integer', description: 'Technology tree tier (1 = root)' },
      tech: techData({
        unlocks: ['RecipeHealthPotion', 'RecipeStaminaPotion', 'RecipeAlchemyBench', 'RecipeNightHairDye', 'RecipeChestnutHairDye', 'RecipeGoldHairDye', 'RecipeEmberHairDye', 'RecipeFrostHairDye', 'RecipeDuskHairDye'],
        requires: [],
        researchDuration: 20,
        researchMaterials: [{ item: 'Aethermite', quantity: 2 }],
      }),
    },
    relations: {
      unlocksRecipeAlchemyBench: { name: 'unlocksRecipeAlchemyBench', kind: 'hasOne', target: 'RecipeAlchemyBench' },
      unlocksRecipeNightHairDye: { name: 'unlocksRecipeNightHairDye', kind: 'hasOne', target: 'RecipeNightHairDye' },
      unlocksRecipeChestnutHairDye: { name: 'unlocksRecipeChestnutHairDye', kind: 'hasOne', target: 'RecipeChestnutHairDye' },
      unlocksRecipeGoldHairDye: { name: 'unlocksRecipeGoldHairDye', kind: 'hasOne', target: 'RecipeGoldHairDye' },
      unlocksRecipeEmberHairDye: { name: 'unlocksRecipeEmberHairDye', kind: 'hasOne', target: 'RecipeEmberHairDye' },
      unlocksRecipeFrostHairDye: { name: 'unlocksRecipeFrostHairDye', kind: 'hasOne', target: 'RecipeFrostHairDye' },
      unlocksRecipeDuskHairDye: { name: 'unlocksRecipeDuskHairDye', kind: 'hasOne', target: 'RecipeDuskHairDye' },
      unlocksRecipeHealthPotion:  { name: 'unlocksRecipeHealthPotion',  kind: 'hasOne', target: 'RecipeHealthPotion' },
      unlocksRecipeStaminaPotion: { name: 'unlocksRecipeStaminaPotion', kind: 'hasOne', target: 'RecipeStaminaPotion' },
    },
    stateMachine: technologyStateMachine(),
    behaviors: {
      beginResearch: {
        description: 'Commit resources to alchemy research',
        rules: [
          'No smithing prerequisite; requires an aethermite ore sample to begin',
        ],
        auth: { roles: ['maintainer'] },
      },
      completeResearch: {
        description: 'Finish research; alchemy bench blueprint and basic potion recipes unlock',
        rules: ['Research cost fully paid'],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

  // ─── TechVoidMastery ──────────────────────────────────────────────────────
  TechVoidMastery: defineEntity({
    tags: ['technology'],
    description:
      'Esoteric void-smithing and void-brewing techniques. ' +
      'Unlocks void-resist potion brewing and the void rune tablet recipe. ' +
      'Cannot be discovered through normal research — it is reverse-engineered from surviving void exposure.',
    goal: 'Endgame technology node; forces players to risk void-biome exploration before this branch opens',
    fields: {
      id:     { type: 'uuid', primaryKey: true },
      status: { type: 'enum', values: TECH_STATES },
      researchCost: { type: 'integer', description: 'Research points spent to begin research (Phase 124); earned by the ResearchPointRule table', defaultValue: 12 },
      tier:   { type: 'integer', description: 'Technology tree tier (highest)' },
      tech: techData({
        unlocks: ['RecipeVoidResistPotion', 'RecipeVoidRuneTablet', 'RecipeVoidShieldedWorkshop'],
        requires: ['TechArcaneForging', 'TechAlchemy'],
        researchDuration: 120,
        researchMaterials: [{ item: 'Voidite', quantity: 5 }],
      }),
    },
    relations: {
      unlocksRecipeVoidShieldedWorkshop: { name: 'unlocksRecipeVoidShieldedWorkshop', kind: 'hasOne', target: 'RecipeVoidShieldedWorkshop' },
      requiresTechArcaneForging:       { name: 'requiresTechArcaneForging',       kind: 'hasOne', target: 'TechArcaneForging' },
      requiresTechAlchemy:             { name: 'requiresTechAlchemy',             kind: 'hasOne', target: 'TechAlchemy' },
      unlocksRecipeVoidResistPotion:   { name: 'unlocksRecipeVoidResistPotion',   kind: 'hasOne', target: 'RecipeVoidResistPotion' },
      unlocksRecipeVoidRuneTablet:     { name: 'unlocksRecipeVoidRuneTablet',     kind: 'hasOne', target: 'RecipeVoidRuneTablet' },
    },
    stateMachine: technologyStateMachine(),
    behaviors: {
      beginResearch: {
        description: 'Begin reverse-engineering void techniques after direct void exposure',
        rules: [
          'Requires TechArcaneForging: unlocked',
          'Requires TechAlchemy: unlocked',
          'Player must hold voidBurstSurvivor flag',
          'Cannot be initiated from a research interface — begins automatically on first successful Voidite.refine',
        ],
        auth: { roles: ['maintainer'] },
      },
      completeResearch: {
        description: 'Finish void mastery research; void-tier recipes become available',
        rules: [
          'Research cost fully paid',
          'The VoidTouched profession is required to use the unlocked recipes',
        ],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

  // ─── TechConcrete ──────────────────────────────────────────────────────────
  // Phase 212 — the materials above stone: concrete (10 floors), steel (40) and leyframe (163).
  TechConcrete: defineEntity({
    tags: ['technology'],
    description:
      'Grinding ashite to cement and casting it with soil. Unlocks concrete, which carries ten floors.',
    goal: 'The first material past stone (Phase 212)',
    fields: {
      id:     { type: 'uuid', primaryKey: true },
      status: { type: 'enum', values: TECH_STATES },
      researchCost: { type: 'integer', description: 'Research points spent to begin research (Phase 124); earned by the ResearchPointRule table', defaultValue: 6 },
      tier:   { type: 'integer', description: 'Technology tree tier' },
      tech: techData({
        unlocks: ['RecipeCement', 'RecipeConcrete', 'RecipeStonePaving'],
        requires: ['TechMasterForge'],
        researchDuration: 45,
        researchMaterials: [{ item: 'Ashite', quantity: 10 }],
      }),
    },
    relations: {
      requiresTechMasterForge: { name: 'requiresTechMasterForge', kind: 'hasOne', target: 'TechMasterForge' },
      unlocksRecipeCement: { name: 'unlocksRecipeCement', kind: 'hasOne', target: 'RecipeCement' },
      unlocksRecipeConcrete: { name: 'unlocksRecipeConcrete', kind: 'hasOne', target: 'RecipeConcrete' },
      unlocksRecipeStonePaving: { name: 'unlocksRecipeStonePaving', kind: 'hasOne', target: 'RecipeStonePaving' },
    },
    stateMachine: technologyStateMachine(),
    behaviors: {
      beginResearch: {
        description: 'Commit resources to concrete research',
        rules: [
          'Requires TechMasterForge: unlocked',
        ],
        auth: { roles: ['maintainer'] },
      },
      completeResearch: {
        description: 'Finish research; its recipes become craftable',
        rules: ['Research cost fully paid'],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

  // ─── TechSteel ─────────────────────────────────────────────────────────────
  // Phase 212 — the materials above stone: concrete (10 floors), steel (40) and leyframe (163).
  TechSteel: defineEntity({
    tags: ['technology'],
    description:
      'Rolling ferrite into beams over a master forge. Unlocks steel, which carries forty floors.',
    goal: 'The frame metal (Phase 212)',
    fields: {
      id:     { type: 'uuid', primaryKey: true },
      status: { type: 'enum', values: TECH_STATES },
      researchCost: { type: 'integer', description: 'Research points spent to begin research (Phase 124); earned by the ResearchPointRule table', defaultValue: 8 },
      tier:   { type: 'integer', description: 'Technology tree tier' },
      tech: techData({
        unlocks: ['RecipeSteel'],
        requires: ['TechMasterForge'],
        researchDuration: 60,
        researchMaterials: [{ item: 'FerriteIngot', quantity: 6 }],
      }),
    },
    relations: {
      requiresTechMasterForge: { name: 'requiresTechMasterForge', kind: 'hasOne', target: 'TechMasterForge' },
      unlocksRecipeSteel: { name: 'unlocksRecipeSteel', kind: 'hasOne', target: 'RecipeSteel' },
    },
    stateMachine: technologyStateMachine(),
    behaviors: {
      beginResearch: {
        description: 'Commit resources to steel research',
        rules: [
          'Requires TechMasterForge: unlocked',
        ],
        auth: { roles: ['maintainer'] },
      },
      completeResearch: {
        description: 'Finish research; its recipes become craftable',
        rules: ['Research cost fully paid'],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

  // ─── TechLeyframe ──────────────────────────────────────────────────────────
  // Phase 212 — the materials above stone: concrete (10 floors), steel (40) and leyframe (163).
  TechLeyframe: defineEntity({
    tags: ['technology'],
    description:
      'Binding a steel lattice with aethermite at an arcane forge. Unlocks leyframe, the only material that carries 163 floors.',
    goal: 'The top structural class, gated by the ley lines (Phase 212)',
    fields: {
      id:     { type: 'uuid', primaryKey: true },
      status: { type: 'enum', values: TECH_STATES },
      researchCost: { type: 'integer', description: 'Research points spent to begin research (Phase 124); earned by the ResearchPointRule table', defaultValue: 12 },
      tier:   { type: 'integer', description: 'Technology tree tier' },
      tech: techData({
        unlocks: ['RecipeLeyframe'],
        requires: ['TechSteel', 'TechArcaneForging'],
        researchDuration: 90,
        researchMaterials: [{ item: 'Aethermite', quantity: 6 }],
      }),
    },
    relations: {
      requiresTechSteel: { name: 'requiresTechSteel', kind: 'hasOne', target: 'TechSteel' },
      requiresTechArcaneForging: { name: 'requiresTechArcaneForging', kind: 'hasOne', target: 'TechArcaneForging' },
      unlocksRecipeLeyframe: { name: 'unlocksRecipeLeyframe', kind: 'hasOne', target: 'RecipeLeyframe' },
    },
    stateMachine: technologyStateMachine(),
    behaviors: {
      beginResearch: {
        description: 'Commit resources to leyframe research',
        rules: [
          'Requires TechSteel: unlocked',
          'Requires TechArcaneForging: unlocked',
        ],
        auth: { roles: ['maintainer'] },
      },
      completeResearch: {
        description: 'Finish research; its recipes become craftable',
        rules: ['Research cost fully paid'],
        auth: { roles: ['maintainer'] },
      },
    },
  }),

}

// Phase 124 — every technology's `researchCost` must be reachable; throwing here makes
// `npm run validate` (which loads the fabric) fail.
validateRules(RULES)
validateCosts(
  Object.fromEntries(Object.entries(module.exports)
    .filter(([k]) => k.startsWith('Tech'))
    .map(([k, e]) => [k, e.fields.researchCost.defaultValue])),
  MAX_RESEARCH_COST,
)
