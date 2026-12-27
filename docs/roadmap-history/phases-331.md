# Roadmap history — Phase 331

## Phase 331 — A trade is a request: the invited player keeps moving until accepting

Owner's playtest: players cannot move while they are exchanging items. But a player who is only invited to trade is not
stopped: they keep moving until they accept, and no other player can stop their movement against their will.

- A trade request is pending host state between two players. The target sees a toast with Accept and Decline. No window
  opens, and the target's movement is untouched while the request is pending.
- A pending request expires after a host-set time (30 seconds is the starting value) and is declined automatically when
  the target moves out of range.
- On accept, the trade opens as a window for both players (Phase 328). Both players' movement is off until the trade
  closes, through a new `trade_hold` flag on the player slice, checked in `world_input_allowed()` and `keys_live()` next
  to the window focus hold of Phase 317. It is separate from `window_focus_hold`, which the UI sets for every focused
  window: clicking the world must not free a player who is trading. Decline, expiry or cancel closes the trade and
  returns movement.
- Until Phase 330 adds the player menu, the existing Alt + Y window sends the request instead of opening a trade at once,
  so main always has a way to start one.
- No other player's action (push, hold, block) can lock a player's movement. Only the player's own trade state does.
- Refusals (the target is already trading, or is out of range) return reason keys.

**Acceptance criteria**
- [x] Suite: with a request pending, the target's `world_input_allowed()` is true.
- [x] Suite: accepting opens the trade for both and disallows movement for both; cancelling restores movement for both.
- [x] Suite (host): a request to a player already in a trade is refused with a key; an expired request is removed.
- [x] Suite: source audit: `trade_hold` is assigned only from the trade slice (or its wiring); `window_focus_hold` is
  untouched by trade code.
- [x] Net harness step: two clients trade; the invited one moves while the request is pending.
- [x] The look of the toast and the trade window is a visual judgement: filed as a GitHub issue (owner check).
