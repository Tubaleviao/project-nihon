# Roadmap history — Phase 385

## Phase 385 — The host checks where players go and what they reach

Clients can teleport (any on-foot jump over 32 m is a "relocation" every 10 s, the first report after connecting is never capped, height is never checked), against the fabric's own `NoTeleportation` principle; and an unclamped edit normal lets a block be placed 1 km away. Review of 2026-12-22, issues #948, #949.

**Done (2026-12-22).** `src/networking/motion_guard.gd` judges every movement report on the host. A jump past the earned travel budget stands only within 8 m of a place the host knows for that peer (its bed, or its recorded spawn), once per death the host resolved and once per 10 s; waystones, `/tp`, `/bring` and knock-backs are the host's own teleports and are recognised as such. The first report is judged as travel from the position the join snapshot sent. A connection with no player bound reports nothing. A body may climb only to the host's ground or water at its position plus 8 m (`/fly` is exempt); a fall keeps its height, and the ground is looked up only when a report passes the last ceiling. A refused report is held and the player teleported back. An edit's normal must be a unit vector, and the reach check runs on the clicked point and on the shifted tile. Tests: `motion_guard_tests.gd` and the harness step `forged_motion_refused`. Gravity is checked by its effect: a body above that limit that has not come down 3 m in 3 s is put on the ground.

- A relocation is accepted only to a host-known destination (bed, spawn, waystone, road travel); the first report is checked against the saved position; height is checked against the ground.
- The host normalises the edit normal and runs the reach check on the final, shifted tile.

**Acceptance criteria**
- Suite / harness: a forged 500 m jump, a forged first report and a forged altitude are refused and the player is snapped back; an edit with a 4000-length normal is refused.
