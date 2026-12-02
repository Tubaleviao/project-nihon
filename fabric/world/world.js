const { defineEntity } = require('@newel/core')

module.exports = {

  WorldSystem: defineEntity({
    tags: ['world-system'],
    description:
      'The planet as a fact of the fabric. The world takes globe semantics on a flat chunk grid: ' +
      'X wraps around the circumference, Z is latitude, and walking over a pole comes back down the far ' +
      'meridian, so every direction leads round the planet. Players ' +
      'locate each other by latitude, longitude and altitude. Terrain is seed-deterministic, so only ' +
      'player edits are ever stored.',
    goal: 'Make one persistent, Earth-sized world whose size is a design fact rather than a code constant',
    fields: {
      id:              { type: 'uuid', primaryKey: true },
      circumferenceKm: { type: 'decimal', description: 'Length of the equator in km; X wraps after this distance (Phase 50). Phase 238: 2,000 km, a small planet that grows by opening continents. The ridge and massif lattices keep their metre sizes (25 km ridges, 31 km massifs, 40 km spawn clearance), the hydrology cells are 500 m and 1,000 m so they divide the circumference, and a continent mask gives deep ocean outside the open continents. Worlds saved before Phase 238 keep 40,000 km in their record', defaultValue: 2000 },
      worldSeed:       { type: 'integer', description: 'The one seed every new world uses (Phase 238); saved worlds keep their own seed. --playtest-seed and an admin user arg stay as dev overrides', defaultValue: 238 },
      continents:      { type: 'json', description: 'Continents of the planet (Phase 238): [{id, latitude, longitude, radiusKm, open}]. Latitude and longitude in degrees, radius in km on the surface. Only open continents have land and spawns; a closed site is deep ocean that the host never records or edits, reserved for later. Opening one is data (set open, bump WORLDGEN_VERSION). At least one is open and no two overlap (checked by tools/check_world_shape.js). Launch: one open continent of about 600 km across around the spawn', defaultValue: [{ id: 'home', latitude: 0, longitude: 0, radiusKm: 300, open: true }, { id: 'east', latitude: 0, longitude: 180, radiusKm: 250, open: false }, { id: 'north', latitude: 55, longitude: 90, radiusKm: 150, open: false }] },
      polarLatitude:   { type: 'decimal', description: 'Degrees of latitude of the polar line (north and south): past it no new player is placed; the snow-covered caps beyond stay walkable to the pole, and the world spans pole to pole at 90 (Phase 50)', defaultValue: 85 },
      seaLevel:        { type: 'decimal', description: 'World Y in metres of the ocean surface (Phase 51)', defaultValue: 0 },
      minHeight:       { type: 'decimal', description: 'Lowest terrain surface, in metres: the deepest ocean floor (Phase 51)', defaultValue: -64 },
      maxHeight:       { type: 'decimal', description: 'Highest terrain surface, in metres: the tallest peak, about Everest\'s 8,849 m (Phase 51; Earth-scale in Phase 203; generated from Phase 211, where broad massifs on rugged inland ground reach it)', defaultValue: 8850 },
      buildCeiling:    { type: 'decimal', description: 'Highest point a block may be placed, in metres: above the tallest peak plus the tallest structure (Structure.maxFloors × floorHeight; Phase 203; read by the runtime from Phase 211: a placed block\'s top may reach it, not pass it)', defaultValue: 9400 },
      oceanShare:      { type: 'decimal', description: 'Target fraction of the planet below sea level, 0–1 (Phase 51)', defaultValue: 0.65 },
      heightSpline:    { type: 'json', description: 'Continentalness (0–1) to base height in metres: ocean basin, shelf, coast, inland. Points are [continentalness, height], ascending (Phase 51)', defaultValue: [[0, -64], [0.35, -52], [0.55, -24], [0.64, -2], [0.68, 3], [0.75, 30], [0.88, 90], [1, 140]] },
      ridgeAmplitude:  { type: 'decimal', description: 'Metres a mountain ridge adds on rugged inland ground (Phase 51)', defaultValue: 400 },
      spawnHabitableBiomes:     { type: 'json', description: 'Biomes a new player may spawn in; ocean, ice and VoidRift are left out on purpose (Phase 53)', defaultValue: ['TemperateForest', 'TemperateGrassland', 'Savanna', 'Taiga', 'Desert', 'Tundra'] },
      spawnMinColonizedDistance: { type: 'decimal', description: 'Minimum distance in metres from any colonized region for a new player spawn (Phase 53)', defaultValue: 2000 },
      colonizedScore:           { type: 'decimal', description: 'Colonization score (edited chunks + homes x 10 + recent presence) at which a region counts as colonized (Phase 53)', defaultValue: 1 },
      dayLengthMinutes: { type: 'decimal', description: 'Real minutes one in-game day lasts: the world clock advances 1/dayLengthMinutes of a day per real minute (Phase 54)', defaultValue: 24 },
      yearLengthDays:   { type: 'decimal', description: 'In-game days in one year; the seasons cycle once per year (Phase 54)', defaultValue: 32 },
      axialTilt:        { type: 'decimal', description: 'Degrees the planet\'s axis leans from its orbit: the sun\'s declination swings ±axialTilt over a year, which sets day length and season strength by latitude (Phase 54)', defaultValue: 23.5 },
      startHour:        { type: 'decimal', description: 'Hour of the day, 0 to 24 (exclusive), at which a NEW world\'s clock starts, on day 1 of the spring equinox: 7 is morning, so the first player does not spend the first minutes in the dark. A saved world keeps its saved time (Phase 307)', defaultValue: 7 },
      clearRadiusTiles:   { type: 'integer', description: 'Tiles (Chebyshev) around a built-on tile within which trees are cleared for good (Phase 116)', defaultValue: 1 },
      clearRadiusMetres:  { type: 'decimal', description: 'Metres (horizontal) around a placed station within which trees are cleared for good (Phase 116)', defaultValue: 3 },
      lakeFrequency:    { type: 'decimal', description: 'Chance, 0–1, that a 512 m lake cell holds a lake when its basin is deep enough (Phase 217)', defaultValue: 0.35 },
      lakeMinDepth:     { type: 'decimal', description: 'Metres a lake basin is carved below its surface at the centre, at least 1 (Phase 217)', defaultValue: 4 },
      lakeFreeboard:    { type: 'decimal', description: 'Metres a lake\'s levee crest stands above its surface where the rim would sit lower, 0 to 2 (Phase 232)', defaultValue: 0.5 },
      lakeMaxLevee:     { type: 'decimal', description: 'Most metres a lake\'s levee may have to rise above the natural ground; a lake that would need more is dropped, at least lakeFreeboard (Phase 232)', defaultValue: 3 },
      riverSourceHeight: { type: 'decimal', description: 'World Y in metres a river may start at or above: above seaLevel and below maxHeight (Phase 217)', defaultValue: 60 },
      riverWidthMin:    { type: 'decimal', description: 'Metres wide a river is at its source, at least 2 (Phase 217)', defaultValue: 4 },
      riverWidthMax:    { type: 'decimal', description: 'Metres wide a river grows to once its catchment is full, not below riverWidthMin (Phase 217)', defaultValue: 16 },
      riverCatchmentSteps: { type: 'integer', description: 'River steps (64 m each) after which the river has reached riverWidthMax (Phase 217)', defaultValue: 60 },
      riverBlockedBiomes: { type: 'json', description: 'Biomes a river cannot cross: it ends at their edge (Phase 217)', defaultValue: ['Desert', 'Alpine', 'VoidRift', 'VolcanicBadlands', 'Ocean'] },
      friendSpawnRadius:        { type: 'decimal', description: 'Metres around a friend within which a friend-code spawn lands (Phase 53)', defaultValue: 200 },
    },
  }),

}
