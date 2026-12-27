# Roadmap history — Phase 381

## Phase 381 — Tools and weapons held the way they are held

Owner's request, 2026-12-21: the way tools and weapons sit in the hand looks clumsy and unreal; an earlier fix did
not help much. Today `HeldItem.in_hand` (`src/character/held_item.gd`) applies one `HAND_TILT` (40°) and `PALM`
offset to every item, the only per-item data being a model's optional `grip_pos` / `grip_rot`, and the placeholder
models (`tools/gen_item_assets.py`) put the origin at the grip with +Z forward.

**Done (2026-12-22).** `GRIPS` in `fabric/gameplay/items/shape.js` gives every hand archetype its grip point, tilt, facing
and distance off the body; it reaches the game in the item's `shape.grip` and `HeldItem.in_hand` reads it. The
validator refuses an item that works, deals damage or has a hand category without one. Picks, axes, swords, knives,
shovels and hammers were remodelled. A thing that is no hand tool keeps the old hold.

- A grip per archetype in the fabric (`fabric/gameplay/items/`: grip point along the handle, the angle of the head
  or blade to the forearm, which hand edge the head faces), read by `grip_of` in place of the global tilt, so an axe
  is held near the handle's end with the blade forward, a sword along the forearm's line with the edge forward, a pick
  and a shovel by the shaft, a knife blade-down, a shield on the forearm.
- The placeholder models get their grip node at the real hand point (`gen_item_assets.py`), and the idle, walk and
  swing poses keep the item's head out of the body (no clipping into the leg or torso).
- Better item models: the placeholders of the held archetypes are remodelled with real proportions (handle length,
  head size), and production models in `assets-prod/` follow the same grip convention (documented in
  `assets/README.md`).

**Acceptance criteria**
- `npm run validate`, `check-drift`; a validator rejects an archetype that can be held with no grip.
- Suite (`held_item_tests.gd`): each archetype's in-hand transform matches its fabric grip; at the idle and swing
  frames, the item's head is outside the body's capsule for every archetype.
- The look is a visual check, filed as an issue (#938).
