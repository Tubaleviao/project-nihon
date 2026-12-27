# Roadmap history — Phase 391

## Phase 391 — A clan's chests and doors belong to the clan

The placer stays the owner after leaving a clan, and picking the chest up spills its stock, so a former member can empty a clan chest; clan doors work the same way. Review of 2026-12-22, issues #955.

**Done (2026-12-22).** A chest or door placed for a clan answers to the clan alone: `ChestSlice.pickup_refusal` decides a pick-up instead of the station's placer, needs the role permission `ChestsAndDoors.clanPickup` names (`dismantleClanStructures`), and refuses anyone who left. A former member's open chest closes, shows nothing and gives nothing, and what they placed for the clan no longer counts against their own station cap. An abandoned clan's chest keeps no one out, as its structures do.

- A clan-placed chest or door is owned by the clan; leaving drops the placer's rights; picking up a clan chest needs a clan role.

**Acceptance criteria**
- Suite: after leaving, the former member can neither open, pick up nor pass the clan's chest and door.
