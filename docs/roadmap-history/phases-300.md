## Phase 300 — Digging with a brush: one dig moves a shovelful, not a slab

A mine removes one `STEP_HEIGHT` slab of one 0.5 m tile (`VoxelEdit._mine_span`). Digging a cellar, a
ditch or a cave is hundreds of holds, each yielding one unit, and on the smooth mesher a slab is hard
to see. GDVoxelTerrain (see the [arc](../../ROADMAP.md#arc-digging-worth-doing-phases-300301-303)) treats a dig as one
brush op; this phase does the same on top of the run columns.

- **A dig is a brush op:** `{ shape, centre, radius, op, k }`. The shape is a sphere, a vertical
  cylinder or a box from Phase 245's `terrain_csg`; the centre is the ray hit pushed half a radius into
  the ground along the hit normal and quantised to the tile and `STEP_HEIGHT` grid; `k` is the smooth
  blend, so the rim eases out instead of ending in a cliff. A side hit carves sideways, so a cliff
  face gives a tunnel and a hole in the floor gives a pit.
- **Rasterised into the runs, nothing new stored:** the host walks every tile the brush bounds touch,
  intersects the shape with the column and appends the `remove` spans it cuts (quantised to
  `STEP_HEIGHT`) through `_append_edit`, batched with `_compact_if_long`. The op logs, compaction, the
  stable-world rule, the chunk-cache revisions, the save format and `settle` (loose ground over a new
  hole) are unchanged. Placed blocks are never cut: the brush clips to natural spans, and Phase 205's
  ownership rules still decide any mine of a placed block. Bedrock, closed sites and the newcomer
  grounds rules clip or refuse as they do for a single slab.
- **One op on the wire:** the client sends one dig intent; the host resolves it and broadcasts the op
  (Phase 256's binary format). Every peer rasterises the same op over the same runs, so the logs are
  identical, and Phase 263's prediction applies the whole brush at once. The rasteriser has a
  GDScript reference and a native port with a parity test.
- **Yield by volume:** the removed volume is summed per material: the biome's soil within
  `topsoilDepth`, host rock below it, and Phase 43's vein material where the ore field has one
  (depletion recorded per vein as now). Quantity is the volume over the fabric's unit volume per
  material, which defaults to one slab (0.03125 m³) so today's recipe and trade quantities keep their
  meaning; the remainder is kept per player and material (saved with the player), so many small digs
  yield the same as one big one.
- **Tools decide the brush** (fabric, separate PR): each digging tool has a shape, a radius and the
  materials it cuts. Bare hands: a small sphere in soil and sand only. A shovel: a larger sphere,
  soil, sand and gravel, the fastest per m³. A pick: a smaller sphere that also cuts rock and ore. A
  material the held tool cannot cut stays, so a shovel dig into a rock face stops at the rock.
  Work time (Phase 259) is one flat `digSeconds` (1 s, owner 2026-11-28) for every brush dig, bare hands
  and shovel alike, divided by the Mining skill speed; the tool decides only the hole's size (hands
  0.35 m, shovel 0.75 m). Skill levels may grow the radius up to a fabric cap.
- **Dug ground shows soil** (owner 2026-11-28): a dug pit draws the fabric's `dugGround` terrain material
  (TerrainDirt), not the turf, snow or cliff rock that was on top (`TerrainWeights.apply_dug`).
- **Trust boundary:** the host recomputes the brush from its own copy of the tool, skill and runs and
  ignores any shape or radius the client sends; one brush per completed work hold, rate-limited like
  mines today; the radius is capped in the fabric and by a validator.
- The old single-slab mine remains as the brush's smallest case (radius under one tile), so a player
  can still trim one step.

**Acceptance criteria**
- `npm run validate` and `check-drift` pass. A `tools/check_dig_brush.js` rejects a tool brush over
  the radius cap and a brush that names a material that is not a terrain material.
- Suite tests: a sphere dig of radius 1 m on flat ground removes a volume within 5% of a half sphere
  when centred on a tile corner, and within 12% when centred on a tile's middle as `make_op` places a
  real dig (the 0.5 m column grid samples 9 columns there instead of 16);
  no column outside the brush bounds changes; a placed block inside the bounds is untouched; the cut
  stops at `BEDROCK_DEPTH`; a shovel dig into rock removes no rock; a side dig into a cliff leaves a
  roof run above the hole.
- Suite test: yield conservation — 20 small digs and one large dig of the same total volume yield the
  same quantity per material, and an ore vein's reserve falls by what was yielded.
- Suite test: the GDScript and native rasterisers produce identical op logs for 200 random brushes on
  the pinned seed.
- A `tools/net_harness.sh` step: a client digs with a shovel; the host and the second client hold
  identical runs for every touched tile.
- Suite tests: a novice dig takes `digSeconds` with bare hands and with a shovel, an expert digs faster,
  and the shovel's brush is bigger than the hands'; a vertex a step below the natural top of a dug tile
  weighs fully on the `dugGround` layer while the top and undug tiles keep their turf.
- The playtest `mine` step digs a 1 m deep pit 1.5 m wide with a stone shovel in at most 6 holds and
  meets its budget.

**Progress:** the fabric half landed (tools-decide-the-brush): `fabric/gameplay/dig_brushes.js`
(`DigBrushes` world system: radius cap, skill radius per tier, blend, min radius, dig seconds, per-tool brushes with
resolved `cuts`, unit volume), its validator and `tools/check_dig_brush.js` (CI). The GDScript runtime landed:
`src/terrain/dig_brush.gd` (`DigBrush`, the pure integer-mm rasteriser: `make_op`, `bounds`, `cut_cells`, `spans_of`,
`rasterise`), `src/terrain/voxel_dig.gd` (`VoxelDig`: the host's plan from its own tool, Mining tier and runs; the dig,
yield by volume with a per-player remainder saved in the player record as `dig_remainder`, vein depletion exactly what
was yielded, the work time (flat `digSeconds` since 2026-11-28), the shared apply, the `dig` wire op), `VoxelEdit.mine_block` (a brush of at least
`minRadius` is one op, smaller or a placed block keeps the single slab), `WorkHost.resolve` (the brush's duration),
`EditPrediction` (the whole brush predicted at once) and `src/tests/suites/dig_brush_tests.gd`. The op rides the JSON
`block_changed` as action `dig` (`shape|radius_mm|k_mm|tool|cx,cy,cz|deplete`); Phase 256's binary tags are not extended.
Since then: the native port `NativeBake.cut_cells` with the 200-random-brush parity test, the `dig_brush_synced`
`tools/net_harness.sh` step and the playtest `mine` pit (`src/tests/playtest_dig_pit.gd`). A hold's timer is bound to
the brush plan it was timed for (`WorkSession` `plan`): a completion with another normal or tool is refused.
Owner's decisions (2026-11-28): one flat 1 s dig for bare hands and shovel, faster with Mining, the tool deciding only
the size; a dug pit shows soil (`dugGround`, the soil half of Phase 301's "dug surface" item); bare hands never take
rock or ore, only a pick does (the hands brush cuts soil and sand only). The playtest `tutorial` step's dig-to-rock
(Phase 290, already red on main) moves to Phase 303, which gives the newcomer rock to mine with a pick; the `tower`,
`travel` and `mount` playtest steps that the brush changed are deferred and do not block this phase.
