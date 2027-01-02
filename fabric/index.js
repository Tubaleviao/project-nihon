const { defineFabric } = require('@newel/core')
const { safeMerge } = require('./shared')

const principles   = require('./constitution/principles')
const decisions    = require('./constitution/decisions')
const monetization = require('./constitution/monetization')
const materials    = require('./world/materials')
const biomes       = require('./world/biomes')
const weather      = require('./world/weather')
const world        = require('./world/world')
const creatures    = require('./world/creatures')
const skills       = require('./gameplay/skills')
const professions  = require('./gameplay/professions')
const items        = require('./gameplay/items')
const recipes      = require('./gameplay/recipes')
const technology   = require('./gameplay/technology')
const waystone     = require('./gameplay/waystone')
const remoteMotion = require('./gameplay/remote_motion')
const settlement   = require('./gameplay/settlement')
const combat       = require('./gameplay/combat')
const economy      = require('./gameplay/economy')
const player       = require('./gameplay/player')
const roster       = require('./gameplay/character_roster')
const portability  = require('./gameplay/portability')
const loot         = require('./gameplay/loot')
const gestures     = require('./gameplay/gestures')
const harvest      = require('./gameplay/harvest')
const consumables  = require('./gameplay/consumables')
const attributes   = require('./gameplay/attributes')
const persistence  = require('./gameplay/persistence')
const skeletons    = require('./gameplay/characters/skeletons')
const palettes     = require('./gameplay/characters/palettes')
const appearances  = require('./gameplay/characters/appearances')
const creation     = require('./gameplay/characters/creation')
const bed          = require('./gameplay/bed')
const tutorial     = require('./gameplay/tutorial')
const work         = require('./gameplay/work')
const workTimes    = require('./gameplay/work_times')
const digBrushes   = require('./gameplay/dig_brushes')
const boulders     = require('./gameplay/boulders')
const roads        = require('./gameplay/roads')
const groundCover  = require('./world/ground_cover')
const combos       = require('./gameplay/combos')
const workClips    = require('./gameplay/work_clips')
const stoneTools   = require('./gameplay/stone_tools')
const fishing      = require('./gameplay/fishing')
const farming      = require('./gameplay/farming')
const newcomer     = require('./gameplay/newcomer_grounds')
const population   = require('./world/creature_population')
const activity     = require('./world/creature_activity')
const looseItems   = require('./gameplay/loose_items')
const lights       = require('./gameplay/lights')
const husbandry    = require('./gameplay/husbandry')
const clan         = require('./gameplay/clan')
const structure    = require('./gameplay/structure')
const chests       = require('./gameplay/chests')
const stations     = require('./gameplay/stations')
const writing      = require('./gameplay/writing')
const barber       = require('./gameplay/barber')
const sounds       = require('./gameplay/sounds')
const skillWheel   = require('./gameplay/skill_wheel')
const skillFocus   = require('./gameplay/skill_focus')
const titles       = require('./gameplay/titles')
const moderation   = require('./gameplay/moderation')
const equipment    = require('./gameplay/equipment')
const gearTiers    = require('./gameplay/gear_tiers')
const vehicles     = require('./gameplay/vehicles')

// Phase 125 — the travel cost must name a real item; throwing fails `npm run validate`.
waystone.validateTravel(waystone.TRAVEL, Object.keys(items))

// Phase 128 — the weather table must be well formed and every biome must reach a state.
weather.validateWeather(weather.RULES, weather.biomeClimates(biomes))

// Phase 139 — the settlement rule table must be well formed (thresholds in order); Phase 203: it names no claim.
settlement.validateSettlement(settlement.RULES, [...Object.keys(items), 'Hearth'])
// Phase 197 — projects and specialties must name real items, skills, attributes and placeable stations;
// Phase 203: no project labour or effects, no raids or upkeep.
settlement.validateSettlementLoop(settlement.settlementLoopData(), settlement.settlementLoopRefs())

// Phase 203 — research is per player: no technology names a settlement research site or stockpile.
technology.validateSettlementRefs()

// Phase 203 — clans, owned structures, durability, respawning, chests and doors, writing and work skills.
clan.validateClan(clan.clanData(), clan.clanRefs())
structure.validateStructure(structure.structureData(), structure.structureRefs())
chests.validateChests(chests.chestsData(), chests.chestsRefs())
writing.validateWriting(writing.writingData(), writing.writingRefs())
barber.validateBarber(barber.barberData(), barber.barberRefs()) // Phase 236
work.validateWork(work.workData(), work.workRefs())
equipment.validateEquipment(equipment.equipmentData(), equipment.equipmentRefs()) // Phase 295
workTimes.validateWorkTimes(workTimes.workTimesData(), workTimes.workTimesRefs()) // Phase 259
digBrushes.validateDigBrushes(digBrushes.digBrushesData(), digBrushes.digBrushesRefs()) // Phase 300
boulders.validateBoulders(boulders.bouldersData(), boulders.bouldersRefs()) // Phase 303
roads.validateRoads(roads.roadsData(), roads.roadsRefs()) // Phase 235
groundCover.validateGroundCover(groundCover.groundCoverData(), groundCover.groundCoverRefs()) // Phase 247
combos.validateCombos(combos.combosData()) // Phase 287
workClips.validateWorkClips(workClips.workClipsData()) // Phase 281
skillWheel.validateSkillWheel(skillWheel.skillWheelData(), skillWheel.skillWheelRefs()) // Phase 271
skillFocus.validateSkillFocus(skillFocus.skillFocusData()) // Phase 272
economy.validateEconomy(economy) // Phase 390
titles.validateTitles(titles.titlesData(), titles.titlesRefs()) // Phase 273
moderation.validateModeration(moderation.moderationData()) // Phase 344
stoneTools.validateStoneTools(stoneTools.stoneToolsData(), stoneTools.stoneToolsRefs()) // Phase 260
fishing.validateFishing(fishing.fishingData(), fishing.fishingRefs()) // Phase 322
farming.validateFarming(farming.farmingData(), farming.farmingRefs()) // Phase 338
newcomer.validateNewcomerGrounds(newcomer.newcomerGroundsData(), newcomer.newcomerGroundsRefs()) // Phase 261
population.validateCreaturePopulation(population.creaturePopulationData(), population.creaturePopulationRefs()) // Phase 361
activity.validateCreatureActivity(activity.activityData(), activity.activityRefs()) // Phase 348
looseItems.validateLooseItems(looseItems.looseItemsData(), looseItems.looseItemsRefs()) // Phase 318
lights.validateLights(lights.lightsData(), lights.lightsRefs()) // Phase 350
husbandry.validateHusbandry(husbandry.husbandryData(), husbandry.husbandryRefs()) // Phase 352
stations.validateStations(stations.stationsData(), stations.stationsRefs()) // Phase 268
gearTiers.validateGearTiers(gearTiers.gearTiersData(), gearTiers.gearTiersRefs()) // Phase 229
sounds.validateSounds(sounds.soundsData(), sounds.soundsRefs()) // Phase 275
roster.validateCharacterRoster(roster.characterRosterData()) // Phase 226
portability.validatePortability(portability.portabilityData()) // Phase 227
vehicles.validateVehicles(vehicles.vehiclesData(), vehicles.vehiclesRefs()) // Phase 234

// Phase 129 — the status-effect table must be well formed and every creature's `onHitEffects` must name a defined effect.
combat.validateCombat(combat.STATUS_EFFECTS, combat.creatureOnHit(creatures), Object.keys(weather.RULES.states))

// Phase 136 — every creature's ground-movement fields must be in range; throwing fails `npm run validate`.
require('./world/creatures/shared').validatePathFields(creatures)
require('./world/creatures/shared').validateSkeletonFields(creatures)
// Phase 192 — every creature declares a body footprint and squash in range.
require('./world/creatures/shared').validateBodyFields(creatures)
// Phase 216 — a mount spec is valid and sits only on a tameable creature.
require('./world/creatures/shared').validateMounts(creatures)
require('./world/hydrology').validateHydrology(require('./world/hydrology').shippedWorld())
require('./world/world_start').validateStartHour(require('./world/hydrology').shippedWorld())
require('./world/world_shape').validateWorldShape(require('./world/hydrology').shippedWorld())

// Phase 137 — every biome's `surfaceMaterial` must declare whether it is `granular` (settles when undermined).
require('./world/materials/granular').validateGranular(require('./world/biomes'), materials)

// Phase 242 — every biome resolves to a terrain material and every material's maps are in assets/.
const terrainMaterials = require('./world/terrain_materials')
terrainMaterials.validateTerrainMaterials(terrainMaterials.TERRAIN_MATERIALS, biomes, undefined, new Set(Object.keys(require('./world/materials'))))

// Phase 158 — the gesture table must be well formed (known kinds, unique chat commands, restRegen >= 1).
gestures.validateGestures(gestures.gestureTable())

// Phase 294 — the remote-motion table (send rates, buffer, teleport distance, turn rate, walk/run speeds).
remoteMotion.validateMotion(remoteMotion.MOTION)

// Phase 160 — every harvest entry must name a tool category some item provides and a real skill, every creature needs a
// carcass mass, and the Skinning yield and quality tables must cover every level and never fall.
// Phase 341 — every edible item has an effect with a cooldown, and nothing else has one.
consumables.validateConsumables()
harvest.validateHarvest(harvest.harvestData({ creatures, items, skills }))

// Phase 177 — the attribute bounds, derivation and growth tables must be well formed, base 10 must reproduce today's
// constants, and every skill category needs a growth row.
attributes.validateAttributes(attributes.attributeData())

// Phase 180 — character creation: every gender preset, hair style and colour must point at real data, each gender
// needs a hair style, the chibi presets keep their head ratio and the default creation must be valid.
creation.validateCreation(creation.creationData(), creation.creationRefs())

// Phase 184 — the bed rule must name a real placement item and a sane shelter rule; every tutorial step needs a unique
// id, earlier `requires`, a known trigger kind with exactly its params, and params that name real fabric data.
bed.validateBed(bed.RULES, Object.keys(items))
tutorial.validateTutorial(tutorial.tutorialData(), tutorial.tutorialRefs())

// Phase 151 — every entity tagged `item` needs a shape: a known archetype, and a real material for each of its parts.
{
  const { validateShapes } = require('./gameplay/items/shape')
  validateShapes({ ...items, Hearth: settlement.Hearth }, Object.keys(materials))
}

module.exports = defineFabric({
  meta: {
    name:        'project-nihon',
    version:     '0.2.0',
    description: 'Open-source sandbox MMORPG where players build a civilization. ' +
                 'The world is persistent, expands over time, and evolves through player interaction. ' +
                 'This fabric encodes the game\'s design bible — materials, skills, items, creatures, ' +
                 'and world systems — as a single source of truth.',
  },
  entities: safeMerge('fabric',
    // Constitution — Principles
    {
      PlayersAreTheContent:    principles.PlayersAreTheContent,
      FreedomComesFirst:       principles.FreedomComesFirst,
      TheWorldIsPersistent:    principles.TheWorldIsPersistent,
      SystemsOverScripts:      principles.SystemsOverScripts,
      KnowledgeIsProgression:  principles.KnowledgeIsProgression,
      CivilizationIsPlayerMade: principles.CivilizationIsPlayerMade,
      BelievableNotRealistic:  principles.BelievableNotRealistic,
      EverythingHasTradeoffs:  principles.EverythingHasTradeoffs,
      CommunityOwnsTheFuture:  principles.CommunityOwnsTheFuture,
      NoPayToWin:              principles.NoPayToWin,
    },
    // Constitution — Decisions + Monetization
    {
      GodotEngine:               decisions.GodotEngine,
      OnePersistentWorld:        decisions.OnePersistentWorld,
      OfflinePlayerNpcs:         decisions.OfflinePlayerNpcs,
      NoTeleportation:           decisions.NoTeleportation,
      WaystonesAmendNoTeleportation: decisions.WaystonesAmendNoTeleportation,
      SettlementClaimAndDecay:   decisions.SettlementClaimAndDecay,
      SettlementRaidsAndUpkeep:  decisions.SettlementRaidsAndUpkeep,
      ClansAndOwnedStructures:   decisions.ClansAndOwnedStructures,
      DurabilityAndDestruction:  decisions.DurabilityAndDestruction,
      ResearchSharedByWriting:   decisions.ResearchSharedByWriting,
      SkillsGrowFromWork:        decisions.SkillsGrowFromWork,
      EarthScaleHeights:         decisions.EarthScaleHeights,
      MagicBalancedWithMartial:  decisions.MagicBalancedWithMartial,
      DestructibleBuildings:     decisions.DestructibleBuildings,
      KnowledgeByExperimentation: decisions.KnowledgeByExperimentation,
      FictionalMaterials:        decisions.FictionalMaterials,
      PlayerIdentityModel:       decisions.PlayerIdentityModel,
      PlayerKeyIdentity:         portability.PlayerKeyIdentity,
      MonetizationRules:         monetization.MonetizationRules,
    },
    // World — Materials
    {
      Ferrite:    materials.Ferrite,
      Veilsteel:  materials.Veilsteel,
      Aethermite: materials.Aethermite,
      Voidite:    materials.Voidite,
      Thornwood:  materials.Thornwood,
      Duskfiber:  materials.Duskfiber,
      Ashite:     materials.Ashite,
      Lumenfite:  materials.Lumenfite,
      Grass:      materials.Grass,
      Soil:       materials.Soil,
      Sand:       materials.Sand,
      Snow:       materials.Snow,
      Concrete:   materials.Concrete,
      Steel:      materials.Steel,
      Leyframe:   materials.Leyframe,
      PackedDirt:  materials.PackedDirt,
      Gravel:      materials.Gravel,
      StonePaving: materials.StonePaving,
    },
    // World — Biomes + Systems
    {
      TemperateForest:    biomes.TemperateForest,
      TemperateGrassland: biomes.TemperateGrassland,
      VolcanicBadlands:   biomes.VolcanicBadlands,
      TwilightGrove:      biomes.TwilightGrove,
      VoidRift:           biomes.VoidRift,
      Ocean:              biomes.Ocean,
      Beach:              biomes.Beach,
      Desert:             biomes.Desert,
      Tundra:             biomes.Tundra,
      Alpine:             biomes.Alpine,
      Taiga:              biomes.Taiga,
      Savanna:            biomes.Savanna,
      ...terrainMaterials.TERRAIN_MATERIALS,
      WeatherSystem:      weather.WeatherSystem,
      WorldSystem:        world.WorldSystem,
    },
    // Gameplay — Skills
    {
      Swordsmanship:   skills.Swordsmanship,
      Archery:         skills.Archery,
      Shieldcraft:     skills.Shieldcraft,
      Unarmed:         skills.Unarmed,
      Smithing:        skills.Smithing,
      Carpentry:       skills.Carpentry,
      Alchemy:         skills.Alchemy,
      ArcaneForging:   skills.ArcaneForging,
      VoidSmithing:    skills.VoidSmithing,
      ElementalMagic:  skills.ElementalMagic,
      VoidMagic:       skills.VoidMagic,
      RestorationMagic: skills.RestorationMagic,
      Enchanting:      skills.Enchanting,
      Cartography:     skills.Cartography,
      Tracking:        skills.Tracking,
      Stealth:         skills.Stealth,
      Navigation:      skills.Navigation,
      Diplomacy:       skills.Diplomacy,
      Trade:           skills.Trade,
      Speechcraft:     skills.Speechcraft,
      Leadership:      skills.Leadership,
      Mining:          skills.Mining,
      Woodcutting:     skills.Woodcutting,
      Foraging:        skills.Foraging,
      Fishing:         skills.Fishing,
      Farming:         skills.Farming,
      Skinning:        skills.Skinning,
      Building:        skills.Building,
      Tailoring:       skills.Tailoring,
      Lockpicking:     skills.Lockpicking,
    },
    // Gameplay — Professions
    {
      Blacksmith:  professions.Blacksmith,
      Arcanist:    professions.Arcanist,
      Ranger:      professions.Ranger,
      Warrior:     professions.Warrior,
      Alchemist:   professions.Alchemist,
      Merchant:    professions.Merchant,
      Pathfinder:  professions.Pathfinder,
      VoidTouched: professions.VoidTouched,
    },
    // Gameplay — Items
    {
      FerritePick:              items.FerritePick,
      VeilsteelPick:            items.VeilsteelPick,
      CarpenterAxe:             items.CarpenterAxe,
      SkinningKnife:            items.SkinningKnife,
      BoneSaw:                  items.BoneSaw,
      Lockpick:                 items.Lockpick,
      Branch:                   items.Branch,
      LooseStone:               items.LooseStone,
      StoneAxe:                 items.StoneAxe,
      StonePick:                items.StonePick,
      StoneShovel:              items.StoneShovel,
      StoneKnife:               items.StoneKnife,
      StoneHammer:              items.StoneHammer,
      FerriteHammer:            items.FerriteHammer,
      VeilsteelHammer:          items.VeilsteelHammer,
      FerriteShortSword:        items.FerriteShortSword,
      VeilsteelLongsword:       items.VeilsteelLongsword,
      AethermiteBow:            items.AethermiteBow,
      VoiditeEdge:              items.VoiditeEdge,
      FerriteHelmet:            items.FerriteHelmet,
      VeilsteelChestplate:      items.VeilsteelChestplate,
      DuskfiberCloak:           items.DuskfiberCloak,
      NoviceTunic:              items.NoviceTunic,
      FerriteShield:            items.FerriteShield,
      FieldRations:             items.FieldRations,
      AlchemyPotion:            items.AlchemyPotion,
      FerriteIngot:             items.FerriteIngot,
      VeilsteelIngot:           items.VeilsteelIngot,
      ThornwoodPlank:           items.ThornwoodPlank,
      Raft:                     items.Raft,
      WoodenRod:                items.WoodenRod,
      StoneHoe:                 items.StoneHoe,
      SunwheatSeeds:            items.SunwheatSeeds,
      MarrowrootSeeds:          items.MarrowrootSeeds,
      DuskbeanSeeds:            items.DuskbeanSeeds,
      Sunwheat:                 items.Sunwheat,
      Marrowroot:               items.Marrowroot,
      Duskbean:                 items.Duskbean,
      RiverTrout:               items.RiverTrout,
      LakeCarp:                 items.LakeCarp,
      SeaMackerel:              items.SeaMackerel,
      CookedFish:               items.CookedFish,
      Boat:                     items.Boat,
      FerriteNails:             items.FerriteNails,
      Waystone:                 items.Waystone,
      AethermiteDust:           items.AethermiteDust,
      AethermiteShard:          items.AethermiteShard,
      RefinedVoiditeShard:      items.RefinedVoiditeShard,
      AshiteBlock:              items.AshiteBlock,
      Cement:                   items.Cement,
      EnchantedAethermiteShard: items.EnchantedAethermiteShard,
      VoidRuneTablet:           items.VoidRuneTablet,
      LumenfiteOrb:             items.LumenfiteOrb,
      Bed:                      items.Bed,
      Chest:                    items.Chest,
      Door:                     items.Door,
      Truffle: items.Truffle, BisonWool: items.BisonWool, HawkEgg: items.HawkEgg,
      Torch: items.Torch, Campfire: items.Campfire, Lantern: items.Lantern,
      CarpentryBench:           items.CarpentryBench,
      Forge:                    items.Forge,
      MasonryBench:             items.MasonryBench,
      WritingStation:           items.WritingStation,
      StylistBench:             items.StylistBench,
      Scissors:                 items.Scissors,
      NightHairDye: items.NightHairDye,
      ChestnutHairDye: items.ChestnutHairDye,
      GoldHairDye: items.GoldHairDye,
      EmberHairDye: items.EmberHairDye,
      FrostHairDye: items.FrostHairDye,
      DuskHairDye: items.DuskHairDye,
      AlchemyBench:             items.AlchemyBench,
      MasterForge:              items.MasterForge,
      ArcaneForge:              items.ArcaneForge,
      VoidShieldedWorkshop:     items.VoidShieldedWorkshop,
    },
    // Gameplay — Written books and blueprints, one per thing that can be written (Phase 209)
    Object.fromEntries(Object.keys(writing.WRITING_ITEMS).map((k) => [k, items[k]])),
    // Gameplay — Gestures
    gestures.GESTURES,
    // Gameplay — Recipes
    {
      RecipeFerriteIngot:              recipes.RecipeFerriteIngot,
      RecipeVeilsteelIngot:            recipes.RecipeVeilsteelIngot,
      RecipeFerriteShortSword:         recipes.RecipeFerriteShortSword,
      RecipeFerritePick:               recipes.RecipeFerritePick,
      RecipeSkinningKnife:             recipes.RecipeSkinningKnife,
      RecipeBoneSaw:                   recipes.RecipeBoneSaw,
      RecipeLockpick:                  recipes.RecipeLockpick,
      RecipeFerriteHammer:             recipes.RecipeFerriteHammer,
      RecipeVeilsteelHammer:           recipes.RecipeVeilsteelHammer,
      RecipeVeilsteelLongsword:        recipes.RecipeVeilsteelLongsword,
      RecipeVeilsteelChestplate:       recipes.RecipeVeilsteelChestplate,
      RecipeHealthPotion:              recipes.RecipeHealthPotion,
      RecipeStaminaPotion:             recipes.RecipeStaminaPotion,
      RecipeVoidResistPotion:          recipes.RecipeVoidResistPotion,
      RecipeEnchantedAethermiteShard:  recipes.RecipeEnchantedAethermiteShard,
      RecipeAethermiteBow:             recipes.RecipeAethermiteBow,
      RecipeLumenfiteOrb:              recipes.RecipeLumenfiteOrb,
      RecipeVoidRuneTablet:            recipes.RecipeVoidRuneTablet,
      RecipeRefinedVoiditeShard:       recipes.RecipeRefinedVoiditeShard,
      RecipeThornwoodPlank:            recipes.RecipeThornwoodPlank,
      RecipeRaft:                      recipes.RecipeRaft,
      RecipeWoodenRod:                 recipes.RecipeWoodenRod,
      RecipeStoneHoe:                  recipes.RecipeStoneHoe,
      RecipeCookedTrout:               recipes.RecipeCookedTrout,
      RecipeCookedCarp:                recipes.RecipeCookedCarp,
      RecipeCookedMackerel:            recipes.RecipeCookedMackerel,
      RecipeBoat:                      recipes.RecipeBoat,
      RecipeFerriteNails:              recipes.RecipeFerriteNails,
      RecipeWaystone:                  recipes.RecipeWaystone,
      RecipeCarpenterAxe:              recipes.RecipeCarpenterAxe,
      RecipeDuskfiberCloak:            recipes.RecipeDuskfiberCloak,
      RecipeNoviceTunic:               recipes.RecipeNoviceTunic,
      RecipeAshiteBlock:               recipes.RecipeAshiteBlock,
      RecipeCement:                    recipes.RecipeCement,
      RecipeConcrete:                  recipes.RecipeConcrete,
      RecipePackedDirt:                recipes.RecipePackedDirt,
      RecipeGravel:                    recipes.RecipeGravel,
      RecipeStonePaving:               recipes.RecipeStonePaving,
      RecipeSteel:                     recipes.RecipeSteel,
      RecipeLeyframe:                  recipes.RecipeLeyframe,
      RecipeBed:                       recipes.RecipeBed,
      RecipeChest:                     recipes.RecipeChest,
      RecipeDoor:                      recipes.RecipeDoor,
      RecipeTorch: recipes.RecipeTorch, RecipeCampfire: recipes.RecipeCampfire, RecipeLantern: recipes.RecipeLantern,
      RecipeStoneAxe:                  recipes.RecipeStoneAxe,
      RecipeStonePick:                 recipes.RecipeStonePick,
      RecipeStoneShovel:               recipes.RecipeStoneShovel,
      RecipeStoneKnife:                recipes.RecipeStoneKnife,
      RecipeStoneHammer:               recipes.RecipeStoneHammer,
      RecipeCarpentryBench:            recipes.RecipeCarpentryBench,
      RecipeForge:                     recipes.RecipeForge,
      RecipeMasonryBench:              recipes.RecipeMasonryBench,
      RecipeWritingStation:            recipes.RecipeWritingStation,
      RecipeStylistBench:              recipes.RecipeStylistBench,
      RecipeScissors:                  recipes.RecipeScissors,
      RecipeNightHairDye: recipes.RecipeNightHairDye,
      RecipeChestnutHairDye: recipes.RecipeChestnutHairDye,
      RecipeGoldHairDye: recipes.RecipeGoldHairDye,
      RecipeEmberHairDye: recipes.RecipeEmberHairDye,
      RecipeFrostHairDye: recipes.RecipeFrostHairDye,
      RecipeDuskHairDye: recipes.RecipeDuskHairDye,
      RecipeAlchemyBench:              recipes.RecipeAlchemyBench,
      RecipeMasterForge:               recipes.RecipeMasterForge,
      RecipeArcaneForge:               recipes.RecipeArcaneForge,
      RecipeVoidShieldedWorkshop:      recipes.RecipeVoidShieldedWorkshop,
    },
    // Gameplay — Technology
    {
      TechBasicSmithing:  technology.TechBasicSmithing,
      TechMasterForge:    technology.TechMasterForge,
      TechStoneTools:     technology.TechStoneTools,
      TechBasicCarpentry: technology.TechBasicCarpentry,
      TechBoatbuilding:   technology.TechBoatbuilding,
      TechTextileWeaving: technology.TechTextileWeaving,
      TechArcaneForging:  technology.TechArcaneForging,
      TechAlchemy:        technology.TechAlchemy,
      TechVoidMastery:    technology.TechVoidMastery,
      TechConcrete:       technology.TechConcrete,
      TechSteel:          technology.TechSteel,
      TechLeyframe:       technology.TechLeyframe,
      ResearchPointRule:  technology.ResearchPointRule,
      WaystoneTravel:     waystone.WaystoneTravel,
      BedSpawn:           bed.BedSpawn,
    },
    // Gameplay — Settlements (Phase 139)
    {
      Settlement:   settlement.Settlement,
      Hearth:       settlement.Hearth,
      RecipeHearth: settlement.RecipeHearth,
      Stockpile:    settlement.Stockpile,
      // Phase 197 — the settlement loop
      SettlementProjects:    settlement.SettlementProjects,
      SettlementSpecialties: settlement.SettlementSpecialties,
    },
    // Gameplay — Clans, owned structures, chests and doors, writing and work skills (Phase 203)
    {
      Clan:                clan.Clan,
      ClanTiers:           clan.ClanTiers,
      Structure:           structure.Structure,
      StructureDurability: structure.StructureDurability,
      SelfRespawn:         structure.SelfRespawn,
      ChestsAndDoors:      chests.ChestsAndDoors,
      Book:                writing.Book,
      Blueprint:           writing.Blueprint,
      WorkSkills:          work.WorkSkills,
      Equipment:           equipment.Equipment,
      GearTiers:           gearTiers.GearTiers,
      WorkTimes:           workTimes.WorkTimes,
      DigBrushes:          digBrushes.DigBrushes,
      Boulders:            boulders.Boulders,
      Roads:               roads.Roads,
      GroundCover:         groundCover.GroundCover,
      CombatCombos:        combos.CombatCombos,
      WorkClips:           workClips.WorkClips,
      SkillWheel:          skillWheel.SkillWheel,
      SkillFocus:          skillFocus.SkillFocus,
      Titles:              titles.Titles,
      Moderation:          moderation.Moderation,
      Vehicles:            vehicles.Vehicles,
      StoneTools:          stoneTools.StoneTools,
      FishingWaters:       fishing.Fishing,
      Crops:               farming.Crops,
      Consumables:         consumables.Consumables,
      NewcomerGrounds:     newcomer.NewcomerGrounds,
      CreaturePopulation:  population.CreaturePopulation,
      CreatureActivity:    activity.CreatureActivity,
      LooseItems:          looseItems.LooseItems,
      Lights:              lights.Lights,
      Husbandry:           husbandry.Husbandry,
      StationPlacement:    stations.StationPlacement,
      Barber:              barber.Barber,
      SoundEvents:         sounds.SoundEvents,
    },
    // World — Creatures
    {
      ForestBoar:     creatures.ForestBoar,
      GraywolfPack:   creatures.GraywolfPack,
      SteppeBison:    creatures.SteppeBison,
      RidgeHawk:      creatures.RidgeHawk,
      LavaSlug:       creatures.LavaSlug,
      CinderGargoyle: creatures.CinderGargoyle,
      GlimmerFox:     creatures.GlimmerFox,
      VeilStalker:    creatures.VeilStalker,
      VoidSerpent:    creatures.VoidSerpent,
      RiftWarden:     creatures.RiftWarden,
    },
    // Gameplay — Combat system
    { CombatSystem: combat.CombatSystem },
    // Gameplay — Server persistence + save lifecycle (Phase 33)
    { PersistenceSystem: persistence.PersistenceSystem },
    // Gameplay — Remote bodies' motion on a client (Phase 294)
    { RemoteMotion: remoteMotion.RemoteMotion },
    // Gameplay — Player economy + governance systems (Phase 24)
    {
      TradeSystem:      economy.TradeSystem,
      MarketSystem:     economy.MarketSystem,
      GovernanceSystem: economy.GovernanceSystem,
    },
    // Gameplay — Player + Inventory
    {
      AttributeSystem: attributes.AttributeSystem,
      PlayerCharacter: player.PlayerCharacter,
      Player:          roster.Player,
      CharacterRoster: roster.CharacterRoster,
      CharacterPortability: portability.CharacterPortability,
      ProgressDelta:   portability.ProgressDelta,
      Cosmetic:        portability.Cosmetic,
      CosmeticGrant:   portability.CosmeticGrant,
      Inventory:       player.Inventory,
    },
    // Gameplay — Loot + Death signals
    {
      LootTable:   loot.LootTable,
      DeathSignal: loot.DeathSignal,
      HarvestRules: harvest.HarvestRules,
    },
    // Gameplay — Character system (skeletons, palette, appearance recipes)
    {
      HumanoidSkeleton: skeletons.HumanoidSkeleton,
      QuadrupedSkeleton: skeletons.QuadrupedSkeleton,
      BirdSkeleton:      skeletons.BirdSkeleton,
      SerpentSkeleton:   skeletons.SerpentSkeleton,
      DefaultPalette:    palettes.DefaultPalette,
      NoviceMasculine:   appearances.NoviceMasculine,
      NoviceFeminine:    appearances.NoviceFeminine,
      TravellerHuman:    appearances.TravellerHuman,
      BoarRider:         appearances.BoarRider,
      CharacterCreation: creation.CharacterCreation,
    },
    // Gameplay — First-steps tutorial (Phase 184)
    { Tutorial: tutorial.Tutorial },
  ),
})
