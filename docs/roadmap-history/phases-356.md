# Roadmap history — Phase 356

## Phase 356 — The tool in the hand, and the hand that strikes

Owner's playtest, 2026-12-17: with an axe selected in the hotbar, the character's hand is empty, and chopping a tree
shows no axe hitting it. Phase 280 (done: `src/character/held_item.gd`, `src/tests/suites/held_item_tests.gd`)
attaches the selected item's mesh to `socket_weapon_r`, and its suite passes, so this is a regression or a gap the
suite does not cover (the axe's model key, the socket on the current body rig, a grip or scale that hides the mesh,
or the path from the hotbar to the held item in a real session).

- Find why a selected axe is not drawn in a real session and fix it; add the missing case to the held-item suite
  or a playtest-bot step so it cannot come back. Phase 280's host checks and sync stay as they are.
- Working a resource (chop, mine, dig) plays a swing of the held tool that lands on the target: the swing is timed
  to the work strikes (the same strike events that step the crack stage and shake the tree in
  `src/world/work_marks.gd` / `work_marks_view.gd`), the character faces the target, and the strike frame lines up
  with the shake and the hit sound. Other players see the same swing.
- With bare hands, the existing bare-hand work clip is kept.

**Acceptance criteria**
- A test that failed before the fix: with a stone axe selected in the hotbar of a spawned player on the current
  rig, a visible axe mesh is under `socket_weapon_r` (the real model, not the box fallback).
- Suite: during a chop, each work strike starts one swing whose impact time matches the strike within one frame;
  stopping the chop stops the swing.
- Net harness step: client B sees client A's held axe and A's swing while A chops.
- The look is a visual check, filed as an issue.

**Done (2026-12-17).** Cause: `apply_appearance` (the creation screen's confirm, any look change) rebuilds the body and frees
the old root, which took the held mesh with it; nothing drew it again, so the hotbar item vanished until the next
selection. `CharacterAppearance.apply_appearance` now calls `refresh_held_item`. The swing already existed (Phase 281:
the `chop`/`mine`/`dig` clip loops on every body, one `work_strike` per cycle at the clip's impact marker, which steps
the crack and shakes the tree and plays the hit sound, the body faces the target, and peers see it through
`work_anim`); the held tool rides the hand bone, bare hands keep their clip. Checks: `held item (356)` (the real
model under `socket_weapon_r`, and again after a rebuild; failed before the fix), `work anim (356)` (one strike per
cycle within a frame of the impact time, stopping ends the swing, the axe stays drawn), the `work_anim_synced`
harness step (the client sees the host's axe while it chops). Visual check: #906.
