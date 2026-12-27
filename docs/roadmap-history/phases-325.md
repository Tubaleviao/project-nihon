# Roadmap history — Phase 325

Completed phase, archived from [the roadmap](../roadmap/README.md). See the [index](README.md).

---

## Phase 325 — A refused dig is refused before the dig ✅ Done

Owner's playtest (2026-12-12): mining ferrita under the white blocks that look like flowers, after the full five-second
pick progress, the message "O anfitrião recusou essa edição, então o terreno voltou ao que era" appeared, while the
player was connected and no land was claimed. A refusal that can be known at the start must come at the start, before
the player spends the five seconds. If a completion can still be refused, the message must say why.

The cause is not known yet. The first step is to reproduce it: the host logs the refusal reason with the edit id, the
tile, the claim state, whether the tile is inside a newcomer-ground claim zone (`NewcomerGrounds.in_claim_zone`, checked
in `src/terrain/voxel_edit.gd`) and whether the flower-like blocks are a separate tile from the ground under them.
Candidate causes to check: another player's claim, the newcomer-ground zone, reach, and the flower-like block. Then the phase
fixes the cause and moves every check on a dig to its start:
- The dig intent carries the target. The host checks it when the dig starts (claim, newcomer-ground zone, reach, the
  tile is minable, the edit is allowed) and replies with a refusal key then. No progress is shown and no time is spent.
- Completion checks only what can change during the dig (another player claims the tile, or the tile changes). Its
  refusal uses a key distinct from the start refusal, so the player and the log can tell them apart.
- A flower-like block that the host treats as its own tile must not make the dig of the ground under it fail. A dig never
  claims land. Whichever cause the reproduction shows is the fix, and the PR records which.

**Acceptance criteria**
- Suite (host): a dig on a tile claimed by another player is refused at the start: no progress is created and the asking
  peer gets the refusal key.
- Suite (host): a dig on ferrita under the flower-like blocks, on unclaimed land, starts, completes, and the edit is
  applied and not rolled back (the regression for this report).
- Suite (host): a dig inside a newcomer-ground claim zone is refused at the start with its own reason key, with no
  progress created.
- Suite (host): a completion refused for a reason that did not exist at the start reports a key distinct from the start
  refusal.
- Suite: the refusal keys exist in both `en` and `pt_BR`.
- Net harness step: a client digs ferrita for the full time while connected; the edit is applied on the host and on the
  client, and no rollback is sent.

**Implementation notes**
- The reproduction (suite, a surface ferrite vein of seed 0, a host rig with the real work host and router): the
  refusal is not about land or reach. The pale "flower-like" blocks are the vein's deposit markers, drawn on the
  column top with no collision; the host never resolves them as a tile (an aim on a marker's top names the ground's
  own slab). The cause is the aim's height: the drawn smooth ground (Phase 240) lies over the voxel columns, so the
  crosshair's point can float over the slab the host resolves under it. At the start the work host timed that slab
  (the brush, centred at the aim, previewed nothing, so no brush plan bound the hold); at the completion
  `mine_block` still planned the brush at the aim, `VoxelDig.dig` cut nothing and failed, and the generic refusal
  went out after the whole hold. Reproduced for an aim 0.6 m or more above the column with a top-face normal; the
  live server's log of that session shows no reach or timer refusal, which fits a silent failure inside the dig.
- Fix: `VoxelDig.plan` lowers the brush onto the block the hold names (its centre height clamped into the slab), so
  host start, host completion and the client's prediction plan the same cut; a brush that still cuts nothing
  (`no_cut`) falls back to the single slab the timer resolved.
- Start checks: `VoxelEdit.dig_refusal` (nothing to dig, a newcomer ground's claim zone, another clan's circle over
  any tile the brush cuts, a placed block the actor may edit but not take apart, no pick for rock) runs in
  `WorkHost.resolve`, so the start and the completion resolve the same way. A refused block start answers
  `work_refused { reason }` (reach too); the client's hold stops before any bar fills and shows
  `work.refused.<reason>` (the needs-pick notice stays the Phase 303 one). `mine_block` refuses the land and
  permission reasons too, for the host's own player. A placed block of someone else's is still hit (Phase 205).
- Completion: `block_edit_refused` carries a reason, `claimed` (the land or the block's structure closed during the
  hold), `changed` (the target or the hold's plan changed under it), else `refused`; the client rolls back with
  `edit.rolled_back.<reason>`. The host logs each refusal with the edit number, the tile, the aim and column top,
  the newcomer-zone and clan-circle state and the target (`VoxelEdit.dig_context`).
- Net harness `dig_ferrite_full`: the client aims 0.6 m over a ferrite boulder, holds for the host's whole time and
  completes; the host applies it, refuses nothing, and the client's prediction is kept.
