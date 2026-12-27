# Roadmap history — Phase 292

## Phase 292 — The market names the seller

Owner's playtest, 2026-11-20: a market listing shows the seller's id, not their name. Cause: the host redacts a
listing's `seller` to a handle before broadcast (`NetworkingSlice._on_market_synced` → `redact_for_client`, Phase 36),
and `UISlice` prints that handle in `ui.listing` as it is.

- The host adds the seller's character name to each listing it sends (`seller_name`), read from the registry at send
  time, next to the redacted handle; the handle stays for actions (buy, cancel), the name is only shown. An offline
  seller's listing shows the name saved with the character; a seller with no name left (deleted character) shows a
  localized "unknown seller".
- The same rule for every replicated blob that shows a player to another player (trade, governance proposals and
  votes, clan rolls): a check lists the UI strings that format a player field and fails one that prints a handle.
- The market window shows "(you)" on the viewer's own listings (new key in both locales).

**Done.** `NetSession.redact_blob` names the players in the copy a client is sent (a listing's `seller_name`, a
proposal's `author_name`, a trade's `names` by party) from `PlayerRegistry.character_name` at send time, then
redacts ids to handles; the market, governance and trade broadcasts and the join snapshot all go through it, and the
listen host's own "player" literal crosses as the host's handle (a client used to read the host's listings as its own).
`src/ui/party_label.gd` renders every player field (`PLAYER_FIELD_KEYS`: the listing, proposal, trade and clan roll
lines): name, "<name> (you)", the merchant, or a localized "unknown seller" / "unknown player", never a handle. Suite
`party_name_tests.gd` covers the wire, the client rows in `en` and `pt_BR`, a restart from saved listings and names, and
an audit that no other UI file formats those strings; net harness step `market_names_seller`.

**Acceptance criteria**
- Suite (host): a listing created by Alice reaches Bob's client with `seller_name == "Alice"` and no raw player id
  anywhere in the packet.
- Suite (client): the listing row shows "Alice", never the handle; a listing with no name shows the "unknown
  seller" string in `en` and `pt_BR`.
- Suite: a renamed or offline seller still shows a name after a host restart (saved listings).
- Net harness step: two clients, one lists an item, the other's market window text contains the seller's name.
