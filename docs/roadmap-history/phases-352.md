# Roadmap history — Phase 352

## Phase 352 — Husbandry: tamed animals that stay, breed and give

Filed by autopilot on 2026-12-17. Taming (`src/creature/taming_slice.gd`) turns a creature into a companion, a
mount (Phase 216) or a shed source (the GlimmerFox's fur on feeding), but a tame animal cannot be told to stay, never
has young, and only one creature gives anything without dying. With farming (Phase 338) a settlement grows plants;
this phase lets it keep animals.

- Fabric: a `husbandry` block on tameable creatures (the food it eats, the produce it gives and its interval in
  in-game hours, e.g. wool, eggs or milk, the breeding cooldown and the young's growth time) on at least three
  temperate creatures, plus their produce items and a `Husbandry` skill or a rule granting an existing gathering
  skill (whichever the Phase 340 audit table expects, so `SKILLS_WITHOUT_SOURCE` does not grow). A validator rule and
  `tools/check_husbandry.js` (with its CI step) reject a husbandry block on an untameable creature, a produce item
  that does not exist and an interval of zero.
- Runtime (host): the owner can set a tame animal to **stay** (it holds within a small radius of where it was told,
  the existing wander bounded) or **follow**; the choice saves with the creature. Feeding two tame adults of the same
  kind within reach of each other, both off cooldown, makes a young one owned by the feeder that grows to an adult
  over the fabric time (computed from the world clock, no per-frame work). A fed animal whose produce is due gives it
  on E (host-timed from the clock, owner or clan only). A per-owner and per-settlement cap on tame animals bounds
  memory and the creature budget; over the cap breeding is refused with a reason key.
- Runtime (client): the creature's existing interaction menu gains Stay/Follow, Feed and Collect, enabled from the
  host-synced state; young draw at a smaller scale of the adult's mesh (no new art needed).
- The GlimmerFox's shed rule is expressed in the new block so there is one path for produce, not two.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; `node tools/check_husbandry.js` passes in CI.
- Suite (host): stay keeps a tame animal within its radius over many AI ticks and survives a save and load; follow
  restores the old behaviour; a non-owner's command is refused.
- Suite (host): feeding two adults off cooldown makes one young owned by the feeder; a cooldown, a missing food item,
  an animal out of reach and the cap each refuse with a reason key; the young becomes an adult at the fabric time
  (clock injected).
- Suite (host): produce is given once per interval to the owner, refused early and to a non-owner; the GlimmerFox's
  shed fur still works through the new path; the Phase 340 audit passes with no new skill without a source.
- Net harness step: a client feeds two of its tame animals, the host clock is advanced, and the client sees the young
  grown and collects produce into its pack.
- The headless suite is green on both boot paths; every new key exists in `en` and `pt_BR`.

**Done**
- `husbandry` blocks on ForestBoar, SteppeBison and RidgeHawk (now tameable by offering their food) and on the
  GlimmerFox, whose shed is now that block's produce; Truffle, BisonWool and HawkEgg; shared rules and caps in
  `fabric/gameplay/husbandry.js`; `tools/check_husbandry.js` in CI. Collecting grants Farming XP.
- `src/creature/husbandry_wiring.gd` (host): stay or follow, feed, breed and collect, all timed by the world clock, saved
  with the world. Caps are 12 per player, 32 per clan (the "settlement" cap) and 128 per world. A kept animal no longer
  leaves with its chunk.
- Each client is told which animals are young, its own or its clan's, never an owner's id. There was no creature
  interaction menu to extend, so right-clicking your animal opens one (Stay or Follow, Feed, Collect); E collects.
- Net harness step `husbandry_young_collect`.
