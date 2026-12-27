# Roadmap history — Phase 271

## Phase 271 — The skill wheel: professions around the edge, shared skills in the centre

The skills window is a grid of buttons labelled by tier ("novice"), not by skill. The game has no
classes: the rim shows the professions (Blacksmith, Arcanist, Ranger and the rest), which a player
earns from skill tiers and can hold several of. There is no `Novice` entity; the centre is where the
skills anyone uses sit, with no label.

- **Fabric (separate PR):** each skill and each tier unlock it grants (recipes, abilities and passive
  bonuses already in the fabric; a tier with nothing to show gets a passive bonus in the same PR)
  becomes a node with an **affinity** per profession (derived from the professions' `relations`,
  overridable in the fabric; a skill no profession names has none) and a **depth** from 0 (anyone's)
  to 1 (unique to a profession, advanced). A validator rejects affinities that sum to neither 0 nor
  1, an affinity to an unknown profession, or depth that does not grow along a skill's tiers.
- **Layout as a pure function:** professions sit on an outer circle, evenly spaced. A node's angle is
  the affinity-weighted mean of its professions' angles, and its radius grows with depth, so an
  advanced, blacksmith-only smithing passive sits next to Blacksmith on the rim while a skill shared
  by Blacksmith and Warrior sits between them, nearer the centre. A node with no affinity sits in the
  centre disc. Lines join a node to the node it requires.
- **Drawing:** each node shows the skill's localized name (never the tier), an icon and a state
  (unlocked, available, locked); each profession on the rim shows its name, icon and state (locked,
  active, mastered). Zoom and pan as in Phase 270.

**Acceptance criteria**
- `npm run validate` and `check-drift` pass; the validator's self-check rejects affinities that sum
  to neither 0 nor 1, an unknown profession and a depth that decreases along a skill.
- Suite tests: the layout is identical across runs; a node with all affinity on one profession lies
  on that profession's ray; a deeper node of the same profession lies farther from the centre; nodes
  with no affinity lie inside the centre disc; no node label equals a tier name or an entity id.
- Every new string is in both locales.
