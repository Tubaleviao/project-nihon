# Roadmap history — Phase 377

## Phase 377 — A dead creature lies on its side

Owner's playtest, 2026-12-21: creatures die with the head on the ground and the rear in the air. The death clips
(`tools/gen_placeholder_glb.py`, `_death`) turn Root 85° about X for `death_forward` / `death_back`, which on a
four-legged body pitches it nose-down; `DeathPush.variant` picks them from the hit direction.

**Done (2026-12-23):** `DeathPush.variant` takes the fabric's `skeleton` kind, and a quadruped or serpent only rolls onto
its left or right side, away from the blow (its right with no direction). Their placeholders ship `death_side_left` and
`death_side_right`, lifted by the body's own shape so it rests on the ground, and no longer ship the pitching clips.
The old grounded test judged only the first clip of each rig (a pose cached outside the tree); repaired, it also found
the bird's forward fall and the player's sideways fall sinking, both fixed. A carcass with no dying model to adopt lies
on its right side. The `assets-prod/` models follow in https://github.com/Tubaleviao/project-nihon-assets/issues/142; until then the game plays
their one `death_side` clip. Tests: `death_tests.gd`. The look is issue #935.

- Four-legged and long bodies (wolf, boar, deer, serpent: the skeleton kind in the fabric) die only by rolling onto a
  side, left or right from the hit direction; the body ends flat on the ground (no part below or floating above it),
  legs out. Biped bodies keep their variants.
- Today there is one `death_side` clip (`_death(2, 1)`, a roll one way). Two clips replace it for these bodies,
  `death_side_left` and `death_side_right` (`DEATH_VARIANTS` in `gen_placeholder_glb.py`, both grounded like the
  others). `DeathPush.variant(hit_dir, facing_yaw, skeleton_kind)` (`src/battle/death_push.gd`) takes the kind from
  the fabric: for a quadruped kind a hit from the right rolls it left and the other way round, and a kill with no hit
  direction (a fall, damage over time) returns `death_side_right`, never the plain `death`. Callers pass the kind.
- Placeholder rule: every creature model of these kinds in `assets/` gets both clips, and the matching
  `assets-prod/` models get them at the same keys in the same change (or the phase lists the `assets-prod/` commit).
- The carcass that stays shows the same lying pose (the last frame of the clip played).

**Acceptance criteria**
- Suite: for each quadruped skeleton kind, `DeathPush.variant` returns only `death_side_left` / `death_side_right`
  for every hit direction, the zero vector included; at each side clip's last frame the root's pitch is under 10° and
  its roll is 80–95°; the lowest and highest bone over the body length show it lies flat; every quadruped placeholder
  model has both clips.
- `gen_placeholder_glb.py --check`. The look is a visual check, filed as an issue (#935).
