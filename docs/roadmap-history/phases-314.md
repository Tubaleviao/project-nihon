# Roadmap history — Phase 314

## Phase 314 — The selected hotbar item is the hand on both sides

Owner's playtest, 2026-12-06: in the tutorial's chop step, with a stone axe placed in the hotbar and selected, the
work bar still says the tree is cut with bare hands. With a pick selected, mining rock says "Precisa de uma picareta
na mão para minerar rocha" (`hold.needs_pick`). Phase 309 made the selected hotbar item the held item, but the hand
is read from two sources:

- The work bar's label (`src/player/work_hold.gd` ~383, fallback `work.tool.hands`) and the pick check
  (`src/terrain/voxel_edit.gd` `needs_pick` → `_held_pick`, and `src/core/work_host.gd` ~74) go through
  `inventory.held_for_work`, whose `hand_resolver` is `HeldItemWiring._hand_of_owner`
  (`src/character/held_item_wiring.gd` ~70). On the host it reads `_held[pid]`; on a client it reads the avatar
  (`GearTiers.wielded`), which changes only when the host echoes a `held` packet. If that echo does not reach the
  selecting peer itself, the client keeps bare hands.
- The host refuses a `held_item_intent` for an item not yet in the pack and clears the hand, and nothing holds it again
  when the item arrives later (`_recheck` only clears). Placing the axe in the box and then crafting or picking it up,
  or a rate-limited intent, leaves the box selected and the hand empty.

What changes:

- One source for the hand: the host's held state. The host syncs the holder's own held item to its own peer (not only
  to the AOI of others), and the client's `hand_resolver` reads that synced value, never the avatar's mesh.
- A selected box whose item enters the pack later is held at that moment (on the host, from the pack change); a
  deferred intent is applied on the next tick and synced.
- The work bar names the held tool the host will use for that action; the tutorial's chop and mine checks read the
  same resolver.

**Done (PR #823).** The host syncs each holder's own hand to its peer (`held_own`); a client's `hand_resolver` reads it
(`HeldItemWiring._own_hand`); a selected item entering the pack later is held at that moment, and a rate-limited
intent is applied on the next tick. Tests: `held_item_tests.gd`, `networking_tests.gd`, harness step `pick_mines_rock`.

**Acceptance criteria**
- Suite: select a box holding a stone axe on a client: after the host's sync, `held_for_work("fell")` on the client
  and on the host both return the axe, and the work bar label is the axe's name, not `work.tool.hands`.
- Suite: select an empty box, then add a stone pick to it: the host holds the pick without a new intent, and
  `needs_pick` is false on both sides.
- Suite: a rate-limited selection is applied on the next host tick.
- Harness: a client selects a pick box and mines rock; the host accepts the hold, and no `hold.needs_pick` reaches the
  client. Playtest `tutorial` and `mine` steps stay green.
