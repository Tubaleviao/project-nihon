## Phase 307 — A new world starts in the morning

Owner's playtest, 2026-11-29: a new world starts at night. The world clock starts at `time_days = 0.0`
(`src/world/world_clock.gd` ~34), and day 0 is midnight on the spring equinox (`world_clock.gd` ~4, ~100–102), so the first player
spends the first minutes in the dark.

- A new world's clock starts at a start hour in the fabric (`WorldSystem.startHour`, morning: 07:00), still on the
  spring equinox. The fabric change is its own PR, as usual.
- Only a new world is affected: a saved world keeps its saved time, and a player joining a running world sees that
  world's time.
- The tutorial and anything that reads "day 1" (the HUD's date) still count from the world's first day.

**Acceptance criteria**
- [x] `npm run validate` / `check-drift` pass; the validator rejects a start hour outside 0–24.
- [x] Suite: a freshly created world's clock reads the fabric start hour on day 1, and the sun is above the horizon at
  the newcomer grounds; a loaded save keeps its saved time.
- [x] The playtest `create` step's first screenshot is taken in daylight (the sun elevation it records is above 0).

Done: `WorldSystem.startHour` (7), validated by `fabric/world/world_start.js` and `tools/check_start_hour.js`; `WorldClock.start_new_world()` is called by `PersistenceWiring.load_world_records` only when there is no world record; the playtest `create` step gates on the sun elevation it records.
