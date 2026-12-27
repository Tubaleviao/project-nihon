# Roadmap history — Phase 367

## Phase 367 — An empty hotbar box is an empty hand

Owner's request, 2026-12-18: selecting an empty hotbar box leaves the item in the character's hand. Since Phase 315,
equipping the main hand is holding it, and an empty box fell back to the worn main hand (Phase 309), so the hand
never emptied.

- A chosen empty box is an empty hand: no mesh in the hand, the worn main hand hidden too, and work and combat read
  bare hands (host `HeldItemWiring.hand_of`, client `_own_hand`, `CharacterSlice.hand_of` for the swing and combo
  clips, `GearTiers.wielded`). The host records and syncs the empty hand to the holder and to viewers.
- A body never given a hand (built before any selection) still shows and uses its worn main hand.

**Acceptance criteria**
- Suite: an empty box after a held axe on a rig body draws nothing and reads bare; a redraw keeps it empty; a body
  with no choice shows the worn axe; the host's `hand_of` is "" after an empty box with a main hand worn, and the
  swing is bare-handed.

**Done (2026-12-18).**
