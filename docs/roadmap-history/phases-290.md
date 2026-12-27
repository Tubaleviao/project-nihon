# Roadmap history — Phase 290

## Phase 290 — Digging that does not drag: a faster shovel on the way to rock

Owner's playtest, 2026-11-19: digging with the shovel takes too long, so getting through the soil to the rock the
tutorial asks to mine (`tutorial.mine_stone`) is slow. Today (`fabric/gameplay/work_times.js`) soil is 0.8 s and
grass 0.6 s at speed 1.0, the stone shovel works at 0.6 (1.33 s a soil block), and each block is a separate host
round trip with its own bar.

- Digging soil is about twice as fast with the first shovel: the stone shovel's `shovel` speed goes from 0.6 to
  1.2. The stone shovel is the only shovel today; a later (forged) shovel must work at 1.2 or more, and the
  work-time validator rejects a shovel slower than the stone one. Soil, grass, sand and snow base times are left
  as they are, so bare hands and the pick are unchanged.
- A dig hold carries on to the next soil block under the crosshair without a gap: the next target's
  `work_start_requested` is sent when the current one completes, not on the next frame after the host answers,
  so a trench feels like one continuous dig.
- The tutorial area keeps the rock close under the surface: `tutorial.mine_stone` completes on one Ferrite
  gathered (Ferrite is the host rock of most biomes, `ore_field.gd`), and within 16 m of the newcomer-grounds
  spawn (Phase 261) the Ferrite under the soil is at most 2 blocks down. This is checked against world-gen, not
  made by changing it, so there is no `WORLDGEN_VERSION` bump. If world-gen does not give it, the step's target
  marker points to the nearest exposed Ferrite face within 30 m instead.
- The work-time table records the change in its comment (Phase 290) so the balance history stays readable.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; `tools/check_work_times.js` still rejects bad tables.
- Suite: the host's dig duration for a soil block with a stone shovel at Mining novice is at most 0.7 s; bare
  hands and pick durations on soil and rock are unchanged.
- `tools/check_work_times.js`: a table with a shovel slower than `StoneShovel` is rejected.
- Suite: on the pinned playtest world, either every column within 16 m of the newcomer spawn has Ferrite at
  most 2 blocks under the surface, or the `mine_stone` step's marker names an exposed Ferrite face within 30 m.
- Playtest bot `tutorial` step completes the dig and mine-rock steps within a time budget set from the new
  speed (dig-to-rock under 5 s of holding).
