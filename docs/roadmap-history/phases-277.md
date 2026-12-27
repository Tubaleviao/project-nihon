# Roadmap history — Phase 277

## Phase 277 — Sound gaps: other players' footsteps, rock underfoot on cliffs, music on the main menu

Phase 276 wired the first sounds but left three gaps the owner wants closed (agreed 2026-11-18). Each one uses
the event table and the `Sound` API from Phase 275 as they are; new events get placeholders through
`tools/gen_placeholder_audio.py`.

- **Other players' footsteps:** a remote player walking on the ground plays the same `footstep.<surface>` events
  as the local player, at that player's feet, with the same step cadence (`step_due`, one step per 1.6 m) driven by
  the synced position, not by local input. Steps beyond the event's `maxDistance` from the listener are skipped
  before any player node is made. A teleport or a correction snap does not count as distance walked.
- **Rock underfoot on cliffs:** where the ground under the feet is steeper than a slope threshold set in the
  fabric `footsteps` table, the surface is `stone` whatever the biome's ground material, so a cliff sounds like
  rock. The threshold and the override live in the fabric, not in code.
- **Music on the main menu:** the main menu plays a music track on the Music bus (a new `music.menu` event or
  `music.main_theme`, as the fabric decides) and cross-fades into the in-world music when a world loads. Leaving to
  the menu cross-fades back: today `AudioWiring.unwire` (run when the world's root is freed for the menu) cuts the
  music and ambience at once, so this phase replaces that cut with a fade into the menu track. The dedicated server
  still plays nothing.

**Acceptance criteria** (done: `remote_step`, `footstep_event_at`, `start_menu_music` in `src/audio/audio_wiring.gd`,
the `slope` and `music` tables in `fabric/gameplay/sounds.js`, the Phase 277 tests in
`src/tests/suites/sound_wiring_tests.gd`, `src/tests/net_harness_audio.gd`)
- [x] `npm run validate`, `check-drift`, `node tools/check_sounds.js` and `python3 tools/gen_placeholder_audio.py
  --check` pass; the validator rejects a slope threshold outside 0–90°.
- [x] Suite tests (through `Sound.trace`, not audible output): a remote player walking 3.2 m on grass fires two
  `footstep.grass` events at its position; a remote player beyond `maxDistance` fires none; a teleport fires none; a
  step on a slope above the threshold picks `stone`, one below keeps the biome surface; the menu starts its track
  and loading a world cross-fades to the world track; leaving to the menu fades back to it
  instead of cutting; a server boot plays nothing.
- [x] Net harness step (`remote_footsteps`): the second client hears (traces) the first client's footsteps (the
  harness's one client traces the host's body).
- [x] No new user-facing strings, or every new one is in both locales.
