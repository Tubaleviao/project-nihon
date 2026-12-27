# Roadmap history — Phase 373

## Phase 373 — A small sign when experience is earned

Owner's request, 2026-12-21: whenever the player earns experience, a small, discreet indicator should show it.
The host grants XP in `PlayerRegistry.grant_skill_xp`; the client gets the `skill_xp` dict in the own view
(`peer_wiring.gd`) and today only a tier-up is announced (`own_skill_tier_gained` → `_announce_tier`).

- The client diffs the synced XP per skill and emits `GameBus.own_skill_xp_gained(skill, delta)`, on the listen host
  as on a remote client (one code path).
- A small indicator near the hotbar shows the skill's icon (Phase 313) and "+N", fades out in about 1.5 s, and stacks
  gains of the same skill inside that time into one. No sound, no chat line, nothing in the centre of the screen. The
  tier-up toast is unchanged.
- A Game options setting hides it (on by default).

**Acceptance criteria**
- Suite: a grant of 5 XP emits one `own_skill_xp_gained(skill, 5)` on the client; two grants inside the window show
  one indicator with the sum; a sync without a change emits none; the indicator's text is a key with params; the
  setting off shows nothing.
