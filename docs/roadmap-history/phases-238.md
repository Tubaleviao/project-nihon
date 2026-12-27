# Roadmap history — Phase 238

## Phase 238 — One world: a fixed seed, a 2,000 km planet and one continent

**Done.** Runtime landed with the fabric PR (#606): `WorldShape.continent_mask` (open continents only, a land core and a highland ring, deep ocean elsewhere), `TerrainSlice.set_world_circumference` / `adopt_record_circumference` (a record without a circumference reads as 40,000 km with no mask), closed sites never recorded or edited (`in_closed_site`), spawns inside open continents, no seed field in New world, `PlaytestBot.WORLD_SEED` = 238, `WORLDGEN_VERSION` 13, the native chunk builder mirrors the mask (`NativeChunkBuilder` version 9), tests in `one_world_tests.gd`. Re-tune: ridge and massif lattices keep their metre sizes on the small planet (`ridge_cells`, `massif_cells`), massif spawn clearance 40 km, hydrology cells 500 m and 1,000 m (divide 2,000 km). The suite pins a pre-238 world (40,000 km, no mask) for its older goldens; a test of the new planet passes `modern_world`. The playtest passes every step on the fabric seed.

Decided by the owner on 2026-11-10. Every world uses the same seed. The planet is small, a 2,000 km
equator, and only one continent is open at launch; more are opened later as data, so the world grows
with its players. Today `TerrainSlice` draws `randi()` for a new world, the Phase 223 New world dialog
takes an optional seed, `WorldSystem.circumferenceKm` defaults to 40,000, and continents come from
noise everywhere (`WorldShape.continentalness`, `CONTINENT_CELLS` counted across the circumference).

- **Fabric first** (separate PR; landed with `worldSeed` and `continents`, `tools/check_world_shape.js`; `circumferenceKm` moves to 2,000 in the runtime PR because the runtime reads it): `WorldSystem.worldSeed` (an integer), `circumferenceKm` 2,000, and a
  `continents` list. Each continent has an id, a centre (latitude, longitude), a radius in km and an
  `open` flag. At launch the list holds one open continent around the spawn, about 600 km across
  (tuned in the PR), and may list closed sites reserved for later.
- **Re-tune for the small planet**, and record each decision in the field description:
  `CONTINENT_CELLS` (counted across the circumference, so a 16-cell layer is now 125 km), the
  massif clearance around spawn (`MASSIF_SPAWN_CLEAR_M`, 100 km, is now 5% of the equator),
  `ridgeAmplitude`, `spawnMinColonizedDistance`, `oceanShare` and the hydrology cell sizes (Phase 217;
  the river wrap period must still divide the circumference). The open continent must hold at least
  one summit of 8 km or more for the playtest `far_peak` and `tower` steps.
- **One continent:** continentalness is masked by the open continents. Inside one, today's noise is
  kept and eased to the shelf over a rim; outside every open continent the ground is deep ocean.
  Closed sites are ocean too.
- **Room to add continents:** the host never records a chunk inside a closed site (its radius plus
  the rim) and refuses edits and placements there, so opening a site later (set `open`, bump
  `WORLDGEN_VERSION`) changes only unrecorded land, per the stable-world rule. The spawn search and
  the colonized-distance rule look only inside open continents.
- **Runtime:** a new world takes `worldSeed`, the fabric circumference and the continent list, and
  records the seed and circumference in its world record. The New world dialog has no seed field any
  more. `--playtest-seed` and an admin user arg stay as dev overrides. `PlaytestBot.WORLD_SEED`
  becomes the fabric seed, and every playtest step is re-checked on it (spawn, far_peak, pole, travel
  and tower read the world).
- **Saves:** a world created before this phase keeps the seed and circumference in its record, so its
  recorded chunks never move (the stable-world rule). A record without a circumference reads as
  40,000 km with no continent mask. Bump `WORLDGEN_VERSION`, add a history line and update
  `_test_worldgen_golden`.
- With one public seed anyone can compute ore and spawn positions offline. That was already true for
  a known seed in an open-source game. It is accepted, not hidden.
- Update the Deferred fast-travel note: walking around the planet takes about 4.5 days, not 90, and
  the open continent is crossed in about a day and a half.

**Acceptance criteria**
- `npm run validate` and `check-drift` pass. A `tools/check_*.js` rejects a `worldSeed` that is not an
  integer, a `circumferenceKm` that is not positive, a continent list with no open continent, and
  two continents whose areas overlap.
- A suite test creates two new worlds and finds the same seed and the same heightmap for a sample of
  chunks. `TerrainSlice.circumference_chunks()` equals 2,000 km / 32 m (62,500).
- A suite test samples the planet: every sample outside the open continents and their rims is below
  sea level, and most samples in the open continent's core are land.
- A suite test: the host does not record a chunk inside a closed site and refuses an edit there. With
  that site marked open in a fixture, heights change only inside it, and every recorded chunk
  elsewhere is unchanged.
- A suite test: every spawn the search picks lies inside an open continent.
- A suite test loads a pre-Phase-238 world record and finds its own seed, a 40,000 km circumference,
  no continent mask, and its recorded chunks unchanged.
- A menu suite test finds no seed field in the New world dialog.
- The playtest passes every step on the fabric seed.
