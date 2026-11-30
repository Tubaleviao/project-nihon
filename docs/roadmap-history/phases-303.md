## Phase 303 — Rock at hand: boulders round the newcomer and rocky mountains, mined with a pick

Owner, 2026-11-28: bare hands do not mine at all (rock or ore), a pick does, and a new player must find rock to mine
without digging a pit to a vein. Phase 300 already keeps rock and ore out of the hands' and the shovel's brush; the
tutorial's `mine_stone` (Phase 290: dig to a Ferrite vein under at most 5 soil blocks) was written for slab digging
and fails on main.

- **Boulders:** small natural rock outcrops (about 0.5 to 1.5 m, the biome's host rock, some with a Ferrite
  share) on the ground. Fabric: a `Boulders` world system with per-biome density, size range and ore share, and a
  newcomer-grounds minimum (at least N boulders within the newcomer radius, Phase 262's ground beside the spawn).
  They are natural ground (they mesh smooth and the pick's brush cuts them), never placed blocks. A world-gen
  change: bump `TerrainSlice.WORLDGEN_VERSION` with a history line and golden values, and keep the stable-world
  rule (recorded chunks never change; existing worlds gain boulders only on unrecorded land, plus the newcomer
  minimum, which is placed as natural-ground edits by the host the first time a newcomer spawns there).
- **Rocky mountains:** above a fabric relief or altitude threshold per biome, `topsoilDepth` thins to zero, so
  steep and high ground is host rock at the surface: the rock the shader already draws on slopes is rock a pick
  mines directly.
- **Tools:** only a pick takes natural rock or ore, by brush or by single slab. A hold on rock with bare hands or
  a shovel shows "needs a pick" (an i18n key, en and pt_BR) instead of a work bar.
- **Tutorial:** `mine_stone` marks the nearest boulder or surface rock within 30 m (a new marker kind) and
  completes on the first rock or ore gathered with a pick; `tools/check_tutorial.js` checks the newcomer minimum
  can always satisfy the marker radius.

Acceptance criteria:

- `npm run validate`, `check-drift`, and a `tools/check_boulders.js` that proves the validator refuses a
  negative density, a size over the brush radius cap and a newcomer minimum the radius cannot hold (CI step).
- Suite tests: the worldgen golden values at the new version; on the pinned seed the newcomer ground holds at
  least the fabric minimum of boulders within its radius; a boulder's cells classify as host rock (or Ferrite where
  its share says); a column above the rocky threshold has rock at its natural top; a recorded chunk is unchanged
  by the version bump; bare hands and a shovel on a boulder remove nothing and spend nothing, a stone pick removes
  rock and yields it.
- The playtest `tutorial` step passes: the bare-hands chapter crafts the stone tools, walks to the marked
  boulder and mines it with the stone pick within the rock budget (`WorkTime` Ferrite or host rock with a
  StonePick, plus the slack).

**Done.** Fabric half: `fabric/gameplay/boulders.js`, its validator and `tools/check_boulders.js`. Runtime:
`BouldersRules` (rocky topsoil in the GDScript and native-result run builds, the dug-ground weights and the natural
yield; the newcomer ring and per-chunk boulder plans), `VoxelEdit.needs_pick` and `WorkHost.resolve` (only a pick takes
natural rock or ore; the `hold.needs_pick` notice), `VoxelEdit.lay_newcomer_boulders` / `lay_chunk_boulders` (natural-ground
fill edits, laid once on a freshly recorded chunk, flagged by the record's `o`; a chunk recorded before them never
changes), `TerrainSlice.WORLDGEN_VERSION` 19, `tests/suites/boulders_tests.gd`, and the playtest `tutorial` step mining the
marked rock with the stone pick. Boulders reach a client through the chunk's edit log, not a live broadcast.
