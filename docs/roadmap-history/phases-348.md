# Roadmap history — Phase 348

## Phase 348 — Creatures keep hours: day, night and dusk activity

Filed by autopilot on 2026-12-17. The sun follows the world clock (`WeatherWiring.apply_sun`, `WorldClock.sun_elevation_at`)
and spawns follow the season (`CreatureSlice.season_spawn_multiplier`, fabric `seasonSpawn`), but every creature spawns
and behaves the same at noon and at midnight, so night is only darker. The fabric already describes creatures that react
to the day-night cycle (`creatures/twilight.js`) without any runtime reading it.

- Fabric: an `activity` field per creature (`diurnal`, `nocturnal`, `crepuscular`, `always`; default `always` so no
  creature changes unless its file says so) and per activity a spawn multiplier curve over the sun's elevation, plus an
  aggression-radius factor for nocturnal hunters at night. The temperate, twilight, volcanic and void creatures get
  values that fit their descriptions. A validator rule and `tools/check_creature_activity.js` (in CI) reject an unknown
  activity, a negative multiplier and a curve that is zero at every elevation.
- Runtime (host): `src/creature/activity_rules.gd` (pure: the spawn multiplier and the aggression factor for an
  activity at a sun elevation) multiplied into `spawn_for_chunk` next to the season multiplier, from the host clock at
  the chunk's latitude (never the client's). A creature whose hours end while no player is within its interest
  radius is despawned like an unobserved chunk's creatures; one in view walks to cover (the existing flee path) and
  despawns out of sight, so nothing pops away on screen. Tamed creatures and mounts are exempt.
- The day-night freeze behaviour `twilight.js` describes is either implemented through `activity_rules` or its
  description is changed in the fabric, so no description promises behaviour the runtime lacks.
- `WORLDGEN_VERSION` is not bumped (spawns are not world-gen); the stable-world rule is untouched.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; `node tools/check_creature_activity.js` rejects its three bad tables in CI.
- Suite: `activity_rules` gives each activity's multiplier at noon, dusk and midnight from the fabric curve; `always`
  is 1 at every elevation.
- Suite (host): with the clock set to noon, a nocturnal-only fixture chunk spawns none of its nocturnal packs and a
  diurnal one spawns at its full chance; at midnight the reverse; a tamed creature is never despawned by its hours.
- Suite (host): a creature whose hours end with no player in range is despawned; one in a player's view is not
  despawned on the spot.
- Playtest bot: the gated steps keep their verdicts on the pinned seed (the bot's clock is fixed, or its creature
  counts are re-checked in the PR).
- The headless suite is green on both boot paths.

**Done**
- `fabric/world/creature_activity.js` holds the four activities, their curves by sun elevation, the night threshold and
  the night aggression factor; every creature has an `activity`. `tools/check_creature_activity.js` runs in CI.
- `src/creature/activity_rules.gd` is the arithmetic; `creature_hours.gd` scales each chunk's spawn chance by it, closes
  respawns and deferred packs outside a species' hours, and every 5 s retires what ended (gone if no player is within
  96 m, else it walks off) and respawns what began where no player is within 32 m. Tamed creatures and newcomer ground
  are exempt. Clients are told with `creature_gone`.
- A nocturnal hunter's alert radius is 1.4 times larger at night.
- The playtest bot was re-run on the pinned seed.
