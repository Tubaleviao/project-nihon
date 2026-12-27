# Roadmap history — Phase 361

## Phase 361 — Fewer animals in the world

Owner's playtest, 2026-12-17: animals are met too often. Population is a per-chunk chance, a density field and a
host-only cap (`src/world/spawn_roll.gd`, Phase 44). Done: every species' `spawnChance` is halved in the fabric (0.6 → 0.3, the
Rift Warden 0.05 → 0.025) and the cap moved from the code constant 512 to the fabric's new `CreaturePopulation` world
system (`fabric/world/creature_population.js`: `populationCap` 256, read by `CreaturePopulation.cap()`), whose
`maxSpawnChance` ceiling (0.35) the validator holds every species under (`tools/check_creature_population.js`).

- Lower the creature spawn chance per chunk (and the global cap to match) in the fabric, not in code, so animals
  are noticeably rarer: start near half today's average count per loaded area and judge it in play.
- Hunting and taming still work: the newcomer grounds (`src/world/newcomer_grounds.gd`) keep the creatures the
  tutorial needs near the spawn.

**Acceptance criteria**
- Suite: over a seeded set of chunks, the average creature count is at most the new target and above zero; the
  spawn values are read from the fabric.
- Playtest bot `tutorial` step still finds the creature it needs.
