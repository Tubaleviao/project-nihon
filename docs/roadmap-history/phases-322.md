# Roadmap history — Phase 322

## Phase 322 — Fishing: a rod, open water and a catch (done)

Deferred since 2026-11-14 ("Fishing and Farming join with their systems"): the gathering category of Phase 274 has no
Fishing skill because nothing in the world can be fished. Rivers and lakes exist (Phases 217, 232, 245), and Phase
295's equipment categories give a natural home for a rod. Two PRs, like Phase 318: the fabric first, then the runtime.

- Fabric: a `rod` equipment category (one hand, the hand slot of Phase 315) and a `fish` work in `WORK_TRAITS` (rod
  only, no bare hands); a wooden rod recipe from branches and fibre at the early tier; fish items (a few species by
  water kind: river, lake, sea; edible, cookable through the existing food rules); a `Fishing` gathering skill with
  its XP curve and tier bonus (`yield`) in `work.js`; fishing work times and a sound event. A validator rule and a
  `tools/check_fishing.js` (with its CI step) prove it rejects a fish with no water kind and a fishing way without a rod.
- Runtime: with a rod in the hand, E on water within reach casts (host-validated: the target is water per
  `Hydrology`, within reach, the rod is held); after a host-chosen wait a catch is rolled from the water kind's table
  and the Fishing tier, added to the pack and granted Fishing XP through `WorkSkills.grant`. Rate-limited like every
  work intent. The hand item and its clips follow Phase 314's single hand state.
- The equipment hand-slot leftovers of PR #828 (#830), since the rod is a new hand-slot category: the
  `EquipmentRules.slots()` and `_category_slots` caches keyed on table readiness and the explicit item table; a
  distinct toast key for an apply failure; the wrong-slot toast names the localized slot; the slot drag uses
  `slot_accepts_drop`; equipping the main hand with no hotbar box does not let the hotbar override the hand.
- The tutorial gains no step; names and toasts are in both locales (`I18n.content` / `I18n.t`).

**Closes:** #830

*Shipped as one PR (fabric and runtime together). #830's hand-slot leftovers had already landed in #843, with their tests in `equipment_trait_tests.gd`; this phase relies on them and adds none.*

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; `node tools/check_fishing.js` passes in CI.
- Suite (host): a cast with a rod at water in reach yields a fish of that water kind and Fishing XP; a cast without a
  rod, at dry ground, out of reach or over the rate limit yields nothing and the asking peer gets a reason key.
- Suite: Fishing's yield bonus raises the expected catch at a higher tier (seeded rolls); `WorkSkills.UNWIRED` stays
  empty (the grant-site audit covers `fish`).
- Suite: one test per #830 item (cache rebuilt after the table loads; the two toast keys; the drop cursor on a refused
  item; the hand kept after equipping with no hotbar box).
- Net harness step: the client casts at water and receives the catch in its pack.
- The headless suite is green on both boot paths.
