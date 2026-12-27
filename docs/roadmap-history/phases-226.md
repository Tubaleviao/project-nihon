# Roadmap history — Phase 226

## Phase 226 — Several characters per player

Decided by the owner (2026-11-06): a player cannot re-create a character in place (Phase 221), but
can create other characters from the main menu, and each new one starts from scratch. Today a
player id is one character: the registry, the creation record, inventory, skills, attributes,
research, clan membership and owned structures all key on the player id.

- **Fabric first** (separate PR): a character entity under the player (account), what belongs to the
  character (body, name, inventory, equipment, skills, attributes, research, books learned, clan
  membership, owned structures, spawn bed) and what belongs to the player (friend code, settings,
  admin flag). A character limit per player per server, and whether a deleted character's
  structures fall to its clan or become ownerless.
  **Done** (the fabric PR, `fabric/gameplay/character_roster.js`, `tools/check_character_roster.js`): a `Player`
  entity (the account: friend code, settings, admin flag, last character) and the `CharacterRoster` world system.
  Its `ownership` table puts body, name, HP, position, pack, gear, skills and XP, attributes, research, books,
  taming flags, companions, waystones, clan membership, owned structures and spawn bed on the character, and
  friend code, settings, admin and last character on the player; `recordKeys` says where each key of today's
  `PlayerRegistry` record moves (the check tool scans the runtime so it cannot drift), and `worldKeys` says the
  world sections keyed by player id today (names, clans, structures, chests) key on the character. Limit 4 characters per player per server; a deleted character's structures go to
  its clan, or become ownerless when it has none; names unique per server; delete confirmed by the name typed and
  checked by the host; a pre-226 save becomes each player's first character, whose id is the old player id (the
  player keeps that id too, so the world sections keep resolving; `PlayerIdentityModel` is amended). `PlayerCharacter` gains `playerId`
  and `lastPlayedAt`. The validator pins every ownership field to its owner (inventory or skills on the player fail),
  and rejects a save-record key with no owner or moved onto the player, a limit outside 1–16 and an unknown delete
  policy. The runtime PR adds the `characters.refuse.*` locale rows (en and pt_BR) the fabric's `refusals` name.
- **Runtime:** the registry keys character state by character id. The host refuses a new character
  over the limit, and a new character gets no items, skills, research or memberships from the
  player's other characters. Names stay unique per server across all characters (`name_taken`).
- **Main menu:** after choosing a local world or joining a server, a character list (name, body
  preview, last played) with **Play**, **New character** (the creation screen) and **Delete** (with a
  confirmation typed as the character's name). The host sends the list; the client never decides
  which characters exist.
- Existing saves migrate: each player's one character becomes their first character, unchanged.
- **Done** (the runtime PR): the session's player id is the CHARACTER id, so every slice and world section keeps
  keying on it unchanged; the account is who connects. `src/character/character_roster.gd` is the host's table
  (account → characters oldest first, last character, last played), kept in the world record (`roster`, world
  format 6) and resident in full; `src/persistence/registry_accounts.gd` (`PlayerRegistry.accounts`) resolves a
  join: the claim is an account, the join intent's `character` picks one of its characters (another account's is
  refused with `characters.refuse.unknown` and nothing is bound), else its last; an unknown or busy claim, or a
  later character's id, mints a fresh account whose first character takes the same id. A pre-226 player record is
  adopted on first use (`adopt_legacy`): its id becomes the account and its first character, so names, clans,
  structures and chests resolve unchanged; the world record's `local_player_id` is the local account and
  `local_character` the one it plays. `identity_assigned` carries the `account` the client caches. List actions
  travel as `roster_intent` (`list`, `create`, `delete`; fields capped, 250 ms per connection) and come back as
  `roster` (`GameBus.character_roster_intent` / `character_roster_synced`, `RosterWiring`); a new character has
  no record until entered, when it is placed like any new player; over the limit is `characters.refuse.limit`;
  names stay server-wide (`creation.refuse.name_taken`). Delete compares the typed name (the handle for one never
  named) on the host, refuses one in the world (`characters.refuse.in_play`), drops it from its clan (a founder
  hands the clan to the highest-ranked member, or disbands it alone), gives its private structures, chests and
  doors to that clan or makes them ownerless (a clan lock of no clan: abandoned), frees its name and removes
  its record. Admin follows the account. The menu: a menu join waits for the list before its join intent
  (`NetworkingSlice.awaiting_character`), and a local world that already has a player loads, then waits for the
  local player's choice before binding it (`RosterWiring.local_pending`); a fresh world enters as its first
  character. `src/ui/character_list_panel.gd` lists name, body (body type and hair-colour swatch) and last played
  with Play, Delete (typed confirmation) and New character. Suite `character_roster_tests.gd`; net harness step
  `character_roster`.

**Acceptance criteria**
- `npm run validate` and `check-drift` pass with the character entity; a `tools/check_*.js` rejects
  a table that puts inventory or skills on the player instead of the character.
- A suite test creates two characters for one player: the second has an empty inventory, base
  attributes, no skills, no research and no clan, and the first is unchanged.
- A suite test refuses a character over the limit and a name already used by another character on
  the server.
- A suite test loads a pre-Phase-226 save and finds each player's character as their first, with
  the same state.
- A net harness step: a client lists its characters, creates a second, enters with it, reconnects
  and enters with the first.
