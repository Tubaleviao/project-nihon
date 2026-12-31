# Roadmap history — Phase 396

## Phase 396 — Lockpicking XP from a chest you own (owner's call)

Lockpicking XP has no per-lock cap, so an alt's chest is an endless farm. **Whether to cap it is a design call for the owner**; the phase waits for that decision (record it in the issue). Review of 2026-12-22, issues #970.

**Owner's decision (2026-12-31): cap it.** A per-lock XP cap in the fabric, like the per-creature combat cap, no XP for a lock placed by the same key, and no daily refill.

**Done (2026-12-31).** `ChestsAndDoors.locks.xpCap` (45, three picks) is the Lockpicking XP one lock grants in all, whoever
picks it; the last pick pays only what is left, and a lock that has paid out still opens. The validator refuses a missing,
endless or too small cap. The host keeps both facts on its own lock record (`ChestSlice`): `by`, the placer's player key (the
account for one with no key), so no other character of that key earns from it, a clan's chest included; and `xp`, what it has
paid. Both are saved with the chest. When a lock is taken down or broken, what it had paid waits for its placer and counts
against the next locks they place, so dismantling and placing again earns nothing; at most 4,096 placers are remembered, and
the one with the least to remember goes first. A private chest from an older save is judged by its owner; an older clan chest
has no known placer, so only the cap applies.

What remains possible: a player with a second key can earn the cap from each lock that key has standing at the same time
(each costs a chest or door, and a player's free stations are capped), and a third key placing the chest starts a fresh
tally. New keys are free, so this makes the farm slow work with many accounts, not impossible; stopping it would need a
price on new accounts, which no other skill has either.

- If capped: a per-lock XP cap in the fabric, like the per-creature combat cap, and no XP for a lock placed by the same key.

**Acceptance criteria**
- `npm run validate`; suite: XP stops at the cap for one lock.
