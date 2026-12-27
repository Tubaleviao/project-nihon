# Roadmap history — Phase 368

## Phase 368 — A pick mines a stone boulder

Owner's playtest, 2026-12-21: the new stone boulders (Phase 360) are seen, but a pick on one is refused with "needs a
shovel". The refusal is chosen by the material at the aim point (`VoxelEdit.dig_refusal` → `work_target` →
`_natural_yield`, `src/terrain/voxel_edit.gd`): a boulder is a `fill` edit (`lay_boulders`), and when no fill span is
found at the sampled height (`minf(bottom + STEP_HEIGHT * 0.5, mid)`), or the tile's base top ignores the boulder so
the depth reads as topsoil, the biome's soil is returned and `tool_refusal` answers `needs_shovel`. Ashite and
Lumenfite are stones in the fabric (`WorkSkills.family_of`), so a correct yield would ask for a pick. Done: the
smooth ground slopes between tile centres, so a boulder's round edge is drawn over the soil tiles round it, and a hit
on that skirt resolved to the soil column under the aim. `VoxelEdit.boulder_aim` moves an aim that floats above its own
column onto the nearest taller neighbour with a filled top (lowered to that top); `work_target`, `dig_refusal`,
`mine_block` and `VoxelDig.plan` all read the moved aim, and the host's `block_changed("mine")` carries it.

- Find which path returns soil for a boulder (dome top, edge, base) and fix it at the source, so every aim point on a
  boulder resolves to its fill material; `VoxelDig.plan` (the per-cell brush check) agrees with it.
- A pick mines a stone boulder and gives the host stone; a ferrita boulder gives ferrita (Phase 360's yields kept).
  A shovel on a boulder is refused with `needs_pick`. The ground beside a boulder stays soil for the shovel.

**Acceptance criteria**
- Suite (`boulders` or `stone_tools`): on a laid stone boulder and a ferrita boulder, `dig_refusal` with a pick is
  empty at the dome top, an edge and the base, and is `needs_pick` with a shovel; the soil one tile outside is
  `needs_shovel` with a pick; a pick dig on the boulder yields its material.
