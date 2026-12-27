# Roadmap history — Phase 379

## Phase 379 — A smaller head

Owner's request, 2026-12-21: the character's head is too big; the look the owner wants is a small chibi-like figure
with a modest head (the owner's reference: Ragnarok Online's character proportions), not a large one. The head is
`headSizeFactor` (0.21, `fabric/gameplay/characters/skeletons.js`) times `headScale` (2.6 in `CHIBI_PROPORTIONS`,
`fabric/gameplay/characters/appearances.js`).

**Done (2026-12-22).** `headScale` is 1.7 and `CHIBI_RANGE` 0.22 to 0.28, so the head is 0.25 of the figure.
`AvatarBuilder` scales the head mesh to the presets' mean ratio (`CreationRules.body_head_ratio`, `head_fit`; one head
size for both genders, since the rig bodies do not apply a preset's `height`), and the hair with it, so placeholder and production heads both follow the fabric without being remodelled, and characters saved with the
old proportions get the new head too. The camera orbits a fixed point 2.0 m above the feet, over the head before and
after, so it did not change.

- `headScale` goes down in the fabric so the head is about a quarter of the body height (from about 0.34 today by
  `headRatio` in `creation.js`; 0.25 is `headScale` about 1.7), with hair, hats and the creation doll following it
  (they read the same value). No code constant.
- `CHIBI_RANGE` (`appearances.js`, 0.28..0.4 today, which the creation validator enforces) is lowered in the same
  change, to about 0.22..0.28, or `npm run validate` fails.
- Eye, beard and hair sockets stay on the head (`skeleton_rig.gd` socket scale); the camera's head-height target is
  re-checked.

**Acceptance criteria**
- `npm run validate`, `check-drift`.
- Suite: the rig's head height over the body height is in the fabric's new range for both genders; hair and helmet
  sockets sit inside the head's bounds; the creation doll uses the same ratio.
- The look is a visual check, filed as an issue (#936).
