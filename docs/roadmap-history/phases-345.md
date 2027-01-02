# Phase 345 — Blocking players and letters to offline friends

Filed by autopilot on 2026-12-17. Needs Phase 336 (the persisted friends list). Phase 330's right-click menu offers
Trade and Friend request; a player has no way to stop another player's whispers, trade requests or friend requests,
and a whisper (`/msg`) to someone offline is simply lost. This phase adds the player-side half of moderation (344 is
the admin half) and a small, bounded mailbox between friends.

- Fabric: a `social` table entry (`fabric/gameplay/character_roster.js` record keys, or a new `social.js`): the block
  list as a record key of the character's account (bounded, e.g. 200), and a `letters` block: maximum letters held per
  recipient, maximum length, time to live, and that only friends may send one. A validator rule (in an existing or new
  `tools/check_*.js`, with its CI step) rejects a zero bound, a letter length over the chat line limit and a time to
  live of zero.
- Runtime (host): `src/social/block_rules.gd` (pure: is `a` blocked by `b`, either direction counted where the spec
  says so) consulted by `FriendSlice.request`, `TradeSlice.request_trade`, the `/msg` path and the plain-chat relay:
  a blocked sender's request is refused with a neutral key (`social.refused.unavailable`, never revealing the block)
  and their chat lines are not sent to the blocker's peer. Blocking removes an existing friendship. The list persists
  with the account and is synced only to its owner.
- Letters: `/msg` to an offline friend (or a Write letter entry in the friends list) is stored on the host in the
  recipient's mailbox (bounded per recipient and per sender, persisted with a schema bump and a migration that starts
  old saves empty, expired letters dropped on load) and delivered on the recipient's next join as chat lines from a
  key + the sender's name + the locale-formatted send time. A letter from someone the recipient has since blocked is
  dropped. Rate-limited like every intent; the host never trusts a client's sender field.
- UI: Block / Unblock in the Phase 330 player menu and the Phase 336 friends list; a Blocked tab in the friends
  window with Unblock; every string a key in both locales.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; the new validator check rejects its three bad tables in CI.
- Suite (host): after A blocks B, B's friend request, trade request and `/msg` to A are refused with the neutral key,
  B's plain chat is not relayed to A's peer, and an A–B friendship is removed; unblocking restores all of it.
- Suite (host): the block list survives a save and load, is bounded, and is sent only to its owner's peer.
- Suite (host): a `/msg` to an offline friend is stored and delivered once on their join; a non-friend's letter is
  refused; the mailbox bounds and the time to live hold; an old save loads with empty mailboxes.
- Net harness step: client A blocks client B, B's whisper and trade request to A are refused; A unblocks, B whispers
  while A is disconnected, and A receives the letter on reconnect.
- The headless suite is green on both boot paths; every new key exists in `en` and `pt_BR`.

## Built

- `fabric/gameplay/social.js` (`Social`, `tools/check_social.js` in CI): 200 blocks, 20 letters per recipient, 5 per
  sender, 280 characters, 14 days.
- `src/social/block_rules.gd` (pure) and `social_slice.gd` (a child of `FriendSlice`): blocking also ends the
  friendship and pending requests and rejects open trades. A blocked sender gets `social.refused.unavailable` whether
  the other is online or not. Player records are version 3 (`blocked`, `letters`; older saves load empty).
- A muted player's letter is refused like their chat. Player text goes through `src/core/text_sanitize.gd`.
- Block / Unblock in the player menu; a Blocked tab and Write letter in the friends window.
- Net harness step `block_and_letter` (`net_harness_social.gd`).
