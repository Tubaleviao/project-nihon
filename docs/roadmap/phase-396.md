# Phase 396 — Lockpicking XP from a chest you own (owner's call)

Lockpicking XP has no per-lock cap, so an alt's chest is an endless farm. **Whether to cap it is a design call for the owner**; the phase waits for that decision (record it in the issue). Review of 2026-12-22, issues #970.

- If capped: a per-lock XP cap in the fabric, like the per-creature combat cap, and no XP for a lock placed by the same key.

**Acceptance criteria**
- `npm run validate`; suite: XP stops at the cap for one lock.
