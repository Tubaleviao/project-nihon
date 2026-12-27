# Roadmap history — Phase 364

## Phase 364 — Character first: pick a character, then a local world or a server

Owner's request, 2026-12-18. Today the path is Play → world list → world → character list (inside the world) →
creation screen, and the creation screen opens even for a character picked from the list (a "New character" is
only a minted id in state `none`, so `creation_wiring.maybe_offer` fires after boot). The owner wants the character
chosen first, the world second, and no creation screen on entering a world.

- **Home page:** Play, Options, Quit. The "Join server" button goes; joining a server is part of the world page.
- **Characters page (Play):** the player's character **profiles**, kept on the client in
  `user://characters/<profile id>/profile.json` (`id`: 32 random hex chars minted by the client, `name`, `gender`,
  `hair`, `hairColor`, `created`, `last_played`). Buttons: Play (needs a selection), **Create**, Delete (with a
  confirmation), Back. Create opens the creation screen inside the menu (its doll from a standalone
  `CharacterSlice`), checks the choice with `CreationRules` (name and choice refusals; the per-host taken-name check
  happens on the host) and saves the profile, which then shows selected. The level shown per profile is the skill
  total of its stored deltas.
- **Worlds page (after a character):** two lists, and Back to the characters.
  - **Local worlds:** the world list of Phase 223, with **Create world** and Delete.
  - **Servers:** every server the player has logged into (a successful login, the first snapshot, records it in
    `user://recent_servers.json`, not the Connect press; up to 16), each with its ping, or "offline" when no status
    answer arrives in 2 s (still listed, still joinable); servers found on the LAN; **Add server** (address and
    friend code, the old join form) and the public list of Phase 298.
- **Entering a world with a profile:** the menu choice carries `profile` {id, name, gender, hair, hairColor}.
  - Each host keeps, per account, a map profile id → its own character id (in the roster, world format bumped). A
    profile the host has not seen gets a new character there; an unmapped profile whose name matches a created
    character of the same account maps to it once (so characters made before this phase are kept).
  - A new character takes the profile's creation through `create_character` (host validation, name uniqueness,
    starting kit), so it enters in state `created`: no character list, no creation screen. If the host refuses it
    (name taken there, a choice out of the table) the record stays `none` and the creation screen opens prefilled
    with the profile and the refusal.
  - Listen host: the menu sets the chosen profile before the world loads; the boot binds it directly
    (`roster_wiring.pick` is no longer set from the menu). Remote: `join_intent` carries `profile`; the host
    treats it as untrusted input (id format, field sizes, `CreationRules.intent_fields`, the existing rate limit).
- **Level carries, inventory never.** Deltas (Phase 230) are stored under the profile, whatever host character id
  they were issued to, and a join presents the profile's deltas. Remote hosts keep their import policy, so XP from
  an untrusted host never counts there. A listen host's key is shared by every local world on the machine
  (`user://host_key.json`), so a host skips only deltas it issued **for its own world id**, and a listen host
  accepts deltas its own key issued in other local worlds (the player's own worlds share progress); a dedicated
  server keeps its policy. Items, research, books and memberships never carry (Phase 230).
- **Migration:** on first start, each local world's created characters of the local account become profiles
  (name and look from the record) mapped to their character ids. Existing delta folders are kept.
- CLI boots (`--server`, `--client`, `--net-harness`, `--playtest-bot`) are unchanged; without a profile a join
  behaves as before. All text through `I18n.t()`, keys in `en` and `pt_BR`.

**Acceptance criteria**
- Suite (menu): the home page has no join button; Play opens the characters page; Create saves a profile and
  refuses an invalid name; Play with a profile opens the worlds page with both lists; a server row shows the ping
  for an answer and "offline" after the timeout; a server is recorded on a successful login, not on Connect.
- Suite (host): a listen-host boot with a profile on a fresh world creates a character in state `created` with the
  profile's name and look, offers no creation screen and opens no list; a second boot binds the same character; a
  second profile gets another one; a pre-phase character with the profile's name is mapped, not duplicated.
- Suite (join): a `join_intent` with a profile creates and maps the character; a rejoin binds the same one; a
  malformed id, oversize fields or a refused choice leave the record in `none`; one account cannot bind a profile
  mapped to another account's character.
- Suite (XP): a delta issued by world A is imported by local world B (same key, other world id), counted once,
  and ignored by a dedicated server with policy `local`.
- Suite: the migration turns created local characters into profiles mapped to their ids.
- Net harness: `menu_join` joins with a profile and gets no creation screen.
- Locale check: every new key in every locale.
