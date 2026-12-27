# Roadmap history — Phase 330

## Phase 330 — Right-click another player: a menu with Trade and Friend request

Owner's playtest: the Trade (Alt + Y) window sits in the windows pane. Trading should start from the other player:
right-click them, and choose "Trade". The menu is new and has two options for now: Trade and Friend request.

- A player menu opens on right-click on another player's body (not on creatures or the ground). It has exactly two
  entries, in this order: Trade, then Friend request. It closes on any other click and when a window opens.
- Trade sends the trade request of Phase 331 (already landed) to the target, replacing the Alt + Y window as the way to
  start a trade. Friend request sends a request to the target, who gets a toast
  with Accept and Decline. The friends list is a later phase, so an accepted request is recorded on both characters
  only, in host state.
- The Trade (Alt + Y) window and its shortcut are removed. A trade window opens only from an accepted trade (Phase 331).
- Both actions go through the host. The client sends only the target's id; the host checks the target is another player
  in range.
- Labels go through `I18n`.

**Acceptance criteria**
- Suite: right-click on another player's body opens the menu with those two entries in that order; right-click on a
  creature or on the ground opens nothing.
- Suite: the windows pane and the Alt + Y action list no trade window (source audit: no `trade` entry in the window
  registry).
- Suite (host): a friend request to a player in range is recorded and the target gets the request key; a request to
  oneself or to a player out of range is refused with a reason key.
- Suite: every new label exists in both `en` and `pt_BR`.
- Net harness step: client A right-clicks client B, chooses Friend request, and B receives it.
