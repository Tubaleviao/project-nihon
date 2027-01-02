# Phase 343 — Bows that shoot: arrows, a host-simulated flight and Archery XP

Filed by autopilot on 2026-12-16. A bow is an equipment category (`equipment.js`: two-handed, `Piercing`), but "a bow
has no melee chain of its own yet; struck with, it swings one-handed (ranged fire is its own system)". Archery's tier is
in the combat rules (`combat.js`: accuracy, critical chance, wind) and nothing grants it. Two PRs: the fabric first,
then the runtime.

- Fabric: an `Arrow` item (recipe at the carpentry bench from a branch and a loose stone, stackable) and a `ranged`
  table: per bow tier the draw time, the arrow speed, the maximum range, the damage multiplier, the gravity drop, the
  wind factor `combat.js` already describes and the Archery XP row (per hit, kill bonus, per-target cap like 340).
  A validator rule and `tools/check_ranged.js` (in CI) reject a bow tier with a zero speed, a range past the host's
  interest radius and a missing XP row.
- Runtime: `src/battle/projectile_rules.gd` (pure: an arrow's position at time t from origin, aim, speed and gravity,
  and the first creature capsule or terrain cell the segment between two ticks crosses) and a host `fire_intent`
  (aim direction only; the host takes the origin from the shooter's authoritative position, checks the bow is held
  with wear left, an arrow is in the pack, the draw time has passed and the rate limit, then consumes the arrow and
  steps the projectile on its tick). A hit goes through the existing damage and impact path; a miss drops nothing
  (arrows are spent). Archery XP through `WorkSkills.grant`; Archery leaves `SKILLS_WITHOUT_SOURCE`. Clients draw the
  arrow from a synced `projectile_spawned` (origin, velocity, server time), interpolated, never deciding a hit.
- The bow's held clip draws and releases; a placeholder arrow mesh in `assets/` (the placeholder rule); fire and hit
  sound events; the hold-to-draw bind in `controls_rows()`.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; `node tools/check_ranged.js` rejects its three bad tables in CI.
- Suite: `projectile_rules` gives the analytic position at t; a segment through a creature capsule hits it; one through
  a terrain cell first stops at the ground; past the maximum range it ends.
- Suite (host): a fire intent with no bow, no arrow, before the draw time or over the rate limit is refused with a
  reason key and consumes nothing; an accepted one consumes one arrow; a client-sent origin is ignored (the host's
  position is used); a hit deals the fabric damage and grants Archery once per hit up to the per-target cap.
- Suite: the arrow placeholder exists at its key (asset audit); the Phase 340 audit passes with Archery removed.
- Net harness step: a client shoots a creature with a bow, the host resolves the hit and the client's synced Archery XP
  and the creature's health change.
- The headless suite is green on both boot paths; every new key exists in `en` and `pt_BR`.

## Built

- `fabric/gameplay/ranged.js` (`Ranged`, `tools/check_ranged.js` in CI), the `Arrow` item and `RecipeArrow` (2 branches
  and a loose stone give 4). There is one bow (`AethermiteBow`), so one bow row. The game has no wind, so
  `windByWeather` gives each weather state a wind speed.
- `src/battle/projectile_rules.gd`, `ranged_slice.gd` (host: draw time, rate, live caps of 4 per shooter and 64 in
  all), `ranged_wiring.gd`, `arrow_views.gd`, `bow_input.gd`. The intent carries only `draw` / `fire` and a
  direction. Arrows hit wild creatures only (players cannot attack players today). The spawn announcement carries no
  server time: a client flies the arrow from when it arrives.
- Clips `bow_draw` / `bow_release` on the placeholder rigs, sounds `combat.bow_fire` / `combat.arrow_hit`, a bow row
  in the controls. With a bow in hand a plain left click draws; F still strikes, Shift still mines.
- Net harness step `bow_shot_synced` (`net_harness_ranged.gd`).
