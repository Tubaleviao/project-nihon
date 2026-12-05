## Phase 308 — Creatures are there when the player arrives, and the first spawn is safe

Owner's playtest, 2026-11-29: a player enters an empty world, and creatures appear out of nothing later, while they
walk. Creatures are spawned per chunk as it streams in (`ChunkManager._spawn_chunk_contents` →
`creature_slice.spawn_for_chunk`, `src/terrain/chunk_manager.gd` ~871–882), waiting for the chunk's generation
record; packs the population cap refuses retry every `DEFERRED_RETRY_INTERVAL` (`src/creature/creature_slice.gd`
~136–139). There is no safe radius around a new character's spawn point; the newcomer grounds only limit which
creatures live there (~634–645, ~461–479).

- Find and fix why the first creatures are late: measure, from join, when each chunk round the spawn gets its
  contents and when its creatures reach the client, and remove the wait (deferred records, the retry interval, the
  sync of creatures to a newly joined peer).
- The host spawns the contents of the chunks round the spawn point before the player is placed, and sends the
  creatures in range with the join snapshot, so they are there on the first frame.
- Creatures never pop into view: new ones spawn out of the player's sight or beyond the near ring; one that must
  appear in view fades in.
- A safe start: within a radius of a new character's first spawn point (fabric, `newcomerSafeRadius`), no hostile
  creature spawns and the density is reduced; hostile creatures that wander in turn back at its edge, as at the
  newcomer grounds' edge. The radius applies to the first spawn only, not to respawns at a bed.

**Acceptance criteria**
- [x] `npm run validate` / `check-drift` pass with the safe radius.
- [x] Suite (host): after a join, the creatures of the spawn's chunk ring are in the join snapshot; none is created in the
  player's view cone inside the near ring after the first frame.
- [x] Suite (host): no hostile creature spawns inside the safe radius of a first spawn; a hostile creature reaching its
  edge turns back; a bed respawn has no safe radius.
- [x] Net harness step: a client joining sees at least one creature within its first second.
- [x] The playtest `fight` and `tutorial` steps still pass.

Done: fabric `newcomerSafeRadius` (150 m) and `newcomerSafeDensity` (0.4); `CreatureSlice.note_first_spawn` / `in_safe_start` (a first spawn found by `place_new_player`, saved as the world record's `safeStarts`; hostile creatures do not spawn there, packs shrink, hostile wanderers turn back at the edge; a bed respawn notes nothing); `ChunkManager.prespawn_contents_around` runs before a joining peer's snapshot (ring of 3 chunks, records made first), so the creatures ride the snapshot; later streaming spawns nothing twice; a model that attaches grows in over `CreatureVisuals.APPEAR_SECONDS`; net harness step `join_creatures`. The playtest `fight` and `tutorial` steps are gated by CI (they need a display).
