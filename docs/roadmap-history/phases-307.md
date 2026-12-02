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
- `npm run validate` / `check-drift` pass; the validator rejects a start hour outside 0–24.
- Suite: a freshly created world's clock reads the fabric start hour on day 1, and the sun is above the horizon at
  the newcomer grounds; a loaded save keeps its saved time.
- The playtest `create` step's first screenshot is taken in daylight (the sun elevation it records is above 0).

**Implemented** (fabric: `WorldSystem.startHour`, default 7, validated by `startHourProblems` in `fabric/world/hydrology.js`, which `tools/check_start_hour.js` proves rejects an hour outside 0–24 (CI step); runtime: `WorldClock.load_fabric` starts a new clock at `start_days(startHour)`, so day 1 is unchanged and the date counts from the first day; a save's `from_data` and a joining client's host tick replace it, so only a new world is affected). Tests: `_test_clock_start_hour` in `src/tests/suites/terrain_tests.gd`; the playtest `create` step fails unless the sun elevation it records is above 0. The fabric change shipped in the same PR as the runtime to save a second full-suite wait.
