# Roadmap history — Phase 334

## Phase 334 — Follow-up burn-down under the debt cap, again (done)

Filed by autopilot on 2026-12-16: 11 `autopilot-followup` issues were open (cap 10) and the remaining open phases are
claimed (332), parked (236) or the owner's (251). Every item of three issues is resolved (fixed, or kept with a reason
recorded on the issue):

- **#887 (player menu, PR #886):** trade and friend requests share `src/social/request_rules.gd` (`REQUEST_TTL`,
  `REQUEST_RANGE`, the `@peer:` token, `in_range`); a bound position source that knows no position for a party refuses
  the request (and declines a waiting trade request) instead of skipping the range check; the host's own body is keyed
  by its registry id in `FriendSlice` (`canon`, so "player" and the id are one party); a disconnect drops the party's
  pending friend requests (`FriendSlice.drop_for`, from `peer_wiring`).
- **#888 (PR #883):** pending requests are dropped on disconnect (above). Friendships are kept: they are the character's
  record, not the session's, and the friends-list phase will persist them; clearing them on disconnect would forget a
  friendship every time someone logs out.
- **#844 (PR #843):** `LooseItemSlice._evict_oldest_gen` evicts any stored tile when its order queue is empty, so the table
  never passes `MAX_GENS`; `PlanetBake.save` writes the checksum through a temp file and renames the data first (a
  failed rename leaves the old matching pair), and `ensure` sweeps a crashed writer's temps older than 10 minutes; a held
  snapshot remembers the bake hash it fetches and ignores another hash's fetch callback; `GameSettings.SPEC` is const
  again; the raft harness step reports the worst per-frame excess and frame count when `notele` fails. Kept with a
  reason: E picks the item nearest the screen centre (the Phase 311 rule; preferring the item underfoot is an owner
  design call); `_send_hit_figure` no longer exists; the `chunk: an edit dispatches its rebuild` flake was the unpinned
  seed fixed by #885.

**Acceptance criteria**
- The full suite passes; each fixed item has a registered test named with its issue number.
- At most 10 `autopilot-followup` issues are open when the PR merges.
