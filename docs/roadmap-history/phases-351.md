# Phase 351 — Signs: placed boards that carry a short text

Filed by autopilot on 2026-12-17. Players can write books at a Writing Station (Phase 332) and read them, but nothing
they write can be left in the world for others: a settlement cannot name itself at its gate, a road cannot say where
it goes, and a shop cannot say what it sells. A sign is the smallest piece of that.

- Fabric: a `Sign` item (wood, early tier, placed on the ground or a wall like a door or a chest) with a text limit
  (lines and characters per line) in a `signs` table next to `writing.js`; a validator rule and `tools/check_signs.js`
  (with its CI step) reject a limit of zero or one above the book's.
- Runtime (host): E on a sign the player owns (or their clan owns, by the structure ownership of Phase 205/213)
  opens an edit box; the host checks the owner, reach, the text limit, strips control and bidi-override characters,
  rate-limits edits per player, and stores the text with the placed block. Editing or dismantling someone else's
  sign is refused with a reason key. When Phase 344 (moderation) has landed, an admin can clear a sign's text and
  the clear goes to its audit log, and a muted player cannot edit a sign; until then this bullet is recorded as
  skipped in the phase.
- Runtime (client): the text draws on the board as a `Label3D` visible within a fixed distance, sent only to peers
  whose interest area holds the sign (the existing chunk-scoped sync, never a world-wide broadcast). E on a sign
  the player does not own reads it in a small window. Player text is shown as written, never passed through
  `I18n.t()`.
- Placeholders for the sign model; every label, button and refusal is a UI key in both locales.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; `node tools/check_signs.js` passes in CI.
- Suite (host): the owner sets a sign's text; a non-owner, an out-of-reach edit, a text over the limit and an edit
  over the rate limit are refused with reason keys; control and bidi-override characters are removed; the text
  survives a save and load and is removed with the sign when it is dismantled.
- Suite (host): a sign's text is sent to a peer whose interest area holds its chunk and not to one far away.
- Suite: the sign placeholder exists at its key (asset audit).
- Net harness step: a client places a sign and writes on it; the second client receives the text; the second client's
  edit of the first client's sign is refused.
- The headless suite is green on both boot paths; every new key exists in `en` and `pt_BR`.

## Built

- `fabric/gameplay/signs.js` (`Signs`, `tools/check_signs.js` in CI): 4 lines of 24 characters, 6 edits a minute,
  3 m reach, text drawn within 24 m. The `Sign` item (2 thornwood planks at a carpentry bench) is placed through the
  station path; its blueprint is `BlueprintRecipeSign`. Signs stand on the ground; wall mounting is not built.
- `src/world/sign_slice.gd` / `sign_wiring.gd`: owner or clan (structure ownership), reach, length, rate and the muted
  rule are the host's; texts are saved with the world. `/clearsign` empties the nearest written sign and writes the
  moderation audit log (Phase 344 had landed, so nothing is skipped).
- Net harness steps `sign_written` and `sign_read_by_another`, either side of `spawn_near_friend`.
