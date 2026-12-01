## Phase 235 — Roads: built paths that speed travel on foot and on a mount

The other half of the deferred fast-travel item. A clan that wants its villages close builds roads
between them, which costs work instead of being free like a waystone.

- **Fabric first** (separate PR): road surfaces (packed dirt, gravel, stone paving, by tier) with a
  walking and mount speed multiplier each, their recipes, the skill they grow (Building) and the
  durability lost to traffic.
- **Runtime:** a road is laid with a tool on the ground's top voxel layer (a voxel edit with a road
  material, Phase 205 ownership and dismantling rules apply). `PlayerSlice.walking_speed` and the
  mount speed read the surface under the body; off road nothing changes. Weather's speed factor
  (Phase 128) still applies on top.
- **Authority:** the host computes the speed from its own voxel data. The client predicts with the
  same function but the host's position is authoritative; a client claiming road speed off road is
  corrected.
- Roads show on the minimap and the map (Phase 222) as lines.
- Road names and prompts are `I18n.t()` keys in `en` and `pt_BR`.

**Acceptance criteria**
- `npm run validate` and `check-drift` pass; a `tools/check_roads.js` rejects a multiplier below 1 or
  a road with no recipe, and CI runs it.
- A suite test lays a stone road and asserts walking speed on it is the fabric multiplier times
  `SPEED` and unchanged one voxel beside it; rain still slows the walk on the road.
- A suite test asserts a mount on a road moves at its speed times the road multiplier.
- A suite test asserts a road voxel survives save and reload and is drawn on the minimap.
- A net harness step: a client walks along a road and the host accepts the speed; a client sending
  road-speed movement off road is corrected by the host.

**Done.** Shipped in one PR, the fabric commit first (`roads.js`, three road surfaces, the `pave` work), then the runtime.
Deviations and what is left, for the record:

- A road is laid with the shovel's `pave` mode (`N` cycles dig, fill, flatten, smooth, pave; the fabric work `pave` is a
  shovel's Broad trait): one hold lays one 0.5 m tile, spending one road item (the best surface the pack holds).
  Road items are the road materials' own block items (`PackedDirt`, `Gravel`, `StonePaving`), made by hand, at a
  carpentry bench and at a masonry bench (unlocked with concrete).
- Traffic wear (`durability`, `wearPerCrossing`) is fabric data only: the runtime does not wear a road yet
  (left to a follow-up issue).
- The host's on-foot speed cap is new (it had none): `SPEED` x `moveSpeedFactor` x the road under the peer on the host's
  own voxels x 1.25 slack x the admin moves; a report that arrives at the spot the host itself just teleported the
  peer to is accepted as the new start (waystone, respawn, `/bring`). A pull-back's own arrival is not a new start,
  and a client that folds over the antimeridian or a pole is measured through the fold.
- On foot, one jump past `NetPackets.RELOCATE_M` (64 m) restarts the ledger instead of being pulled back: a death and
  its respawn are resolved on the client, which moves its body with no host teleport behind it. Travel under that,
  road speed off road included, is corrected; the mounted and carry caps judge every jump as before. An on-foot
  teleport cheat is therefore not caught (main had no on-foot cap at all): a host-known respawn would close it
  (follow-up).
- A laid road is a structure block of its builder (Phase 205): a stranger may not pave against another's structure or
  dig a road up; its owner digs it up like any placed block and gets the road item back.
- A client writes the tile the host's `block_changed` names; it never re-judges it against its own runs.
- Roads are lines on the minimap and the map, projected on the client from the voxel edits it holds; a tile's op log
  is replayed only when it changed. The map window still projects every known segment on each redraw (follow-up: cull
  by the visible world rect first).
