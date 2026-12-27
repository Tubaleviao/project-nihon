# Roadmap history — Phase 363

## Phase 363 — Tools only: no bare-hands digging, mining or chopping

Owner's request, 2026-12-18: the player digs the ground only with a shovel; no gathering work is done by bare hands.
Rock and ore already needed a pick (Phase 303). Done.

- `Equipment.workTraits`: `dig`, `mine` and `fell` are `bareHands: false`; the WorkTimes validator rejects an action
  whose work bare hands can do (`tools/check_work_times.js`). the host refuses a tool-less start
  before `WorkTime.speed` times it.
- Natural soil is dug only with a shovel in hand (`VoxelEdit.tool_refusal` → `needs_shovel`; a pick does not dig soil
  either), at the start and again at the completion. A tree is felled only with an axe in hand (`needs_axe` in
  `WorkHost.resolve`, and `TreeSlice.chop_tree` refuses too). Each refusal sends its notice (`hold.needs_shovel`,
  `hold.needs_axe`, both locales) before any time is spent, and a refused tree start now answers the client
  (`work_refused` naming the tree) so its bar stops at once.
- Picking up loose branches and stones, foraging, carcass harvest and fishing are unchanged: the first stone tools are
  still made from what lies on the ground. A pick's brush on rock still takes the soil round it (Phase 300).
- A new player's first boot no longer digs a starter block (it was refused with a needs-shovel notice).

**Acceptance criteria**
- `node tools/check_work_times.js`: a gathering work bare hands can do fails.
- Suite: bare hands and a pick are refused on soil with `needs_shovel`, a shovel digs it; bare hands and a sword are
  refused on a tree with `needs_axe`, an axe fells it; `chop_tree` with no axe fails.
