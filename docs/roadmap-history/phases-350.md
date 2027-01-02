# Roadmap history — Phase 350

## Phase 350 — Light in the dark: torches, campfires and lanterns

Filed by autopilot on 2026-12-17. The sun follows the world clock and night lowers the sky and ambient light
(`WeatherWiring.apply_sun`, Phase 54/164), but the only lights in the game are the sun and the character sheet's
preview light: nothing a player makes gives light, so night is a wait. Phase 348 makes night more dangerous; this
phase gives the player something to do about it.

- Fabric: a `light` table (light radius in metres, colour, energy, flicker amount, burn time in in-game hours or
  none) on three items: a `Torch` (held in the hand slot of Phase 315 or placed on a wall or the ground; burns out),
  a `Campfire` station (placed like any station in `stations.js`; burns while fuelled with branches or logs, and
  counts as a cooking station for Phase 341's cooking where that phase's table names it) and a `Lantern` (a later
  tier, placed or hung, does not burn out). Recipes at the right tiers, work times and sound events (`fire.crackle`
  loop, `torch.light`). A validator rule and `tools/check_light.js` (with its CI step) reject a light with no radius,
  a radius over a cap and a burning light with no fuel item.
- Runtime (client): `src/world/light_pool.gd` keeps at most N `OmniLight3D` nodes (N from a `nihon/graphics/lights`
  setting) for the light sources nearest the camera; farther sources draw only their emissive mesh. Lights fade in
  with the night (from the same daylight level the sun uses) so a torch at noon costs nothing. The held torch lights
  the holder for every peer that sees the holder (its state is in the existing held-item sync).
- Runtime (host): placing, fuelling and the burn-out are host-validated and host-timed from the world clock (no
  per-frame work: burn-out is computed from the light time); placed lights save with their structure or chunk like
  other placed stations. Creatures whose Phase 348 activity is nocturnal avoid the radius of a lit fire (a flee
  weight in `creature_ai.gd`) when 348 has landed; until then this bullet is skipped and recorded in the phase.
- The dedicated server and headless boots build no light nodes; placeholders for every new model and sound key.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; `node tools/check_light.js` passes in CI.
- Suite (host): placing a torch or campfire in reach succeeds; out of reach, on another owner's structure or over the
  rate limit it is refused with a reason key; a campfire burns for the fabric time per fuel item (clock injected) and
  goes out, and adding fuel extends it; a save and load keeps a lit campfire's remaining time.
- Suite (client): with more sources than the light budget, the pool lights the N nearest the camera and moves a light
  when the camera moves; at full daylight the light energy is zero; a server boot builds no `OmniLight3D`.
- Suite: every new model and sound key has a placeholder (asset audit).
- Net harness step: a client places a campfire and fuels it; the second client sees it lit, and sees it out after the
  host clock is advanced past its burn time.
- The headless suite is green on both boot paths; every new key exists in `en` and `pt_BR`.

**Done**
- Torch, Campfire and Lantern items, recipes, blueprints, placeholder models, icons and sounds; `fabric/gameplay/lights.js`
  (radius, fuel, what cooks, what repels) with `tools/check_light.js` in CI.
- `src/world/light_wiring.gd`: a placed torch burns six hours, a campfire is fed with E (owner or clan, in reach, rate
  limited, capped), a lantern never goes out, and the torch in the hand burns down. A light's `until` lives in its
  station record, so it saves and reaches clients; nothing ticks per frame.
- `light_pool.gd` lights the nearest sources up to `nihon/graphics/lights` (8), dims them by daylight and is never built
  on a server or headless boot. A lit campfire cooks as a hearth, and night hunters stay off it.
- Net harness step `campfire_synced`. The harness has two processes, so "the second client" is the client watching a
  fire the host lit, which it had no hand in.
