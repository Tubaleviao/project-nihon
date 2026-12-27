# Project Nihon — Roadmap

Project Nihon is an open-source sandbox MMORPG where players build a
civilization. This document tracks the design and implementation roadmap.
The game's entire design bible — materials, creatures, skills, items, world
systems — is authored as a Newel fabric and generated into documentation,
runtime assets, and Godot resources.

See `../newel/ROADMAP.md` for the Newel-side changes each phase depends on.

**Human verification is not an acceptance criterion.** A criterion must be decidable by the
automated gates — `npm run validate`, `npm run check-drift`, the headless suite on both boot paths,
`tools/net_harness.sh`, CI. A check that needs a person at the keyboard (a playtest, a screenshot
judgement, a visual inspection) is not a criterion: it is filed as a GitHub issue and the phase
proceeds without it, so unpublished human work never parks the roadmap. The phase records the
issue number where the criterion used to be.

**Follow-up debt cap.** No new feature phase starts while more than 10 `autopilot-followup`
issues are open. Burn them down first (fix, fold into the next phase, or close with a reason).

---

## Phase index

Phases 1–225, 227, 228, 230, 232, 234, 235, 236, 238–245, 247–250, 252–258, 259–276, 281–283, 289, 299, 300, 301, 302, 303, 304, 305, 306, 307, 308, 309, 310, 311, 312, 313, 314, 315, 316, 317, 318, 319, 320, 321, 347, 322, 323, 324, 325, 326, 327, 328, 329, 330, 331, 332, 333, 334, 335, 336, 337, 353, 354, 355, 356, 357, 358, 359, 360, 361, 362, 363, 364, 277, 368, 369, 383, 341, 397, 382, 400, 384, 385, 386, 388, 387, 370, 371, 372, 374, 373, 375, 377, 379, 380, 378, 376, 381, 389, 391, 392, 394, 398, 390, 395 are done (200 and 201 were aborted). Their specs and acceptance criteria, and the
introductions of the arcs they belonged to, are archived in
[docs/roadmap-history/](docs/roadmap-history/README.md).

### Priority order

Reordered by the owner on 2026-12-21 (the tenth playtest set, 368–381, and the reopened 362 placed first), on 2026-12-17 (the eighth playtest set, 353–362, placed first; the phases filed before autopilot's 2026-12-16/17 batches first, the batches reordered after them, Phase 339 deferred), earlier on 2026-11-22, with the fifth playtest set (304–313) placed after 247 on 2026-11-29 and the sixth (314–318) after 234 and 258 on 2026-12-06
(first set on 2026-11-10, revised on 2026-11-12 after the
[repository review](#next-a-licence-a-green-main-and-a-first-release-phases-252258)). Work the open
phases top to bottom; the arc tables below keep their numbers and specs, but this list decides what
comes next. A phase that needs an earlier one still waits for it. The list is renumbered from 1 whenever
it changes, and done phases leave it. Phases 231, 233 and 246 are parked (see
[Parked phases](#parked-phases)) and are not in it; Phase 236 was un-parked on 2026-12-17. Phase 251 is last: it is a standing checkpoint played when the owner has time, not a phase to
work in order.

| Priority | Phase | Title |
|---|---|---|
| 1 | 393 | Gates that gate |
| 2 | 396 | Lockpicking XP from a chest you own (owner's call) |
| 3 | 399 | Workflow hygiene |
| 4 | 344 | Moderation: kick, ban by key, mute, and an audit log |
| 5 | 338 | Farming: tilled soil, seeds and a harvest |
| 6 | 342 | Exploring, trading and leading earn XP: Navigation, Cartography, Trade and Leadership |
| 7 | 348 | Creatures keep hours: day, night and dusk activity |
| 8 | 350 | Light in the dark: torches, campfires and lanterns |
| 9 | 343 | Bows that shoot: arrows, a host-simulated flight and Archery XP |
| 10 | 345 | Blocking players and letters to offline friends |
| 11 | 346 | Rebind every control from the controls window |
| 12 | 349 | Accessibility: interface scale, sound captions and colour-safe markers |
| 13 | 352 | Husbandry: tamed animals that stay, breed and give |
| 14 | 351 | Signs: placed boards that carry a short text |
| 15 | 251 | A human playtest: what would make the game fun (a standing checkpoint, when the owner has time) |

Why this order:

- **382–400 added (review, 2026-12-22).** A repository review found 32 issues (#944–#974; finding 10, the unprotected `main`, is #620 (done Phase 252 left it to the owner)). The Critical and High ones, 382–388 (trade dupes, lost worlds and backups, teleport and far edits, save races, the bake reload, terrain parity), come right after 362, before the playtest set: they lose players' data or let one player rob another. The Medium and Low ones, 389–400, follow the playtest set (after 381) and come before 341. 396 waits for the owner's design call.

- **368–381 added first, 362 reopened (owner, 2026-12-21).** The tenth playtest set, placed before every open phase.
  Blockers first: 368 (a pick cannot mine the new stone boulders), 369 (a tutorial step whose goal was met earlier
  never completes) and 362, reopened: its PR #911 was merged into another feature branch, not `main`, so no bar ever
  shipped. Then the loop of play (370 soil yield, 371 skinning on E, 372 gathered items in the chat, 373 an XP sign),
  the interface moves (374 respawn, 375 barber), the map (376), and last the looks (377 death pose, 378 bones after
  377's pose, 379 head, 380 forge, 381 held items).

- **340 done.** A landed melee hit on a creature grows the wielder's combat skill by the fabric's `WorkSkills.combat` block
  (`src/battle/combat_xp.gd`: knife, sword and greatsword Swordsmanship, bare hands Unarmed, a hit taken in a worn
  shield Shieldcraft; a kill bonus; a per-creature hit cap), and the suite audits every skill's XP source against the
  fabric's `SKILLS_WITHOUT_SOURCE` table, which 341–343 empty as their sources land.

- **236 done.** Scissors, six hair dyes and the Stylist Bench change a hair style or colour after creation
  (`BarberSlice`, `BarberRules`, the fabric's `Barber` table and `src/ui/barber_window.gd`); the host checks the item and
  the bench in reach.

- **364 and 277 done.** 364 (character first, PR #920) landed without leaving this list; 277 closed the three sound gaps: other players' footsteps from their synced position
  (`AudioWiring.remote_step`, a jump past `SNAP_METRES` is not walked), rock underfoot on natural ground steeper than
  the fabric's `footsteps.slope.maxDegrees`, and the fabric's `music` table (`music.menu` on the main menu,
  cross-faded to and from the world's track).

- **353–362 added first (owner, 2026-12-17).** The eighth playtest set, filed from Telegram at high priority, in the
  owner's order. Phase 356 is a regression of Phase 280 (done: `src/character/held_item.gd`): the owner saw no axe in
  the hand, so it finds why first, then adds the strike on the tree.

- **236 un-parked (owner, 2026-12-17).** It comes second, after 277, as the other phase filed before the autopilot
  batches. The owner added a station: changing the hair style needs a placed Stylist Bench in reach as well as
  scissors (see the phase section).
- **Owner reorder, 2026-12-17.** Phase 277, filed from the owner's third playtest set (2026-11-19) before the
  autopilot batches, comes first. The autopilot phases follow in this order: 347 (backups: a world lost to a bad
  write cannot be played again, and only one generation of the save exists), 340 and 341 (skill tiers that gate
  abilities can never be reached, and food exists in the fabric but cannot be eaten; 341 lands before 338's runtime
  PR), 344 (a public server cannot remove a disruptive player), 338 (farming, on 341's food rules), 342 (the
  remaining XP sources), 348 then 350 (night activity, then the light that keeps creatures off), 343 (bows), then the
  social and interface phases 345, 346 and 349, and last 352 and 351, which build on earlier ones. **339 (ruins) is
  deferred by the owner:** ruins make no sense without a history of the world for them to come from, so it waits in
  the Deferred list until such a system exists. Autopilot must not re-file it.

- **336 done.** Friendships ride the player record (schema 2: `friends`, `last_seen`; `RecordSanitize.migrate_record`
  reads a version-1 record as no friends) and both sides are written in one `SaveTxn` transaction
  (`PersistenceSlice.save_players_together`, journal `players.journal`); a friendship counts only when both records
  list each other. `FriendSlice.list_for` (handle, name, online, last seen) is synced to the owner's peer alone, on
  join, on a change and on a friend's connect or disconnect, with a presence toast (`friend_toasts` setting). Unfriend
  is a rate-limited owner intent by public handle. The Friends window (Alt + F, dock box) lists online first, with
  Whisper (`/msg <handle> `) and Remove (confirm). The checks: the `friends list` suite and the `friends_list_offline`
  harness step.
- **337 done.** `KeyBackup` (`src/networking/key_backup.gd`) seals the player key with a passphrase; the options Game tab has Back up key and Restore key; the cached pre-228 id is bound to its minting host's fingerprint (#863).
- **344–348 added (autopilot, 2026-12-17).** They come after 336–343. 344 first: public servers (298) and key identity
  (228) have no way to remove a disruptive player. 345 needs 336's persisted friends list and is the player-side half of
  344. 346 (rebinding) and 347 (rotating backups) are independent of the others and can be taken in any order. 348 changes
  creature spawns, so the playtest bot's pinned-seed verdicts are re-checked in its PR. No sweep this batch: the three
  open `autopilot-followup` issues (#875, #880, #882) are visual checks for a person, not code work.
- **335 done.** The cleanup sweep of #841, #786, #836 and #801 (see the phase section for what was fixed and what was kept).
- **335–339 added (autopilot, 2026-12-16).** 335 first: its four issues touch the cache, drawn-ground and loose-item
  code that 338 (tilled soil, crops on the drawn ground) and 339 (ruin blocks in chunk records) build on. 336 and 337
  are the social and identity follow-ons of 330 and 228. 338 and 339 are two-PR phases (fabric, then runtime) and
  change world content, so they come last; 339 bumps `WORLDGEN_VERSION`.
- **277 re-listed, 349–352 added (autopilot, 2026-12-17).** Phase 277 was open since 2026-11-18 but had dropped out of
  this list; nothing blocks it, so it comes back right after 344–348. 349 (accessibility) touches only the options
  window, the `Sound` call and colour picks, so it can go any time. 350's campfire is a cooking station once 341 has
  landed, and its creature avoidance waits for 348; 351's admin clear waits for 344; 352 can feed
  animals 338's crops when it has landed (any fabric food item otherwise) and builds on the 340 XP audit.
- **340–343 added (autopilot, 2026-12-16).** They come after 335–339 (PR #892, merged). 338's fabric PR can go first, but 341 should land
  before 338's runtime PR, whose crops are eaten and cooked through 341's consumables table. 340 is first among them: it adds
  the combat XP and the `SKILLS_WITHOUT_SOURCE` audit that 342 and 343 each shrink. 343 comes last, as a two-PR phase
  (fabric, then runtime) that adds a new host-simulated projectile.
- **334 done.** A second follow-up burn-down: 11 `autopilot-followup` issues were open (cap 10). #887 and #888 (friend
  and trade requests) and #844 (loose items, the planet bake, the snapshot wait) are resolved, every item fixed or kept
  with a recorded reason (see the phase section).
- **332 done.** A `WritingStation` item (built at a carpentry bench from three planks and two duskfiber, placed like any
  station, no gear tier) is where books and blueprints are written (`Writing.Book.station` and `Writing.Blueprint.station`
  are `writing station`; the blueprint moved with the book so no writing is left without a window). The technology window
  lists writings read-only; E at the station opens the Writing Station window (`WritingWindow`) with the writings the
  character knows and a Write action. A refusal names the station (`writing.refused.station_required`, `{0}` = the station's
  content key). The checks: `tools/check_writing_station.js`, the `writing` suites and the `write_book_at_station` harness step.

- **330 done.** Right-click another player's body (`PlayerMenu.pick`, a ray against remote positions; creatures and ground open
  nothing) opens a menu with Trade, then Friend request; it closes on any other click and when a window opens. The client
  names the target by peer (`@peer:<id>`) and the host resolves it and checks range (`TradeSlice.request_trade`,
  `FriendSlice.request`); refusals are `friend.refused.*` / `trade.refused.*` keys. A friend request shows Accept / Decline
  to the target and an accepted one is recorded on both characters in host state (`FriendSlice.friends_of`; the friends list
  is a later phase). The Alt + Y shortcut and the dock entry are gone: a trade window opens only from an accepted trade.
- **327 done.** The Game options tab is the language, the settings, Restart tutorial and one Controls button (the
  controls list left it); Controls closes the Esc menu with the options window and opens the controls window. That
  window lost Restart tutorial (kept only in the Game tab) and lists its rows, generated from `controls_rows()`, in two
  columns under three categories (`controls.cat.*`). The look is judged in an issue.
- **333 done.** A follow-up burn-down: 15 `autopilot-followup` issues were open (cap 10), so no feature phase could
  start. Six issues resolved, every item fixed or kept with a recorded reason (see the phase section).
- **331 done.** A trade is a request (`TradeSlice.request_trade`, state `request`): the target gets an Accept/Decline card
  and keeps moving; it expires after 30 s or is declined out of range; accepting opens the trade and sets `trade_hold`
  on both bodies (written only by the trade slice). The visual check is an issue.
- **329 done.** The `terrain_material` entity has `roughnessMin` and `specular` per layer; the terrain shader (full and low
  path) writes `ROUGHNESS = max(sampled, floor)` and `SPECULAR` from the weight-blended values. Grass: floor 0.9, specular 0.1;
  other layers keep 0 and 0.5 (no change). The checks live in `tools/check_terrain_materials.js` (in CI). Water is unchanged
  (golden test). Whether grass looks like grass is a visual check, filed as an issue.
- **326 done.** The tutorial is a HUD panel (`TutorialCard`), not a window: right-aligned under the minimap, clamped above
  the hotbar and chat (`TutorialCard.rect_for`), a translucent background (`BG_ALPHA`) and a font one size under a
  window's body. Collapsed by default (title and a toggle); the expanded state is saved in `user://settings.json`
  (`tutorial.expanded`). The visual check is filed as an issue.
- **328 done.** Windows are opaque (`WindowStyle.opaque_style`), at most the viewport minus a margin (`WindowStyle.fit`, a
  taller body scrolls, refitted on resize), and one at a time: `UiSlice.open_window` closes the others first. Toasts are
  not windows. The visual check is filed as an issue.
- **325 done.** A refused dig is refused before the dig: the ferrite report was a brush centred on the aim, which the
  drawn smooth ground put above the slab the hold was timed for, so the completion cut nothing and was refused; the
  brush is now lowered onto the timed block. The host checks a dig at its start (`VoxelEdit.dig_refusal`: newcomer
  ground, another clan's circle, a block the actor may not take apart, the pick, reach) and answers `work_refused`
  with a key; a completion refusal says `changed` or `claimed`.
- **324 done.** Creatures stand on the drawn ground: the host reads a body's height from the smooth mesher's own
  triangles at its exact position (`CreatureSurface.ground_at`, `GroundPatch`), for the spawn and every mover, and
  stands the creatures near a terrain edit on the new surface. The visual check is #869.
- **230 done.** Characters across worlds: the host signs a progress delta for the skill XP a character gained in it
  (autosave, shutdown), the client keeps the deltas, and a joining client presents them; the world's import policy
  (`local`, `trusted`, `open`) and bounds decide what is added.
- **228 done.** Keypair identity at runtime: the client's key in `user://identity/`, a challenge-response join
  (`join | host key fingerprint | nonce`) that gates every intent, accounts bound to key fingerprints, and a
  pre-Phase-228 id bound once to the first key that presents it. 230 signs progress with these keys.
- **299 done.** Many registries: a host signing key and world id (brought forward from 228), signed registry entries
  with sequence numbers, signed status answers over a 16-byte nonce, merge by host key, gossip between registries,
  `--peer-list`, and the recent-server key warning. 228 reuses its key and world id.
- **227 done.** The fabric PR for identity and portability: `PlayerKeyIdentity` (Ed25519, algorithm tags, a hybrid
  long-lived key) supersedes `PlayerIdentityModel`; 299, 228 and 230 read from it.
- **324–332 added** (owner, 2026-12-12): the seventh playtest set, placed after 236 as the owner asked. 251 stays last.
  328 comes before 326 and 327, which use its window size budget and its one-open-window function. 331 comes before
  330, so the trade request exists before 330 removes the Alt + Y window; main always has a way to start a trade.
- **295–296 done.** The last findings of the owner's fourth playtest (2026-11-20): 295 was the fabric PR,
  296 the runtime. They change what equipment is, so everything that reads gear waits for them.
- **229 done.** Skill tiers gated by gear, built on the equipment categories 295–296 introduced: the fabric
  PR (#737) and the runtime PR.
- **226 done.** Several characters per player: the fabric PR (#740) and the runtime PR.
- **297 done.** Finding servers nearby: ports and IPv6 in the address, a status port, a protocol version and LAN
  discovery on the Join screen.
- **298 done.** The server list: a `--registry` role, `--public` hosts that heartbeat to it, and the Join screen's
  Public servers tab. With 297 it makes finding a server the normal way to play instead of typing an address.
- **257 done.** A rename of the numbered `*_part_N.gd` files is cheap now and makes
  the terrain and net code easier to read for 245 onward.
- **245 split (2026-11-26, owner).** Four autopilot runs did not finish 245 in one PR, so its built half
  (the bake, the CSG helper, thermal erosion, baked rivers at world creation, `WORLDGEN_VERSION` 14)
  ships as 245 and the rest is Phase 302, which keeps 245's place at the head of the world work. **302 done.**
- **245 → 302 → 232 → 300 → 301 → 247 → 235 → 234: the world.** Phase 245 replaces Phase 217's river trace, so 232's
  river-seam fix applies to the baked rivers (its lake-shore and ford work stays as written). Phase 245 also
  brings the terrain CSG helper (smooth subtract/union of distance shapes) that 232 carves lake basins with
  and 300–301 dig and shape with. Digging comes before ground cover (2026-11-25: the owner finds digging
  neither useful nor fun), so 247 knows from the start that a dug surface is bare; roads (235) cut and fill
  with 301's flatten brush.
- **232 done (2026-11-27).** Lake shores, the frontier water ease, the spawn plain, mounts at fords and the planet bake
  wrapping east-west (worldgen 18, bake 18). Lake and river changes are gated by the chunk record version.
- **300 done (2026-11-28).** The fabric PR (#765) and the runtime PR (#766).
- **301 done (2026-11-28).** The fabric PR (#767) and the runtime PR.
- **303 right after 300 (2026-11-28, owner).** With the brush, bare hands dig soil only and rock needs a pick, so the
  tutorial's "mine stone" must find rock a newcomer can reach: boulders near the spawn and mountains whose rock shows.
  It turns the playtest `tutorial` step green again (red on main since the Phase 290 budget).
- **304–313 right after 247 (2026-11-29, owner).** The fifth playtest set. The visual bugs come first (camera,
  floating objects, far ground), since every later screenshot shows them; 305 comes after 247 because it reuses
  247's drawn-surface sampling. Then the first minutes (morning start, creatures on arrival), then the hand and the
  hotbar (309 before 310 and 311, which read the held item), then combat feedback and the skill wheel.
- **314–318 after 234 and 258 (2026-12-06).** The sixth playtest set. 234 and 258 were already in progress.
  The hand bugs (314, 315) come first because they block the tutorial's chop and mine steps; 315 needs 314's single
  hand state.
- **258 done.** The public wiki site and the community channels.
- **319–322 (autopilot, 2026-12-08).** Filed when every other open phase was claimed or waiting. 319 is a sweep that
  brings the open `autopilot-followup` issues under the debt cap (13 open), so it comes before any new feature; 320
  turns the nightly Perf run green, since a red nightly hides regressions (done). 321 finishes Phase 312's readout, and 322
  is the first deferred gathering system (Fishing) built on the equipment categories of 295–296 and the hand of 314–315.
- **323 and 227 (owner, 2026-12-11).** Game traffic is plaintext today and, until Phase 228, the account id the
  join carries is a bearer secret, so anyone on the same network as a player can copy it; since Phase 298 lists
  public servers, strangers are on those networks. 323 encrypts the traffic (done). 227 is un-parked because 299 needs
  its key algorithm, and the owner wants that choice made with post-quantum signatures in view.
- **299 near the end.** It brings the host-key part of Phase 228 forward and needs Phase
  227 (design-only) first.
- **228 and 230 after 299 (owner un-parked them on 2026-12-11).** 228 reuses the host key and world id 299 makes
  and replaces the cached account id with a signed join, which is what makes a copied id worthless (323 only
  hides it). 230 signs progress with those same keys, so it needs 228. 231 stays parked: its shop issuer key
  belongs with the website.
- **251 last.** A standing checkpoint, never closed. Each session's findings become new phases placed
  where the owner says (past sets: 219–224, 259–276, 278–290, 291–296, 304–313, 314–318).

### Next: playtest fixes and the game's front door (Phases 219–226)

Filed by the owner on 2026-11-06 after playing `main`. Four are bugs found in play (typing in the
chat box, Enter jumping, re-creating a character, an overfull character window). Three give the game
what every game has and this one does not: a main menu, a pause menu on Esc and an options window.
The last lets a player keep several characters and pick one from the main menu. The bugs come first,
because the menus reuse the keyboard routing Phase 219 fixes.

| Phase | Title | Status |
|---|---|---|
| 219 | A focused text field owns the keyboard: no reversed text, no movement, jumps or hotkeys while typing | Done ([phases-219.md](docs/roadmap-history/phases-219.md)) |
| 220 | Enter never jumps: a `jump` action on Space only | Done ([phases-220.md](docs/roadmap-history/phases-220.md)) |
| 221 | Re-creating a character from the Character window | Done ([phases-221.md](docs/roadmap-history/phases-221.md)) |
| 222 | The Character window fits: fewer rows, the friend code moves to the map | Done ([phases-222.md](docs/roadmap-history/phases-222.md)) |
| 223 | A main menu: play a local world or join a server | Done ([phases-223.md](docs/roadmap-history/phases-223.md)) |
| 224 | The Esc menu: resume, options, exit to main menu, quit | Done ([phases-224.md](docs/roadmap-history/phases-224.md)) |
| 225 | The options window: sound, graphics and game settings | Done |
| 226 | Several characters per player: a new one starts from scratch, chosen in the main menu | Done |

### Arc: one character across worlds (Phases 227–231)

Parked on 2026-11-10 except Phase 229. Phases 227, 228 and 230 were un-parked on 2026-12-11; 231 stays parked. The design below stands for when the
rest of the arc is picked up again.

Decided by the owner on 2026-11-07. A player can take a character into a friend's world, level up
there, and keep that progress in their own world. Enshrouded does this by trusting a character file
held by the client. That breaks this game's trust rule (the host never trusts client-reported
state), and it would let one world flood another's economy. So only the character's **knowledge**
moves between worlds, and only as **evidence the host can verify**:

- **Travels:** the player's identity (a keypair), name, appearance, skill XP and cosmetics.
- **Stays in the world:** inventory, equipment, research (technology is per player, but it is
  discovered again in each world, never ported), books learned, position, spawn bed, clan
  membership and owned structures.
- **Skills are capped by the gear:** a combat skill's advanced abilities need a weapon of the same
  tier, and a crafting skill's advanced recipes need a tool and a crafting station of the same tier.
  Weapons, tools and stations are all made in the world. A ported master swordsman still has to
  research, gather and forge a master-tier blade in the new world first, and a ported master smith
  has to build a master-tier forge and hammer before making master-tier goods, so the new world's
  early game stays intact.
- **Cosmetics** are bound to the player's key. They travel to every world because they do nothing
  to the economy, and they can never be traded, dropped, gifted or worn by another player.
- No trophy items for now.

The arc starts after Phase 226, because the keypair identifies the player (the account) and Phase
226 separates player from character.

| Phase | Title | Status |
|---|---|---|
| 227 | Identity and portability in the fabric: keypair identity, the key algorithm, what travels, bound cosmetics (gear-gated skills went to 229) | Done |
| 228 | Keypair identity at runtime: a challenge-response join replaces the cached player id | Done ([phases-228.md](docs/roadmap-history/phases-228.md)) |
| 229 | Skills capped by the gear: advanced abilities need a weapon of their tier, advanced recipes a tool and station of theirs | Done |
| 230 | Characters across worlds: signed progress, an import policy per world | Done ([phases-230.md](docs/roadmap-history/phases-230.md)) |
| 231 | Cosmetics bound to the key: they travel and cannot be shared | Parked |

Parked by the owner on 2026-11-10, except Phase 229, which stands on its own (see the priority order). Phases 227,
228 and 230 were un-parked by the owner on 2026-12-11; their specs sit around Phase 299.

### Next: water, travel and the barber (Phases 232–236)

Filed by autopilot on 2026-11-10 from the Deferred list and the open review follow-ups. Phase 232
finishes the review notes on Phase 217's lakes and rivers (#573) and the mount follow-ups (#593).
Phase 233 makes water flow where players dig. Phases 234 and 235 are the boats and roads the
deferred fast-travel item names. Phase 236 is the hair and dye screen the owner deferred on
2026-11-06. Their order is now set by the priority order.

| Phase | Title | Status |
|---|---|---|
| 232 | Water that holds up: lake shores, the river seam and mounts at fords | Done |
| 233 | Flowing water: a bounded cellular automaton on edited chunks | Parked |
| 234 | Boats: crossing lakes, rivers and the sea | Done |
| 235 | Roads: built paths that speed travel on foot and on a mount | Done ([phases-235.md](docs/roadmap-history/phases-235.md)) |
| 236 | Changing hair style and colour: scissors and dye, at a Stylist Bench | Open |

Phases 233 and 236 were parked by the owner on 2026-11-10; 236 was un-parked on 2026-12-17.

### Arc: terrain that looks, flies and streams well (Phases 237–247)

Filed by the owner on 2026-11-10 after comparing flight and terrain with Enshrouded. Three problems:

- **Flight is clumsy.** `/fly` is the walking controller with gravity off. Velocity follows the keys
  with no inertia, the look direction does not steer, and the capsule's step-up, dive guard and
  buried-lift rescue snap the body near the ground.
- **Streaming costs too much.** The voxel window is 9×9 chunks of 32 m (Phase 42), coarse inside it
  past the reach ring (Phase 190). Past the window there is nothing between it and the shape-only
  distant ring (Phases 51, 164, 165), so a flyer outruns the window and every crossing rebuilds. The
  build workers take every core but one, and no release export is ever measured: CI and the
  playtest run the editor binary with the `template_debug` native library.
- **The ground looks blocky.** Natural ground is meshed as stepped columns with vertex colour. There
  are no terrain textures.

Decided by the owner on 2026-11-10:

- **One world seed** for every world, in the fabric. Worlds differ by their players and edits, not by
  their terrain.
- **A small planet with one continent** (revised the same day; first decided as a quarter of Earth):
  the equator becomes 2,000 km, and one continent is open at launch. The others are reserved by the
  seed and opened later as fabric data, so the world can grow with its players.
- **Smooth natural ground** with blended, triplanar-textured materials. Placed blocks stay blocky.
- **Bake what a seed decides, in two layers.** The whole planet at 2 km cells (continents, rivers
  with flow, erosion, biomes), and 2 m erosion detail in 4 km regions, baked on demand around
  players and kept on disk. A full planet at 2 m would be about 2.5 TB, so it is never baked whole.
  The regional bake (Phase 246) is parked; the planet bake (Phase 245) stays.
- **CC0 terrain textures** (ambientCG / Poly Haven) to start, replaceable by production art later.

The order is set by the [priority order](#priority-order): the native base (248) and the world's size
and seed (238) first, then streaming (239), the godot_voxel review (249), the look (240–242), level of
detail and caching (243–244), and later flight (237), the planet bake (245) and ground cover (247).

| Phase | Title | Status |
|---|---|---|
| 237 | Flight that handles like flight: inertia, steering by the camera, no ground-walking fixes in the air | Done |
| 238 | One world: a fixed seed, a 2,000 km planet and one continent | Done (runtime PR; spec below) |
| 239 | Streaming that keeps up: a speed-scaled lead, adaptive workers, an attach budget | Done |
| 240 | Smooth natural ground: a surface-nets mesher (GDScript reference) | Done ([phases-240.md](docs/roadmap-history/phases-240.md)) |
| 241 | The native smooth mesher, and coarse chunks built smooth | Done ([phases-241.md](docs/roadmap-history/phases-241.md)) |
| 242 | Terrain materials: blend weights, a triplanar shader and CC0 textures | Done ([phases-242.md](docs/roadmap-history/phases-242.md)) |
| 243 | Level of detail past the window: voxel rings out to the distant ring, faded, under the haze | Done ([phases-243.md](docs/roadmap-history/phases-243.md)) |
| 244 | A chunk cache on disk: the host keeps generated chunks, the client keeps built meshes | Done ([phases-244.md](docs/roadmap-history/phases-244.md)) |
| 245 | The planet bake: continents, rivers with flow, erosion and biomes at 2 km | Done (split; the rest is 302) |
| 246 | The regional bake: 2 m erosion detail in 4 km regions, on demand around players | Parked |
| 247 | Ground cover: grass and bushes by biome, culled by distance | Done ([phases-247.md](docs/roadmap-history/phases-247.md)) |
| 302 | The planet bake, part 2: hydraulic erosion, biomes, macro height from the bake and the host's copy | Done |

### Arc: digging worth doing (Phases 300–301, 303)

Filed by the owner on 2026-11-25 after reviewing [GDVoxelTerrain](https://github.com/JorisAR/GDVoxelTerrain)
(MIT, Joris AR), a Godot smooth-voxel plugin whose edits are SDF brushes: a dig or a build is one small
op (shape, position, radius, boolean or smooth boolean) applied to the field and re-meshed, with the
edit's material painted onto what it touched. Digging here is the opposite: one mine removes one
0.5 × 0.5 × 0.125 m slab (0.03 m³) from one column, a 1 m cube is 32 holds, and on the smooth
mesher (Phase 240) a slab barely shows. The review kept the brush ops, the smooth boolean maths
(`sdf_operations.h`), paint-on-edit and the populator's placement filters (into 247); it left the
octree storage, since the run columns, op logs and stable-world rule already work and the brush can be
rasterised into them.

### Next: foundations, the server's ceiling and a human playtest (Phases 248–251)

Filed by the owner on 2026-11-10 with the priority order. Phase 248 splits the release build out of
Phase 239 and gives every later native port (241, 245, and whatever 249 adopts) one shared base.
Phase 249 checks what Zylann's voxel engine already solves before Phases 240–244 build it. Phase 250
measures how many players one server holds on real hardware. Phase 251 is the owner playing the game.

| Phase | Title | Status |
|---|---|---|
| 248 | The native library base and a release build | Done ([phases-248.md](docs/roadmap-history/phases-248.md)) |
| 249 | What to reuse from Zylann's godot_voxel: a review, then the parts that fit | Done ([phases-249.md](docs/roadmap-history/phases-249.md)) |
| 250 | The server's ceiling: one machine serving, another running the bots | Done ([phases-250.md](docs/roadmap-history/phases-250.md)) |
| 251 | A human playtest: what would make the game fun | Ongoing (a standing checkpoint, never closed) |

### Next: a licence, a green `main` and a first release (Phases 252–258)

Filed on 2026-11-12 from a read-only review of the repository (its findings, ranked by impact, are
the order of this table). The repository is public and says "open-source" but has no licence file,
so legally nobody may fork, build on or redistribute it. `main` was red in 18 of its last 40 CI
runs: 7 of the last 8 failures were the playtest bot's gait assertion on the `walk` step ("left foot
ahead 100% of 36 frames, 0 lead switches"), a presentation check that fails the whole gate, and the
latest was the stress job finding a largest passing crowd of 0 for `cluster`, `cross` and `spread`
(baseline 16) and 16 for `pole` (baseline 32) on the merge of Phase 243 (#618). The release workflow
exists but no tag has ever been pushed, so no one but the owner has ever run a build. The working
tree carried an unignored `.claude/` folder of 600 MB, eight untracked `.uid` files, two lockfiles
and a submodule pointer rewound three commits. The 1,500-line cap on source files is met by nine
files named `*_part_1.gd`, `*_part_2.gd`, `*_part_3.gd`, split by line count rather than by what (renamed in Phase 257)
they do. The deployed wiki deferred since Phase 9 is still deferred, and the repository has no
`CONTRIBUTING.md` and no Discussions, although the constitution's `CommunityOwnsTheFuture` principle
says decisions are proposed publicly.

| Phase | Title | Status |
|---|---|---|
| 252 | A licence and a contributor's front door | Done ([phases-252.md](docs/roadmap-history/phases-252.md)) |
| 253 | A green `main`: flaky gates demoted, the stress regression explained | Done ([phases-253.md](docs/roadmap-history/phases-253.md)) |
| 254 | Repository hygiene: `.uid` files tracked, one lockfile, nothing stray | Done ([phases-254.md](docs/roadmap-history/phases-254.md)) |
| 255 | The first release: `v0.1.0` from the release workflow | Done ([phases-255.md](docs/roadmap-history/phases-255.md)) |
| 256 | A binary wire format for the hot packets | Done ([phases-256.md](docs/roadmap-history/phases-256.md)) |
| 257 | Split files named by what they do | Done ([phases-257.md](docs/roadmap-history/phases-257.md)) |
| 258 | The public wiki and the community channels | Done ([phases-258.md](docs/roadmap-history/phases-258.md)) |

### Next: the first hour, from nothing (Phases 259–266)

Filed by the owner on 2026-11-13 from a Phase 251 playtest session, as top priority. A new character
is handed a tunic and a carpenter's axe (Phase 180, Phase 184) and spawns wherever the per-player
spawn search lands (Phase 53, `spawn_finder.gd`), among whatever creatures live there. Mining and
chopping are one click each with no wait (`voxel_edit.gd` `mine_block`, `tree_slice.gd`
`chop_tree`); a tree takes bare hands, slowly, and the first pick needs a carpentry bench
and a forge (the tutorial's `first_stations` and `first_tools` chapters). A dig reaches the screen
only after the host applies it and the chunk is re-meshed on a worker. Dropping from the inventory
drops one unit, or the whole stack with Shift (`ui_slice.gd` `finish_world_drop`). The world avatar
is the `models/player_rig.glb` rig (`attach_default_rig`), while the creation screen and the
Character window's doll are built by the older procedural body (`character_body_actions.gd`
`_make_visual`), which draws hair as one box tinted by the colour and ignores the chosen style; the
per-style hair meshes (`models/characters/hair/<id>.glb.raw`) are generated but never loaded.

The owner wants the game to start from nothing: bare hands, loose stones and branches, stone tools
made on the spot, then trees, rock and weak creatures in a large gentle area with enough of
everything for the whole tutorial.

| Phase | Title | Status |
|---|---|---|
| 259 | Work takes time: bare hands, tools and a progress bar | Done |
| 260 | Stone tools: an axe, a pick and a shovel from wood and stone, no bench | Done |
| 261 | The newcomer grounds: a large, gentle spawn area with loose stones and branches | Done |
| 262 | Starting with nothing, and a tutorial that begins from bare hands | Done |
| 263 | Digging that shows at once: a predicted edit and a priority remesh | Done |
| 264 | Dropping part of a stack: a quantity slider | Done |
| 265 | One body everywhere: the creation screen, the Character window and the world draw the same avatar | Done |
| 266 | A chibi character worth looking at: the art direction and the player rig | Done |

### Next: stations you make, and windows a player can read (Phases 267–274)

Filed by the owner on 2026-11-14 from a Phase 251 playtest session. Every station is placed from
the start with B (cycle), N (ghost) and V (place); only waystones, beds, chests, doors and the
hearth cost an item. The crafting window lists every recipe, whatever station it needs, as text
rows that show entity ids ("RecipeAethermiteBow", "TechBasicSmithing") with no translation: fabric names were left to Newel's
catalog generator (the Deferred "Localized fabric content"), which Newel no longer plans. The
technology window is a list, not a tree. The skills window is a grid of buttons labelled by tier, so
every skill reads "novice", and nothing shows the professions skills lead to.

The owner wants stations crafted, carried in the hotbar and placed with a ghost; a hand crafting
window and one window per station; a technology tree with lines and zoom; a skill wheel with the
shared skills in the centre and the professions on the rim, each skill placed toward the professions
it belongs to and outward as it grows advanced and unique, with its own page and the player's focus;
professions that unlock titles the player chooses to wear; and gathering skills of their own
(Mining, Woodcutting, Foraging, Skinning) instead of gathering raising crafting skills. The game
has no classes (the constitution's "no hard class system"): professions stay earned from skill
tiers, several at once, and the UI calls them professions.

| Phase | Title | Status |
|---|---|---|
| 267 | Names a player can read: localized names for items, recipes, technologies, skills and professions | Done |
| 268 | Stations are made, carried and placed from the hotbar | Done |
| 269 | Crafting by hand, and at the station | Done |
| 270 | The technology tree: nodes, lines, zoom | Done |
| 271 | The skill wheel: professions around the edge, shared skills in the centre | Done |
| 272 | A skill's own page, and where the player's focus went | Done |
| 273 | Titles: professions unlock them, the player chooses one | Done |
| 274 | Gathering: Mining, Woodcutting, Foraging and Skinning are their own skills | Done |

### Next: sound (Phases 275–)

Agreed with the owner on 2026-11-18. The game had no sound: no files, no playback code, and the options
window's Music and Effects buses were created at runtime because the project shipped no bus layout. The owner
wants a working audio pipeline before any sound art: sounds load from the `.raw` asset tree like every other
asset, every key has a public placeholder, gameplay plays events from a fabric table, and the private assets repo
gets audio style rules, a checker and a SuperCollider source pipeline (its Phases A38 and A39). Real sound art is
not part of the arc. Phase 275 is the contract (keys, layout, manifest section, play API) the rest builds on.

| Phase | Title | Status |
|---|---|---|
| 275 | Audio foundation: a sound loader, an event table, a bus layout and placeholder sounds | Done |
| 276 | First sounds wired in: clicks, windows, footsteps, the dig, pickups, a creature's attack, ambience and music | Done |
| 277 | Sound gaps: other players' footsteps, rock underfoot on cliffs, music on the main menu | Open |

### Next: the third playtest set (Phases 278–290)

Filed by the owner on 2026-11-19 after playing `main` (Phase 251), at high priority. What was found: rocks and
branches on the ground are the same grey box; picking up is on T; the item chosen in the hotbar is not in the
hand; chopping a tree plays no animation; a felled tree squashes into the ground and stays; the top of a tree
can be seen into; hair floats above the head; the grass shows black spots; male and female characters look the
same; fighting looks stiff; the crafting window's icon area is a thin strip; the work bar is drawn half off
screen in the top-left corner and the tutorial never says to hold; digging to rock with the shovel is slow;
mining, digging, building and dissecting have no animation of their own. Each phase names the private art it pairs with (`project-nihon-assets` Phases
A40–A46). The placeholder rule holds: each phase lands with public placeholders and is playable without the art.

| Phase | Title | Status |
|---|---|---|
| 278 | Rocks and branches that look like rocks and branches | Open |
| 279 | Pick up with E | Done |
| 280 | The hotbar item in the hand | Done |
| 281 | Work you can see: chopping, mining, digging, building and dissecting animations | Done |
| 282 | A felled tree falls, then goes | Done |
| 283 | Trees that look like trees: closed faces, a trunk and a real crown | Done |
| 284 | Hair that sits on the head | Done |
| 285 | Grass without black spots | Done |
| 286 | Men and women who look different | Done |
| 287 | Fighting that reads: combos, impact timing and hit reactions | Done |
| 288 | Recipe cards you can read: a real icon area in the crafting window | Done |
| 289 | Hold to work, told and shown: the work bar in view, and the tutorial says hold | Done |
| 290 | Digging that does not drag: a faster shovel on the way to rock | Done |

### Next: the fourth playtest set (Phases 291–296)

Filed by the owner on 2026-11-20 after playing `main` with a friend (Phase 251). What was found: another player is
geometric shapes with a name above them, not a person; other players and creatures move in jumps instead of
walking; every right click moves the mouse pointer up and to the left; the market shows the seller's id, not
their name. And a design decision: there are no tools that cannot be used in combat. Every held item is equipment
of a category (knife, sword, axe, hammer, pick…), and what it can do follows from its traits: Sharp with Blunt
(heavy) fells trees, Piercing with Blunt mines, any knife dissects; picks are the weakest weapons.

| Phase | Title | Status |
|---|---|---|
| 291 | Right-click look puts the cursor back where it was | Done |
| 292 | The market names the seller | Done |
| 293 | Other players look like people | Done |
| 294 | Other players and creatures walk instead of jumping | Done |
| 295 | Equipment categories and traits replace tools (fabric) | Done |
| 296 | Work and combat by trait: no more tools in the game | Done |

### Next: the fifth playtest set (Phases 304–313)

Filed by the owner on 2026-11-29 after playing `main` (Phase 251), with screenshots. What was found: far grass shows
grey rock-like streaks that vanish as the player comes close; trees, branches and rocks float above the ground; after
digging a hole and stepping in, the camera goes under the ground; a fight shows neither the creature's HP nor whether
a hit did damage; a station opens with U instead of E, and nothing shows what is interactive; a new world starts at
night; creatures appear only after the player has walked around, out of nothing; an axe anywhere in the pack fells
trees at axe speed, and the selected hotbar item is not felt to be in the hand; durability is not in the hotbar and
right click in the inventory shows no details; the skill window shows the same skill several times. Placed after 247
in the priority order.

| Phase | Title | Status |
|---|---|---|
| 304 | The camera never goes into the ground | Done |
| 305 | Trees, branches and rocks sit on the ground they are drawn on | Done |
| 306 | Far ground looks like near ground: no rock streaks from the level of detail | Done |
| 307 | A new world starts in the morning | Done |
| 308 | Creatures are there when the player arrives, and the first spawn is safe | Done |
| 309 | The hotbar equips: the selected item is in the hand and the only one that works | Done |
| 310 | Durability in the hotbar, and an item's details on right click | Done |
| 311 | E interacts with the world, and an E shows what it will touch | Done |
| 312 | A fight you can read: the creature's HP and the damage dealt and taken | Done |
| 313 | One icon per skill: a unique skill wheel, details on right click | Done |

### Next: the sixth playtest set (Phases 314–318)

Filed by the owner on 2026-12-06 after playing `main` (Phase 251). What was found: with an axe selected in the
hotbar, the tutorial's chop step still says the tree is cut with bare hands; with a pick selected, mining rock says
a pick is needed in the hand, and dragging the pick onto the hand slot of the Character window does nothing; the
crafting window opens with Alt+H instead of Alt+C; with a window open, Space still jumps, the wheel zooms the camera
and E interacts with the world, and Space does not craft; loose stones and branches come back at the same spots and
lie the same way in every biome, the desert included. The two hand bugs come first: they block the tutorial.

| Phase | Title | Status |
|---|---|---|
| 314 | The selected hotbar item is the hand on both sides: chop and mine with the tool you hold | Done |
| 315 | Tools go in the hand slot: dragging a pick or an axe onto the hand equips it | Done |
| 316 | The crafting window opens with Alt+C | Done |
| 317 | A focused window owns the input: no jumping, zooming or interacting behind it, and Space acts in it | Done |
| 318 | Loose stones and branches by biome, at new spots each time | Done |

### Next: who connects, kept private (Phase 323)

Filed by the owner on 2026-12-11 after a review of how players are identified. The account id a client presents
is a bearer secret and the game's traffic is not encrypted. Phase 323 encrypts the traffic; Phase 228
(keypair identity) later makes the id worthless to anyone who copies it.

| Phase | Title | Status |
|---|---|---|
| 323 | Encrypted game traffic: ENet over DTLS, so a join cannot be read off the network | Done |

### Next: the seventh playtest set (Phases 324–332)

Filed by the owner on 2026-12-12 after playing `main`. What was found: a boar hides underground and attacks from
there, so its attacks look like they come from nothing; mining ferrita under the white blocks that look like flowers
can end, after the full five-second dig, with "the host refused this edit" while the player is connected and no land
is claimed; the tutorial window is too big; the Game tab of the Esc options overflows the screen and shows the controls
below its buttons; windows are translucent, can be bigger than the game window and can stack; the grass reflects light
and looks like water; the Trade (Alt + Y) window sits in the windows pane; the technology window lists books with a
write button that names no station, and no station exists yet to write them at.

| Phase | Title | Status |
|---|---|---|
| 324 | Creatures stand on the drawn ground: no body sinks below the surface it attacks from | Done |
| 325 | A refused dig is refused before the dig: the host checks at the start, and the ferrita dig is fixed | Done |
| 326 | The tutorial is a small panel under the map: title only until expanded | Done |
| 327 | The Game options tab fits the screen, and the controls window opens from it | Done |
| 328 | Windows are opaque, fit the game window, and only one is open at a time | Done |
| 329 | Grass stops reflecting light like water | Done |
| 330 | Right-click another player: a menu with Trade and Friend request | Done |
| 331 | A trade is a request: the invited player keeps moving until accepting | Done |
| 332 | Books move to a Writing Station | Done |

### Next: friends, keys, farming and ruins (Phases 335–339)

Filed by autopilot on 2026-12-16, when every open phase was done, parked (236) or the owner's (251). 335 is a sweep of
the four terrain and loose-items review leftovers; 336 finishes Phase 330's friend requests with the list they lead to;
337 lets a player keep their Phase 228 key and closes #863; 338 and 339 come from the Deferred list (Farming, and WFC
ruins).

| Phase | Title | Status |
|---|---|---|
| 335 | Terrain and loose items cleanup sweep: the chunk cache, the drawn ground and loose items | Open |
| 336 | The friends list: kept across restarts, online at a glance, a whisper away | Open |
| 337 | Keep your player key: back it up, restore it, and the legacy id only to its own host | Open |
| 338 | Farming: tilled soil, seeds and a harvest | Open |
| 339 | Ruins: small deterministic ruins found in the wild | Deferred (owner, 2026-12-17) |

### Next: skills that can be earned, and things to eat (Phases 340–343)

Filed by autopilot on 2026-12-16. Every runtime XP grant goes through `WorkSkills.grant` from `fabric/gameplay/work.js`,
and 17 of the 29 skills have no row there: every combat skill, every exploration and social skill, the magic skills
and VoidSmithing. Some of those tiers gate things (Phase 229's abilities, guild formation, the broker fee), so the
gates can never open. 340 adds combat XP and an audit that lists every skill without a source; 342 and 343 add
sources for the exploration, social and Archery skills; 341 makes food and potions usable, which 338's crops expect
to exist. The magic skills, Tracking, Stealth, Speechcraft, Diplomacy and VoidSmithing stay in 340's
`SKILLS_WITHOUT_SOURCE` table, each with its reason, until systems exist for them.

| Phase | Title | Status |
|---|---|---|
| 340 | Fighting teaches: combat skills earn XP, and every skill's XP source is audited | Done |
| 341 | Eating, drinking and cooking: food and potions do something | Open |
| 342 | Exploring, trading and leading earn XP: Navigation, Cartography, Trade and Leadership | Open |
| 343 | Bows that shoot: arrows, a host-simulated flight and Archery XP | Open |

### Next: playing at night, playing with any eyes and ears, and settling in (Phases 349–352)

Filed by autopilot on 2026-12-17, when every listed phase was done, claimed or already filed. Night is only darker
(nothing a player makes gives light); the options window has no interface scale, captions or colour-blind palette;
nothing written can be left in the world; and tame animals cannot be kept. No `autopilot-followup` cluster was large
enough for a sweep: the two open ones (#880, #882) and the other open issues are visual checks for a person or need
an owner's decision (#658's two options), so none is filed as a step.

| Phase | Title | Status |
|---|---|---|
| 349 | Accessibility: interface scale, sound captions and colour-safe markers | Open |
| 350 | Light in the dark: torches, campfires and lanterns | Open |
| 351 | Signs: placed boards that carry a short text | Open |
| 352 | Husbandry: tamed animals that stay, breed and give | Open |

### Next: the eighth playtest set (Phases 353–362)

Filed by the owner on 2026-12-17 after playing `main`, at high priority. What was found: the controls window still
has the tutorial switch and the language button, which the Game options tab already has; loose stones and branches
are small and some float above the ground; tutorial steps that ask to open a window (the inventory among them) do
not say which key opens it; a selected axe is not seen in the character's hand, and chopping shows no strike on the
tree; stopping a chop halfway and starting again starts from zero; the technology window still lists books though
the Writing Station (Phase 332) now writes them; the "missing materials" notice of a research shows under the
window's title, far from the button, and "Requires" shows even when nothing is required; ferrita boulders are small,
and there are no plain stone boulders that look different from them; animals are met too often; and nothing shows
how long a research still needs.

| Phase | Title | Status |
|---|---|---|
| 353 | The controls window lists controls only: no tutorial switch, no language button | Done |
| 354 | Bigger loose stones and branches, lying on the ground | Done |
| 355 | Every tutorial step that opens a window names its shortcut | Done (PR pending archive) |
| 356 | The tool in the hand, and the hand that strikes | Open |
| 357 | A resource keeps its work: a half-chopped tree stays half chopped | Open |
| 358 | Books leave the technology window | Open |
| 359 | Research feedback beside the button, and no empty Requires line | Done |
| 360 | Bigger ferrita boulders, and stone boulders that look different | Done |
| 361 | Fewer animals in the world | Done |
| 362 | A progress bar for the research under way | Done |

### Next: the ninth playtest set (Phases 365–367)

Filed by the owner on 2026-12-18: the chest window is not useful (an item is put in or taken out by typing its name
and a count); placed benches are coloured boxes; and selecting an empty hotbar box leaves the last item in the hand.

| Phase | Title | Status |
|---|---|---|
| 365 | The chest window: the inventory beside it, items moved by drag and drop | Done |
| 366 | Placed stations with a look of their own | Done |
| 367 | An empty hotbar box is an empty hand | Done |

### Next: the tenth playtest set (Phases 368–381)

Filed by the owner on 2026-12-21 after playing `main`: a pick on a stone boulder asks for a shovel; a stone-shovel dig
fills the pack with soil; the research bar is still missing; the forge looks ugly; the head is too big; creatures die
nose-down; a skinned carcass should show its bones; skinning should be on E; gathered items should show in the chat; a
tutorial step met early gets stuck; the Barber button belongs at the Stylist Bench, the respawn button in the game
options; the bed and benches should be on the world map; earned XP should show; and held tools look clumsy.

| Phase | Title | Status |
|---|---|---|
| 368 | A pick mines a stone boulder | Done |
| 369 | A tutorial step already done is skipped | Done |
| 370 | A shovel digs a handful, not a cartload | Done |
| 371 | E skins a carcass | Done |
| 372 | Every gathered item shows in the chat | Done |
| 373 | A small sign when experience is earned | Done |
| 374 | Respawn moves to the game options | Done |
| 375 | The Barber opens only at a Stylist Bench | Done |
| 376 | Your bed and your benches on the world map | Done |
| 377 | A dead creature lies on its side | Done |
| 378 | A skinned carcass leaves its bones | Done |
| 379 | A smaller head | Done |
| 380 | A forge that looks like a forge | Done |
| 381 | Tools and weapons held the way they are held | Done |

## Phase 225 — The options window

Settings exist in scattered places (language since Phase 131, the tutorial switch since Phase 186,
admin-only tools). They get one window, reachable from the main menu and the Esc menu.

- **Sound**: master, music, effects volume (audio buses).
- **Graphics**: window mode, resolution, VSync, view distance (the near/far ring policy), FPS cap,
  render scale with FSR 2 upscaling (Godot's built-in `Viewport.scaling_3d_mode`), and terrain
  quality (Phase 242's triplanar fallback, Phase 243's LOD rings, Phase 247's ground cover, each
  read once those phases land).
- **Game**: language, tutorial on/off and reset, mouse sensitivity and invert, controls list.
- Saved to the existing user settings file and applied at once. Language follows the CLAUDE.md
  order: saved preference, then OS locale, then `en`.

**Status (2026-11-13): done.** `src/core/game_settings.gd` (spec, validation, save under `options` in
`user://settings.json`, apply) and `src/ui/options_window.gd` (Sound / Graphics / Game tabs), opened from the
main menu and the Esc menu. View distance sets `nihon/graphics/lod_rings`, terrain quality sets
`nihon/graphics/terrain_quality`; render scale and FSR 2 set the root viewport's `scaling_3d_*`; the Music and
Effects buses are created on first use. Only saved options are applied at boot, so a fresh install keeps the
engine's own window and scale. Phase 247's ground-cover option waits for that phase (it adds a `SPEC` entry).

**Acceptance criteria**
- [x] A suite test changes each setting, saves, reloads the settings in a fresh object and reads back the
  same values, and asserts the change was applied (bus volume, `TranslationServer` locale, tutorial
  flag). (`options_tests.gd`)
- [x] A suite test asserts every options label is a key in both `en` and `pt_BR`.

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

## Phase 229 — Skills capped by the gear

- **Fabric first** (separate PR): Phase 227 is parked, so this phase takes over its gear-gated-skills
  part only: every weapon, crafting tool and crafting station gets a `tier` (from `SKILL_TIERS`), each
  combat ability and each recipe a `requiredTier`, with a `tools/check_*.js` that rejects a weapon,
  tool or station with no tier and an ability or recipe with no `requiredTier`. Identity, travel and
  cosmetics stayed in Phase 227 (done since).
  **Done** (the fabric PR, `fabric/gameplay/gear_tiers.js`, `tools/check_gear_tiers.js`): the
  `GearTiers` world system. Equipment carries `tier`, which must be its working part's material tier
  (`materialTiers`: Ashite novice, Ferrite apprentice, Aethermite journeyman, Voidite expert, Veilsteel
  master); each crafting station's item carries `tier` (carpentry bench and forge novice, masonry and
  alchemy benches apprentice, arcane forge journeyman, void-shielded workshop expert, master forge
  master). A recipe's `requiredTier` is at most its highest skill guard and its station's tier, and a
  hand recipe is novice. The tool a recipe uses is set by its station (`stationTools`: forges and the
  masonry bench a hammer, the carpentry bench an axe, the alchemy bench none). **Novice is the floor:**
  empty hands and a missing tool count as novice gear, so every novice recipe and ability needs nothing
  and nothing playable today is lost. Combat abilities are listed per combat skill with their weapon
  categories; an ability's tier is its skill rule's tier (Unarmed: the floor). The validator climbs the
  ladder from bare hands and fails on any recipe no reachable tool and station can make, so two hammers
  join the game: the Ferrite Hammer (apprentice, forge) and the Veilsteel Hammer (master, master forge).
  `abilityGaps` lists the abilities no weapon reaches yet (an expert bow, journeyman and expert shields);
  they stay refused until such gear exists. Refusal keys: `GearTiers.refusals`. With hammers at three tiers only, the
  journeyman arcane-forge and expert workshop recipes need the Veilsteel Hammer a smith makes, so an
  arcanist trades for it or learns smithing; journeyman and expert hammers are later content.
- The weapon, tool, station, ability and recipe tiers load through `GameData`.
- **Combat:** the host decides whether an ability can be used from the skill tier **and** the
  equipped weapon's tier. An ability above the weapon's tier is refused with a localized reason key
  (`combat.refuse.weapon_tier`) and greyed out in the hotbar and skill UI, which show the tier needed.
- **Crafting:** the host decides whether a recipe can be crafted from the crafting skill's tier, the
  tier of the tool it uses (from the crafter's inventory or hand) **and** the tier of the station it
  is crafted at. A recipe above either is refused with `craft.refuse.tool_tier` or
  `craft.refuse.station_tier` and greyed out in the crafting window, which shows the tool or station
  tier needed. The host reads the station's tier from its own placed-structure record, never from the
  client.
- Skill XP still grows with any weapon, tool or station. Only use is capped, so carrying weaker gear
  never loses progress.
- **Done** (the runtime PR): `src/character/gear_tiers.gd` reads the `GearTiers` table from `GameData` (item,
  station, recipe and ability tiers; an item's tier is its own `tier`, else `itemTiers`, else its working
  material's). The runtime had no combat abilities before this phase, so it adds the route they travel:
  `GameBus.ability_intent(ability, instance_id, player_id)` (client → host as the `ability_intent` packet, the
  user bound to the connection) and `ability_resolved`. `CombatWiring.on_ability_intent` checks the skill tier
  (`combat.refuse.skill_tier`) and the wielded weapon's tier (`combat.refuse.weapon_tier`; bare hands and another
  skill's weapon are novice) from the host's own records, tells the user why in their locale, and runs an
  accepted ability as a swing through the plain attack checks (the abilities' own effects are later content).
  A worn-out weapon counts as bare hands, as a worn-out tool does for crafting. A hotbar skill box fires the
  highest ability its skill tier and the wielded weapon both reach at the nearest creature, and is dimmed with the
  refusal in its tooltip when the weapon reaches none (redrawn on `held_item_synced` / `equipment_changed`); the
  skill page lists every ability with its tier and what it needs. `CraftingSlice._check_gear_gate` (after the station gate, in `craft` and `can_craft`) refuses with
  `craft.refuse.tool_tier:<category>:<tier>` (best usable item of the station's tool category, worn or carried)
  or `craft.refuse.station_tier:<type>:<tier>` (the host's own record of the nearby station; stations match by
  exact type and the validator keeps `requiredTier` at or below the station's tier, so this refusal is defensive
  until a station can be made at more than one tier); a novice recipe skips both checks; crafting rows and
  cards carry `required_tier` and `tier_needed`. `I18n.reason_text` renders a dotted reason head as its own key
  and tiers through `ui.tier_*`. Suite `gear_tier_tests.gd` covers the criteria.

**Acceptance criteria**
- A suite test gives a character master Swordsmanship and a novice sword. Novice abilities resolve
  and higher abilities are refused with `combat.refuse.weapon_tier`. With a master sword, all of
  them resolve.
- A suite test gives a character master Smithing. A master-tier recipe is refused with a novice
  hammer at a master forge (`craft.refuse.tool_tier`) and with a master hammer at a novice forge
  (`craft.refuse.station_tier`), and crafts with both at master tier. No materials are consumed by a
  refused craft.
- A suite test: a client that sends an ability intent above its weapon's tier, or a craft intent
  naming a station tier it does not have, is refused by the host. No damage is applied and no item
  is made.
- A suite test: the hotbar and crafting window projections mark an ability or recipe above the
  equipped weapon, held tool or station tier as unavailable and carry the tier needed.
- A suite test asserts the refusal and tier labels are keys in both `en` and `pt_BR`.

## Phase 234 — Boats: crossing lakes, rivers and the sea

Deferred "Fast travel beyond waystones" names roads and boats. With lakes and rivers (Phase 217),
water is now the main obstacle on foot, and ground mounts (Phase 216) refuse it.

- **Fabric first** (separate PR): a raft (wood and fibre, carpentry, early tier) and a boat (planks
  and nails, later tier) as placeable vehicles, with speed on water, seats, durability, the water
  depth each needs, and their recipes and technologies. A `tools/check_*.js` proves the table rejects
  a vehicle with no seats or a speed under swimming speed.
  **Done** (the fabric PR, `fabric/gameplay/vehicles.js`, `tools/check_vehicles.js`): the `Raft` (thornwood
  and duskfiber, carpentry bench at Novice, recipe `RecipeRaft`, unlocked by `TechBasicCarpentry`) and the `Boat`
  (thornwood planks and ferrite nails, recipe `RecipeBoat`, unlocked by the new `TechBoatbuilding`, which needs
  Basic Carpentry and Basic Smithing and has a book, `BookTechBoatbuilding`), plus `FerriteNails` from
  `RecipeFerriteNails` at the forge (unlocked by `TechBasicSmithing`). The `Vehicles` table gives swimming
  2.7 m/s (player base speed times 0.6), the raft 3.6 m/s, 2 seats, 200 durability, 0.3 m draft, and the boat
  6.0 m/s, 4 seats, 800 durability, 0.8 m draft; boarding reach 4 m, structure ownership, mount input, shallow
  ground stops, picking up returns the item. The validator rejects a vehicle with seats outside 1 to 8, a speed
  not above swimming or over 15 m/s, a draft outside (0, 3] m, a non-positive durability, an unknown tier, item,
  recipe or technology, a recipe that does not output the item, a technology that does not unlock it, two
  vehicles sharing an item, a vehicle item with no row, a policy other than the runtime's, and a refusal or label
  that is not a locale key or is missing. The `vehicle.*` label and refusal rows are already in `locale/ui.csv`
  (en and pt_BR), and the item, tech and book names are in `locale/content.csv`. CI runs the check.
  The tier is checked against the recipe's highest skill guard and the durability against the item; heading
  is persisted. The raft, boat and nails have their own shape archetypes (`raft`, `boat`, `nails`) in `tools/gen_item_assets.py`.
- **Runtime:** a vehicle is a world entity placed on water deeper than its draft, owned by the
  player who placed it (structure ownership rules, Phase 205). Mounting reuses the mount flow
  (Phase 216): interact to board, the vehicle moves with the rider's input, dismount on shore. A
  second seat carries a passenger.
- **Authority:** the host moves the vehicle, rate-limits and validates input like a mount, refuses
  boarding from out of reach, and beaches it (stops it) on ground shallower than its draft. A
  client never reports the vehicle's position.
- **Persistence:** a placed vehicle and its durability are saved with the world; picking it up
  returns the item.
  **Done** (the runtime PR): `src/world/vehicle_rules.gd` (reads the `Vehicles` table, water depth),
  `src/world/vehicle_slice.gd` (host-authoritative vehicles: place, board, seats, drive, beach, pick up,
  save data), `src/world/vehicle_wiring.gd` (bus, packets, tick, speed caps, save/load) and
  `src/player/vehicle_input.gd` (a hotbar vehicle item is placed with a left click; E boards or gets off,
  Shift+E picks up). The host drives a vehicle toward its driver's host-known position at no more than the
  fabric water speed and refuses any step onto water shallower than the draft, so it beaches at the shore;
  a rider further than the boarding reach from their seat (walking off on the shore) is taken off. The
  rider's speed cap aboard is the vehicle's speed × 1.25; no client packet carries a vehicle position (a
  forged `vehicle_moved` falls through `_route_c2h`). Vehicles are saved under the world's `"vehicles"` key
  (no format bump: a missing key is no vehicles) with position, heading, durability and owner; picking up
  returns the item with its durability. Positions are WorldPos records (exact far from the origin). Only the
  owner or their clan boards; when the driver leaves, the next rider takes the helm; a downed rider is taken
  off; a rider cannot mount a creature while aboard (`mount.refused.aboard`); the vehicle speed cap holds only
  over water. A packed vehicle weighs nothing in the pack (its hull carries it), so the 120 kg boat can be
  crafted and picked up. Tests: `vehicle_tests.gd`, `vehicle_net_tests.gd`; harness step `vehicle_crossing`
  (the client crafts the raft at a bench, places, boards and crosses a fixture lake the host lays beside the
  rendezvous, since the harness world has no pinned lake there; both peers report the same final position to
  0.1 m, and a forged mid-crossing `vehicle_moved` never makes the host's raft jump). Not built: sinking at
  durability 0, repair, a placement ghost.
- Labels and refusal reasons (`vehicle.refuse.too_shallow`, `vehicle.refuse.full`, …) are `I18n.t()` keys in `en` and
  `pt_BR`.

**Acceptance criteria**
- `npm run validate` and `check-drift` pass; the new check is in CI.
- A suite test places a raft on a lake, boards it, drives it across and asserts it moves at the
  fabric speed and stops at the shore; placing it on dry land or in water shallower than its draft is
  refused.
- A suite test: a passenger boards the second seat and moves with the boat; a third player is
  refused with `vehicle.refuse.full`.
- A suite test saves and reloads a world with a placed boat and finds it at the same position with
  the same durability; picking it up returns the item.
- A suite test asserts every vehicle label and refusal key exists in both `en` and `pt_BR`.
- A net harness step: a client crafts and places a raft, boards and crosses a lake; the host's
  position for it matches the client's within one tick, and a forged position update is ignored.

## Phase 237 — Flight that handles like flight

`PlayerSlice._move` sets horizontal velocity straight from WASD each frame, and Space/Ctrl give a fixed
`AdminRules.FLY_VERTICAL_SPEED`. Releasing a key stops the body at once, pitching the camera does
nothing, and while flying the capsule still runs the stair step-up, the Phase 193 dive guard and the
buried-lift rescue.

- A pure `FlightRules` (new file, `src/player/flight_rules.gd`):
  `step(velocity, wish, look_basis, delta, params) -> Vector3`. W/S push along the camera's forward
  vector **including its pitch**, A/D strafe, and Space/Ctrl add up/down. Velocity eases toward the
  wish with an acceleration and a drag. Default: top speed in about 0.6 s, and a stop from top speed
  in about 1 s with no input. Speeds keep today's scale (`SPEED` × `/speed` × `FLY_SPEED_FACTOR`),
  so the playtest's 90 m/s flight is unchanged.
- While flying, the step-up probe, the dive guard and the buried-lift rescue are skipped. The body
  still collides (`move_and_slide`), and a collision kills only the velocity into the surface.
- Camera: a short follow lag on the pivot, and FOV widened by up to 12° at top speed (eased). The
  camera's height smoothing stays. Both are off in the headless server.
- Leaving flight keeps the current velocity, and gravity takes over from there.

**Acceptance criteria** (done: `src/player/flight_rules.gd`, `src/tests/suites/flight_tests.gd`; the wall/hillside criterion is proved on the pure collision response and a source audit, since `move_and_slide` does not run in the suite)
- [x] Suite tests on `FlightRules.step`: from rest with W held, the body reaches 95% of top speed in
  0.5–0.8 s of steps. With no input it falls below 5% of top speed in 0.8–1.5 s. W with the camera
  pitched 30° up climbs at sin 30° of the speed (±5%). Opposite input reverses smoothly, never in one
  step.
- [x] A suite test flies a body into a wall and a hillside: no step-up lift, no buried-lift jump, and the
  body ends outside solid ground.
- [x] The playtest `flight` step passes at its current floors.

## Phase 238 — One world: a fixed seed, a 2,000 km planet and one continent

**Done.** Runtime landed with the fabric PR (#606): `WorldShape.continent_mask` (open continents only, a land core and a highland ring, deep ocean elsewhere), `TerrainSlice.set_world_circumference` / `adopt_record_circumference` (a record without a circumference reads as 40,000 km with no mask), closed sites never recorded or edited (`in_closed_site`), spawns inside open continents, no seed field in New world, `PlaytestBot.WORLD_SEED` = 238, `WORLDGEN_VERSION` 13, the native chunk builder mirrors the mask (`NativeChunkBuilder` version 9), tests in `one_world_tests.gd`. Re-tune: ridge and massif lattices keep their metre sizes on the small planet (`ridge_cells`, `massif_cells`), massif spawn clearance 40 km, hydrology cells 500 m and 1,000 m (divide 2,000 km). The suite pins a pre-238 world (40,000 km, no mask) for its older goldens; a test of the new planet passes `modern_world`. The playtest passes every step on the fabric seed.

Decided by the owner on 2026-11-10. Every world uses the same seed. The planet is small, a 2,000 km
equator, and only one continent is open at launch; more are opened later as data, so the world grows
with its players. Today `TerrainSlice` draws `randi()` for a new world, the Phase 223 New world dialog
takes an optional seed, `WorldSystem.circumferenceKm` defaults to 40,000, and continents come from
noise everywhere (`WorldShape.continentalness`, `CONTINENT_CELLS` counted across the circumference).

- **Fabric first** (separate PR; landed with `worldSeed` and `continents`, `tools/check_world_shape.js`; `circumferenceKm` moves to 2,000 in the runtime PR because the runtime reads it): `WorldSystem.worldSeed` (an integer), `circumferenceKm` 2,000, and a
  `continents` list. Each continent has an id, a centre (latitude, longitude), a radius in km and an
  `open` flag. At launch the list holds one open continent around the spawn, about 600 km across
  (tuned in the PR), and may list closed sites reserved for later.
- **Re-tune for the small planet**, and record each decision in the field description:
  `CONTINENT_CELLS` (counted across the circumference, so a 16-cell layer is now 125 km), the
  massif clearance around spawn (`MASSIF_SPAWN_CLEAR_M`, 100 km, is now 5% of the equator),
  `ridgeAmplitude`, `spawnMinColonizedDistance`, `oceanShare` and the hydrology cell sizes (Phase 217;
  the river wrap period must still divide the circumference). The open continent must hold at least
  one summit of 8 km or more for the playtest `far_peak` and `tower` steps.
- **One continent:** continentalness is masked by the open continents. Inside one, today's noise is
  kept and eased to the shelf over a rim; outside every open continent the ground is deep ocean.
  Closed sites are ocean too.
- **Room to add continents:** the host never records a chunk inside a closed site (its radius plus
  the rim) and refuses edits and placements there, so opening a site later (set `open`, bump
  `WORLDGEN_VERSION`) changes only unrecorded land, per the stable-world rule. The spawn search and
  the colonized-distance rule look only inside open continents.
- **Runtime:** a new world takes `worldSeed`, the fabric circumference and the continent list, and
  records the seed and circumference in its world record. The New world dialog has no seed field any
  more. `--playtest-seed` and an admin user arg stay as dev overrides. `PlaytestBot.WORLD_SEED`
  becomes the fabric seed, and every playtest step is re-checked on it (spawn, far_peak, pole, travel
  and tower read the world).
- **Saves:** a world created before this phase keeps the seed and circumference in its record, so its
  recorded chunks never move (the stable-world rule). A record without a circumference reads as
  40,000 km with no continent mask. Bump `WORLDGEN_VERSION`, add a history line and update
  `_test_worldgen_golden`.
- With one public seed anyone can compute ore and spawn positions offline. That was already true for
  a known seed in an open-source game. It is accepted, not hidden.
- Update the Deferred fast-travel note: walking around the planet takes about 4.5 days, not 90, and
  the open continent is crossed in about a day and a half.

**Acceptance criteria**
- `npm run validate` and `check-drift` pass. A `tools/check_*.js` rejects a `worldSeed` that is not an
  integer, a `circumferenceKm` that is not positive, a continent list with no open continent, and
  two continents whose areas overlap.
- A suite test creates two new worlds and finds the same seed and the same heightmap for a sample of
  chunks. `TerrainSlice.circumference_chunks()` equals 2,000 km / 32 m (62,500).
- A suite test samples the planet: every sample outside the open continents and their rims is below
  sea level, and most samples in the open continent's core are land.
- A suite test: the host does not record a chunk inside a closed site and refuses an edit there. With
  that site marked open in a fixture, heights change only inside it, and every recorded chunk
  elsewhere is unchanged.
- A suite test: every spawn the search picks lies inside an open continent.
- A suite test loads a pre-Phase-238 world record and finds its own seed, a 40,000 km circumference,
  no continent mask, and its recorded chunks unchanged.
- A menu suite test finds no seed field in the New world dialog.
- The playtest passes every step on the fabric seed.

## Phase 239 — Streaming that keeps up

The window loads a fixed one-chunk lead whatever the speed (Phase 42), and Phase 194 orders the queue
along a fast flyer's lane. The pool runs every core but one all the time (`default_builds_in_flight`).
Attached meshes and collision land on the main thread as whole nodes.

- **Lead by speed:** the prefetch distance grows with the local body's speed (`ceil(speed ×
  LEAD_SECONDS / 32 m)`, capped), and the extra ring is queued only in a cone along the velocity. A
  standing player keeps today's window.
- **Adaptive workers:** the in-flight cap starts at half the cores (at least 2). It rises toward cores
  − 1 while the queue grows or the ground under the body is missing, and falls back after a few
  seconds with an empty queue. Fewer busy cores at rest is what keeps the fans down.
- **Attach budget:** at most `ATTACH_BUDGET_MS` of mesh and collision attach per frame. The chunk under
  a body attaches at once, whatever the budget. Meshes go in through `RenderingServer`
  (`mesh_add_surface_from_arrays`, an instance) instead of a new `MeshInstance3D` per chunk.
- The release build and its measured `flight` numbers come from Phase 248, which runs first: this
  phase's budgets are checked on the editor build as before, and the release numbers are recorded
  beside them.

**Acceptance criteria**
- Suite tests on the pure lead function: 0 m/s gives today's window, 90 m/s gives a deeper lead only
  inside the velocity cone, and the cap holds.
- A suite test on the pure worker-cap function: it rises under a growing queue, falls after the idle
  time, and never leaves [2, cores − 1].
- A suite test attaches 20 built chunks in one tick with the budget set low: only the chunk under the
  body and what fits the budget attach, and the rest attach on later ticks, nearest first.
- The playtest `flight` step: ground under the body in at least as many samples as the current floor,
  and the worker ms per crossing no worse than its budget.

**Implemented** (pure policy in `src/terrain/chunk_stream_policy.gd`; wiring in `chunk_build_queue.gd`): the
lead is `ceil(speed × 1.5 s / 32 m)` chunks, capped at 6, queued in a 45° cone along the body's
velocity; the steady worker cap starts at half the cores and moves once a second inside
[2, cores − 1]; `apply_finished_builds` stops at `ATTACH_BUDGET_MS` (3 ms) except for the chunk under
the body; the ground surface of a chunk is a `ChunkSurface` (RenderingServer mesh and instance) when
`VoxelBuild.render_server_surfaces` is on (the game, not the suite's rigs). The `flight` step is gated
by CI's playtest run; no release-build numbers were recorded in this PR.


## Phase 310 — Durability in the hotbar, and an item's details on right click

Owner's playtest, 2026-11-29: the player should see durability in the hotbar, and an item's details on right click
in the inventory. Durability exists per instance (`get_durability`, `src/inventory/inventory_slice.gd` ~356); the
inventory shows it in the hover tooltip (`src/ui/ui_windows.gd` ~31–34, `src/ui/item_tooltip.gd`), as a tint on worn
items (`src/ui/ui_slice.gd` ~854) and as `[cur/max]` in the text list. The hotbar shows nothing, and right click in
the inventory opens an actions menu (`src/ui/ui_slice.gd` ~870–886) with no details.

- Each hotbar slot holding an item with durability draws a thin bar along its bottom, coloured by the share left
  (green, yellow, red) and hidden at full; a broken item shows a broken mark. The bar follows the instance the slot
  will hold (the one Phase 309 equips).
- Right click on an inventory item opens a details panel next to it: name, icon, category and traits (Phase 296),
  damage, what it can do, durability as a number and a bar, weight and stack count. The actions (drop, split,
  equip…) stay in the same panel, under the details.
- All labels are catalog keys in both locales; numbers are formatted for the locale.

**Acceptance criteria**
- Suite: a hotbar slot with a damaged item has a durability bar whose fill is the share left; a full or
  durability-less item has none; the bar updates when the held item loses durability.
- Suite: right click on an inventory item opens the details panel with its name, durability, traits and actions; the
  panel closes on Esc or a click outside.
- Locale check: every new key is in `en` and `pt_BR`.

**Implemented** (hotbar bar in `src/ui/hotbar.gd`, details popup in `src/ui/item_details_panel.gd`, tests in
`src/tests/suites/item_details_tests.gd`): each box draws a thin bar (green above half, yellow above a quarter,
red below, a full red bar and a ✖ when broken) from `Hotbar.durability_provider`, hidden at full and for items
without durability; it redraws on every `inventory_changed`. Until Phase 309 lands the bar follows the inventory's
worst instance of the item, which is the one that will be equipped. Right click on an inventory item opens
`ItemDetailsPanel` (a `PopupPanel`, closed by Esc or a click outside): name, icon, category, traits, damage,
what it can do, durability as a number and a bar, weight, count, and the action buttons under them. New keys
`ui.detail_*` in both locales.

## Phase 311 — E interacts with the world, and an E shows what it will touch

Owner's playtest, 2026-11-29: a station opens with U; E should be the one key to interact with the world, and the
player should see an "E" over whatever they can interact with. Today only picking up is on E (the `pick_up` action,
Phase 279). U opens the nearest station, or a nearer chest, door or bed; Shift+U picks a lock and Ctrl+U hits it
(`src/player/player_slice.gd` ~533–539). The only prompt is a cursor label for pickup, chop and carcass
(~1371–1392); stations, chests, doors and beds have none.

- One `interact` action on E (an input-map action that replaces Phase 279's `pick_up`; `pick_up_key_tests.gd`,
  the playtest's `_pick_loose` and every label that reads `pick_up` move to `interact`) does what the target offers: pick up a loose
  item, open a station's window, open a chest, open or close a door, use a bed. Shift+E picks a lock and Ctrl+E hits
  it. U is freed. Alt+E still opens the inventory; the equipment toggle stays on T.
- One target at a time: of the interactable things in reach, the one closest to the centre of the screen (the
  smallest angle from the camera's forward ray, among those in line of sight) is the target. E acts on that target
  and nothing else.
- An "E" key prompt is drawn over the target (the key's label from `InputLabels`, so a rebinding shows the new key),
  with the action's name under it ("Open", "Pick up", "Sleep"…, localized). Only the target shows a prompt.
- The tutorial and hints that name U name the `interact` action's key.

**Acceptance criteria**
- Suite: with a station, a chest and a loose item in reach, the target is the one with the smallest angle from the
  camera's forward ray; only it has a prompt; E acts on it; turning the camera moves the target.
- Suite: no `KEY_U` remains in the interaction handlers (a source audit); E in a focused text field does nothing;
  Alt+E opens the inventory and interacts with nothing.
- Suite: Shift+E on a locked chest emits the lock-pick intent and Ctrl+E the hit intent.
- Locale check: every prompt action name is in both locales. Playtest `craft` and `tutorial` steps use the action.

**Implemented** (`src/player/interact_target.gd`, `src/player/interact_input.gd`, tests in
`src/tests/suites/interact_key_tests.gd`, renamed from `pick_up_key_tests.gd`): the input action is `interact` (E;
`pick_up` is gone from `project.godot` and `InputLabels`). Each frame `InteractInput.refresh` gathers the loose
items, crafting stations, chests and doors within 3 m, and the target is the one with the smallest angle from the
camera's forward ray among those in line of sight (a loose item at the feet needs no ray). An `[E]` prompt with
"Pick up" or "Open" (`interact.*` keys, both locales) is drawn over the target alone. E acts on the target: loose
pick, station window, chest or door `use`; Shift+E sends `pick` and Ctrl+E `hit` for a chest or door. The intent
carries the target's `id`; `ChestSlice.resolve` takes it only when that lock exists and is in reach, else the
nearest. U is unbound (and free for hotbar boxes); the tutorial, `chest.none` and `chest.refused.locked` text read the
action's key. The playtest bot presses the `interact` key. Beds have no use action yet, so they are not
candidates.

## Phase 312 — A fight you can read: the creature's HP and the damage dealt and taken

Owner's playtest, 2026-11-29: in a fight the player cannot see the creature's HP, nor whether they are damaging it
at all. The host keeps creature `hp` (`src/creature/creature_slice.gd` ~45); the `combat_hit` packet
(`src/networking/net_packets.gd` ~140, handled at `src/networking/net_session.gd` ~483–494) carries the attacker,
the defender and the outcome, but no damage and no HP, and the client only plays animation and hit-feel
(`src/battle/combat_wiring.gd` ~526–545).

- `combat_hit` carries the damage dealt and the defender's HP share after the hit (host values, in the binary
  format of Phase 256 if the packet is on it).
- A health bar over a creature the player is fighting (hit it, or was hit by it, in the last few seconds) or is
  aiming at, with its name; it hides a while after the fight ends.
- Floating damage numbers at the point of impact: damage the player deals in one colour, damage they take in
  another, a miss or a blocked hit as a localized word, a heavy (stagger) hit larger.
- Shown at the impact time of Phase 287, together with the hit effect. Numbers are formatted for the locale; both
  can be switched off in the options window (keys in both locales).

**Acceptance criteria**
- Suite (host): a landed hit's `combat_hit` carries the damage and the HP share the host computed; a cancelled hit
  sends none (Phase 287).
- Suite: on `combat_hit_synced` the creature's bar shows the synced share and a damage number is spawned with the
  dealt or taken style; the bar hides after the fight timeout; the options switch hides both.
- Net harness step: client A hits a creature and sees its HP share fall; client B in range sees the same bar.
- Playtest `fight` step records the creature's HP share falling to 0.

**Implemented** (`src/battle/fight_readout.gd` the model, `src/battle/fight_hud.gd` the drawing, tests in
`src/tests/suites/fight_readout_tests.gd`): `send_combat_hit` takes the host's damage (`m`) and, for a creature
defender, its HP share (`h`, `BattleSlice.hp_share`); a swing and a miss carry no share, and a cancelled hit sends
nothing (Phase 287). A client relays them as `combat_hit_detail_synced` (clamped, malformed = -1 = unknown), and
`CombatWiring` feeds `FightHud`: a `Label3D` over each creature the player hit or was hit by in the last 6 s,
with its name (`creature.<Id>.name` in `content.csv`) and a coloured block bar, and floating numbers at the
creature (dealt yellow, taken red, a heavy hit larger, `fight.miss` / `fight.blocked` as words, numbers formatted
with `I18n.number`). Options `fight_bars` and `fight_numbers` (Game tab, both locales) switch each half off. The
net harness's `client_attack_lands` also requires the HP share to fall on the client; the harness has one client,
so "client B sees the same bar" is the same AOI broadcast the one client receives. The playtest `fight` step
reads the share fall and then reach 0.

## Phase 313 — One icon per skill: a unique skill wheel, details on right click

Supersedes parts of done phases, by the owner's decision: Phase 271's one node per skill and tier, its name label on
each node and its tier requires-lines; and Phase 272's page opening on selection. Their suite tests change with it.

Owner's playtest, 2026-11-29: the skill window shows the same skill several times. The wheel's data has one node per
skill per tier (`${skill}:${tier}` for five tiers, the `SKILL_TIERS.forEach` loop in
`fabric/gameplay/skill_wheel.js`), and the view labels each node with the skill's name only
(`src/ui/skill_wheel_view.gd` ~2–4, 76, 216), so each skill is five identical buttons. Per-skill icons exist
(`icons/skills/<Skill>.png.raw`, `src/ui/ui_icons.gd` ~6, 18). The skill page (Phase 272) opens on a left click, and
right mouse drag pans the canvas (`src/ui/zoom_canvas.gd` ~104).

- One node per skill on the wheel, an icon only, no name. Its tier is shown on the icon (a ring or pips), and the
  wheel keeps Phase 271's layout: shared skills in the centre, each skill toward its professions, the more advanced
  and unique ones further out. Lines join a skill to the skills it requires; what each tier unlocks moves to the
  skill's page.
- Every skill has its own icon, and no two skills share one. Missing icons get distinct placeholders (generated per
  skill: shape and colour from the skill's family); the production art is filed as a `project-nihon-assets` phase when this one starts.
- Right click on a skill (a press and release with no drag, so panning still works) opens its page (Phase 272): its
  name, tier, XP, what it unlocks. Hovering shows the name as a tooltip. A left click selects it.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; the validator rejects a wheel with two nodes for one skill and two skills
  with the same icon key.
- Suite: the wheel view builds exactly one button per skill, each with that skill's icon and no text label.
- Suite: every skill has an icon placeholder at its key, and the keys are unique.
- Suite: a right click without drag on a skill opens its page; a right drag pans and opens nothing.

## Phase 314 — The selected hotbar item is the hand on both sides

Owner's playtest, 2026-12-06: in the tutorial's chop step, with a stone axe placed in the hotbar and selected, the
work bar still says the tree is cut with bare hands. With a pick selected, mining rock says "Precisa de uma picareta
na mão para minerar rocha" (`hold.needs_pick`). Phase 309 made the selected hotbar item the held item, but the hand
is read from two sources:

- The work bar's label (`src/player/work_hold.gd` ~383, fallback `work.tool.hands`) and the pick check
  (`src/terrain/voxel_edit.gd` `needs_pick` → `_held_pick`, and `src/core/work_host.gd` ~74) go through
  `inventory.held_for_work`, whose `hand_resolver` is `HeldItemWiring._hand_of_owner`
  (`src/character/held_item_wiring.gd` ~70). On the host it reads `_held[pid]`; on a client it reads the avatar
  (`GearTiers.wielded`), which changes only when the host echoes a `held` packet. If that echo does not reach the
  selecting peer itself, the client keeps bare hands.
- The host refuses a `held_item_intent` for an item not yet in the pack and clears the hand, and nothing holds it again
  when the item arrives later (`_recheck` only clears). Placing the axe in the box and then crafting or picking it up,
  or a rate-limited intent, leaves the box selected and the hand empty.

What changes:

- One source for the hand: the host's held state. The host syncs the holder's own held item to its own peer (not only
  to the AOI of others), and the client's `hand_resolver` reads that synced value, never the avatar's mesh.
- A selected box whose item enters the pack later is held at that moment (on the host, from the pack change); a
  deferred intent is applied on the next tick and synced.
- The work bar names the held tool the host will use for that action; the tutorial's chop and mine checks read the
  same resolver.

**Done (PR #823).** The host syncs each holder's own hand to its peer (`held_own`); a client's `hand_resolver` reads it
(`HeldItemWiring._own_hand`); a selected item entering the pack later is held at that moment, and a rate-limited
intent is applied on the next tick. Tests: `held_item_tests.gd`, `networking_tests.gd`, harness step `pick_mines_rock`.

**Acceptance criteria**
- Suite: select a box holding a stone axe on a client: after the host's sync, `held_for_work("fell")` on the client
  and on the host both return the axe, and the work bar label is the axe's name, not `work.tool.hands`.
- Suite: select an empty box, then add a stone pick to it: the host holds the pick without a new intent, and
  `needs_pick` is false on both sides.
- Suite: a rate-limited selection is applied on the next host tick.
- Harness: a client selects a pick box and mines rock; the host accepts the hold, and no `hold.needs_pick` reaches the
  client. Playtest `tutorial` and `mine` steps stay green.

## Phase 315 — Tools go in the hand slot

Owner's playtest, 2026-12-06: dragging a pick onto the hand slot of the Character window does not equip it. The drop
check (`src/ui/ui_sheet_hud.gd` `slot_accepts_drop` ~321) requires `EquipmentRules.slot_of(id) == slot`, which reads
the item's `equipmentSlot`; since Phase 295 only `veilsteellongsword` has one (`MainHand`), so picks, axes, shovels and
every other hand item are refused. A drag from the hotbar (`kind == "hotbar"`) is always refused.

- The fabric derives each item's slot from its `equipmentCategory` (hand categories — tools, weapons — go to
  `MainHand`, shields to `OffHand`, …), so no hand item lacks a slot; the validator rejects an equipment category with
  no slot. Fabric PR first, then the runtime PR.
- The hand slot accepts a drop from the bag and from the hotbar. Equipping through the hand slot and selecting the item
  in the hotbar are the same act: the item becomes the held item (Phase 314's host state), and the hotbar selection
  moves to its box if it has one.
- A refused drop shows why (`equip.refused.<reason>`, both locales) instead of doing nothing.

**Done (fabric: PR #825; runtime: this PR).** `EquipmentRules.slot_of` falls back to the item's category slot
(`Equipment.categories[..].slot`), `CharacterSlice._equipment_def` reads it, so every hand item equips in `MainHand`
(shields `OffHand`). The hand slot takes a drop from the bag and from the hotbar (`UiSheetHud.slot_receives`);
a drop that does not fit is refused with `equip.refused.<not_item|not_equipment|wrong_slot|not_in_bag|no_character>`
(toast, both locales). Equipping into a hand slot emits `held_item_intent` and moves the hotbar selection to the
item's box, so it is the same act as selecting it. Tests: `p315:` in `ui_tests.gd`.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; `tools/check_equipment.js` (or the existing equipment checker) proves the
  validator rejects a hand category with no slot.
- Suite: every item with a hand `equipmentCategory` has `slot_of == "MainHand"`.
- Suite: dropping a stone pick from the bag and from the hotbar onto the hand slot equips it, and
  `held_for_work("mine")` returns it on host and client.
- Suite: dropping a chest armour on the hand slot is refused with a localized reason; locale check passes.

## Phase 316 — The crafting window opens with Alt+C

Owner's playtest, 2026-12-06: crafting opens with Alt+H; C is what a player looks for. Alt+C is free
(`window_shortcut_tests.gd` lists C as unused).

- `src/ui/window_shortcuts.gd` `TABLE`: crafting moves from `KEY_H` to `KEY_C`; H is freed.
- Every hint, tooltip and tutorial line that names the crafting shortcut reads it from the table (no literal "H").

**Done.** `WindowShortcuts.TABLE` has crafting on `KEY_C`; H is free. The tutorial's crafting step names the shortcut
(`{2}` in `tutorial.crafting.body`, from `WindowShortcuts.label_of`). Tests: `_test_crafting_alt_c` in
`window_shortcut_tests.gd`.

**Acceptance criteria**
- Suite: Alt+C opens and closes the crafting window; Alt+H opens nothing; the shortcut table has no duplicate key.
- Suite: a source audit finds no hard-coded `Alt+H`/`KEY_H` for crafting; the tutorial's crafting hint shows Alt+C in
  both locales.

## Phase 317 — A focused window owns the input (done)

Built: `UiSlice.focused_window` / `focus_window` / `clear_window_focus`, `PlayerSlice.window_focus_hold` (read by `world_input_allowed()` and `keys_live()`), `UiSlice.window_primary_action`, the title bar's `focused` meta and gold title, `src/tests/suites/window_focus_tests.gd`, and the `craft` playtest step crafting with Space.

Owner's playtest, 2026-12-06: with a window open, Space still jumps, the mouse wheel zooms the camera, E interacts with
the world, and so on. The only gate on world input is `PlayerSlice.world_input_allowed()` (`src/player/player_slice.gd`
~345: frozen, creation, pause, `TextFocus.is_typing()`); `UiSlice.any_window_open()` is read only by Esc and close-all.
Jump is polled (~371, fly ~1034), the wheel zoom is in `_unhandled_input` (~493), E at ~538.

- A window focus model: opening a window or clicking inside one focuses it; clicking the world, right-click look or
  closing the window returns focus to the world. The focused window is drawn as such (title bar highlight).
- While a window has focus, world input is off: movement, jump, fly, wheel zoom, E/interact, hotbar digits, attack and
  work. `world_input_allowed()` gains the window-focus check, and every world input (polled or event) goes through
  it. Esc and the Alt+letter window shortcuts still work.
- Space is the window's primary action: a window may declare one (crafting: craft the selected recipe through
  `craft_selected()`; others later); Space with no primary action does nothing. Buttons that keep focus must not make
  Space press them twice (the craft button gets `FOCUS_NONE` or the primary action consumes the event).
- The wheel scrolls the focused window's list if it has one, and never zooms the camera.

**Acceptance criteria**
- Suite: with the crafting window focused, Space crafts the selected recipe once and the player does not jump; wheel
  does not change the camera distance; E emits no interact intent; WASD does not move.
- Suite: after clicking the world (or closing the window), Space jumps and the wheel zooms again.
- Suite: a source audit: every world-input read in `player_slice.gd` and `interact_input.gd` is behind
  `world_input_allowed()`.
- Suite: opening a window or clicking inside it sets it as the focused window and clicking the world clears it; the
  focused window's title bar carries the highlight style flag (the look itself is checked by the `craft` step's
  screenshot, not by a human).
- Playtest `craft` step crafts with Space in the focused window.

## Phase 318 — Loose stones and branches by biome, at new spots each time

Owner's playtest, 2026-12-06: stones and branches lie at the same places very often, and the same in every biome.
`LooseItemSlice.item_at(seed, tx, tz)` (`src/world/loose_item_slice.gd` ~180) is a pure hash of the world seed and a
4 m tile: kind, spot and regrowth are fixed, so a taken item comes back at exactly the same spot. Density reads only
the newcomer grounds (`newcomergrounds.tres`: 0.35 inside, 0.02 outside), never the biome. The desert has no trees
(`TREES_BY_BIOME` has no Desert entry, `desert.tres` `treeDensity = 0`).

- Fabric (its own PR first): each biome gets a loose-item table — density per kind (stone, branch, later others) — and
  branches lie only within a radius of a tree (a branch falls from a tree). The desert gets a sparse dry desert tree
  (a new tree species with its placeholder model) and no stones or branches except branches beside dry trees. Bare
  rock biomes favour stones; forests favour branches. The newcomer grounds stay a multiplier, so the tutorial still
  finds both near the spawn.
- Every new player-facing name (the dry tree, any new loose kind) goes through `I18n.content` / `I18n.t` with keys in
  both `en` and `pt_BR` (Phase 267 catalog); the locale check covers them.
- Runtime: the item for a tile reads the biome table and the nearby trees. A taken item regrows at a new spot: the
  regrowth draws a fresh position (and kind) from a per-tile counter kept in the save, so no spot repeats; positions
  are host-chosen and synced as today.
- If initial placement changes world-gen output, bump `TerrainSlice.WORLDGEN_VERSION` and its golden values (loose items
  are not chunk-recorded terrain, so recorded chunks keep their ground).
- Related open issues, folded in when this phase touches the same code: #634 (the taken/regrow state is not saved, so
  every picked item returns at once after a host restart, which this phase's saved per-tile counter replaces; a
  refused pick gives no reason) and the `loose_item_slice.gd` read-budget and redraw items in #801, #789 and #786.

**Fabric half done (this PR).** `fabric/gameplay/loose_items.js` (`LooseItems`: per-biome density and stone/branch weights, branch
radius), validated at load, `tools/check_loose_items.js` with its CI step; the Desert gets `treeDensity` 1 for the sparse dry
tree. Pending (runtime PR): the dry tree species and placeholder model with its `I18n.content` name, the runtime reading the
table and nearby trees, regrowth with a saved per-tile counter, the `WORLDGEN_VERSION` bump if placement changes, and the suite
criteria below.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; a `tools/check_loose_items.js` (with its CI step in `.github/workflows/ci.yml`) proves the
  validator rejects a biome with no loose-item table and a branch weight in a biome with no tree species.
- Suite: over a sample of desert tiles away from dry trees there are no stones or branches; beside a dry tree there are
  branches; in a forest branches outnumber stones and every branch is within the radius of a tree.
- Suite: take an item, let it regrow 20 times: no two regrowths share a spot; the counter survives a save/load.
- Suite: the newcomer grounds still yield at least one stone and one branch within the tutorial's reach of spawn.
  Playtest `gather` and `tutorial` steps stay green.

## Phase 319 — Terrain cleanup sweep: ground cover, the planet bake, the drawn-ground probe and the chunk cache (done)

**Built.** #779: `GroundCover.ground_cover_for` takes the chunk's ring distance and plans nothing past the fade
(`GroundCoverRules.ring_in_range`, also on the build worker), one shared material per kind, a fade margin and
`VISIBILITY_RANGE_FADE_SELF` on each band, `GroundCoverRules.layer_share` (barycentric blend of every layer weight, at
least `MIN_LAYER_SHARE`), `GameSettings.ground_cover_metres` ("normal" is the fabric base, choices from the table),
`cellTiles` removed from the fabric. #761: `TerrainSlice.set_world_seed(..., async_bake)` / `begin_bake_async` run the
bake on a `BakeJob` worker and fire `bake_adopted` (the client's snapshot handler awaits it); the x-seam wrap
(`_test_bake_wraps_seam`, bake version 18) and the baked river surface against the baked ground
(`_test_bake_runtime_carve`, `_test_bake_hydrology`) were already built with Phases 232 and 302 and keep their tests.
#787: `DrawnGround.surface_at` reads a 128 m cell index rebuilt on `ChunkSurface.generation`, far LOD surfaces hold no
vertex grid (`probe` false, tested), `CameraClearance.voxel_length` keeps its tile runs for `KEEP_MS`. #759: the mesh
key folds a digest of the mesher scripts and terrain materials (`DiskChunkCache.mesher_digest`, no `MESHER_VERSION`),
`probe` answers from the key index and the scanned entry table (`region_probes`), `_scan` runs on a worker
(`async_scan`), `encode` and `gen.write` run on cache workers (`flush_gen_write`), the crowd `combat_hit` rate is
tested, `chunk_manager.gd` lost its joined line, and `playtest_bot.gd` / `net_harness.gd` gave steps to
`playtest_mount.gd`, `playtest_harvest.gd`, `net_harness_damage.gd` and `net_harness_gesture.gd` and lost their `;`
joins (audit test). Left as is, with reasons: `_has_placed` scans runs only on a build that already walks them (worker),
the region file's `remove` rewrites a tail only at the byte cap, the coarse seam strips and the shared gather helper
stay as they are (worker-side cost, no measured budget breach), and the mesh key still omits a guessed neighbour map.

Filed by autopilot on 2026-12-08 to bring the open `autopilot-followup` issues back under the debt cap of 10 (13 open
on that day). Four terrain review leftovers, every item resolved (fixed, or closed with a test or a comment that
records why it stays):

- **#779 (ground cover, Phase 247):** plan ground cover on the build worker or skip chunks beyond the fade
  (`voxel_build.gd` `build_chunk`); one cached `ShaderMaterial` per kind instead of per-instance sway uniforms; a fade
  margin on the cover bands; `game_settings.gd` derives the `ground_cover` choices from `GROUND_COVER` and reads the
  fade base from the fabric; implement or remove the unused `cellTiles` and the stale "pool" wording; the material
  filter reads every layer weight at the tuft, not the nearest vertex's dominant one.
- **#761 (planet bake, Phase 245):** `TerrainSlice.set_world_seed` bakes off the main thread behind the Phase 302
  progress screen; the baked river surface takes its macro height from the bake; `PlanetBake._fill`, `_steepest` and
  `erode` wrap in x like the rest of the planet. Changing bake output bumps `WORLDGEN_VERSION` (history line, golden
  values) and is gated by the chunk record version (stable-world rule).
- **#787 (drawn-ground probe, Phase 305):** `DrawnGround.surface_at` indexes surfaces by chunk key instead of walking
  the `drawn_ground` group per query; far LOD `ChunkSurface`s drop their vertex grid (or build it only near the
  player); `CameraClearance.arm_length` keeps its tile-run cache across frames while the camera stays in one tile.
- **#759 (terrain, disk cache, combat, line cap):** the meshing, chunk disk cache (encode and `gen.write` in the
  worker, an in-memory key index for `probe`, no main-thread `_scan`, a digest of the mesher scripts and material
  table in `key_of` instead of the hand-bumped `MESHER_VERSION`) and coarse-seam items; the crowded-fight
  `combat_hit` rate check; the `chunk_manager.gd` one-line cleanup; `playtest_bot.gd` and `net_harness.gd` each lose a
  step to its own file and their `;`-joined statements are unpacked.

**Closes:** #779, #761, #787, #759

**Acceptance criteria**
- #779: suite tests that a chunk beyond the cover fade plans no ground cover on the main thread, that cover of one kind
  shares one material, and that a tuft is not placed where the dug or edge layer weight exceeds its filter;
  `npm run validate` / `check-drift` pass with `cellTiles` removed or read.
- #761: suite tests that `set_world_seed` returns before the bake finishes and the world waits on it, that a river cell
  beside the x seam continues across it, and that the baked river surface sits within its tolerance of the baked
  ground; `_test_worldgen_golden` updated with the bump.
- #787: suite test that `surface_at` returns the same surface as the group walk on a sample of points, and that a far
  LOD surface holds no vertex grid.
- #759: suite tests that `DiskChunkCache.key_of` changes when a mesher script digest changes, that `probe` answers from
  the key index without the region lock, and that a crowd of 8 attackers stays inside the `combat_hit` rate limit;
  `playtest_bot.gd` and `net_harness.gd` are under 2,800 lines and no line in them joins statements with `;`
  (an audit test enforces both).
- The headless suite is green on both boot paths, `tools/net_harness.sh` passes and the playtest `walk`, `flight` and
  `revisit` steps stay inside their budgets.

## Phase 321 — The creature you aim at shows its health, and the fight readout tells the truth (done)

Phase 312 shows a bar only over a creature the player has hit or been hit by: its spec also asked for the creature
the player is *aiming at*, which needs the host to say a creature's HP share without a hit. Its review (#813) found
the rest of the readout's loose ends. This phase finishes both.

- Aiming: the client sends a rate-limited `aim_target` intent (the creature under the crosshair, at most a few per
  second, only on change); the host checks range and line of sight like an attack, and replies to that peer only
  with the creature's HP share and its updates while the aim holds. Nothing is broadcast; an out-of-range or unknown
  target gets no reply. The bar shows without a fight timeout while aimed, and the fight timeout applies after.
- The #813 items: erase `_hp_state` / `_max_hp_state` on despawn; drop a killed creature's bar at once; never snap a
  positive hit to 0.0 (it reads as Blocked); snap on the host before its local call so host and client show the same
  figure; `local_key` from `_wire_key`; a creature's damage to a player goes only to the involved peer; guard
  `fight_hud.free()`; skip a frame when a creature's position cannot be resolved instead of forgetting its bar; a bar
  glyph the default font covers; the playtest `fight` step reads the share after the first hit through a setter.
- Any new player-facing string goes through `I18n.t()` with keys in both locales.

**Done.** `aim_target` intent (client → host, `CombatWiring.poll_aim` four times a second, only on change): the host
answers that peer alone with `aim_share` (`on_aim_target_intent`: live creature in reach, 200 ms per player, else
nothing), and the bar (`FightReadout.on_aim`) shows with no fight timeout while the aim holds. The #813 items: HP
records erased on `creature_despawned`; a kill drops the bar; `NetPackets.wire_damage` never rounds a positive hit to 0
and the host reads the same snapped figures; the local key comes from `_local_wire_key`; a creature's damage on a player
goes in a `combat_dmg` packet to the struck peer only (the area packet carries none); `fight_hud.free()` guarded; an
unresolved position skips the frame; the bar uses ASCII `[###---]`; the playtest reads the share through
`BattleSlice.set_hp`. Tests: `fight_readout_tests.gd`, `combat_net_tests.gd`, harness step `client_aim_share`.

**Closes:** #813

**Acceptance criteria**
- Suite (host): an `aim_target` intent for a creature in range answers the asking peer only with its share; one out of
  range, behind a wall or unknown answers nothing; more than the rate limit per second is dropped (trust boundary).
- Suite: the aimed creature's bar shows its share with no hit, and hides after the fight timeout once the aim moves off.
- Suite: one test per #813 item that is code (despawn erases state; kill drops the bar; a 0.04 hit is sent as > 0;
  host and client figures equal; creature-to-player damage reaches only the involved peer; an unresolved frame keeps
  the bar; the glyph is in the default font).
- Net harness step: the client aims at a creature without attacking and receives its HP share.
- Playtest `fight` step green; the headless suite green.

## Phase 322 — Fishing: a rod, open water and a catch (done)

Deferred since 2026-11-14 ("Fishing and Farming join with their systems"): the gathering category of Phase 274 has no
Fishing skill because nothing in the world can be fished. Rivers and lakes exist (Phases 217, 232, 245), and Phase
295's equipment categories give a natural home for a rod. Two PRs, like Phase 318: the fabric first, then the runtime.

- Fabric: a `rod` equipment category (one hand, the hand slot of Phase 315) and a `fish` work in `WORK_TRAITS` (rod
  only, no bare hands); a wooden rod recipe from branches and fibre at the early tier; fish items (a few species by
  water kind: river, lake, sea; edible, cookable through the existing food rules); a `Fishing` gathering skill with
  its XP curve and tier bonus (`yield`) in `work.js`; fishing work times and a sound event. A validator rule and a
  `tools/check_fishing.js` (with its CI step) prove it rejects a fish with no water kind and a fishing way without a rod.
- Runtime: with a rod in the hand, E on water within reach casts (host-validated: the target is water per
  `Hydrology`, within reach, the rod is held); after a host-chosen wait a catch is rolled from the water kind's table
  and the Fishing tier, added to the pack and granted Fishing XP through `WorkSkills.grant`. Rate-limited like every
  work intent. The hand item and its clips follow Phase 314's single hand state.
- The equipment hand-slot leftovers of PR #828 (#830), since the rod is a new hand-slot category: the
  `EquipmentRules.slots()` and `_category_slots` caches keyed on table readiness and the explicit item table; a
  distinct toast key for an apply failure; the wrong-slot toast names the localized slot; the slot drag uses
  `slot_accepts_drop`; equipping the main hand with no hotbar box does not let the hotbar override the hand.
- The tutorial gains no step; names and toasts are in both locales (`I18n.content` / `I18n.t`).

**Closes:** #830

*Shipped as one PR (fabric and runtime together). #830's hand-slot leftovers had already landed in #843, with their tests in `equipment_trait_tests.gd`; this phase relies on them and adds none.*

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; `node tools/check_fishing.js` passes in CI.
- Suite (host): a cast with a rod at water in reach yields a fish of that water kind and Fishing XP; a cast without a
  rod, at dry ground, out of reach or over the rate limit yields nothing and the asking peer gets a reason key.
- Suite: Fishing's yield bonus raises the expected catch at a higher tier (seeded rolls); `WorkSkills.UNWIRED` stays
  empty (the grant-site audit covers `fish`).
- Suite: one test per #830 item (cache rebuilt after the table loads; the two toast keys; the drop cursor on a refused
  item; the hand kept after equipping with no hotbar box).
- Net harness step: the client casts at water and receives the catch in its pack.
- The headless suite is green on both boot paths.

## Phase 327 — The Game options tab fits the screen, and the controls window opens from it (done)

Owner's playtest: Esc > Options > Game makes the screen too big and shows the controls below its buttons. The controls
window (Shift + ?) has a "restart tutorial" button; the owner wants that action only in the options, so the same
information is not in two windows. The controls window also needs a better look.

- The Game tab lays out inside the window size budget of Phase 328, in a scroll container if needed, so every button
  is visible at 1280×720. The controls list is not in this tab.
- The Game tab gains one "Controls" button that opens the existing controls window. Opening it closes the options
  window (Phase 328).
- The controls window loses its "restart tutorial" button. The restart action stays in the Game tab, and nowhere else.
- The controls window is tidied: action and key in two columns, grouped by category, using the same font and spacing as
  the rest of the UI. Its rows are generated from the input map, not typed by hand.
- Labels go through `I18n`.

**Acceptance criteria**
- Suite: at 1280×720 every control of the Game tab is inside its window and the window is inside the viewport; the
  controls list is not a child of the Game tab.
- Suite: the Controls button opens the controls window and closes the options window.
- Suite: the restart-tutorial action is reachable from the Game tab, and the controls window's node tree has no such
  control (source audit).
- Suite: every input-map action has a row in the controls window; a test fails if one is missing.
- Whether the controls window looks better is a visual judgement: filed as a GitHub issue (see the PR).

## Phase 329 — Grass stops reflecting light like water

Owner's playtest: the grass ground reflects light, so it looks like water.

Grass is not a separate material: it is layer 0 of the triplanar terrain shader (Phase 242,
`src/terrain/terrain_material.gdshader`, layers from `fabric/world/terrain_materials.js`). The shader never sets
`SPECULAR` (Godot's default 0.5 applies), and its `ROUGHNESS` is sampled per pixel from each layer's roughness map
(`textures/terrain/grass_roughness`). Low values in that map, or the default specular, make grass glossy. The first step
measures which: the mean of the grass roughness map, and a render with specular forced to 0.

- Fabric: the `terrain_material` entity gains a `roughnessMin` (a floor on the sampled roughness) and a `specular`
  value, per layer. Grass sets the matte floor and a low specular; the other layers keep values that change nothing
  until the owner tunes them. Generated resources match.
- Runtime: the terrain shader takes both as per-layer uniforms, writes `ROUGHNESS = max(sampled, floor)` blended by
  the layer weights, and writes `SPECULAR` from the blended specular, on the full and the low path. If the measurement
  shows the grass roughness map itself is wrong, the placeholder map is fixed too (and the production map gets an issue).
- Water is not a terrain layer and is not changed.

**Acceptance criteria**
- `npm run validate` and `check-drift` pass.
- `tools/check_terrain_materials.js` (in CI; the spec called it `check_ground_material.js`) fails when a `terrain_material` has `specular` outside 0–1, a `roughnessMin`
  outside 0–1, or when the grass layer's `roughnessMin` is below the matte minimum.
- Suite: the terrain material built from the fabric passes the grass layer's `roughnessMin` and `specular` to the
  shader's per-layer uniforms; the shader source writes `SPECULAR` and clamps `ROUGHNESS` by the floor on both paths
  (source audit).
- Suite: the water material's values are unchanged (a golden test).
- Whether the grass looks like grass is a visual judgement: filed as a GitHub issue.

## Phase 333 — Follow-up burn-down under the debt cap (done)

Filed by autopilot on 2026-12-15: 15 `autopilot-followup` issues were open (cap 10), so Phase 332 could not start.
Every item of six issues is resolved (fixed, or kept with a reason recorded on the issue):

- **#874 (windows, Phase 328):** the phase index is sorted; `WindowStyle.CHROME_H` / `CHROME_W` are derived from named
  `PAD`, `SEPARATION` and `TITLE_BAR_H`, which `_build_window` also uses (test reads the built margins); the one-open audit
  is a whole-file regex that finds exactly one `visible = true` site, inside `open_window`.
- **#849 (fishing):** `FishingRules.catch_of` takes an independent bonus roll for the yield tier; `_kind_along` samples
  every half metre, so a 1 m river is found. The harness slowness is left to the CI perf work (PR #877).
- **#846 (combat aim):** an aim inside the 200 ms window is kept (one slot per peer, dropped on disconnect) and answered
  once the window passes; aim and attack share a host-side line-of-sight check (`CombatWiring.line_clear`, 0.5 m steps
  over column runs); the playtest `fall_to_zero` retries until the bar reads zero (at most 20 rounds).
- **#789 (drawn ground):** `ChunkSurface.ground_at` returns nothing while its worker index is pending (no main-thread
  wait); a second `setup` orphans the pending job and frees the old RIDs, reaped at once and on delete; `DrawnGround`
  guards `index_pending` with `has_method` and `height_at` shares `height_in`; loose-item draw reads continue the next
  frame within the per-frame budget. The rare `edit remesh` flake was not reproduced (kept).
- **#646 and #634:** already fixed on main (#751 forage grant and yield bonus; Phase 267 item names; persisted
  `looseTaken`; refusal keys to the asking peer). The newcomer-ground prime stays on the main thread: cached per seed,
  10–21 ms once per world.

**Acceptance criteria**
- The full suite passes; each fixed item has a registered test named with its issue number.
- At most 10 `autopilot-followup` issues are open when the PR merges.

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

## Phase 332 — Books move to a Writing Station (done)

Owner's playtest: the technology window lists books with a write button. Pressing it says "Voce precisa estar na estação
certa para escrever isto" without naming the station. Books leave that window. Writing gets its own window, opened at a
Writing Station the player builds.

- Fabric first (separate PR): a `writing_station` structure with a build recipe at the tier the owner picks in the PR
  (early by default), and a station-work entry for writing. Each book names the station it is written at. The station's
  name and the "needs station" text are content keys.
- Runtime: the technology window shows books read-only. No write button; each book names the station that writes it,
  localized. The Writing Station window opens with E at a built station. It lists the books the character knows, with
  a write action.
- Writing is a host-timed work, like crafting. It consumes the book's inputs and yields the written book item. The host
  checks the station is in reach and the book is known.
- A refusal names the station through its key ("needs the Writing Station"), not a generic message.

**Acceptance criteria**
- `npm run validate` and `check-drift` pass; `tools/check_writing_station.js` (in CI) rejects a book whose station is not
  a defined structure.
- Suite: the technology window has no write action (source audit).
- Suite (host): writing a book at a station in reach consumes the inputs and yields the book; out of reach, or with no
  station built, the reason key names the Writing Station.
- Suite: the Writing Station window lists only the books the character knows, and the list is rebuilt when one is learned.
- Suite: every new key exists in both `en` and `pt_BR`.
- Net harness step: a client writes a book at a station and receives it.

## Phase 335 — Terrain and loose items cleanup sweep: the chunk cache, the drawn ground and loose items (done)

Filed by autopilot on 2026-12-16. Four review leftovers share the same code: the disk chunk cache and the planet bake
(`disk_chunk_cache.gd`, `terrain_slice.gd`, `chunk_build_queue.gd`), the drawn-ground probe (`drawn_ground.gd`,
`chunk_surface.gd`, `tree_ground.gd`, `camera_clearance.gd`) and loose items (`loose_item_slice.gd`). Every open item of
the four issues is resolved: fixed with a test, or kept with a reason recorded on the issue and in this section.

- **#841 (PR #840, cache and bake):** a build id baked into `mesher_digest` for exported builds and the digest warmed at
  boot, not at the first dispatch; a cancel in `PlanetBake.ensure` so `_exit_tree` does not block quit on an orphaned
  bake; a cover plan queued on a worker for a chunk built past the fade, and cover planned when the ring shrinks into
  range; the second `RegionLayerFile` header read inside the cache mutex; `bake_progress()` routed to the loading UI and
  `_snapshot_serial` bumped at the top of every snapshot call; the crowd rate-limit test counting real `combat_hit`
  packets; `GROUND_COVER_CHOICES` derived from `GROUND_COVER`; the `tile_runs_at` dead branch and the edit-blind tile
  runs in `CameraClearance`; `ChunkSurface.generation` bumped in `shift_scene`; the `Lambda capture ... was freed`
  errors at suite exit gone (`DiskChunkCache` teardown joins or drops its async lambdas); the empty stored heightmap's
  producer found, or the guard kept with a test and the reason recorded.
- **#786 (PR #783, drawn ground):** a test that loose item draw height follows the drawn mesh; handlers connected in
  `_enter_tree` where they are disconnected in `_exit_tree` (`TreeGround`, `LooseItemSlice`); `is_inside_tree()` guards
  in `logical_rect` / `replace_under`; `height_at` reuses the `surface_at` sample; `TreeFall` starts from
  `TreeGround.drawn_pos`; `_on_ground_drawn` redraws only when the surface overlaps the draw area; the overlap case of
  the camera sphere cast; the dead `camera_arm_length` code removed; the wrong docstrings fixed. Index-by-chunk items
  are kept with a reason unless the playtest budget shows their cost.
- **#836 (PR #835, loose items):** tree changes detected by a `TreeSlice` version counter (no `_trees.size()` compare,
  no per-frame signature) and only tiles near the changed chunk invalidated; branch existence derived from the
  deterministic tree spawn on both sides; `_item_now` reads the biome at the item's own position; generation eviction
  from an ordered structure; the placement seed versioned so old saves' `looseTaken` ids keep pointing at the same
  items; `apply_gen` of an evicted tile redraws it; the newcomer test uses the real tree source.
- **#801 (PR #800, loose items drawing):** `_continue_reads` stops at the budget before calling `height_fn`; nothing is
  queued in `_unread` without a valid `height_fn`; a test pins the fill-slope intent in `build_fill_mesh`. The Perf and
  `stress_clan` items are checked against the current nightly: closed with the run that passes, or kept with the log.

**Outcome (autopilot, 2026-12-16).** Fixed with a registered test named with the issue number: #841 build id in
`mesher_digest` (warmed at boot), bake cancel (`PlanetBake.ensure(cancel)`, `BakeJob.cancel`), cover planned when the ring
shrinks into range, the `_scan` header read under the cache lock, the snapshot serial, `ChunkSurface.generation` bumped
in `VoxelSlice.shift_scene`, the edit-blind and dead-branch tile runs in `CameraClearance`; #786 the loose item draw height
follows a moved surface, `ground_drawn` connected in `_enter_tree`, `is_inside_tree()` guard, `height_at` one sample,
the camera overlap case, the dead `camera_arm_length`, the docstrings; #836 branch existence is the tree slice's pure
per-chunk roll (`tree_count_for`, so host and client agree whatever trees each has loaded; `tree_proximity.gd` removed),
`_next_gen` judges the tile as it will be, the placement version is saved (`loosePlacement`), the `TreeSlice` version
counter test; #801 the guards and tests, the fill slope pinned by `DistantTerrain.lattice_slope_deg`.
**Kept, with the reason:** `GROUND_COVER_CHOICES` stays a literal (a GDScript `const` cannot call `keys()`; a test holds
it equal to `GROUND_COVER.keys()`); the cover plan of a cache hit already in range stays on the main thread (a worker
path is a new job); `bake_progress()` stays a read-only projection (the boot screen polls the job snapshot directly,
`bake_boot.gd`); the two `Lambda capture ... was freed` lines print on this box only after the suite, right after the
listening host fails to bind port 7777 (held by the live server); a filtered run never prints them and CI binds the port,
so the CI grep is the check; the cover plan of cache hits stays on the main thread; the empty
stored heightmap's producer is still unknown, its consumers are guarded and tested; `TreeGround.replace_under` and
`ChunkSurface` full arrays for LOD need no index until tree and surface counts grow; the crowd test's packet count needs
the networking slice (the net harness covers the wire); the Perf workflow items of #801 (wan_bad, playtest p95 gates)
are red on the scheduled run of 2026-12-15 and predate this phase: they need a CI-log investigation of their own.

**Closes:** #841, #786, #836, #801

**Acceptance criteria**
- #841: each fixed item has a registered test named with the issue number (cache digest with a build id, bake cancel
  returns before the job ends, snapshot serial, cover planned in range, `GROUND_COVER_CHOICES` derived); the suite's
  output has no `Lambda capture at index 0 was freed` line (checked by the CI grep).
- #786: a suite test moves a drawn surface and asserts the loose item's draw height follows it; a slice removed and
  re-added still re-places (test); every other item fixed or recorded.
- #836: suite tests: a tree in and a tree out in the same frame invalidates the tiles; host and client agree on a
  branch with different loaded-tree sets; a save made before the change keeps its taken items taken.
- #801: suite tests: `_continue_reads` calls `height_fn` at most budget times; a redraw without `height_fn` leaves
  `_more_to_read` false.
- The headless suite is green on both boot paths; `tools/net_harness.sh` passes.

## Phase 336 — The friends list: kept across restarts, online at a glance, a whisper away (done)

Phase 330 records an accepted friend request on both characters in host memory only (`FriendSlice.friends_of`), and
its source says the list is a later phase; #888 kept friendships on disconnect for this phase to persist. A player has
no way to see who their friends are, whether they are online, or to stop being someone's friend.

- Persistence: friendships are saved with the character's record on the host (`PersistenceSlice`, schema bumped with a
  migration that reads old saves as no friends) and restored on load; both sides of a friendship are written together,
  so a crash between them leaves no one-sided friend.
- Host projection: `FriendSlice.list_for(party)` returns, per friend, the display name, online or offline and, when
  offline, the last-seen time; the host syncs it to the owning peer only (on join, on a change, on a friend's
  connect/disconnect), never another player's list.
- Unfriend: an intent from the owner removes the friendship on both characters and tells the other side if online;
  rate-limited and validated like every social intent (the target must be a current friend).
- A Friends window (a dock entry and a shortcut in `controls_rows()`, following Phase 328's one-window rule): the list
  sorted online first, with Whisper (opens chat with the Phase 204 whisper command filled for that friend) and Remove
  (a confirm). Every label, the empty-list text and the last-seen time go through `I18n.t()` with locale-formatted time.
- A friend coming online or going offline shows a toast to the other side (a key + the name), off in settings.

**Acceptance criteria**
- [x] Suite (host): an accepted friendship survives a save and load on both characters; a save from before this phase
  loads with an empty list; the two-sided write leaves no one-sided friend if the second write fails (fault injected).
- [x] Suite (host): `list_for` marks a connected friend online and a disconnected one offline with a last-seen time; the
  sync reaches only the owner's peer (packet capture in the test).
- [x] Suite (host): an unfriend removes both sides; an unfriend of a non-friend, or over the rate limit, is refused with a
  reason key.
- [x] Suite: the Friends window lists online friends first, Whisper fills the chat input with the whisper command, the
  window obeys `UiSlice.open_window`; every new key exists in `en` and `pt_BR`.
- [x] Net harness step: two clients become friends, one disconnects and the other's list shows it offline; after an
  unfriend both lists are empty. (`friends_list_offline`: the harness runs one client process, so the host's own player
  is the other side; its synced list is checked as well as the host projection.)
- [x] The headless suite is green on both boot paths.

## Phase 337 — Keep your player key: back it up, restore it, and the legacy id only to its own host (done)

Since Phase 228 a player is the key in `user://identity/player_key.json`; losing the file "means a new player on every
host" (`player_key.gd`), and moving to another machine has no supported path. The client also puts its cached
pre-228 id in every `key_proof`, so a malicious host could bind that account to its own key on the original host (#863).

- Backup: the options window's Game tab gains Back up key and Restore key. Backup writes one file (to a path the player
  picks in a file dialog) holding the key sealed with a passphrase: PBKDF2-HMAC-SHA256 over the passphrase (a random
  16-byte salt, the iteration count stored in the file and at least 200,000), AES-256-CBC from Godot's `AESContext`,
  then an HMAC-SHA256 over the header and ciphertext (encrypt-then-MAC, a separate derived key). The file has a version
  and the key's fingerprint in clear so a restore can say whose key it is before asking for the passphrase.
- Restore: reads the file, checks the MAC before decrypting, shows the fingerprint, and replaces the current key only
  after a confirm; the replaced key is moved aside (`player_key.json.replaced-<unix time>`, owner-only) as an unreadable
  key is today, never deleted. A wrong passphrase, a tampered file or an unknown version is refused with a reason key.
- #863: the cached pre-228 id is stored with the fingerprint of the host that minted it (`save_client_identity` gains
  it; an old cache with no fingerprint is bound to the first host whose fingerprint was recorded for it, or kept
  unbound and sent nowhere); `_answer_key_challenge` sends `legacy_id` only to that host.
- The sealing code lives in one helper (`src/networking/key_backup.gd`) with no UI, so the suite drives it directly.
  All texts are keys in both locales.

**Closes:** #863

**Outcome (autopilot, 2026-12-17).** `KeyBackup` + `key_backup_ui.gd` + the `options.key.*` catalog keys; `save_client_identity(id, host_fp)`, `NetSession.legacy_id_for`. An old cache with no fingerprint stays unbound and is sent to no host (there is no known-hosts store to bind it from). Tests: `key_backup_tests.gd` and the extended `_test_client_answer`.

**Acceptance criteria**
- Suite: a backup made and restored with the same passphrase gives the same seed and fingerprint; a wrong passphrase,
  one flipped ciphertext byte, a flipped header byte and an unknown version are each refused with their reason key and
  leave the current key in place.
- Suite: the backup file contains no byte run of the seed (source and output audit), and the iteration count below the
  floor is refused on restore.
- Suite: a restore moves the old key aside, owner-only, and the next `load_or_create` returns the restored key.
- Suite (#863): a `key_proof` to a host whose fingerprint differs from the minting host carries an empty `legacy_id`;
  to the minting host it carries the id; an old-format cache loads without error.
- Suite: every new key exists in `en` and `pt_BR`.
- The headless suite is green on both boot paths; `tools/net_harness.sh` passes.

## Phase 338 — Farming: tilled soil, seeds and a harvest

Deferred since 2026-11-14 ("Fishing and Farming join with their systems"); Fishing joined in Phase 322 and
`gathering.js` still says "Farming joins with its system". Two PRs, like Phase 322 was planned: the fabric first,
then the runtime.

- Fabric: a `hoe` equipment category (one hand, the hand slot of Phase 315) and a `till` work in `WORK_TRAITS`; a hoe
  recipe at the early tier; a `crop` entity (seed item, produce item, growth stages, stage length in in-game days from
  the world clock of Phase 54, the biomes and soil materials it grows in); three starting crops whose seeds come from
  wild plants (a seed drop in the loose items or harvest tables of the biomes that grow them); produce edible or
  cookable through the existing food rules; a `Farming` gathering skill with its XP curve and tier bonus (`yield`);
  work times and sound events. A validator rule and `tools/check_farming.js` (with its CI step) reject a crop with no
  biome, a seed with no source and a stage length of zero.
- Runtime: with a hoe in the hand, E on soil in reach tills it (host-validated: soil material per the fabric, not
  claimed by another clan, reach, the hoe held; an edit like a dig, so it follows the stable-world rule); with a seed
  in the hand, E on tilled soil plants it. The host advances growth from the world clock (no per-frame work: a stage
  is computed from the planting time), syncs the stage to peers in range, and saves crops with the region store.
  A ripe crop harvested with E yields produce and seeds rolled with the Farming tier and grants XP through
  `WorkSkills.grant`. Placeholder meshes per stage in `assets/` (the placeholder rule).
- The tutorial gains no step; every name and toast is a content or UI key in both locales.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; `node tools/check_farming.js` passes in CI.
- Suite (host): tilling with a hoe on soil in reach succeeds; without a hoe, on rock, on another clan's ground, out of
  reach or over the rate limit it is refused with a reason key.
- Suite (host): a planted seed reaches each stage at the in-game time the fabric gives (clock injected) and a save and
  load keeps the stage; harvesting an unripe crop is refused; a ripe one yields produce, seeds and Farming XP, and a
  higher tier raises the expected yield (seeded rolls); `WorkSkills.UNWIRED` stays empty.
- Suite: every crop's stage meshes have placeholders at their keys (asset audit).
- Net harness step: a client tills, plants, the host clock is advanced, and the client harvests the produce into its pack.
- The headless suite is green on both boot paths.

## Phase 340 — Fighting teaches: combat skills earn XP, and every skill's XP source is audited (done)

Filed by autopilot on 2026-12-16. Every runtime XP grant goes through `WorkSkills.grant` from the `WORK` table in
`fabric/gameplay/work.js`, and that table has no combat row: Swordsmanship, Shieldcraft and Unarmed are read
(`combat_wiring.gd` `_skill_tier_of` gates Phase 229's abilities) but nothing ever grants them, so every ability above
novice is out of reach except through character import or an admin grant. The same is true of 13 more skills (see
341–343); this phase adds the audit that keeps it from happening again.

- Fabric: a `combat` block in `WORK` mapping each melee equipment category to its skill (sword, longsword, knife →
  Swordsmanship; bare hands → Unarmed; shield worn in the off hand → Shieldcraft), with XP per landed hit scaled by the
  target creature's level band and a kill bonus; a per-target cap (XP from one creature instance stops after its kill
  or after N hits, whichever is first) so a creature that cannot die is not a farm. A validator rule (in
  `tools/check_work.js`, with its CI step) rejects a category with no skill,
  a skill that is not a combat skill and a zero or negative XP.
- Runtime (host only): the impact that resolves a hit on a creature (`combat_round_resolved` / the impact queue) grants
  the wielder's skill through `WorkSkills.grant` with the fabric row; a kill adds the bonus; a hit taken by a player
  wearing a shield with wear left grants Shieldcraft. Hits on other players, on a creature inside a newcomer ground
  the attacker is not new to, and refused or rate-limited swings grant nothing. A client never reports its own XP.
- The skill-XP source audit: a suite test walks every skill entity in `fabric/gameplay/skills/` and fails unless it is
  granted by a `WORK` row the runtime wires (the existing `WorkSkills.UNWIRED` check) or listed in a new fabric table
  `SKILLS_WITHOUT_SOURCE` with a reason and the phase meant to add its source. The table starts with the skills 341–343
  have not reached yet and every later phase removes its rows; a listed skill that gains a source fails the test until
  the row is removed.
- The skill page (Phase 272) shows how a combat skill is earned, from a content key per row, in both locales.

**Acceptance criteria** (done: `fabric/gameplay/work.js` `COMBAT` and `SKILLS_WITHOUT_SOURCE`, `tools/check_work.js`,
`src/battle/combat_xp.gd`, `src/tests/suites/combat_xp_tests.gd`, `src/tests/net_harness_combat_xp.gd`; inside a newcomer ground the
XP is paid only while the skill is at novice, the reading of "a newcomer ground the attacker is not new to")
- `npm run validate` / `check-drift` pass; the new validator check rejects its three bad tables in CI.
- Suite (host): a landed sword hit on a creature grants Swordsmanship by the fabric row; bare hands grant Unarmed; a
  kill adds the bonus once; a hit on a player, a refused swing and hits past the per-target cap grant nothing; a
  client-side grant call does nothing (`is_authoritative` false).
- Suite (host): a hit taken while a shield with wear left is worn grants Shieldcraft; a broken shield grants none.
- Suite: a character granted enough Swordsmanship XP for apprentice passes the Phase 229 ability gate that refused it
  before (end to end through `on_ability_intent`).
- Suite: the skill-XP source audit passes, and fails (fixture) for a skill with neither a wired row nor a
  `SKILLS_WITHOUT_SOURCE` entry, and for a listed skill that is granted.
- Net harness step: a client fights a creature to the kill and its synced Swordsmanship XP rises by the expected amount.
- The headless suite is green on both boot paths; every new key exists in `en` and `pt_BR`.

## Phase 341 — Eating, drinking and cooking: food and potions do something

Filed by autopilot on 2026-12-16. The fabric has food and potions (`FieldRations` and `AlchemyPotion` in
`items/food.js`, the three fish of Phase 322, which are "edible, and good cooked"), Alchemy recipes grant XP for
brewing potions, and Phase 338's crops are to be "edible or cookable through the existing food rules", but no runtime
code eats, drinks or cooks anything: no use intent, no effect, no cooking recipe. A catch or a potion is only weight.

**Done (2026-12-22).** `Consumables` (`fabric/gameplay/consumables.js`, checked by `tools/check_consumables.js` in CI)
gives each edible item its effect, its cooldown and what a spoiled one does. A raw trout, carp or mackerel cooks into
one `CookedFish` (18 health against 4 or 5 raw) at a hearth; the recipes come with Basic Carpentry and the `cooking`
domain trains Alchemy. The host's `ConsumableSlice` checks the rate, the body, the pack and the cooldown, takes one
unit and heals or poisons the body it simulates; a heal over time ends on death and nothing is saved. A player eats with
E when nothing else is in reach and the selected hotbar box holds food, or with Use on the item. A heal at full
health is refused and the food kept. Stacked items carry no per-unit condition yet, so no food in a pack can be
spoiled and no potion broken in play: those rules are in the table and tested, and wait for that condition. The HUD's status line
counts a running effect down. Stamina and void resistance have no runtime system, so those recipes are listed with the
reason; no shipped item has a `regen` effect yet, but the factor is applied to rest. Harness step: `eat_cooked_fish`.

- Fabric: a `consumables` table (`fabric/gameplay/consumables.js`): per edible item its effect (`heal` an amount, or
  `heal_over_time` an amount over seconds, or a `regen` factor on the Phase 159 rest regeneration (`GestureRules.regen_amount`) for a duration), a
  shared cooldown per effect kind (the potions brewed by `RecipeHealthPotion`, `RecipeStaminaPotion` and
  `RecipeVoidResistPotion` included; an effect with no runtime system yet, such as stamina or void resistance, is listed
  in the table with a reason instead of a made-up effect), and what a spoiled or broken item does (refused for food; the poison the
  `AlchemyPotion` rule names, as a damage over time, for a broken potion). Cooking recipes at the hearth station
  (raw fish → cooked fish with a better effect; rations from grass and duskfiber already craftable stay as they are)
  with a `cooking` craft domain mapped to an existing skill row or listed in Phase 340's `SKILLS_WITHOUT_SOURCE` table
  with a reason. Sound events for eat and drink. A validator rule and `tools/check_consumables.js` (in CI) reject an
  edible item with no effect, an effect on a non-edible item, a zero duration and a cooking recipe whose station is
  not a hearth.
- Runtime: `src/inventory/consumable_rules.gd` (pure: the effect of one use from the fabric row, the item's condition
  and the cooldown state) and a host `use_item_intent` (hotbar: the selected item's use key; inventory: a Use entry on
  right click): the host checks the item is in the user's pack, edible, not on cooldown, rate-limited like every
  intent, consumes one unit with `consume_items`, applies the effect to its own health record and syncs health; the
  client shows a toast from a key. An effect over time ends on death and is not saved across a restart (stated in the
  rules).
- The fight HUD shows an active effect's remaining time (key + locale-formatted seconds).

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; `node tools/check_consumables.js` rejects its four bad tables in CI.
- Suite: `consumable_rules` gives each fabric row's effect; a spoiled food is refused with its key; a broken potion
  applies the poison; a second use inside the cooldown is refused.
- Suite (host): a use intent for an item not in the pack, a non-edible item, over the rate limit or from a dead
  character is refused with a reason key and consumes nothing; an accepted one removes exactly one unit and raises
  health by the fabric amount (capped at the maximum); a heal over time ends on death.
- Suite (host): cooking a raw fish at a hearth gives the cooked fish; away from a hearth it is refused with the
  Phase 332 station refusal pattern.
- Net harness step: a hurt client eats a cooked fish and its synced health rises; a second bite inside the cooldown is
  refused.
- The headless suite is green on both boot paths; every new key exists in `en` and `pt_BR`.

## Phase 342 — Exploring, trading and leading earn XP: Navigation, Cartography, Trade and Leadership

Filed by autopilot on 2026-12-16. Four more skills are read or shown but never granted. Leadership is the worst case:
`ProposalSlice.can_form_guild` gates guild formation on an apprentice Leadership tier that no player can reach. Trade's
tier sets the broker fee (`TradeSystem.brokerFee`), so every player pays the novice fee for ever. Navigation and
Cartography have no source at all, and the explored-chunk set is client-only (`revealed_store.gd`), so it cannot be
the host's record.

- Fabric: `WORK` rows for `discover` (Cartography: the first time a character's authoritative position enters a coarse
  discovery cell, e.g. 256 m), `voyage` (Navigation: per kilometre crossed driving a Phase 234 vehicle, capped per
  in-game hour), `trade` (Trade: a completed trade or a market sale, with a per-partner daily cap so two friends
  trading one stone back and forth earn little) and `lead` (Leadership: a clan member recruited, a proposal of the
  character's ratified). Each row has its cap in the fabric; the validator rejects a row with no cap.
- Runtime (host): a per-character discovered-cell set kept with the character record (bounded, persisted with a schema
  bump and a migration that starts old saves empty) and fed from the host's own positions, never from the client's
  revealed set; vehicle distance from the host's mount simulation; `trade_completed` and `market_listing_purchased`
  grant Trade to both sides / the seller; `proposal_ratified` and clan joins grant Leadership to the proposer / the
  inviter. All through `WorkSkills.grant`. The four skills leave Phase 340's `SKILLS_WITHOUT_SOURCE` table.
- Exploit closes: no Cartography from a teleport, a waystone jump or a respawn into a never-visited cell (only walked,
  ridden or flown entry counts); no Trade XP from a trade whose two sides are the same player's characters (same key
  fingerprint); no Leadership XP for a recruit who leaves and rejoins within the cap window.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; the validator rejects a row with no cap (CI check script).
- Suite (host): walking into a new discovery cell grants Cartography once; re-entering, a waystone jump and a respawn
  grant none; the set survives a save and load, an old save loads empty, and the set's size is bounded.
- Suite (host): a vehicle voyage grants Navigation per kilometre up to the cap; walking grants none.
- Suite (host): a completed trade grants Trade to both sides; a second trade with the same partner past the daily cap
  and a trade between two characters of one key grant none; a market sale grants the seller.
- Suite (host): a ratified proposal grants its proposer Leadership; enough Leadership makes `can_form_guild` true end
  to end; a leave-and-rejoin recruit grants nothing the second time.
- Suite: the Phase 340 audit passes with the four skills removed from `SKILLS_WITHOUT_SOURCE`.
- The headless suite is green on both boot paths; every new key exists in `en` and `pt_BR`.

## Phase 343 — Bows that shoot: arrows, a host-simulated flight and Archery XP

Filed by autopilot on 2026-12-16. A bow is an equipment category (`equipment.js`: two-handed, `Piercing`), but "a bow
has no melee chain of its own yet; struck with, it swings one-handed (ranged fire is its own system)". Archery's tier is
in the combat rules (`combat.js`: accuracy, critical chance, wind) and nothing grants it. Two PRs: the fabric first,
then the runtime.

- Fabric: an `Arrow` item (recipe at the carpentry bench from a branch and a loose stone, stackable) and a `ranged`
  table: per bow tier the draw time, the arrow speed, the maximum range, the damage multiplier, the gravity drop, the
  wind factor `combat.js` already describes and the Archery XP row (per hit, kill bonus, per-target cap like 340).
  A validator rule and `tools/check_ranged.js` (in CI) reject a bow tier with a zero speed, a range past the host's
  interest radius and a missing XP row.
- Runtime: `src/battle/projectile_rules.gd` (pure: an arrow's position at time t from origin, aim, speed and gravity,
  and the first creature capsule or terrain cell the segment between two ticks crosses) and a host `fire_intent`
  (aim direction only; the host takes the origin from the shooter's authoritative position, checks the bow is held
  with wear left, an arrow is in the pack, the draw time has passed and the rate limit, then consumes the arrow and
  steps the projectile on its tick). A hit goes through the existing damage and impact path; a miss drops nothing
  (arrows are spent). Archery XP through `WorkSkills.grant`; Archery leaves `SKILLS_WITHOUT_SOURCE`. Clients draw the
  arrow from a synced `projectile_spawned` (origin, velocity, server time), interpolated, never deciding a hit.
- The bow's held clip draws and releases; a placeholder arrow mesh in `assets/` (the placeholder rule); fire and hit
  sound events; the hold-to-draw bind in `controls_rows()`.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; `node tools/check_ranged.js` rejects its three bad tables in CI.
- Suite: `projectile_rules` gives the analytic position at t; a segment through a creature capsule hits it; one through
  a terrain cell first stops at the ground; past the maximum range it ends.
- Suite (host): a fire intent with no bow, no arrow, before the draw time or over the rate limit is refused with a
  reason key and consumes nothing; an accepted one consumes one arrow; a client-sent origin is ignored (the host's
  position is used); a hit deals the fabric damage and grants Archery once per hit up to the per-target cap.
- Suite: the arrow placeholder exists at its key (asset audit); the Phase 340 audit passes with Archery removed.
- Net harness step: a client shoots a creature with a bow, the host resolves the hit and the client's synced Archery XP
  and the creature's health change.
- The headless suite is green on both boot paths; every new key exists in `en` and `pt_BR`.

## Phase 344 — Moderation: kick, ban by key, mute, and an audit log

Filed by autopilot on 2026-12-17. A host has admins (`ChatSlice.is_admin`, the admins file) and admin commands
(`ChatCommands.ADMIN_COMMANDS`: `say`, `tp`, `bring`, `give`, `kill`, `weather`, `time`, `speed`, `fly`, `heal`,
`regen`), but no way to remove a disruptive player: no kick, no ban, no mute. With public servers (Phase 298) and
keypair identity (Phase 228) a ban can finally be bound to something a player cannot change by renaming.

- Fabric: a `moderation` table (`fabric/gameplay/moderation.js`): the commands (`kick`, `ban`, `unban`, `mute`,
  `unmute`, `bans`), the duration grammar (`30m`, `12h`, `7d`, `perm`) with its maximum, the ban-list and audit-log
  bounds, and the locale keys for every refusal and notice. A validator rule and `tools/check_moderation.js` (in CI)
  reject a duration unit not in the grammar, a zero or negative bound and a command with no usage key.
- Runtime (host): `src/admin/moderation_rules.gd` (pure: parse a duration, decide whether a ban or mute is active at
  a time, choose what a ban binds: the key fingerprint of the target's account, plus the legacy id for a pre-228
  account) and `src/admin/moderation_store.gd` (the ban and mute lists in the save, written through `SaveTxn`, bounded,
  expired entries dropped on load). `/kick <name> [reason]` disconnects the peer with a reason key; `/ban` kicks and
  refuses every later join by the same key fingerprint at the challenge-response step, before any intent is accepted,
  with `moderation.refused.banned` and the remaining time (locale-formatted on the client); `/mute` drops the target's
  plain chat and whispers on the host (the muted player is told once, with the remaining time). An admin cannot ban or
  mute another admin or themselves. Every moderation action is appended to a bounded audit log
  (`user://server/moderation.log`, JSON lines: time, actor, action, target fingerprint, duration, reason).
- `/help` lists the new commands for admins only; usage lines are keys in both locales.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; `node tools/check_moderation.js` rejects its three bad tables in CI.
- Suite: `moderation_rules` parses every grammar form, refuses an unknown unit and a duration past the maximum, and
  answers active/expired correctly around the boundary.
- Suite (host): a non-admin `/kick`, `/ban` or `/mute` is refused and changes nothing; an admin banning another admin
  or themselves is refused; a ban survives a save and load; an expired ban is dropped on load; the ban list and the
  audit log never exceed their bounds.
- Suite (host): a banned key is refused at the join challenge and no intent from that peer is accepted; a renamed
  character of the same key is still refused; another key on the same machine is not.
- Suite (host): a muted player's plain chat and `/msg` reach nobody; `/unmute` restores them; a mute expires on time.
- Net harness step: an admin client bans a second client, which is disconnected and refused on reconnect with the
  banned key; `/unban` lets it in again.
- The headless suite is green on both boot paths; every new key exists in `en` and `pt_BR`.

## Phase 345 — Blocking players and letters to offline friends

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

## Phase 346 — Rebind every control from the controls window

Filed by autopilot on 2026-12-17. Phase 327 made the controls window a generated two-column list
(`InputLabels.controls_rows()`), and the hotbar (Phase 196) and the gesture wheel (Phase 159) can already take a new key,
but every other action in `project.godot`'s input map is fixed (`input_labels.gd`: "rebindable later from an options
window"). Players on other keyboard layouts (AZERTY, ABNT2) cannot move comfortably.

- `src/ui/input_binds.gd` (pure): the default binds read from `project.godot`'s input map at boot, the player's
  overrides from `user://settings.json` (`input.binds`), the merged map, and a conflict check (a key already bound to
  another action in the same context is refused with a key naming the other action, unless the player confirms a
  swap). Reserved keys (Esc, the hotbar's `RESERVED_KEYS`) cannot be taken. Applying writes through
  `InputMap.action_erase_events` / `action_add_event` once, at boot and on change, so every reader of the input map
  (and `InputLabels.action_keys`) follows without its own code.
- The controls window: each row gets a Change button that waits for the next key or mouse button (Esc cancels), a
  Reset button per row and a Reset all; the Phase 196 hotbar rebind and the gesture key move into the same store so
  there is one place the binds live. Labels that name a key (tutorial, toasts, tooltips) re-render on change.
- Gamepad binds stay as they are (out of scope; stated in the file).

**Acceptance criteria**
- Suite: `input_binds` merges defaults and overrides; a conflicting bind is refused with the other action's key; a
  swap moves both; a reserved key is refused; an override for an action that no longer exists is dropped on load
  without error.
- Suite: after a rebind, `InputLabels.action_keys` and every `controls_rows()` entry for that action name the new key,
  and `is_bare_action_press` answers for the new key and not the old one.
- Suite: binds survive a settings save and load; Reset all restores the `project.godot` defaults; the old hotbar and
  gesture settings keys migrate into `input.binds` once.
- Suite: no new hard-coded strings (the Phase 148 literal audit passes); every new key exists in `en` and `pt_BR`.
- The headless suite is green on both boot paths.

## Phase 347 — World backups: rotating snapshots, a verified restore, and an integrity check at boot

Filed by autopilot on 2026-12-17. A save is written atomically (`SaveTxn`: temp file, `.bak`, journal, recovery), so a
crash mid-write is safe, but there is only ever one generation of the world: a bad admin command, a griefer's night or
a bug that writes wrong data is permanent. The only copy the server ever keeps aside is the regions folder
`/regenerate` moves away (`AdminWiring._move_regions_aside`).

- `src/persistence/backup_rules.gd` (pure: which snapshots to keep from a list of timestamps under a policy of N
  hourly, N daily and N weekly; the snapshot folder name from a time) and `src/persistence/backup_store.gd` (host:
  copy the save's player, account, settlement and region files into `<save dir>.backups/<stamp>/` (beside the save dir, so worlds never share snapshots) after a
  completed autosave, never during a `SaveTxn`, off the main thread for region files, with a manifest of every file's
  size and SHA-256; then prune by policy). The policy and the disk cap are server settings (`--backup-policy`,
  defaults in the file) with a refusal to start a snapshot that would pass the cap.
- `--restore-backup <stamp>` (a boot flag, dedicated server only): verifies the manifest, moves the current save aside
  like `/regenerate` does, copies the snapshot in and boots; a manifest mismatch refuses the restore and changes
  nothing. `--list-backups` prints the snapshots with their sizes and whether each verifies.
- At boot the host checks each player and account file parses and each region file's header is valid; a broken file
  is reported with its path and, when a verified snapshot has the same file, the log names the restore command.
  It never repairs silently.
- An admin `/backup` command takes a snapshot now (rate-limited); its reply is a key.

**Acceptance criteria**
- [x] Suite: `backup_rules` keeps exactly the policy's hourly, daily and weekly picks from a fixture of timestamps and
  never deletes the newest snapshot.
- [x] Suite (host, temp dir): a snapshot after an autosave copies every save file and its manifest verifies; a snapshot is
  not taken while a `SaveTxn` journal is in flight; pruning respects the policy and the disk cap.
- [x] Suite (host, temp dir): restoring a snapshot gives back byte-identical files and moves the current save aside; a
  snapshot with one altered byte fails verification and the restore changes nothing.
- [x] Suite (host): the boot integrity check reports a truncated player file and a region file with a bad header, and
  names the newest verified snapshot holding it.
- [x] `tools/net_harness.sh` or a boot check in CI: `--server -- --list-backups` exits 0 on an empty save.
- [x] The headless suite is green on both boot paths; every new key exists in `en` and `pt_BR`.

## Phase 348 — Creatures keep hours: day, night and dusk activity

Filed by autopilot on 2026-12-17. The sun follows the world clock (`WeatherWiring.apply_sun`, `WorldClock.sun_elevation_at`)
and spawns follow the season (`CreatureSlice.season_spawn_multiplier`, fabric `seasonSpawn`), but every creature spawns
and behaves the same at noon and at midnight, so night is only darker. The fabric already describes creatures that react
to the day-night cycle (`creatures/twilight.js`) without any runtime reading it.

- Fabric: an `activity` field per creature (`diurnal`, `nocturnal`, `crepuscular`, `always`; default `always` so no
  creature changes unless its file says so) and per activity a spawn multiplier curve over the sun's elevation, plus an
  aggression-radius factor for nocturnal hunters at night. The temperate, twilight, volcanic and void creatures get
  values that fit their descriptions. A validator rule and `tools/check_creature_activity.js` (in CI) reject an unknown
  activity, a negative multiplier and a curve that is zero at every elevation.
- Runtime (host): `src/creature/activity_rules.gd` (pure: the spawn multiplier and the aggression factor for an
  activity at a sun elevation) multiplied into `spawn_for_chunk` next to the season multiplier, from the host clock at
  the chunk's latitude (never the client's). A creature whose hours end while no player is within its interest
  radius is despawned like an unobserved chunk's creatures; one in view walks to cover (the existing flee path) and
  despawns out of sight, so nothing pops away on screen. Tamed creatures and mounts are exempt.
- The day-night freeze behaviour `twilight.js` describes is either implemented through `activity_rules` or its
  description is changed in the fabric, so no description promises behaviour the runtime lacks.
- `WORLDGEN_VERSION` is not bumped (spawns are not world-gen); the stable-world rule is untouched.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; `node tools/check_creature_activity.js` rejects its three bad tables in CI.
- Suite: `activity_rules` gives each activity's multiplier at noon, dusk and midnight from the fabric curve; `always`
  is 1 at every elevation.
- Suite (host): with the clock set to noon, a nocturnal-only fixture chunk spawns none of its nocturnal packs and a
  diurnal one spawns at its full chance; at midnight the reverse; a tamed creature is never despawned by its hours.
- Suite (host): a creature whose hours end with no player in range is despawned; one in a player's view is not
  despawned on the spot.
- Playtest bot: the gated steps keep their verdicts on the pinned seed (the bot's clock is fixed, or its creature
  counts are re-checked in the PR).
- The headless suite is green on both boot paths.

## Phase 349 — Accessibility: interface scale, sound captions and colour-safe markers

Filed by autopilot on 2026-12-17. The options window (Phase 225, Game tab since Phase 327) has graphics, audio and
language settings but nothing for a player who cannot read small text, cannot hear, or cannot tell red from green.
Every sound already goes through one call (`Sound.play`, `src/audio/sound_player.gd`, with a `trace` for tests),
so captions need no per-system work; the fight readout (Phase 312/321), the friends list's online dot (Phase 336)
and the health and stamina bars all pick their colours in code.

- **Interface scale.** A `nihon/ui/scale` setting (0.75–2.0, step 0.25, default 1.0) in the Game tab, saved with the
  other settings and applied through the root window's `content_scale_factor`, so every window, the HUD and the
  tutorial panel scale together. Phase 328's "windows fit the game window" clamp runs on the scaled size: at 2.0 in a
  1280×720 window no window is cut off.
- **Sound captions.** A `nihon/ui/captions` toggle (off by default). When on, a caption strip lists recent sounds the
  listener can hear: each fabric sound event gains an optional `caption` content key (`caption.<event>`, in both
  locales; footsteps and UI clicks have none and are never captioned) and a direction arrow (left, right, behind) from
  the emitter's position relative to the camera. Captions of one event merge with a count, fade after a few seconds,
  and at most five show at once. `tools/check_sounds.js` rejects a caption key missing from either locale column.
- **Colour-safe markers.** A `nihon/ui/palette` setting (`default`, `deuteranopia`, `protanopia`, `tritanopia`) read by
  one `src/ui/ui_palette.gd` (pure: role → colour) that the health, stamina and creature HP bars, damage numbers,
  the friends list's online dot and the trade and friend request cards ask instead of hard-coded colours. Each
  palette's roles that must be told apart (hostile/friendly, damage dealt/taken, online/offline) differ by a
  minimum contrast checked in the suite, and every role is also told by shape or text (an icon or a label), not by
  colour alone.
- Every new label is a UI key in `en` and `pt_BR`; the dedicated server and headless boots build no caption strip.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; `node tools/check_sounds.js` rejects a caption key missing from a locale
  (its check script proves it).
- Suite: the scale setting saves, reloads and sets `content_scale_factor`; at every scale step in a 1280×720 window
  each window's rect fits the visible area (the Phase 328 clamp test, run per scale).
- Suite (through `Sound.trace`): with captions on, a captioned event within hearing range adds one caption with the
  right key and direction, a repeat merges into a count, an uncaptioned event (a footstep) and one beyond
  `maxDistance` add none, and a sixth caption drops the oldest; with captions off nothing is built.
- Suite: `UiPalette` returns a colour for every role in every palette; the told-apart pairs meet the contrast
  minimum in each palette; a grep audit finds no hard-coded `Color(` in the bar, damage-number and online-dot code.
- The headless suite is green on both boot paths; every new key exists in `en` and `pt_BR`.

## Phase 350 — Light in the dark: torches, campfires and lanterns

Filed by autopilot on 2026-12-17. The sun follows the world clock and night lowers the sky and ambient light
(`WeatherWiring.apply_sun`, Phase 54/164), but the only lights in the game are the sun and the character sheet's
preview light: nothing a player makes gives light, so night is a wait. Phase 348 makes night more dangerous; this
phase gives the player something to do about it.

- Fabric: a `light` table (light radius in metres, colour, energy, flicker amount, burn time in in-game hours or
  none) on three items: a `Torch` (held in the hand slot of Phase 315 or placed on a wall or the ground; burns out),
  a `Campfire` station (placed like any station in `stations.js`; burns while fuelled with branches or logs, and
  counts as a cooking station for Phase 341's cooking where that phase's table names it) and a `Lantern` (a later
  tier, placed or hung, does not burn out). Recipes at the right tiers, work times and sound events (`fire.crackle`
  loop, `torch.light`). A validator rule and `tools/check_light.js` (with its CI step) reject a light with no radius,
  a radius over a cap and a burning light with no fuel item.
- Runtime (client): `src/world/light_pool.gd` keeps at most N `OmniLight3D` nodes (N from a `nihon/graphics/lights`
  setting) for the light sources nearest the camera; farther sources draw only their emissive mesh. Lights fade in
  with the night (from the same daylight level the sun uses) so a torch at noon costs nothing. The held torch lights
  the holder for every peer that sees the holder (its state is in the existing held-item sync).
- Runtime (host): placing, fuelling and the burn-out are host-validated and host-timed from the world clock (no
  per-frame work: burn-out is computed from the light time); placed lights save with their structure or chunk like
  other placed stations. Creatures whose Phase 348 activity is nocturnal avoid the radius of a lit fire (a flee
  weight in `creature_ai.gd`) when 348 has landed; until then this bullet is skipped and recorded in the phase.
- The dedicated server and headless boots build no light nodes; placeholders for every new model and sound key.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; `node tools/check_light.js` passes in CI.
- Suite (host): placing a torch or campfire in reach succeeds; out of reach, on another owner's structure or over the
  rate limit it is refused with a reason key; a campfire burns for the fabric time per fuel item (clock injected) and
  goes out, and adding fuel extends it; a save and load keeps a lit campfire's remaining time.
- Suite (client): with more sources than the light budget, the pool lights the N nearest the camera and moves a light
  when the camera moves; at full daylight the light energy is zero; a server boot builds no `OmniLight3D`.
- Suite: every new model and sound key has a placeholder (asset audit).
- Net harness step: a client places a campfire and fuels it; the second client sees it lit, and sees it out after the
  host clock is advanced past its burn time.
- The headless suite is green on both boot paths; every new key exists in `en` and `pt_BR`.

## Phase 351 — Signs: placed boards that carry a short text

Filed by autopilot on 2026-12-17. Players can write books at a Writing Station (Phase 332) and read them, but nothing
they write can be left in the world for others: a settlement cannot name itself at its gate, a road cannot say where
it goes, and a shop cannot say what it sells. A sign is the smallest piece of that.

- Fabric: a `Sign` item (wood, early tier, placed on the ground or a wall like a door or a chest) with a text limit
  (lines and characters per line) in a `signs` table next to `writing.js`; a validator rule and `tools/check_signs.js`
  (with its CI step) reject a limit of zero or one above the book's.
- Runtime (host): E on a sign the player owns (or their clan owns, by the structure ownership of Phase 205/213)
  opens an edit box; the host checks the owner, reach, the text limit, strips control and bidi-override characters,
  rate-limits edits per player, and stores the text with the placed block. Editing or dismantling someone else's
  sign is refused with a reason key. When Phase 344 (moderation) has landed, an admin can clear a sign's text and
  the clear goes to its audit log, and a muted player cannot edit a sign; until then this bullet is recorded as
  skipped in the phase.
- Runtime (client): the text draws on the board as a `Label3D` visible within a fixed distance, sent only to peers
  whose interest area holds the sign (the existing chunk-scoped sync, never a world-wide broadcast). E on a sign
  the player does not own reads it in a small window. Player text is shown as written, never passed through
  `I18n.t()`.
- Placeholders for the sign model; every label, button and refusal is a UI key in both locales.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; `node tools/check_signs.js` passes in CI.
- Suite (host): the owner sets a sign's text; a non-owner, an out-of-reach edit, a text over the limit and an edit
  over the rate limit are refused with reason keys; control and bidi-override characters are removed; the text
  survives a save and load and is removed with the sign when it is dismantled.
- Suite (host): a sign's text is sent to a peer whose interest area holds its chunk and not to one far away.
- Suite: the sign placeholder exists at its key (asset audit).
- Net harness step: a client places a sign and writes on it; the second client receives the text; the second client's
  edit of the first client's sign is refused.
- The headless suite is green on both boot paths; every new key exists in `en` and `pt_BR`.

## Phase 352 — Husbandry: tamed animals that stay, breed and give

Filed by autopilot on 2026-12-17. Taming (`src/creature/taming_slice.gd`) turns a creature into a companion, a
mount (Phase 216) or a shed source (the GlimmerFox's fur on feeding), but a tame animal cannot be told to stay, never
has young, and only one creature gives anything without dying. With farming (Phase 338) a settlement grows plants;
this phase lets it keep animals.

- Fabric: a `husbandry` block on tameable creatures (the food it eats, the produce it gives and its interval in
  in-game hours, e.g. wool, eggs or milk, the breeding cooldown and the young's growth time) on at least three
  temperate creatures, plus their produce items and a `Husbandry` skill or a rule granting an existing gathering
  skill (whichever the Phase 340 audit table expects, so `SKILLS_WITHOUT_SOURCE` does not grow). A validator rule and
  `tools/check_husbandry.js` (with its CI step) reject a husbandry block on an untameable creature, a produce item
  that does not exist and an interval of zero.
- Runtime (host): the owner can set a tame animal to **stay** (it holds within a small radius of where it was told,
  the existing wander bounded) or **follow**; the choice saves with the creature. Feeding two tame adults of the same
  kind within reach of each other, both off cooldown, makes a young one owned by the feeder that grows to an adult
  over the fabric time (computed from the world clock, no per-frame work). A fed animal whose produce is due gives it
  on E (host-timed from the clock, owner or clan only). A per-owner and per-settlement cap on tame animals bounds
  memory and the creature budget; over the cap breeding is refused with a reason key.
- Runtime (client): the creature's existing interaction menu gains Stay/Follow, Feed and Collect, enabled from the
  host-synced state; young draw at a smaller scale of the adult's mesh (no new art needed).
- The GlimmerFox's shed rule is expressed in the new block so there is one path for produce, not two.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; `node tools/check_husbandry.js` passes in CI.
- Suite (host): stay keeps a tame animal within its radius over many AI ticks and survives a save and load; follow
  restores the old behaviour; a non-owner's command is refused.
- Suite (host): feeding two adults off cooldown makes one young owned by the feeder; a cooldown, a missing food item,
  an animal out of reach and the cap each refuse with a reason key; the young becomes an adult at the fabric time
  (clock injected).
- Suite (host): produce is given once per interval to the owner, refused early and to a non-owner; the GlimmerFox's
  shed fur still works through the new path; the Phase 340 audit passes with no new skill without a source.
- Net harness step: a client feeds two of its tame animals, the host clock is advanced, and the client sees the young
  grown and collects produce into its pack.
- The headless suite is green on both boot paths; every new key exists in `en` and `pt_BR`.

## Phase 353 — The controls window lists controls only: no tutorial switch, no language button (done)

Owner's playtest, 2026-12-17: the controls window (opened from the Game options tab since Phase 327; built in
`src/ui/ui_slice.gd` `_build_controls_content` / `_refill_controls`, opened by `ui_windows.gd`
`_on_controls_requested`) still shows the tutorial on/off switch and the language buttons. Both live in the Game tab of the options window
(`src/ui/options_window.gd`), so the controls window repeats them.

- The controls window shows only the controls list (Phase 327's two columns under `controls.cat.*`) and its close
  button. The tutorial switch and the language row are removed from it; the Game tab keeps them unchanged.
- Locale keys used only by the removed rows are deleted from every catalog (no orphan keys).

**Acceptance criteria**
- Suite: the built controls window has no tutorial toggle and no language button (searched by node name and by
  catalog key); the Game options tab still has both and they still work (toggling the tutorial, switching locale).
- Locale check: every locale has the same keys; no key left unused.

## Phase 354 — Bigger loose stones and branches, lying on the ground (done)

Owner's playtest, 2026-12-17: loose stones and branches are a little small, and some float in the air.
`src/world/loose_item_slice.gd` draws them (Phase 278: one MultiMesh per kind, a seeded yaw and 0.85–1.15 scale
jitter) at a logical position that does not always match the drawn ground.

- A per-kind base scale in the fabric (the loose kind's row), raised so a stone and a branch read clearly at
  walking distance (start near 1.5× today's size and judge it in play). No size constant in code.
- Each instance is placed on the drawn surface: its height is the ground height under its own footprint (the
  lowest of the samples under the mesh's bounds, so a branch on a slope touches at both ends rather than hanging
  from one), then sunk a few centimetres so no gap shows. The same height is used by the pick-up ray and the E
  prompt (Phase 311), and it is recomputed when the chunk under it is remeshed or dug.
- Host and client agree: the height comes from the same terrain data on both sides, not from a client-only probe.

**Acceptance criteria**
- Suite: every loose kind has a base scale in the fabric and the renderer applies it with the jitter on top.
- Suite: over a seeded field on flat, sloped and stepped ground, no instance's lowest point is above the drawn
  surface under it, and none is buried more than a set depth; after a dig under an instance it is re-seated.
- Playtest bot `tutorial` step still picks up a branch and a stone.

**Outcome (autopilot, 2026-12-17).** Fabric `LooseItems.scale` (`LooseStone`, `Branch`; 1.5 each, validated in
`tools/check_loose_items.js`) read through `LooseTable.base_scale`; `look_at_tile` multiplies it with the 0.85–1.15
jitter. `_item_y` now reads the drawn ground at the centre and both ends of the mesh's long axis (`foot_of`), takes the
lowest, and `seat_lift` sinks the mesh bottom `SEAT_SINK` (3 cm) under it; the pick-up ray still uses the logical
position. A new surface under an item drops its cached height, so a dig re-seats it. The playtest-bot `tutorial` step
needs a display and is left to CI.

## Phase 355 — Every tutorial step that opens a window names its shortcut

**Done.** Steps list `window:<key>` in `inputs`; `TutorialCard.keys_for` reads the key from `WindowShortcuts`; audits in `tutorial_tests.gd`.

Owner's playtest, 2026-12-17: tutorial steps that ask the player to open a window, the inventory among them, do not
say which key opens it.

- Every tutorial step whose goal is opening a window (or using one) shows the window's shortcut, read from the
  input map through `src/ui/input_labels.gd` as a param of the step's text (never a letter written into a locale
  string), so a later rebind (Phase 346) changes the text too.
- The fabric step table (`GameData.TUTORIALS["Tutorial"]`, read by `src/tutorial/tutorial_rules.gd`; steps already
  carry `inputs`) lists the window's action in the step's `inputs`, and the card (`src/tutorial/tutorial_card.gd`)
  renders the key from it, so a new step gets the shortcut without new code.

**Acceptance criteria**
- Suite: for every tutorial step whose trigger is opening a window, the step's `inputs` hold that window's action
  and the rendered text contains its label in `en` and `pt-BR`; a step that opens a window without it fails an audit.
- Suite: no tutorial locale string contains a hard-coded key letter for a window shortcut (an audit like Phase 279's).
- Locale check: every locale has the same keys.

## Phase 356 — The tool in the hand, and the hand that strikes

Owner's playtest, 2026-12-17: with an axe selected in the hotbar, the character's hand is empty, and chopping a tree
shows no axe hitting it. Phase 280 (done: `src/character/held_item.gd`, `src/tests/suites/held_item_tests.gd`)
attaches the selected item's mesh to `socket_weapon_r`, and its suite passes, so this is a regression or a gap the
suite does not cover (the axe's model key, the socket on the current body rig, a grip or scale that hides the mesh,
or the path from the hotbar to the held item in a real session).

- Find why a selected axe is not drawn in a real session and fix it; add the missing case to the held-item suite
  or a playtest-bot step so it cannot come back. Phase 280's host checks and sync stay as they are.
- Working a resource (chop, mine, dig) plays a swing of the held tool that lands on the target: the swing is timed
  to the work strikes (the same strike events that step the crack stage and shake the tree in
  `src/world/work_marks.gd` / `work_marks_view.gd`), the character faces the target, and the strike frame lines up
  with the shake and the hit sound. Other players see the same swing.
- With bare hands, the existing bare-hand work clip is kept.

**Acceptance criteria**
- A test that failed before the fix: with a stone axe selected in the hotbar of a spawned player on the current
  rig, a visible axe mesh is under `socket_weapon_r` (the real model, not the box fallback).
- Suite: during a chop, each work strike starts one swing whose impact time matches the strike within one frame;
  stopping the chop stops the swing.
- Net harness step: client B sees client A's held axe and A's swing while A chops.
- The look is a visual check, filed as an issue.

**Done (2026-12-17).** Cause: `apply_appearance` (the creation screen's confirm, any look change) rebuilds the body and frees
the old root, which took the held mesh with it; nothing drew it again, so the hotbar item vanished until the next
selection. `CharacterAppearance.apply_appearance` now calls `refresh_held_item`. The swing already existed (Phase 281:
the `chop`/`mine`/`dig` clip loops on every body, one `work_strike` per cycle at the clip's impact marker, which steps
the crack and shakes the tree and plays the hit sound, the body faces the target, and peers see it through
`work_anim`); the held tool rides the hand bone, bare hands keep their clip. Checks: `held item (356)` (the real
model under `socket_weapon_r`, and again after a rebuild; failed before the fix), `work anim (356)` (one strike per
cycle within a frame of the impact time, stopping ends the swing, the axe stays drawn), the `work_anim_synced`
harness step (the client sees the host's axe while it chops). Visual check: #906.

## Phase 357 — A resource keeps its work: a half-chopped tree stays half chopped

Owner's playtest, 2026-12-17: stopping a chop halfway and starting again starts from zero. Work progress is held per
job (`src/world/work_marks.gd`), and the job ends when the player stops.

- The host keeps the work done on each target (tree, boulder, ore, dug cell), keyed by the target, not by the job or
  the player: starting again on the same target resumes from what is left, so stopping at half takes half the
  time. Another player who works the same target continues the same progress.
- The crack stage and shake (Phase 281 marks) show the kept progress when work resumes.
- Kept progress fades: after a set time untouched (a fabric value, minutes) it decays back to zero, and it is
  dropped when the target is gone or its chunk unloads, so the table stays bounded. Whether it survives a server
  restart is decided in the phase (default: no, it is not saved).
- The work time remaining is computed from the progress and the worker's current tool and skill, so a better tool
  finishes the rest faster.

**Acceptance criteria**
- Suite (host): work a tree to 50 %, stop, start again: the job completes after half the full time (within one tick);
  a second player resumes the first's progress; after the decay time it starts from zero; a felled tree leaves no
  entry; the table never grows past the targets in loaded chunks.
- Suite: the crack stage shown on resume matches the kept progress.
- Net harness step: client A chops to half, stops, chops again and the tree falls in half the time.

**Done (2026-12-17).** `WorkSession` keeps `{ target: { frac, at } }` (`_kept`, key = the target, never the worker; bounded
by `MAX_KEPT` = 256, oldest dropped; not saved). An unfinished session (release, retarget, hit, a claim out of reach)
banks its fraction; a start on the same target begins with the clock that far in at the new worker's own duration, so a
better tool finishes the rest faster. Decay is the fabric `WorkClips.keptDecaySeconds` (180 s). `WorkHost` prunes on every
start: decayed entries, a tree no longer standing, a block whose chunk left the streamed set. The worker is told the time
left (`work_started`), and the work mark carries the kept fraction (`work_mark_changed` / `work_mark_synced` gained
`done`, wire key `f`) so the crack stage and shake show it at once. Checks: `work marks (357)` (two tests), and the
`chop_in_reach` harness step (the client stops at half and the second answer is under 65 % of the first).

## Phase 358 — Books leave the technology window

Owner's playtest, 2026-12-17: the technology window still lists books and blueprints under the tree (the
books-and-blueprints list built under the tree in `src/ui/ui_windows.gd`, next to the details panel at ~427–442,
fed by `writing_rows()` and `writing_actions()`), though Phase 332 moved writing them to the Writing
Station (`src/ui/writing_window.gd`).

- The technology window shows the tree and the selected technology's details only; the books-and-blueprints list
  and its Write and Read actions are removed from it. Writing stays at the Writing Station; reading a book stays
  where Phase 332 put it.
- The space the list used goes to the tree. Locale keys and code used only by the removed list are deleted.

**Acceptance criteria**
- Suite: the built technology window has no books list and no Write/Read buttons; the Writing Station still lists
  and writes books.
- Locale check: every locale has the same keys; no key left unused.

**Done (2026-12-17).** `_build_technology_content` builds the toolbar, the tree and the details only; the books scroll,
`_technology_box`, `TECH_WRITING_MIN_HEIGHT` and the list loop in `refresh_technology` are gone, and the tree row takes
the room. Write/Read: the Read action stays in the pack (`writing_actions`), Write at the Writing Station. No locale key
was left unused: `ui.writing_header` and `ui.writing_line` are the Writing Station window's own. Checks: `ui` suite
(no `TechWritingScroll`, no Write/Read button, the Writing Station window exists), `tech tree` suite (the tree row
expands), `writing` suite (the station still lists and writes).

## Phase 359 — Research feedback beside the button, and no empty Requires line

Owner's playtest, 2026-12-17: when a research is started without its materials, the notice shows under the window's
title, far from the Research button; and the details show "Requires" (`ui.tech_requires`) even when the technology
requires nothing.

- The refusal notice (missing materials, and any other research refusal) shows next to the Research button, in pink
  (a `WindowStyle` colour for errors, not a literal colour in the window code), and clears when the selection
  changes or the research starts.
- The Requires line is not drawn at all when the technology has no required technologies and no materials (no
  label, no empty space).

**Acceptance criteria**
- Suite: a refused research puts the notice in the node beside the Research button, coloured with the error colour,
  and not under the title; selecting another technology clears it.
- Suite: a technology with no requirements has no Requires node; one with requirements shows it as before.

**Done (2026-12-18).** A refused research is kept as `UiWindows.tech_refusal` (`on_research_feedback`) and drawn by
`refresh_tech_detail` as `ResearchNotice` in an `HBoxContainer` (`ResearchRow`) beside the Research button, in
`WindowStyle.ERROR` (pink); the line under the title no longer carries refusals (a started research is still announced
there). Selecting another technology, a research that starts or closing the window clears it; the reason is kept as a key and rendered at draw time, and only for the technology on show (a listen host's remote peers are filtered as before). The Requires line (`TechRequires`) is
built only when the technology has required technologies; materials stay on the cost line. Checks: `tech tree` suite
(the notice's row, colour and clearing; no Requires node for a root technology, the same line as before for one with
prerequisites).

## Phase 360 — Bigger ferrita boulders, and stone boulders that look different

Owner's playtest, 2026-12-17: ferrita boulders could be bigger, and there should be plain stone boulders too, each
looking different from the other. Boulders come from `src/terrain/boulders_rules.gd` (Phase 303: size, radius,
`height = size * 0.6`, material ore or the biome's host rock).

- Ferrita boulders get a larger size range, set in the `Boulders` fabric table (per material), not in code.
- Stone boulders are a material of their own in the scatter, with their own share per biome, and give stone when
  mined.
- The two look different at a glance: their own terrain material layers (colour and texture; ferrita keeps its ore
  look, stone is plain grey rock) and a different shape (stone rounder, ferrita blockier or more jagged), seeded so
  the host and client agree.
- The newcomer minimum (`newcomer`: minCount, minOreCount) keeps at least the same ferrita near the spawn.

**Acceptance criteria**
- Suite: the scatter's ferrita boulders fall in the new fabric size range; stone boulders appear at their share and
  are laid with the stone material; the same seed gives the same boulders on two builds.
- Suite: the newcomer minimum still holds; mining a stone boulder gives stone and a ferrita one gives ferrita.
- The look is a visual check, filed as an issue (#916).

**Done (2026-12-18).** The `Boulders` table has two `kinds`, each with its size range (diameter), `heightRatio`,
`shape` and `jagSteps`: `ore` (Ferrite, 1.4–2.5 m, `blocky`, jag 1) and `stone` (0.5–1.5 m, `round`), each shape's footprint reach in `shapeReach`; each biome row
gives `oreShare` and `stoneShare` (summing to 1), and the per-biome size fields are gone. The validator refuses a missing
or unknown kind, two kinds of one shape, shares not summing to 1, a footprint reach or tallest top over the dig brush
radius cap, and a host stone or ore no terrain material `fills` (`tools/check_boulders.js`). Stone boulders are the row's `host` stone (`BouldersRules.stone_material`: Ashite,
Lumenfite in the twilight grove): before, the scatter took `OreField.host_material`, Ferrite in most biomes, so almost
every boulder was ore. `BouldersRules.profile_steps` lays a round dome for stone and, for ore, a squarish superellipse
turned by the boulder's seed with a flat top jagged per tile by an integer mix of seed and tile, so every build lays the
same rock; `reach` widens the lay box and the spacing for the blocky corners. Terrain materials gained `fills` (block
materials whose natural-ground fill they draw): `TerrainRock` fills Ashite and Lumenfite (a stone boulder was drawn as
dug soil before), and the new layer 7 `TerrainOre` (rust-tinted rock maps, `assets/textures/terrain/ferrite_*`, credited
in `assets/README.md`) fills Ferrite; `TerrainWeights.fill_layer` reads them, while dug pits keep `material_layer`
(the layer is not named `TerrainFerrite`, which would turn every Ferrite-host pit rust-brown). Footsteps on it are stone.
The newcomer ring keeps `minOreCount` Ferrite. Checks: `boulders` suite (kind sizes, stone share and material, the two
fill layers, the two shapes, two builds from one seed lay equal edits, the newcomer minimum, mining yields),
`tools/check_boulders.js`, `tools/check_terrain_materials.js`.

## Phase 361 — Fewer animals in the world

Owner's playtest, 2026-12-17: animals are met too often. Population is a per-chunk chance, a density field and a
host-only cap (`src/world/spawn_roll.gd`, Phase 44). Done: every species' `spawnChance` is halved in the fabric (0.6 → 0.3, the
Rift Warden 0.05 → 0.025) and the cap moved from the code constant 512 to the fabric's new `CreaturePopulation` world
system (`fabric/world/creature_population.js`: `populationCap` 256, read by `CreaturePopulation.cap()`), whose
`maxSpawnChance` ceiling (0.35) the validator holds every species under (`tools/check_creature_population.js`).

- Lower the creature spawn chance per chunk (and the global cap to match) in the fabric, not in code, so animals
  are noticeably rarer: start near half today's average count per loaded area and judge it in play.
- Hunting and taming still work: the newcomer grounds (`src/world/newcomer_grounds.gd`) keep the creatures the
  tutorial needs near the spawn.

**Acceptance criteria**
- Suite: over a seeded set of chunks, the average creature count is at most the new target and above zero; the
  spawn values are read from the fabric.
- Playtest bot `tutorial` step still finds the creature it needs.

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

## Phase 362 — A progress bar for the research under way

Owner's playtest, 2026-12-17: while a technology is being researched, nothing in the technology window shows how
long is left.

**Reopened (2026-12-21).** The owner still sees only "Researching…". PR #911 was merged into Phase 359's branch
(`autopilot/1217-be9f55-research-fb`), not `main`, and that branch's squash (#915) left it out: `main` has no bar.
The client re-arms the deadline from now on `apply_statuses` (`technology_slice.gd`), so the host must send the
research's start (or deadline) for the bar to be right after a reconnect.
Done: a player's record keeps when a research ends (`TechnologySlice.ENDS_KEY`), so a reconnect or a reload resumes the
clock, and one that ended while the host was down is learned on load; the owner's client is sent the seconds left
instead (`wire_statuses`), as its clock may differ. `ui_windows.gd` `tick_research_progress` moves the bars in place
while the window is open. The look is issue #912.

- The technology window shows a progress bar for the research under way, with the time left formatted for the
  active locale, on the researching technology's details and on its node in the tree. It follows the host's research
  state (start time and duration), so it is right after reopening the window or reconnecting.
- When the research ends, the bar fills and the node shows as learned.

**Acceptance criteria**
- Suite: with a research started at t0 for d seconds, the bar reads (now − t0) / d, clamped; it is hidden when no
  research runs; reopening the window shows the same value.
- Locale check: the time-left text is a key with params in every locale.
- The look is a visual check, filed as an issue.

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

## Phase 365 — The chest window: the inventory beside it, items moved by drag and drop

Owner's request, 2026-12-18: the chest window is not useful. Opening a chest opens the inventory beside it, and items
move by dragging between them, as dropping on the ground does (a small quantity window for a stack of more than one),
instead of typing the item's name and a count.

- Using a chest opens its window and the inventory beside it, side by side and inside the game window (the one
  exception to Phase 328's one window at a time). Closing the chest closes the inventory it opened; an inventory the
  player had open already stays. A door's window (no items) opens no inventory.
- The chest's stacks are slots (icon and count). An inventory slot dropped on the chest window puts it in; a chest
  slot dropped on the inventory takes it out. One item, or a whole stack with Shift, moves at once; a bigger stack
  opens the quantity dialog (Phase 264), titled for putting in or taking out. The host's checks are unchanged
  (`ChestSlice.put` / `take`).
- Fast transfer (owner's request, 2026-12-19): with a chest open, Shift+click on an inventory stack puts the whole
  stack in at once, with no quantity dialog. A worn slot, a plain click or a door's window moves nothing.

**Acceptance criteria**
- Suite (`chest_window_tests.gd`): the pair opens and closes together, side by side inside the viewport; a door opens
  none; the panel has no text field and one slot per stack; put and take send one intent at once for one item or
  Shift, and the dialog's chosen amount otherwise; each side refuses its own kind; the dialog's title and button name
  the move in every locale; Shift+click on an inventory stack sends one put of its full count only while a chest that
  holds items is open.
- The look is a visual check (owner playtest).

**Done (2026-12-18).** `chest_panel.gd` (slots, drag source and drop target), `UiSheetHud.chest_accepts_drop` /
`drop_on_chest` / `inventory_accepts_drop` / `drop_on_inventory` / `chest_transfer` / `quick_put`, companion windows in
`ui_windows.gd` (`COMPANIONS`), the shared quantity dialog's `purpose`. The typed item and count fields are gone.

## Phase 366 — Placed stations with a look of their own

Owner's request, 2026-12-18: placed benches are coloured squares.

- A placed station is drawn with its placement item's model (`AssetOverlay.item_model_key`, the model the hotbar
  carries), full size, foot on the ground; the placement ghost has the same shape. The coloured box stays for a type
  without a model and on the headless server.
- Each crafting station gets an archetype of its own in the fabric (`workbench`, `forge`, `desk`, `masonry`,
  `alchemy`, `workshop`) and its placeholder model and icon from `tools/gen_item_assets.py`; the carpentry bench,
  masonry bench, writing station, alchemy bench and void-shielded workshop no longer share the chest's shape, nor
  the forges the hearth's.

**Acceptance criteria**
- Suite: every crafting station type placed draws a model under its marker, none a box, no two the same, foot at the
  marker's floor; the ghost has the bench's shape; a slice without visuals keeps the box.
- `npm run validate`, `check-drift`, `gen_item_assets.py --check`.
- The look is a visual check (owner playtest).

**Done (2026-12-18).**

## Phase 367 — An empty hotbar box is an empty hand

Owner's request, 2026-12-18: selecting an empty hotbar box leaves the item in the character's hand. Since Phase 315,
equipping the main hand is holding it, and an empty box fell back to the worn main hand (Phase 309), so the hand
never emptied.

- A chosen empty box is an empty hand: no mesh in the hand, the worn main hand hidden too, and work and combat read
  bare hands (host `HeldItemWiring.hand_of`, client `_own_hand`, `CharacterSlice.hand_of` for the swing and combo
  clips, `GearTiers.wielded`). The host records and syncs the empty hand to the holder and to viewers.
- A body never given a hand (built before any selection) still shows and uses its worn main hand.

**Acceptance criteria**
- Suite: an empty box after a held axe on a rig body draws nothing and reads bare; a redraw keeps it empty; a body
  with no choice shows the worn axe; the host's `hand_of` is "" after an empty box with a main hand worn, and the
  swing is bare-handed.

**Done (2026-12-18).**

## Phase 368 — A pick mines a stone boulder

Owner's playtest, 2026-12-21: the new stone boulders (Phase 360) are seen, but a pick on one is refused with "needs a
shovel". The refusal is chosen by the material at the aim point (`VoxelEdit.dig_refusal` → `work_target` →
`_natural_yield`, `src/terrain/voxel_edit.gd`): a boulder is a `fill` edit (`lay_boulders`), and when no fill span is
found at the sampled height (`minf(bottom + STEP_HEIGHT * 0.5, mid)`), or the tile's base top ignores the boulder so
the depth reads as topsoil, the biome's soil is returned and `tool_refusal` answers `needs_shovel`. Ashite and
Lumenfite are stones in the fabric (`WorkSkills.family_of`), so a correct yield would ask for a pick. Done: the
smooth ground slopes between tile centres, so a boulder's round edge is drawn over the soil tiles round it, and a hit
on that skirt resolved to the soil column under the aim. `VoxelEdit.boulder_aim` moves an aim that floats above its own
column onto the nearest taller neighbour with a filled top (lowered to that top); `work_target`, `dig_refusal`,
`mine_block` and `VoxelDig.plan` all read the moved aim, and the host's `block_changed("mine")` carries it.

- Find which path returns soil for a boulder (dome top, edge, base) and fix it at the source, so every aim point on a
  boulder resolves to its fill material; `VoxelDig.plan` (the per-cell brush check) agrees with it.
- A pick mines a stone boulder and gives the host stone; a ferrita boulder gives ferrita (Phase 360's yields kept).
  A shovel on a boulder is refused with `needs_pick`. The ground beside a boulder stays soil for the shovel.

**Acceptance criteria**
- Suite (`boulders` or `stone_tools`): on a laid stone boulder and a ferrita boulder, `dig_refusal` with a pick is
  empty at the dome top, an edge and the base, and is `needs_pick` with a shovel; the soil one tile outside is
  `needs_shovel` with a pick; a pick dig on the boulder yields its material.

## Phase 369 — A tutorial step already done is skipped

Owner's playtest, 2026-12-21: smithing was learned before the tutorial step that asks for it appeared, and when it
appeared the tutorial was stuck. Steps complete only on events (`TutorialSlice.note_event`, fed by
`tutorial_wiring.gd`; smithing is `technology_researched` from `_on_tech_unlocked`), so an event that fired while the
step was not yet eligible is lost. The facts check that exists (`TutorialRules.facts_complete` / `ids_satisfied`) runs
only once, from `seed_from_player`, on a fresh tutorial. Done: on every `tutorial_changed` (a step done, the save loaded, a restart)
`TutorialWiring.pass_met_steps` builds the player's facts (`facts_of`: the pack, the record's technologies, worn slots,
waystones and skill tiers, the stations near the player, the bed and its shelter) and `TutorialSlice.complete_met`
passes every eligible step they meet, then the ones that come up after them (`TutorialRules.met_ids`).
`TutorialRules.FACT_KINDS` and `EVENT_ONLY_KINDS` split the fabric trigger kinds; `creature_killed` is event-only, as no
record keeps kills.

- Whenever a step becomes current (after a completion, on load, after Restart tutorial), the wiring rebuilds the
  player's facts (technologies, items held, stations placed, skills, the same sources `seed_from_player` reads) and
  completes the step at once when its goal is already met, then checks the next one, so a run of met steps is passed
  in one go.
- Every step kind that can be met before it shows has a fact source; a kind that cannot (a one-off action such as
  opening a window) is listed in the rules as event-only, and a suite audit fails on a kind with neither.

**Acceptance criteria**
- Suite: a character with smithing researched before the smithing step is eligible sees the step completed when it
  becomes current; two met steps in a row both complete; a step not met stays current; every step kind is a fact kind
  or listed event-only.

## Phase 370 — A shovel digs a handful, not a cartload

Owner's playtest, 2026-12-21: each stone-shovel dig gives so much soil that the pack is full after one or two digs
and the soil must be dropped before digging on. The shovel brush is a 0.75 m sphere (`fabric/gameplay/dig_brushes.js`,
`byCategory.shovel`, +0.05 m per Mining tier to 1.5 m) and the yield is its volume over `unitVolume` 0.03125 m³
(`VoxelDig.yield_of`): about 56 Soil a dig. Soil weighs 1.5 kg an item (its `density`,
`fabric/world/materials/soils.js`) and a fresh pack carries 40 kg (`carryCapacityKg`, base strength,
`fabric/gameplay/attributes.js`), so a fresh pack holds about 26 Soil.

**Done.** Every soil-family material (Soil, Sand, Grass, Snow…) has a `unitVolume` override of 1.5 m³ in `fabric/gameplay/dig_brushes.js`: a stone shovel's novice dig in flat ground cuts 1.66 m³ and gives 1 item, a 1.5 m brush about 9. (1.5 rather than the brush's whole 1.77 m³, because the cut rounds to 53 of its 56 slabs and a dig would often have given nothing.) Rock and ore keep the slab. The hole keeps its size. `maxItemsPerDig` caps what one dig gives per tool category, at the brush's own radius and at `radiusCap`, and the validator fails a table past it.

- Placing a soil slab costs its share of an item (`VoxelDig.place_cost`, 48 slabs an item) and taking one back returns the same share (`bank_plan`), through the player's saved dig remainder, so a volume dug, filled, placed or dismantled always counts the same.
- Skill XP and research points stay per slab of ground worked (`slabs_worked`: the slabs cut, never the items banked), so digging teaches what it did and a remainder pays none out twice.
- A broken item stays placeable: the hotbar box, R and prediction count its remaining slabs (`loose_credit`; the host sends them to the owner alone, `dig_credit_synced`).
- Tests in `dig_brush_tests.gd` (one dig gives the target, 20 digs fit a 40 kg pack, rock unchanged, slab cost and return) and `tools/check_dig_brush.js` (a table over the cap).

- Soil, sand and other loose ground give far fewer items per dig: a per-material `unitVolume` override in the fabric
  (`overrides.Soil` and the other soils) sized so a stone shovel's tier-0 dig gives 1 item (`unitVolume` about the
  0.75 m brush's volume, 1.75 m³), so a fresh 40 kg pack takes about 26 digs and the 1.5 m brush gives about 8. The hole dug keeps its size; only the items change. Stone and ore yields are unchanged.
- The validator caps the items a single dig of each tool category at tier 0 and at its max radius can give
  (`tools/check_dig_brushes.js` or the existing brushes check), so a later radius change cannot flood the pack again.
- Building with soil still works: a soil block placed costs the fabric's amount, rebalanced to the new unit.

**Acceptance criteria**
- `npm run validate`, `check-drift`; the brushes validator rejects a shovel dig above the cap.
- Suite: a stone-shovel dig in soil yields the fabric's target count (±1); 20 tier-0 digs fit a fresh pack at base
  strength (40 kg, Soil at 1.5 kg); a pick dig in rock yields what it did before.

## Phase 371 — E skins a carcass

Owner's request, 2026-12-21: skinning a creature is on X; it should be E, the interact key (Phase 311). Today
`player_slice.gd` binds KEY_X to `_try_carcass(true)` (harvest) and Z to carry/drop, and `InteractInput` knows
pickups, stations, chests and doors but not carcasses.

**Done.** A carcass in harvest reach with something left on it is an interact target (`InteractInput.bodies_near`, `InteractTarget.gather`): the prompt reads "[E] Skin <creature>" and E sends the harvest intent. The interactable nearest the aim still wins, so a pickup nearer the aim takes E, and a carcass the held item can work wins over a held rod's cast (one it cannot work is not a target). A target behind the camera is not offered. X does nothing (and may be bound to a hotbar box); Z keeps carry and drop. The `hud.carcass.*` texts hold no key letters: `CarcassHover.prompt` passes them from `InputLabels`. The controls row for E and the tutorial's harvest step name it.

- Tests in `interact_key_tests.gd`: one intent on E and none on X, target choice, and the texts in every locale with a catalog audit.

- A carcass in reach is an interact target (`InteractInput.refresh`): E starts its harvest, with the E hint naming
  it ("Skin <creature>"). A loose pickup nearer the aim wins, as today; a carcass wins over a held rod's cast.
- X no longer harvests; Z keeps carry/drop. The controls window and the tutorial's hunting chapter name E.
- No KEY_E literal in the handlers (the `interact_key_tests` audit): the binding goes through `InputLabels`.
- The carcass hints in `locale/ui.csv` have the keys written into the text (`hud.carcass.harvest` "X: harvest {0} ·
  Z: carry", `hud.carcass.needs`, `hud.carcass.empty`, `hud.carcass.carrying`, en and pt_BR). They become key-free
  text with the key letters passed as params from `InputLabels` (E for the harvest, Z for carry), and the X harvest
  hint goes.

**Acceptance criteria**
- Suite: E aimed at a carcass in reach sends one harvest intent; X sends none; a pickup nearer the aim takes E; the
  hint and the controls row name E in every locale; the tutorial hunting step's text names E; no `hud.carcass.*`
  value in any locale has a key letter written into it (a catalog audit).

## Phase 372 — Every gathered item shows in the chat

Owner's request, 2026-12-21: everything the player gathers should appear in the chat window. Only loose pickups have
an event with a quantity (`GameBus.item_picked_up`); mining, digging, chopping, foraging, carcass harvest and fishing
reach the client only as a new inventory (`inventory_synced`).

**Done (2026-12-23):** the host emits `GameBus.items_gathered(player_id, work, items, dropped)` once per gathering work
(`src/chat/gathered.gd`; works `dig`, `fell`, `pickup`, `harvest`, `fish`) with the counts banked and what did not fit;
a remote gatherer gets it as a `gathered` packet, sent to that peer alone and checked on arrival. The chat shows one
line per work, stored as a key and params ("Gathered: +4 Soil, +1 Loose stone", "No room for: ..."), replacing the
separate harvest and catch messages. "Show what you gather in the chat" in the Game options turns it off. A placed
block taken apart, crafting, trades and chest moves tell nothing. Tests: `gathered_tests.gd`, `newcomer_grounds_tests.gd`
and the harness step `dig_brush_synced` (the digger's machine shows its line, the host's player none).

- The host tells the owner what each gathering work gave: a `gathered` packet / `GameBus.items_gathered(owner,
  items)` from the places that bank gathered items (pickup, dig and mine banking, felling, foraging, carcass harvest,
  fishing), with the item ids and counts actually banked (what did not fit and was dropped is said too).
- The chat adds a system line in the player's locale (`chat.gathered`, `{0}` count, `{1}` item name key), merging the
  items of one work into one line ("+4 Soil, +1 Flint"). Only the owner sees it. A setting in the Game options tab
  turns these lines off (on by default).
- Crafting, trades, chest moves and the starting kit are not gathering and add no line.

**Acceptance criteria**
- Suite: a dig, a fell, a pickup, a harvest and a catch each emit one gathered event to the owner with the banked
  counts; a full pack's dropped rest is reported as dropped; a craft emits none; the chat line is a key with params in
  every locale; the setting off adds no line.
- Net harness: a client digs and gets its gathered line; a second client gets none.

## Phase 373 — A small sign when experience is earned

Owner's request, 2026-12-21: whenever the player earns experience, a small, discreet indicator should show it.
The host grants XP in `PlayerRegistry.grant_skill_xp`; the client gets the `skill_xp` dict in the own view
(`peer_wiring.gd`) and today only a tier-up is announced (`own_skill_tier_gained` → `_announce_tier`).

- The client diffs the synced XP per skill and emits `GameBus.own_skill_xp_gained(skill, delta)`, on the listen host
  as on a remote client (one code path).
- A small indicator near the hotbar shows the skill's icon (Phase 313) and "+N", fades out in about 1.5 s, and stacks
  gains of the same skill inside that time into one. No sound, no chat line, nothing in the centre of the screen. The
  tier-up toast is unchanged.
- A Game options setting hides it (on by default).

**Acceptance criteria**
- Suite: a grant of 5 XP emits one `own_skill_xp_gained(skill, 5)` on the client; two grants inside the window show
  one indicator with the sum; a sync without a change emits none; the indicator's text is a key with params; the
  setting off shows nothing.

## Phase 374 — Respawn moves to the game options

Owner's request, 2026-12-21: the respawn button should not be in the attributes window but in the game options menu.
Today it is the first entry of the Character sheet's own row (`ui_sheet_hud.gd`, `structure.respawn_button`, sends
`/respawn`).

**Done (2026-12-23):** the options window's Game tab has a Respawn button, shown only in a world, that asks first
(`options.respawn_ask`), then closes the Esc menu and sends the same `/respawn` line, so the host's cooldown and
destination rules are untouched. The Character sheet keeps only the two build-as buttons. The Game tab is taller, still
inside a 648 px viewport. The playtest bot sends the command itself, as before. Test: `pause_menu_tests.gd`.

- The Character sheet loses the respawn button (the build-as buttons stay). The options window's Game tab gets a
  Respawn button, shown only in a world (as the Controls button), that asks to confirm, closes the menu and sends the
  same `/respawn` intent. The host's checks are unchanged.
- The playtest bot's `tower` step, which uses `/respawn`, keeps working.

**Acceptance criteria**
- Suite: the Character sheet has no respawn button; the Game tab has one in a world and none on the main menu;
  confirming sends one `/respawn`; its label and confirmation are keys in every locale.

## Phase 375 — The Barber opens only at a Stylist Bench

Owner's request, 2026-12-21: the Barber button should not be in the Character window; the barber is reached only at a
built Stylist Bench. Today the Character sheet has a `BarberButton` (`ui_sheet_hud.gd`, `ui.barber_open`) beside E at
the bench (`ui_crafting.gd`).

**Done (2026-12-23):** the Character sheet has no Barber button, and the Barber window opens only from a Stylist Bench
used with E; walking out of its reach closes it. The host asks for the bench for a dye's colour as well as for a style
(`needs_stylist_bench`, nothing consumed), and the window greys the colours away from one. Tests: `barber_tests.gd` and
the harness step `barber_color_synced`, whose host now stands a bench beside the client.

- The Character sheet loses the Barber button. E at a placed Stylist Bench is the only way the Barber window opens,
  and walking out of reach closes it (as the crafting windows).
- A dye's colour change, which Phase 236 allowed away from a bench, also needs the bench in reach now (one place to
  change the look); the host checks the bench for both, the refusal `needs_stylist_bench`.

**Acceptance criteria**
- Suite: the Character sheet has no Barber button; E at a Stylist Bench opens the Barber window; out of reach it
  closes; the host refuses a colour change with a dye and no bench in reach, nothing consumed.

## Phase 376 — Your bed and your benches on the world map

Owner's request, 2026-12-21: the player should see their bed and the benches they built on the world map. The map
(`src/ui/map_window.gd`, `_draw_markers`) draws the player, Home (the respawn point), waystones, claims and waypoints.
A client's station list carries no owner (`get_station_data(with_owner=false)`), so it cannot tell its own.

**Done (2026-12-23):** once a second, when a station came or went or a player joined, the host tells each remote player
their own stations (`own_stations`: type and position, at most 64) on the owner-only channel
(`StationWiring.push_own_views`); the bed keeps its own sync. The world map draws each with its item icon, the bed on a
bed-coloured disc and with an arrow when off screen, and names the one under the cursor; the minimap draws the bed.
The map's "Home" and "Waystone" labels are translated now. Tests: `station_placement_tests.gd` and the harness step
`station_from_hotbar` (the client is told its bench and not the host player's, and the other way round).

- The host sends the owner a list of their own placed stations (type and position, no other player's), on join and on
  place or dismantle, through the own view (the Phase 268 `apply_own_view` path), and the bed it already syncs
  (`bed_synced`).
- The map draws the bed with a bed marker and each own station with its station's icon (Phase 366) and its name on
  hover; on the minimap, only the bed. Other players' stations are never sent.

**Acceptance criteria**
- Suite: after placing two benches and a bed, the client's own view lists both benches and the bed; a dismantle
  removes one; another player's bench is not in it; the map's marker list has one entry per own station and the bed.
- Net harness: a second client never receives the first client's station list.

## Phase 377 — A dead creature lies on its side

Owner's playtest, 2026-12-21: creatures die with the head on the ground and the rear in the air. The death clips
(`tools/gen_placeholder_glb.py`, `_death`) turn Root 85° about X for `death_forward` / `death_back`, which on a
four-legged body pitches it nose-down; `DeathPush.variant` picks them from the hit direction.

**Done (2026-12-23):** `DeathPush.variant` takes the fabric's `skeleton` kind, and a quadruped or serpent only rolls onto
its left or right side, away from the blow (its right with no direction). Their placeholders ship `death_side_left` and
`death_side_right`, lifted by the body's own shape so it rests on the ground, and no longer ship the pitching clips.
The old grounded test judged only the first clip of each rig (a pose cached outside the tree); repaired, it also found
the bird's forward fall and the player's sideways fall sinking, both fixed. A carcass with no dying model to adopt lies
on its right side. The `assets-prod/` models follow in https://github.com/Tubaleviao/project-nihon-assets/issues/142; until then the game plays
their one `death_side` clip. Tests: `death_tests.gd`. The look is issue #935.

- Four-legged and long bodies (wolf, boar, deer, serpent: the skeleton kind in the fabric) die only by rolling onto a
  side, left or right from the hit direction; the body ends flat on the ground (no part below or floating above it),
  legs out. Biped bodies keep their variants.
- Today there is one `death_side` clip (`_death(2, 1)`, a roll one way). Two clips replace it for these bodies,
  `death_side_left` and `death_side_right` (`DEATH_VARIANTS` in `gen_placeholder_glb.py`, both grounded like the
  others). `DeathPush.variant(hit_dir, facing_yaw, skeleton_kind)` (`src/battle/death_push.gd`) takes the kind from
  the fabric: for a quadruped kind a hit from the right rolls it left and the other way round, and a kill with no hit
  direction (a fall, damage over time) returns `death_side_right`, never the plain `death`. Callers pass the kind.
- Placeholder rule: every creature model of these kinds in `assets/` gets both clips, and the matching
  `assets-prod/` models get them at the same keys in the same change (or the phase lists the `assets-prod/` commit).
- The carcass that stays shows the same lying pose (the last frame of the clip played).

**Acceptance criteria**
- Suite: for each quadruped skeleton kind, `DeathPush.variant` returns only `death_side_left` / `death_side_right`
  for every hit direction, the zero vector included; at each side clip's last frame the root's pitch is under 10° and
  its roll is 80–95°; the lowest and highest bone over the body length show it lies flat; every quadruped placeholder
  model has both clips.
- `gen_placeholder_glb.py --check`. The look is a visual check, filed as an issue (#935).

## Phase 378 — A skinned carcass leaves its bones

Owner's request, 2026-12-21: after skinning a creature the player should see its bones, so it is clear no skin or
meat is left. Today `CarcassSlice.resolve_harvest` removes a carcass whose entries are all worked.

**Done (2026-12-23):** a body whose last entry is worked stays as a skeleton (`CarcassSlice.is_skeleton`: no entry
left) for the fabric's `skeletonSeconds` (120, under every `corpseSeconds`; `check_harvest.js`). It refuses harvest and
carry with "nothing left", a carrier lets go of it, it is saved and synced, and a body with something left is found
before nearer bones. It is drawn from one placeholder per skeleton kind
(`models/carcass/<kind>.glb.raw`, `gen_placeholder_glb.py`), lying as in Phase 377. Tests: `carcass_tests.gd` and the
harness step `carcass_synced` (the client sees the skeleton of a body the host worked off).

- A carcass with nothing left becomes a skeleton: it stays, drawn as bones (a placeholder bone model per skeleton
  kind, generated with the creature placeholders, placeholder rule), in the lying pose of Phase 377, and decays on
  its own, shorter timer (fabric). It offers no harvest and no carry; E on it says nothing is left.
- The state is saved and synced (`to_data` / `from_data`, `view_of` / `apply_view`); `from_data` keeps skeleton
  records instead of dropping empty ones. Entries that need a tool not held still leave the carcass as it was.

**Acceptance criteria**
- Suite: a fully harvested carcass is a skeleton, not removed; it is saved and reloaded as a skeleton; it decays after
  the fabric's time; a harvest intent on it is refused; a partly harvested carcass stays a carcass.
- Net harness: a second client sees the skeleton after the first client skins it.

## Phase 379 — A smaller head

Owner's request, 2026-12-21: the character's head is too big; the look the owner wants is a small chibi-like figure
with a modest head (the owner's reference: Ragnarok Online's character proportions), not a large one. The head is
`headSizeFactor` (0.21, `fabric/gameplay/characters/skeletons.js`) times `headScale` (2.6 in `CHIBI_PROPORTIONS`,
`fabric/gameplay/characters/appearances.js`).

**Done (2026-12-22).** `headScale` is 1.7 and `CHIBI_RANGE` 0.22 to 0.28, so the head is 0.25 of the figure.
`AvatarBuilder` scales the head mesh to the presets' mean ratio (`CreationRules.body_head_ratio`, `head_fit`; one head
size for both genders, since the rig bodies do not apply a preset's `height`), and the hair with it, so placeholder and production heads both follow the fabric without being remodelled, and characters saved with the
old proportions get the new head too. The camera orbits a fixed point 2.0 m above the feet, over the head before and
after, so it did not change.

- `headScale` goes down in the fabric so the head is about a quarter of the body height (from about 0.34 today by
  `headRatio` in `creation.js`; 0.25 is `headScale` about 1.7), with hair, hats and the creation doll following it
  (they read the same value). No code constant.
- `CHIBI_RANGE` (`appearances.js`, 0.28..0.4 today, which the creation validator enforces) is lowered in the same
  change, to about 0.22..0.28, or `npm run validate` fails.
- Eye, beard and hair sockets stay on the head (`skeleton_rig.gd` socket scale); the camera's head-height target is
  re-checked.

**Acceptance criteria**
- `npm run validate`, `check-drift`.
- Suite: the rig's head height over the body height is in the fabric's new range for both genders; hair and helmet
  sockets sit inside the head's bounds; the creation doll uses the same ratio.
- The look is a visual check, filed as an issue (#936).

## Phase 380 — A forge that looks like a forge

Owner's request, 2026-12-21: the forge looks ugly. Its placeholder (`_forge` in `tools/gen_item_assets.py`) is a
squat box with a stick chimney and three thin beams.

**Done (2026-12-22).** The `forge` archetype is five parts (`hearth`, `hood`, `anvil`, `bellows`, `coal`), used by the
forge, the master forge and the arcane forge. A model with a glowing part has one surface per part, named after it; the
coals burn as embers, or in the fuel's own colour for a magic fuel. Footprint and height are the old model's exactly.

- A new forge model in the same budget style as the other stations: a stone hearth with a rounded firepot and glowing
  coals (an emissive part), a hood and chimney that taper, an anvil beside it and bellows on the side. Same footprint
  and foot height as today, so placement and reach are unchanged.
- If a production model is made for `assets-prod/`, it goes at the same key and the placeholder still ships.

**Acceptance criteria**
- `gen_item_assets.py --check`; suite: the forge model has the hearth, hood, anvil and coal parts, the coal part is
  emissive, its footprint matches the station's, it stays under the tri budget.
- The look is a visual check, filed as an issue (#937).

## Phase 381 — Tools and weapons held the way they are held

Owner's request, 2026-12-21: the way tools and weapons sit in the hand looks clumsy and unreal; an earlier fix did
not help much. Today `HeldItem.in_hand` (`src/character/held_item.gd`) applies one `HAND_TILT` (40°) and `PALM`
offset to every item, the only per-item data being a model's optional `grip_pos` / `grip_rot`, and the placeholder
models (`tools/gen_item_assets.py`) put the origin at the grip with +Z forward.

**Done (2026-12-22).** `GRIPS` in `fabric/gameplay/items/shape.js` gives every hand archetype its grip point, tilt, facing
and distance off the body; it reaches the game in the item's `shape.grip` and `HeldItem.in_hand` reads it. The
validator refuses an item that works, deals damage or has a hand category without one. Picks, axes, swords, knives,
shovels and hammers were remodelled. A thing that is no hand tool keeps the old hold.

- A grip per archetype in the fabric (`fabric/gameplay/items/`: grip point along the handle, the angle of the head
  or blade to the forearm, which hand edge the head faces), read by `grip_of` in place of the global tilt, so an axe
  is held near the handle's end with the blade forward, a sword along the forearm's line with the edge forward, a pick
  and a shovel by the shaft, a knife blade-down, a shield on the forearm.
- The placeholder models get their grip node at the real hand point (`gen_item_assets.py`), and the idle, walk and
  swing poses keep the item's head out of the body (no clipping into the leg or torso).
- Better item models: the placeholders of the held archetypes are remodelled with real proportions (handle length,
  head size), and production models in `assets-prod/` follow the same grip convention (documented in
  `assets/README.md`).

**Acceptance criteria**
- `npm run validate`, `check-drift`; a validator rejects an archetype that can be held with no grip.
- Suite (`held_item_tests.gd`): each archetype's in-hand transform matches its fabric grip; at the idle and swing
  frames, the item's head is outside the body's capsule for every archetype.
- The look is a visual check, filed as an issue (#938).

## Phase 382 — Trades cannot create or steal goods

Two Critical findings of the 2026-12-22 review. A negative quantity in an offer adds items instead of taking them, and an accept survives a changed offer, so a player can take the partner's goods for nothing. Review of 2026-12-22, issues #944, #945.

Done: `TradeSlice._set_offer` is the one place an offer is written. `clean_counts` refuses quantities that are not whole
numbers of at least 1 (and bounds an offer's size), a changed offer clears both accepts (the same offer again, or a first
offer of nothing, does not, so one press from each side ends), and the exchange checks each side's `want` against the other's `give`.
An accept carries the revision of the partner's offer its sender saw (`seen_rev`), so one that crosses a swap on the
wire is refused too; the accept's new field bumps `PROTOCOL_VERSION` to 5. Harness step `trade_tampered_refused`.

- The host rejects any trade intent whose quantities are not positive integers, and `consume_items_with_durability` refuses a negative count.
- `propose` and `counter_offer` clear both sides' `accepted`; resolving a trade checks both `give` and `want` against both packs.

**Acceptance criteria**
- Suite: a negative or zero quantity is refused and no pack changes; swap-after-accept leaves both packs unchanged until both accept the new offer.
- `tools/net_harness.sh`: a two-client trade with a tampered offer is refused.

## Phase 383 — A world that cannot be read is never overwritten

A corrupt `world.json` boots a fresh world that the first save then overwrites (stations, clans, structures, chests and the roster are lost), and a failed write still replaces the good file. Review of 2026-12-22, issues #946, #956.

Done: `PersistenceSlice.world_unreadable` tells an unreadable `world.json` (there, but not a non-empty JSON object) from
a missing one. `BootWiring.refuse_unreadable_world` stops the boot before the bake: a dedicated server exits 1, a world
opened from the menu returns there, and the log names the newest verified snapshot (`--restore-backup`) and the record
the last save replaced. No world save or save job writes while the record is unreadable. Every save file goes through
`SaveTxn.write_bytes`, which reads the length back before any rename. The replaced world record is kept as
`world.json.prev` until the next good save (its own name, because recovery restores or sweeps a `.bak`). No fsync:
Godot 4.7 has no binding for it, so a machine power loss can still tear the newest file; the boot check and `.prev` are
what remain then.

- `_read_json` tells a missing file from an unreadable one. An unreadable world refuses to boot with a clear log line (or restores the newest good backup, behind a flag), and is never overwritten.
- Every `store_*` result is checked; the temp file is renamed only after a successful flush (fsync where the platform has it); the `.bak` is kept until the next good save.

**Acceptance criteria**
- Suite: a truncated `world.json` does not boot a fresh world and the file's bytes are unchanged afterwards; a simulated write failure leaves the previous file in place.

## Phase 384 — Backups that keep days and weeks

`_pick` buckets snapshots by age from now, so the newest always wins day 0 and week 0 and nothing ever ages into day 1: backups keep about 6 hours, and after a 6–24 h outage the first new snapshot prunes every older one. Review of 2026-12-22, issues #947.

Done: `BackupRules._pick` keeps the newest snapshot of each of the newest `count` UTC calendar slots (hour, day, week from
Monday) that hold one. A slot is not an age, so the last snapshot of a day stays that day's, and only slots that hold a
snapshot count, so an outage ages nothing out. Stamps later than now follow the policy on their own. The disk cap thins
older snapshots of a day first, then of a week, then the oldest; the previous snapshot goes only after all of those, and
the one just taken is never dropped.

- Buckets by calendar slot (or the oldest per bucket), so the daily and weekly generations fill as time passes.
- An outage never prunes every older snapshot: the newest N pre-gap snapshots are kept.

**Acceptance criteria**
- Suite with a simulated clock: after 10 days of hourly snapshots the set holds hourly, daily and weekly generations; a 20 h gap keeps the pre-gap snapshots.

## Phase 385 — The host checks where players go and what they reach

Clients can teleport (any on-foot jump over 32 m is a "relocation" every 10 s, the first report after connecting is never capped, height is never checked), against the fabric's own `NoTeleportation` principle; and an unclamped edit normal lets a block be placed 1 km away. Review of 2026-12-22, issues #948, #949.

**Done (2026-12-22).** `src/networking/motion_guard.gd` judges every movement report on the host. A jump past the earned travel budget stands only within 8 m of a place the host knows for that peer (its bed, or its recorded spawn), once per death the host resolved and once per 10 s; waystones, `/tp`, `/bring` and knock-backs are the host's own teleports and are recognised as such. The first report is judged as travel from the position the join snapshot sent. A connection with no player bound reports nothing. A body may climb only to the host's ground or water at its position plus 8 m (`/fly` is exempt); a fall keeps its height, and the ground is looked up only when a report passes the last ceiling. A refused report is held and the player teleported back. An edit's normal must be a unit vector, and the reach check runs on the clicked point and on the shifted tile. Tests: `motion_guard_tests.gd` and the harness step `forged_motion_refused`. Gravity is checked by its effect: a body above that limit that has not come down 3 m in 3 s is put on the ground.

- A relocation is accepted only to a host-known destination (bed, spawn, waystone, road travel); the first report is checked against the saved position; height is checked against the ground.
- The host normalises the edit normal and runs the reach check on the final, shifted tile.

**Acceptance criteria**
- Suite / harness: a forged 500 m jump, a forged first report and a forged altitude are refused and the player is snapped back; an edit with a 4000-length normal is refused.

## Phase 386 — A disconnect saves the newest state, on both sides

The disconnect save races the threaded autosave, so an older player snapshot can land last (a dupe with an item hand-over); and a disconnect saves the player but not the world, so after a SIGTERM or crash chests and the trade partner roll back while the departed player keeps the goods. Review of 2026-12-22, issues #950, #957.

**Done (2026-12-22).** Every player write takes a generation when its data is read; a write older than the one on disk is dropped (`PersistenceSlice._write_player`), so an autosave collected before a disconnect cannot replace the disconnect's record. A save job commits the players in the world's own `SaveTxn`. A trade, a chest move, a market deal or a ground pickup marks its players, and the departure of a marked player saves the world and every online player together before the disconnect goes on; other departures write one record as before. Godot delivers nothing on SIGTERM, so `tools/run_server.sh` runs the server, turns SIGTERM and Ctrl+C into the shutdown request and waits for the full save (a CI step sends the signal). Tests: `disconnect_save_tests.gd`. Limit: a server started without the wrapper still dies at once on SIGTERM and keeps the last save, in which both sides of a hand-over agree.

- Player writes carry a generation; a write older than the last written generation is dropped (or the disconnect save waits for the in-flight autosave).
- A disconnect after a hand-over saves both sides together (`SaveTxn`, as for friendships); SIGTERM runs a full save.

**Acceptance criteria**
- Suite: an autosave snapshot completed after the disconnect save does not replace it; a hand-over then SIGTERM leaves item counts conserved across both records.

## Phase 387 — The planet bake loads once per world

Every re-scope snapshot carries `seed`, and `set_world_seed` clears and reinstalls the bake synchronously: a sha256 and a 500k-cell loop on the main thread while chunk workers read the same dictionary without a lock. Review of 2026-12-22, issues #951.

**Done (2026-12-22).** `TerrainSlice.set_world_seed` and `set_world_circumference` return at once for the world already adopted, so a re-scope snapshot clears no cache and reloads no bake. A joining client's bake file is read, hashed and parsed on the `BakeJob` worker, and `Hydrology` swaps in a whole new bake table rather than changing the one chunk workers read. Tests: `planet_bake_tests.gd`, and a second harness scenario (`NET_HARNESS_WORLD=baked tools/net_harness.sh`, in CI) on an 800 km baked planet: a client walks over an area-of-interest boundary and back, keeps the same bake table, and draws no frame over 250 ms.

- `set_world_seed` is a no-op for an unchanged seed; a new bake is built off-thread and published atomically.
- The harness world gets a bake so the path is tested.

**Acceptance criteria**
- Suite: crossing an area-of-interest boundary does not reload the bake; harness: a baked world walks across a re-scope with no frame over budget.

## Phase 388 — Native and GDScript terrain agree, and late terrain records rebuild

For seeds ≥ 2³¹ the native builder offsets detail noise by the 64-bit seed while GDScript uses FastNoiseLite's 32-bit seed: beyond about 65 km the mesh and `get_height_at` differ by up to 5 m (half of fresh `--server` worlds). A generation record that arrives mid-build never rebuilds its chunk, and the native builder memoizes the planet size at startup. Review of 2026-12-22, issues #952, #960.

**Done.** The native chunk builder offsets the detail noise's far cells by the noise object's own 32-bit seed, as `TerrainSlice.detail_of` does, instead of the raw 64-bit world seed (native version 16; `WORLDGEN_VERSION` 20, because unrecorded land beyond about 65 km changes for a seed at or past 2³¹; recorded chunks keep their record). Ground records a snapshot brings or drops go through `chunk_build_queue.gd` `on_records_synced`: every such chunk that is loaded rebuilds, built or still on a worker, a build in flight is superseded, the height map a neighbour's seam guessed for it is dropped, and a superseded build no longer stores its map in the disk cache. The native build config is kept per planet size.

- `native_tests.gd`: heights and strips match the reference for three seeds past 2³¹ at 100 km; a world record without a circumference builds beyond 1,000 km as the reference after a boot on the fabric's planet.
- `terrain_stream_tests.gd`: a record delivered while the chunk is on a worker is what the built chunk stands on, and a pruned one puts a built chunk back on the generator.

- Both paths derive the same 32-bit noise seed (bump `WORLDGEN_VERSION` only if existing worlds change).
- A record arriving during a build marks the chunk dirty for a rebuild; the planet size is read per world.

**Acceptance criteria**
- Suite: native/GDScript height parity for a seed ≥ 2³¹ at 100 km; a record delivered mid-build is reflected after the build; a pre-238 save beyond 1,000 km loads.

## Phase 389 — Connection limits: handshake deadline, bounded dedup, one join

Packet dedup keys on the client-chosen type string before the handshake (unbounded memory); there is no handshake or join deadline (64 idle connections fill every slot); `server_relay` is on and `_rpc_c2h` has no role guard; repeated `join_intent` rebuilds a full snapshot, unthrottled. Review of 2026-12-22, issues #953, #958.

**Done (2026-12-22).** `src/networking/conn_gate.gd`: a connection has 20 s to prove its key and 10 minutes to enter the
world (the character screens included), or it is dropped; a receive channel exists only for the packet types the host
reads, and before the handshake only for the handshake's own. `server_relay` is off, `_rpc_c2h` is read by a host only,
a joined connection's second `join_intent` is ignored, and a negative or non-numeric sequence number is dropped. Keyed connections that have not joined may hold half the slots (at least 8, and on a small server at most all but one); past that the oldest that waited a minute go, from the address holding the most, and are told why. With the relay off, the host sends `peer_left` so the other clients remove a departed player (protocol 6).

- Dedup only known types, after the handshake, in a bounded map; a handshake/join deadline drops idle peers.
- `server_relay = false`; `_rpc_c2h` guards the role; one `join_intent` per connection.

**Acceptance criteria**
- Harness: 64 idle connections are dropped at the deadline and a real client then joins; junk type strings do not grow memory; a second `join_intent` is ignored.

## Phase 390 — Shared state stays bounded

The trade table never prunes and is deep-copied to every peer on each trade event; governance proposals are uncapped and never removed; market listings have no per-seller cap. Review of 2026-12-22, issues #954.

**Done (2026-12-22).** A trade that ends leaves the table (its last state is synced once, to its parties); each player is
sent only its own trades, and only when they change. The fabric holds the caps: `GovernanceSystem.limits` (open
proposals per author and in all, closed ones and decisions kept, text lengths) and `MarketSystem.maxListingsPerSeller`,
checked by `tools/check_economy.js`. A refusal tells the player why.

- Finished trades are pruned and a peer is sent only its own trades; proposals are capped and expire; a per-seller listing cap in the fabric.

**Acceptance criteria**
- `npm run validate`; suite: 1000 finished trades leave the table empty; the caps refuse the next proposal/listing.

## Phase 391 — A clan's chests and doors belong to the clan

The placer stays the owner after leaving a clan, and picking the chest up spills its stock, so a former member can empty a clan chest; clan doors work the same way. Review of 2026-12-22, issues #955.

**Done (2026-12-22).** A chest or door placed for a clan answers to the clan alone: `ChestSlice.pickup_refusal` decides a pick-up instead of the station's placer, needs the role permission `ChestsAndDoors.clanPickup` names (`dismantleClanStructures`), and refuses anyone who left. A former member's open chest closes, shows nothing and gives nothing, and what they placed for the clan no longer counts against their own station cap. An abandoned clan's chest keeps no one out, as its structures do.

- A clan-placed chest or door is owned by the clan; leaving drops the placer's rights; picking up a clan chest needs a clan role.

**Acceptance criteria**
- Suite: after leaving, the former member can neither open, pick up nor pass the clan's chest and door.

## Phase 392 — A server list you can trust

Listings carry unsigned addresses, so a relay host can list itself for someone else's server and see or lag every joiner; and a malicious registry, or someone on its plaintext connection, can crowd a server out with junk entries carrying a higher sequence number. Review of 2026-12-22, issues #959, #966.

**Done (2026-12-22).** A server's signed entry names the address it is listed at (`nihon-entry-v2`). The registry refuses a heartbeat whose signed address is not its source, and gossip and the client drop an entry given anywhere else, so a relay that replays a server's entry and passes its status answers on is not listed. The host asks its registries which address they see it at and signs its machine's own address or the one most of them name; `--public-address` settles it. Registry entries and sequence numbers are per host key, and the client keeps the newest entry per key and address family from each registry and tries them in turn, so junk entries hide no server. Hosts, registries and clients must be updated together.

- A listing carries its address signed by the server's host key; sequence numbers are per key; the client checks the fingerprint it reaches against the listing.

**Acceptance criteria**
- Suite: a listing whose signature or key does not match is dropped; junk entries for another key cannot replace a server's entry.

## Phase 393 — Gates that gate

The CI gates have drifted: the timing gate measures the runner (budgets raised three times in 12 days while green medians rose 1.5–2×); `tools/check_roadmap.js` parses 4-column rows but every table has 3, so it checks nothing (the roadmap contradicts itself on 356–358, and 362 was marked done on a side-branch merge); a cancelled required job counts as green in Gate health; the follow-up cap counts visual checks and the functional Perf scenarios run only with a label. Review of 2026-12-22, issues #961, #962, #963, #964.

- Timing relative to a calibration workload on the same runner; budget raises need a recorded cause.
- `check_roadmap.js` parses the real tables and fails on zero rows; 356–358 fixed; done means merged into `main`.
- A cancelled required job is not green; `fail-fast: false` in the release matrix.
- Visual checks labelled `human-verification`, outside the cap; functional Perf scenarios on every `main` push.

**Acceptance criteria**
- `check_roadmap.js` fails on a seeded contradiction; CI config passes actionlint; Gate health reports a cancelled job as red.

## Phase 394 — Keys and handshakes, hardened

Ed25519 verify accepts small-order and non-canonical keys (GDScript and native); the client acts on host packets before the DTLS certificate is verified; key backups accept any passphrase, PBKDF2 runs at 200k iterations (OWASP: 600k), and the host key file is made owner-only only after creation. Review of 2026-12-22, issues #965, #967, #968.

**Done (2026-12-22).** Both verifiers (`Ed25519.verify_gd`, `NativeEd25519` version 2) refuse a key or R that is small-order or not canonically encoded; S was already checked. A client hears only `server_hello` and `protocol_refused` until the certificate the host's key vouched for is the one its connection runs on (`NetSession.heeds`, at `_rpc_h2c`, the one way in). New key backups are version 2: at least 600,000 iterations and a passphrase of at least 12 characters, 6 of them different; version 1 backups still open at their own 200,000 floor with whatever passphrase they were made with. Host, player, backup and DTLS key files share one writer (`HostKey.save_owner_only`), which creates the file inside a directory already closed to others and renames it into place.

- Reject small-order points and non-canonical encodings in both verifiers.
- Drop host packets until the fingerprint check passes.
- A minimum passphrase strength; 600k iterations, versioned so old backups open; the key file is created owner-only.

**Acceptance criteria**
- Suite: RFC 8032 / small-order test vectors on both verifiers; an old 200k backup restores; the host key file is never readable by others.

## Phase 395 — Traders see their pack after a trade

Traders' packs are not pushed to the client after a trade, so it shows the old inventory until something else syncs it. Review of 2026-12-22, issues #969.

**Done (2026-12-22).** `TradeSlice` pushes each remote party's pack (`inventory_synced`, to its owner's peer alone) when the exchange commits, before the trade's own packets, so a client that hears "completed" already has its goods. The suite covers two clients trading with each other; the harness step `trade_packs_match` has the host and the client read the client's pack at the moment the trade completes and compares them item by item.

- Resolving a trade pushes both parties' inventories.

**Acceptance criteria**
- Harness: both clients' packs match the host right after a trade.

## Phase 396 — Lockpicking XP from a chest you own (owner's call)

Lockpicking XP has no per-lock cap, so an alt's chest is an endless farm. **Whether to cap it is a design call for the owner**; the phase waits for that decision (record it in the issue). Review of 2026-12-22, issues #970.

- If capped: a per-lock XP cap in the fabric, like the per-creature combat cap, and no XP for a lock placed by the same key.

**Acceptance criteria**
- `npm run validate`; suite: XP stops at the cap for one lock.

## Phase 397 — Client strings are throttled and parsed safely

Log lines that carry client strings are unthrottled, and `int()`/`float()` on non-numbers raise SCRIPT ERRORs. Review of 2026-12-22, issues #971.

**Done (2026-12-22).** `ClientInput` (`src/networking/client_input.gd`) checks every client packet once, before any handler: a number, flag or table field of the wrong type refuses the packet. A client's text and the refusals a client can cause are logged only through `ClientInput.warn`: 32 characters, one line, no control characters, and at most 5 lines of a kind per 10 s whoever sends them, with the rest counted on the next line. The suite sends every client packet type junk in every field the router reads, and floods the log helper.

- Client strings in logs are truncated and rate-limited; numeric fields are validated (`is_valid_int`/`is_valid_float`) before conversion.

**Acceptance criteria**
- Suite: a flood of junk strings writes a bounded number of log lines; non-numeric fields are refused with no SCRIPT ERROR.

## Phase 398 — Native edge cases, proven or closed

Unproven: a bad cache entry can free physics shapes off the main thread; an unbounded buffer can come from a damaged save; fused multiply-adds on arm64 may break bit-parity. Review of 2026-12-22, issues #972.

**Done (2026-12-22).** Shapes: real. A cached chunk entry with a bad part after a good one made shapes on the worker and freed them there; `DiskChunkCache.decode` now checks everything, the heightmap's size included, before it makes the first shape. Buffers: real. An edit's height from a save (or a host's manifest) was never bounded, and the smooth mesher samples a column over its whole span; edits outside -100 m to 10,000 m are dropped with a warning, old bare heights and a packet's edit span too (chunk records and cache entries already had caps). Fused multiply-adds: ruled out on what ships. No arm64 library is built, so arm64 runs the GDScript reference; `-ffp-contract=off` closes the risk at the build, the reason is recorded in `native/README.md`, and a test fails if an arm64 library is listed without a parity job.

- Each is proven with a test or ruled out with a recorded reason; shape frees deferred to the main thread; buffer sizes from saves capped; `-ffp-contract=off` for the native build.

**Acceptance criteria**
- Suite: a corrupt cache entry and an oversized save buffer are refused; an arm64 CI parity check (or recorded reason).

## Phase 399 — Workflow hygiene

Actions still on Node 20 (end-of-life); mutable action tags and no Dependabot; actionlint installed with `curl | bash`; no `permissions:` blocks; Godot downloaded without a cache or checksum. Review of 2026-12-22, issues #973.

- Bump actions and pin them by SHA, with Dependabot for actions; actionlint from a pinned release with a checksum; least-privilege `permissions:`; Godot cached and sha256-checked.

**Acceptance criteria**
- actionlint passes; every workflow has `permissions:`; a wrong Godot checksum fails the job.

## Phase 400 — Docs that match the repository

README Status still says "220+ phases"; #817 is open though Pages and Discussions are live; the perf baseline doc is stale; `package.json` says 0.0.1 instead of 0.4.0. Review of 2026-12-22, issues #974.

**Done (2026-12-22).** `package.json` and its lock say 0.4.0, and `tools/check_version.sh` (CI, and the release workflow's first job) fails when they differ from `project.godot`; CI and the release dry run of a pull request also fail when that version is older than the latest `v*` release tag (a tag's or a manual run skips that, so an older release can be rebuilt); a release PR's newer version passes, and the release fast path now accepts the two JSON version lines. The README Status and the playtest baseline's measured column are current. Pages and Discussions are live (the wiki answers 200, `PAGES_ENABLED` is true), so #817 closes.

- Update each; close #817; a check that `package.json` matches the latest release tag.

**Acceptance criteria**
- The version check passes in CI.

## Phase 236 — Changing hair style and colour: scissors and dye, at a Stylist Bench (done)

Decided by the owner on 2026-11-06 (Deferred): not the creation screen, but a separate screen, open
only to a player who has crafted scissors (style) or dye (colour). Un-parked on 2026-12-17, when the owner added
that a hair style is changed only at a **Stylist Bench**, a placed station like the Writing Station (Phase 332).

- **Fabric first** (separate PR): scissors (smithing, worn on use, durability) and dyes (alchemy,
  one per colour family, consumed on use), with their recipes, technologies and the hair styles and
  colours each unlocks. Styles and colours are the ones the creation screen already offers (Phase
  181); no new art. A `StylistBench` item, built at a carpentry bench (recipe, technology and its writing in
  the same shape as `RecipeWritingStation`) and a `stylist bench` entry in `fabric/gameplay/stations.js`, placed
  like any station, no gear tier. A placeholder model at its key lands with it (placeholder rule).
- **Runtime:** a **Barber** window, opened from the Character window, shows the styles and colours. A style
  needs scissors in the inventory **and** a placed Stylist Bench within station reach; a colour needs the
  matching dye. E at a Stylist Bench also opens the Barber window. The client sends the choice; the host checks
  the item and, for a style, the bench in reach (the host's own station lookup, never a client claim), wears the
  scissors or consumes the dye, updates the character's appearance and syncs it to peers in range. A choice
  without the item, a style away from a bench, or a style or colour not in the table, is refused. Away from a
  bench the style list is shown greyed with the reason.
- The doll in the Character window and the player's body in the world show the change at once.
- Labels and refusals (`needs_scissors`, `needs_dye`, `needs_stylist_bench`) are `I18n.t()` keys in `en` and
  `pt_BR`; the bench refusal uses `writing.refused.station_required`'s pattern (`{0}` = the station's content key).

**Acceptance criteria** (done: `fabric/gameplay/barber.js`, `tools/check_barber.js`, `src/character/barber_{rules,slice}.gd`,
`src/ui/barber_window.gd`, `src/tests/suites/barber_tests.gd`, `src/tests/net_harness_barber.gd`)
- `npm run validate` and `check-drift` pass; a `tools/check_barber.js` rejects a dye whose colour is
  not a creation colour and a fabric without a `stylist bench` station and its placement item, and CI runs it.
- A suite test changes the hair style with scissors at a Stylist Bench (durability drops by one) and the colour
  with a dye (one dye consumed), and asserts the appearance saved on the character is the new one.
- A suite test asserts the host refuses a style change without scissors, a style change with scissors but no
  Stylist Bench in reach (nothing worn, appearance unchanged), a colour change without the matching dye, and a
  style or colour id not in the table.
- A suite test asserts the Stylist Bench is built at a carpentry bench and placed like the other stations.
- A suite test asserts every Barber label and refusal key exists in both `en` and `pt_BR`.
- A net harness step: a client changes its hair colour and a second viewer sees the new colour on
  that body (the harness runs one client process, so the viewer is the host, whose record tells every peer in range).

Related: #356 (confirm the hair/eye/beard colour-mask mapping against the production art) checks the same colour
regions a dye changes.

## Phase 251 — A human playtest: what would make the game fun

The owner plays the game, as a new player would, to find what keeps it from being fun. Per the rule
at the top of this file this is not an automated criterion: it is tracked as a GitHub issue, and its
findings come back as new phases.

- Before the session: a release build from Phase 248 on the fabric world of Phase 238, a fresh
  character, and a checklist in the issue (first hour, gathering and crafting, building, combat,
  travel, playing with a friend, performance, anything confusing or dull).
- After: each finding becomes a GitHub issue (bug, polish or feature), and the ones worth a phase
  are written into this file with automated acceptance criteria.

**Acceptance criteria**
- A GitHub issue for the playtest exists with the checklist, and this phase records its number.
- The phase is done when the issue is closed and every finding is filed as an issue or a new phase.
- Revised 2026-11-12: the playtest repeats. After every five feature phases closed since the last
  one, a new issue is opened from the same checklist and this phase's number is reused; a phase that
  starts while such an issue is overdue is noted in its PR.
- Revised 2026-11-13: this phase is a standing checkpoint and is never closed. Each session's issue
  is closed when its findings are filed; the phase itself stays in the priority order, where the
  owner places it.

Open human checks to cover in a session: #133 (frame times and seams on a 20-chunk walk), #134 (walk, mine and build
10,000 km from the origin) and #674 (does the chibi placeholder rig look good).

**Sessions**
- 2026-11-06: four bugs and three menus, filed as Phases 219–226.
- 2026-11-13: the first hour and the character, filed as Phases 259–266 (top of the priority
  order). Findings: the character starts with a tunic and an axe instead of nothing; there is no
  gentle area to start in; tools need a bench and bare hands cannot chop; gathering is one click
  with no sense of how long it takes; a dig takes a visible while to change the ground; a drop of a
  stack has no way to choose how many; the character is ugly and not the chibi style the owner
  wants; the creation screen does not show the chosen hair style; the Character window shows a
  different body from the one walking in the world.
- 2026-11-20: the first session with a second player, filed as Phases 291–296 (after 287 in the priority
  order). Findings: other players are drawn as shapes, not people; other players and creatures jump instead of
  walking; a right click moves the pointer up-left; the market shows the seller's id. The owner also dropped
  the tool concept for equipment categories and traits.
- 2026-11-29: filed as Phases 304–313 (after 247 in the priority order). Findings: rock-like streaks on far grass
  from the level of detail; trees, branches and rocks floating; the camera going under the ground in a dug hole; no
  creature HP or damage shown in a fight; stations on U and no prompt for what is interactive; a new world starting
  at night; creatures appearing late and out of nothing; work using any tool in the pack instead of the held one;
  no durability in the hotbar or details on right click; the same skill shown several times in the skill window.

## Phase 271 — The skill wheel: professions around the edge, shared skills in the centre

The skills window is a grid of buttons labelled by tier ("novice"), not by skill. The game has no
classes: the rim shows the professions (Blacksmith, Arcanist, Ranger and the rest), which a player
earns from skill tiers and can hold several of. There is no `Novice` entity; the centre is where the
skills anyone uses sit, with no label.

- **Fabric (separate PR):** each skill and each tier unlock it grants (recipes, abilities and passive
  bonuses already in the fabric; a tier with nothing to show gets a passive bonus in the same PR)
  becomes a node with an **affinity** per profession (derived from the professions' `relations`,
  overridable in the fabric; a skill no profession names has none) and a **depth** from 0 (anyone's)
  to 1 (unique to a profession, advanced). A validator rejects affinities that sum to neither 0 nor
  1, an affinity to an unknown profession, or depth that does not grow along a skill's tiers.
- **Layout as a pure function:** professions sit on an outer circle, evenly spaced. A node's angle is
  the affinity-weighted mean of its professions' angles, and its radius grows with depth, so an
  advanced, blacksmith-only smithing passive sits next to Blacksmith on the rim while a skill shared
  by Blacksmith and Warrior sits between them, nearer the centre. A node with no affinity sits in the
  centre disc. Lines join a node to the node it requires.
- **Drawing:** each node shows the skill's localized name (never the tier), an icon and a state
  (unlocked, available, locked); each profession on the rim shows its name, icon and state (locked,
  active, mastered). Zoom and pan as in Phase 270.

**Acceptance criteria**
- `npm run validate` and `check-drift` pass; the validator's self-check rejects affinities that sum
  to neither 0 nor 1, an unknown profession and a depth that decreases along a skill.
- Suite tests: the layout is identical across runs; a node with all affinity on one profession lies
  on that profession's ray; a deeper node of the same profession lies farther from the centre; nodes
  with no affinity lie inside the centre disc; no node label equals a tier name or an entity id.
- Every new string is in both locales.

## Phase 272 — A skill's own page, and where the player's focus went

- **Details window:** selecting a skill node opens its page: name, description, level and XP with a
  bar to the next level, what the next tiers unlock (passive or active), what trains it (the work
  kinds of Phase 207 and the recipes, creatures or materials that give it XP), the professions it
  leads to, and the player's focus on it with the bonus it gives now.
- **Focus:** the host counts, per player and per skill, the **active minutes** in the last
  `FocusWindow` of play time (fabric, default 1 hour): a minute counts for a skill when the player
  earned host-granted XP in that skill during it (one minute can count for several skills). It is
  play time, not wall-clock time: time logged off neither adds focus nor ages it. Minutes older
  than the window drop out.
- **The dedication bonus:** XP granted in a skill is multiplied by
  `1 + maxBonus × activeMinutes(skill) / windowMinutes` (fabric, default `maxBonus` 0.25), so one
  straight hour on one skill earns +25% in it and half an hour earns +12.5%. It is a bonus only: a skill
  with no focus earns the normal rate, never less, so trying something new costs nothing. The host
  applies it once, in `grant_skill_xp`, so every XP source gets it and none gets it twice.
  `grant_skill_xp` takes whole XP and many grants are 1 or 2, so the bonus's fraction is carried per
  player and skill (persisted with focus) and paid when it reaches a whole point, instead of being
  rounded away.
- **Display:** the details page and the wheel's centre show focus as shares by skill, grouped by the
  skill categories (combat, crafting, magic, exploration, social, gathering; Phase 274), so a player who spent
  the evening forging sees Smithing lead and the Blacksmith side of the wheel light up.
- A newly unlocked node pulses on the wheel and the toast (Phase 260) opens its page.

**Acceptance criteria**
- `npm run validate` and `check-drift` pass with `FocusWindow` and `maxBonus` in the fabric; the
  validator rejects a negative bonus and a window of zero.
- Suite tests: the page's level and XP match the skill state; a minute with XP in a skill counts once
  for it; minutes older than the window drop out and time logged off does not age them; the
  multiplier is 1 with no focus, `1 + maxBonus` with a full window on one skill and never below 1; a
  grant is multiplied exactly once; 100 grants of 2 XP at +25% pay exactly 250 XP (the fraction is
  carried); focus is synced only to its own player; an unlock emits the toast
  that opens its page.
- Every new string is in both locales.

## Phase 277 — Sound gaps: other players' footsteps, rock underfoot on cliffs, music on the main menu

Phase 276 wired the first sounds but left three gaps the owner wants closed (agreed 2026-11-18). Each one uses
the event table and the `Sound` API from Phase 275 as they are; new events get placeholders through
`tools/gen_placeholder_audio.py`.

- **Other players' footsteps:** a remote player walking on the ground plays the same `footstep.<surface>` events
  as the local player, at that player's feet, with the same step cadence (`step_due`, one step per 1.6 m) driven by
  the synced position, not by local input. Steps beyond the event's `maxDistance` from the listener are skipped
  before any player node is made. A teleport or a correction snap does not count as distance walked.
- **Rock underfoot on cliffs:** where the ground under the feet is steeper than a slope threshold set in the
  fabric `footsteps` table, the surface is `stone` whatever the biome's ground material, so a cliff sounds like
  rock. The threshold and the override live in the fabric, not in code.
- **Music on the main menu:** the main menu plays a music track on the Music bus (a new `music.menu` event or
  `music.main_theme`, as the fabric decides) and cross-fades into the in-world music when a world loads. Leaving to
  the menu cross-fades back: today `AudioWiring.unwire` (run when the world's root is freed for the menu) cuts the
  music and ambience at once, so this phase replaces that cut with a fade into the menu track. The dedicated server
  still plays nothing.

**Acceptance criteria** (done: `remote_step`, `footstep_event_at`, `start_menu_music` in `src/audio/audio_wiring.gd`,
the `slope` and `music` tables in `fabric/gameplay/sounds.js`, the Phase 277 tests in
`src/tests/suites/sound_wiring_tests.gd`, `src/tests/net_harness_audio.gd`)
- [x] `npm run validate`, `check-drift`, `node tools/check_sounds.js` and `python3 tools/gen_placeholder_audio.py
  --check` pass; the validator rejects a slope threshold outside 0–90°.
- [x] Suite tests (through `Sound.trace`, not audible output): a remote player walking 3.2 m on grass fires two
  `footstep.grass` events at its position; a remote player beyond `maxDistance` fires none; a teleport fires none; a
  step on a slope above the threshold picks `stone`, one below keeps the biome surface; the menu starts its track
  and loading a world cross-fades to the world track; leaving to the menu fades back to it
  instead of cutting; a server boot plays nothing.
- [x] Net harness step (`remote_footsteps`): the second client hears (traces) the first client's footsteps (the
  harness's one client traces the host's body).
- [x] No new user-facing strings, or every new one is in both locales.

## Phase 278 — Rocks and branches that look like rocks and branches

Owner's playtest, 2026-11-19: loose stones and branches on the ground both look like the same grey box. The cause
is in `src/world/loose_item_slice.gd` (~363–383): every kind shares one `BoxMesh` (0.35×0.18×0.35) in one
MultiMesh, and the per-instance colours (brown, grey) never show because no material sets
`vertex_color_use_as_albedo` (the tree pool does, `src/core/multimesh_pool.gd`). Meshes for both already exist at
`models/items/Branch.glb.raw` and `models/items/LooseStone.glb.raw` and are not used.

- One MultiMesh per loose kind, its mesh taken from the kind's item model (`AssetOverlay.item_model_key`), so a
  branch is a long thin stick and a stone a lump. The box stays only as the fallback when a key fails to load, and
  the fallback gets the vertex-colour material so the two kinds at least differ in colour.
- Each instance gets a yaw and a small scale jitter (0.85–1.15) seeded by its cell, so a field of them does not
  repeat; the jitter is deterministic, so host and client agree, and the pick-up ray still uses the logical
  position.
- Up to three variants per kind (`models/items/<Id>_v<n>.glb.raw`, n = 1..2, optional) are chosen by the same
  seed when present; placeholders for each variant key land with this phase. Art: assets Phase A40.

**Acceptance criteria** (done: `look_at_tile`, `variant_keys`, `loose_mesh` and `redraw` in `src/world/loose_item_slice.gd`, `VARIANT_ITEMS` in `tools/gen_item_assets.py`, `src/tests/suites/loose_item_visual_tests.gd`)
- [x] Suite: the loose-item renderer builds one MultiMesh per kind present, with the kind's model mesh (not a
  `BoxMesh`) when the key loads; with a missing key it falls back to the box and the material has
  `vertex_color_use_as_albedo`; the same cell gives the same yaw, scale and variant on two builds; a variant key
  that is absent is never picked.
- [x] Suite: every loose kind in the fabric has a placeholder model at its key, and every variant key has one.
- [x] Playtest bot `tutorial` step still passes: it picks up a branch and a loose stone (`_pick_loose`), and
  pick-up by aim is unchanged.

## Phase 279 — Pick up with E

Owner's playtest, 2026-11-19: picking up is on T (`PICK_KEY := KEY_T`, `loose_item_slice.gd:26`) and should be on
E, the key most games use. Bare E today toggles all equipment on and off (`player_slice.gd`, "inspect the naked
body"), and both keys are in `Hotbar.RESERVED_KEYS`.

- Picking up moves to E. The equipment toggle moves to T (the freed key). Both stay reserved for hotbar boxes.
- The keys become input-map actions in `project.godot` (`pick_up`, `toggle_equipment`) instead of hard-coded
  key codes, so later rebinding (an options-window task) has something to rebind. The handlers read the action,
  not the keycode, and still ignore Alt+letter window shortcuts and focused text fields (Phase 219).
- Every on-screen hint that names the key (`src/ui/input_labels.gd`, tutorial texts, the help overlay) reads it
  from the action, so no text says "T" for picking up. Locale strings that embed the letter take it as a param.

**Acceptance criteria** (done: `pick_up` / `toggle_equipment` in `project.godot`, `InputLabels.is_bare_action_press` in `src/ui/input_labels.gd`, `src/tests/suites/pick_up_key_tests.gd`)
- [x] Suite: an E press with a pickup in reach emits the pick-up intent; a T press emits the equipment toggle; E in a
  focused text field does neither; Alt+E still opens the inventory and does not pick up.
- [x] Suite: no `KEY_T` or `KEY_E` literal remains in the pick-up or equipment-toggle handlers (a source audit like the
  existing ones); the input labels for `pick_up` and `toggle_equipment` resolve to E and T.
- [x] Playtest bot `tutorial` step passes with E (its `_pick_loose` helper presses `KEY_T` today; it moves to
  the key bound to the `pick_up` action, not a literal).
- [x] Locale check: no new string in one locale only.

## Phase 280 — The hotbar item in the hand

Owner's playtest, 2026-11-19: putting an item in the hotbar and selecting it shows nothing in the character's
hand. Today `hotbar.selected_item()` only feeds station placement; held meshes exist only for worn equipment
(`CharacterSlice._attach_equipment`, Phase 153, `socket_weapon_r/l`).

- The selected hotbar slot is the held item: its model (`AssetOverlay.item_model_key`, the box fallback when absent)
  is attached to `socket_weapon_r`, replacing the main-hand equipment mesh while the slot holds something other
  than the equipped main-hand item; an empty slot shows the equipped main hand (or nothing).
- Two-handed carries and stations (Phase 268) keep their own pose; a station in the slot shows its carried
  form in both hands, not a full-size station.
- The held item is shown to other players. The hotbar is client-side UI (`src/ui/hotbar.gd` `slots` holds item ids,
  saved locally), so the host has no slot to check: the client sends the selected item id (or empty), and the host
  checks the player holds at least one of it in their inventory and that it is holdable (an item, not a skill
  entry), rate-limits changes, and syncs the held item id to peers in range. The host re-checks on inventory
  change: when the held item leaves the inventory, the host clears it and syncs empty (trust boundary).
- `RigTree.attack_clip_for` and the work swing (Phase 281) read the held item, so a pick held from the hotbar
  swings as a tool.
- Each item's grip (offset and rotation at the socket) comes from the item's model (a `grip` node when present,
  else the model origin); no per-item offsets in code. Art: the item meshes exist (assets A8, A11, A21, A34).

**Acceptance criteria**
- Suite: selecting a slot with an item attaches that item's mesh under `socket_weapon_r`; selecting an empty slot
  restores the main-hand equipment mesh; a missing model key gives the box fallback; switching slots frees the old
  mesh (no orphans); a `grip` node offsets the mesh.
- Suite (host): a held-item message naming an item the player does not have, an unknown id or a skill entry is
  refused and syncs nothing; more changes than the rate limit in a second are dropped; dropping or using up the
  last held item syncs empty.
- Net harness step: client B sees client A's held item id change when A selects another slot.

## Phase 284 — Hair that sits on the head

Owner's playtest, 2026-11-19: hair looks like it floats above the head. Hair meshes are parented to a
`BoneAttachment3D` on the `Head` bone at the bone origin with no fit (`avatar_builder.gd` ~44–70), so the fit
depends on each glb's origin matching the head, and the head size differs by body and proportion sliders.

- Each head mesh carries a `hair_anchor` node (scalp top) and each hair mesh a matching `anchor` node; the builder
  places the hair so the two coincide. Missing nodes fall back to today's placement.
- The hair is scaled with the head when proportion sliders change head size, so a bigger head does not poke
  through or leave a gap.
- A suite check measures the gap between each hair's inner surface and the head's scalp for every hair × head
  pair and fails above 1 cm (or any head vertex outside the hair's inner shell in its covered region, above 0.5 cm).
- Placeholders for heads and hair gain the anchor nodes. Art: assets A43 rebuilds hair to the scalp.

**Acceptance criteria**
- Suite: for every hair id and head id (placeholders), anchors coincide after attach (≤ 1 mm); the measured
  scalp gap is ≤ 1 cm; with head scale 1.2 the gap stays ≤ 1 cm.
- Suite: a hair glb without an `anchor` node attaches as before (no crash, logged once).
- Character creation tests (Phase 180/181) still pass.

**Done (placeholders).** The chibi heads and bodies carry `hair_anchor` (scalp top, under the Head bone) and every
hair mesh an `anchor`; `AvatarBuilder.attach_hair` fits by them (`fit_transform`) when the rig scene has a head
anchor and keeps the old placement otherwise (logged once per style). The hair sits on the Head bone attachment,
so it grows with a scaled head. The default `player_rig` has no head anchor until the art of assets A43 lands.

## Phase 285 — Grass without black spots

Owner's playtest, 2026-11-19: the grass ground texture shows black spots. First suspect, on the art side: the prod
`grass_albedo` may carry near-black texels that mipmaps spread (assets A44); check the prod map and its mipmaps
before changing the shader. In `src/terrain/terrain_material.gdshader` the blend sum cannot reach zero from dark
texels: the layer with the highest `height[i]` always adds `b = blend_depth`, so `sum >= blend_depth`. The shader
can still draw black or NaN where `blend_depth` is set to 0 (`col / sum` with `sum == 0`), where the blended
normals cancel (`normalize(nrm)` of a zero vector), and where every layer weight is at or below 0.002 (all
heights −1, `col` stays zero, black albedo); a vertex with total weight under 0.01 takes the vertex `COLOR` path
instead, so a dark vertex colour there also shows as a dark spot.

- The shader guards both divisions (`max(sum, 1e-4)`, a fallback normal when the length is near zero) and never
  outputs NaN; when no layer passes the 0.002 cut, the largest-weight layer is used alone instead of black.
  `blend_depth` is clamped above zero (`hint_range` minimum > 0).
- The blend height comes from a per-layer height value (the albedo luminance remapped and clamped to a floor per
  layer in the fabric `terrain_material` entity), not raw brightness, so no layer's dark texels all lose at once.
- A GDScript mirror of the blend (`terrain_weights.gd` already mirrors the vertex side) computes the pixel weights
  for tests.
- The terrain map loader rejects (logs and uses the placeholder) a map whose mean luminance or darkest-1% texels
  fall below fabric-set floors, so a broken prod map cannot ship black ground.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass with the height floors; the validator rejects a floor outside 0–1.
- Suite: the GDScript blend mirror returns finite weights summing to 1 for zero vertex weights, all-black
  albedo and a zero normal, and picks the largest-weight layer when every weight is at or below 0.002; the shader
  source contains the two guards and a `blend_depth` minimum above zero (source audit).
- Suite: a synthetic map whose darkest 1% is black is rejected by the loader and the placeholder used; the public
  grass placeholder passes.

**Done.** Fabric `heightFloor`, `minMeanLuminance` and `minDarkLuminance` per terrain material (validated 0–1,
`tools/check_terrain_materials.js`); the shader floors the blend height per layer, guards both divisions and the
normal, always draws the heaviest layer and has `blend_depth` as `hint_range(0.01, 1.0)`; `src/terrain/terrain_blend.gd`
mirrors the blend; `TerrainMaterial.checked_albedo` refuses a dark map for the placeholder. The art-side check of
the production `grass_albedo` (assets A44) stays with the assets repo.

## Phase 286 — Men and women who look different

Owner's playtest, 2026-11-19: male and female characters look the same. Every body uses one rig mesh
(`DEFAULT_RIG_KEYS`); the body id only picks texture sheets. `chibi_body_m/f` and `chibi_head_m/f` exist but only the
creation tests load them; the fabric presets differ only slightly (height 0.75 vs 0.8, shoulders 0.95 vs 1.0).

- The body type picks its own body and head meshes on the shared skeleton and clips: `models/characters/bodies/
  <id>.glb.raw` and `heads/<id>.glb.raw` are attached by `attach_rig` for the character's body and head ids, the
  single rig mesh staying as the fallback.
- The shapes differ in a way the stylised (chibi) look can carry, readable at gameplay distance: the male has
  broader shoulders, narrower hips, a thicker neck, a squarer jaw and a heavier brow; the female has narrower
  shoulders, wider hips, a narrower waist, a modest bust, a softer jaw and longer lashes. Non-sexualised, matching
  the game's style guide.
- The fabric presets widen the default proportion gap (shoulder and hip width, height) and the sliders keep
  working on both bodies. The clips stay shared; the walk can take a per-body
  hip-sway weight from the fabric.
- Placeholders for both bodies and heads are regenerated with those differences measurable. Art: assets A45.
- Equipment (Phase 153) still fits both bodies: socket positions come from each body's skeleton pose.

**Acceptance criteria**
- Suite: a male character attaches `chibi_body_m` and a female `chibi_body_f` (placeholders); the attached meshes
  differ; measured on the placeholders, the male's shoulder/hip width ratio is at least 15% above the female's.
- Suite: every equipment slot's socket exists on both bodies; a chestplate attaches on both.
- Character creation and playtest `create`/`character_sheet` steps pass; the doll renders each body.

**Done (placeholders).** `AvatarBuilder.rig_key` picks `models/characters/bodies/<body>.glb.raw` when the manifest
lists it (the single rig stays the fallback); that body has no head of its own, so `attach_head` puts
`heads/<head>.glb.raw` on the Head bone. Male: broad shoulders, narrow hips, thick neck, square jaw, heavy brow.
Female: narrow shoulders, wide hips, narrow waist, modest bust, soft jaw, lashes. Presets widened (male height 0.85,
shoulders 1.1; female height 0.75, shoulders 0.9, the slider bounds). The optional per-body walk hip-sway weight is
not done. The playtest `create`/`character_sheet` steps need a display and run in CI.

## Phase 287 — Fighting that reads: combos, impact timing and hit reactions

Owner's playtest, 2026-11-19: fighting animation could be much better. Today one clip plays per attack, picked by
the main-hand item (`RigTree.attack_clip_for`: `attack_unarmed`, `attack_tool`, `attack_1h`), with no variation,
no link between the clip's strike and the damage, and the target barely reacts.

- Combos: repeated attacks within a window cycle through variants (`attack_1h`, `attack_1h_2`, `attack_1h_3`;
  `attack_unarmed`, `attack_unarmed_2`; two-handed weapons get `attack_2h`, `attack_2h_2`). The chain table
  (clip order, window, per-step damage multiplier and timing) lives in the fabric; a missing variant falls back
  to the base clip.
- Impact timing: the host resolves the hit at the clip's `impact` marker time (from the fabric table, which
  mirrors the asset's marker), not at the click; the client plays hit effects and sound at the same frame.
- At impact the host re-checks everything it checked at the click, with the state at impact: attacker and target
  both alive, target in range of the attacker's current position, and the damage from the weapon and combo step
  the swing started with (switching weapon mid-swing cancels it). The pending hit is cancelled if the attacker
  dies, is staggered, or starts another action before impact; a cancelled hit deals nothing and sends no hit sync.
- Upper-body attacks: attacking while moving plays the attack on the upper body over the walk/run (a bone-mask
  blend from the spine up), so the feet keep moving.
- Hit reactions: a struck player or creature plays `hit` (light) or `stagger` (heavy, past a damage share set
  in the fabric), with a short knock-back direction away from the attacker; a block/parry clip is out of scope.
- A short camera shake and a 40 ms hit-stop on the attacker's client for a landed hit, both switchable in the
  options window (new keys in both locales).
- New clip keys get placeholders on the public `player_rig` first. Art: assets A46.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass with the chain table; the validator rejects a chain step naming a clip
  outside the rig contract, or an impact time outside 0–1.
- Suite: three attacks inside the window play `attack_1h`, `attack_1h_2`, `attack_1h_3`; a pause past the window
  restarts at the first; a rig without a variant plays the base clip.
- Suite (host): damage is applied at the impact time, not before; a hit above the stagger share plays `stagger`
  on the target, below it `hit`; the knock-back points away from the attacker.
- Suite (host): a target that leaves range before impact takes no damage; a target that dies before impact takes
  no further hit; an attacker who dies, is staggered or switches weapon before impact deals nothing.
- Suite: attacking while walking keeps the lower body on `walk` (blend mask applied).
- Playtest bot `fight` step passes and records the clip sequence.

**Done.** Fabric `CombatCombos` (validator, `tools/check_combos.js`, CI step); `combo_chain.gd` (variants, window,
fallback); `pending_hit.gd` + `BattleSlice.tick_impacts` (the host deals a player swing at the clip's impact time
after the re-checks (alive, not immobilised or staggered, not carrying a body, target living, untamed and in reach by exact
positions); the swing clip plays at the click and a click during a swing in flight is ignored); hit/stagger by the
fabric share, with the struck creature pushed `knockbackLight`/`knockbackHeavy` metres away (`CombatWiring.push_struck`; a
player's body is moved by its own client);
the bone-masked `UpperAttack` one-shot; `HitFeel` camera shake and hit-stop with the `camera_shake` / `hit_stop`
options (both locales); the playtest `fight` step records the clip sequence and waits out each impact. The host
announces a swing to clients in range at the click (`combat_hit` outcome `swing`), so observers see it then.

## Phase 288 — Recipe cards you can read: a real icon area in the crafting window

Owner's playtest, 2026-11-19: the crafting window does not show the items to craft properly; the part with the
item icons is too thin. In `src/ui/craft_window.gd` the card grid sits in a `ScrollContainer` with
`SIZE_EXPAND_FILL` and no minimum height, sharing the window's height with the search field, the tabs and the
detail panel below, so the detail takes the space and the grid shrinks to a strip. Each card is a 92×76 `Button`
with `expand_icon`, so the icon gets what is left of 76 px after the text line (11 px font) and shrinks further
when the name wraps.

- The card grid gets a minimum height of at least two full card rows, and the window's minimum size grows to fit
  it; the detail panel scrolls on its own instead of squeezing the grid.
- A card is a fixed layout, not a `Button` icon: a square icon area of at least 56×56 px (`TextureRect`,
  `STRETCH_KEEP_ASPECT_CENTERED`), the name under it on up to two lines with ellipsis, and the count badge in a
  corner. The selected card has a visible border; a card that cannot be crafted is dimmed but its icon stays
  readable. Applies to the hand window and the station windows (Phase 269), which share the class.
- The column count follows the window width (cards keep their size; a wider window shows more columns), so a
  resized window never squeezes the icons.
- The detail panel's input icons grow from 24 to 32 px.
- No new user-facing strings, or every new one is in both locales.

**Acceptance criteria** (done: `src/ui/craft_window.gd`, `src/tests/suites/crafting_window_tests.gd`, the bot's `craft` step)
- [x] Suite: a hand window built with the default size has a grid area at least two card rows tall; every card's
  icon rect is at least 56×56 px and square; with a long localized name the icon rect keeps its size; the
  column count is the most cards (with the grid's separation) that fit the grid's width, at three window widths.
- [x] Suite: a station window (Phase 269) gets the same card layout; the detail panel's input icons are 32 px.
- [x] Playtest bot `craft` step screenshot is taken with the window open and the step checks the card icon sizes.

## Phase 290 — Digging that does not drag: a faster shovel on the way to rock

Owner's playtest, 2026-11-19: digging with the shovel takes too long, so getting through the soil to the rock the
tutorial asks to mine (`tutorial.mine_stone`) is slow. Today (`fabric/gameplay/work_times.js`) soil is 0.8 s and
grass 0.6 s at speed 1.0, the stone shovel works at 0.6 (1.33 s a soil block), and each block is a separate host
round trip with its own bar.

- Digging soil is about twice as fast with the first shovel: the stone shovel's `shovel` speed goes from 0.6 to
  1.2. The stone shovel is the only shovel today; a later (forged) shovel must work at 1.2 or more, and the
  work-time validator rejects a shovel slower than the stone one. Soil, grass, sand and snow base times are left
  as they are, so bare hands and the pick are unchanged.
- A dig hold carries on to the next soil block under the crosshair without a gap: the next target's
  `work_start_requested` is sent when the current one completes, not on the next frame after the host answers,
  so a trench feels like one continuous dig.
- The tutorial area keeps the rock close under the surface: `tutorial.mine_stone` completes on one Ferrite
  gathered (Ferrite is the host rock of most biomes, `ore_field.gd`), and within 16 m of the newcomer-grounds
  spawn (Phase 261) the Ferrite under the soil is at most 2 blocks down. This is checked against world-gen, not
  made by changing it, so there is no `WORLDGEN_VERSION` bump. If world-gen does not give it, the step's target
  marker points to the nearest exposed Ferrite face within 30 m instead.
- The work-time table records the change in its comment (Phase 290) so the balance history stays readable.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass; `tools/check_work_times.js` still rejects bad tables.
- Suite: the host's dig duration for a soil block with a stone shovel at Mining novice is at most 0.7 s; bare
  hands and pick durations on soil and rock are unchanged.
- `tools/check_work_times.js`: a table with a shovel slower than `StoneShovel` is rejected.
- Suite: on the pinned playtest world, either every column within 16 m of the newcomer spawn has Ferrite at
  most 2 blocks under the surface, or the `mine_stone` step's marker names an exposed Ferrite face within 30 m.
- Playtest bot `tutorial` step completes the dig and mine-rock steps within a time budget set from the new
  speed (dig-to-rock under 5 s of holding).

## Phase 291 — Right-click look puts the cursor back where it was

Owner's playtest with a second player, 2026-11-20 (Phase 251): every right click moves the mouse pointer up and to
the left. Cause: `PlayerSlice._begin_look` stores `get_viewport().get_mouse_position()`, which is in the root
viewport's coordinates, and `_end_look` hands it to `Input.warp_mouse`, which takes window pixels. With
`window/stretch/mode="canvas_items"` the two differ by the stretch scale whenever the window is larger than the
base size, so the pointer lands closer to the top-left corner on every release, by more the larger the window.

- Store and restore the pointer in one coordinate space: read the window position (`DisplayServer.mouse_get_position`
  minus the window position, or `get_window().get_mouse_position()`) and warp to it, or convert the stored viewport
  position through the root viewport's final transform before warping. One helper does the conversion; nothing else
  calls `warp_mouse` with a viewport position.
- The same fix covers every other `warp_mouse` call (grep finds them), and the cursor is not moved at all when the
  look ends because the window lost focus.
- A right click that never becomes a look (pressed and released with no motion) leaves the pointer exactly where it
  was.

**Done.** `src/player/pointer.gd` is the only `warp_mouse` caller: it converts the stored viewport position through
the viewport's final transform and does not warp when the window lost focus. The suite checks the round trip at
scales 1.0/1.5/2.0 through `_begin_look`/`_end_look` on a stretched SubViewport (the stored position is set directly, since an unparented viewport has no pointer), ten looks without
drift and a grep for stray `warp_mouse` calls.

**Acceptance criteria**
- Suite: with a stretch scale of 1.0, 1.5 and 2.0 (window size set against the base size), `_begin_look` then
  `_end_look` restores a pointer stored at (100, 100), the window centre and the bottom-right corner to within 1 px
  of where it started.
- Suite: ten looks in a row leave the pointer where it started (no drift).
- `tools/check_*.js` (or a suite grep test) rejects a `warp_mouse` call outside the helper.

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

## Phase 293 — Other players look like people

Owner's playtest, 2026-11-20: another player is a set of geometric shapes with a name and title above it, not a
person. Cause: `PeerWiring._on_remote_avatar_state` creates every remote player as the placeholder
`TravellerHuman` creature and asks for the peer's look afterwards (Phase 181); the look either never reaches the
body or the placeholder body has no chibi player rig to put it on, so the player rig, hair, clothing and held item
the local player sees on themself are never drawn for anyone else.

- A remote player is built from the same `player_rig` and the same body spec as the local player and the Character
  window (Phase 266's one-body rule): body type (Phase 286), skin, hair (Phase 284), worn equipment and the hotbar
  item in the hand (Phase 280). One function builds a player body from a look dictionary, and all three callers use it.
- The host sends the look with the peer's first state in a client's AOI (not on a later request), and again when it
  changes (equipment, hand item, hair); until it arrives the body is the default player body, never a creature.
- The name and title plate stays, placed above the rig's head bone instead of a fixed height.
- The placeholder rule holds: a world without the private art shows the public placeholder player rig, which is a
  person (head, torso, arms, legs), not primitive shapes.

**Acceptance criteria**
- Suite: a remote avatar is built from the player rig, not the `TravellerHuman` creature; its body type, hair,
  skin and equipment match the look dictionary it was given.
- Suite: the local player, the Character window and a remote avatar built from the same look produce the same
  mesh set and bone count.
- Suite (host): the first `player_states` entry for a peer new to a client's AOI is followed by that peer's look in
  the same tick; an equipment change sends the look again.
- Net harness step: two clients, each sees the other as a player rig with the other's chosen hair and body type.

Done: `CharacterSlice.build_player_body(look, pos)` builds the client's own body at boot and every remote player;
the host sends a peer's look just ahead of its first state in a client's AOI (relayed players through
`RelayBatch.entered`, the host's own body through `introduce_host_body`), reading each look once (a cache replaced
on `player_look_changed`), and the hand item on AOI entry (`aoi_pair_entered`). The creation look carries no gear,
so an equipment change is not a second look: the existing `peer_equipment` sync carries it and the suite checks the
remote body wears it. The harness has one client, so its step `remote_player_body` checks the client drawing the
host's body in the host's look without asking for it, and the host pushing it; a listen host still draws its
clients as capsule ghosts (not in this phase's scope).

## Phase 294 — Other players and creatures walk instead of jumping

Owner's playtest, 2026-11-20: another player moves in jumps, as if teleporting, instead of walking; creatures do the
same, less visibly because they are slower. Causes: a remote avatar's body is moved by `set_character_position`, which
snaps the root to each new state as it arrives, so the jitter buffer's sampled position
(`_sample_remote_state_at`) is not what is drawn; the body does not turn to face where it goes; and no walk or run
clip plays from the speed. Creature states arrive through `relay_creature_state` and are applied the same way.

- One remote-motion component for remote players and creatures: it keeps the host's last states (position, yaw,
  move state, server time), samples them each rendered frame at playback time (now minus the jitter buffer), and
  moves the body to the sample; it never snaps unless the gap is larger than a teleport distance set in the fabric
  (a respawn, a bed, a portal), when it snaps once.
- Past the newest state it extrapolates along the last velocity for at most one send interval, then holds.
- The body turns to its movement direction (or the host's yaw when sent) with a turn rate, not at once.
- The locomotion clip follows the sampled speed: idle, walk, run (thresholds from the fabric, the same ones the
  local player uses), and jump/fall from the move state, so feet move with the ground covered.
- The send rate and the jitter buffer length for players and creatures are fabric values, and a creature far from
  every player may be sent less often without breaking the motion.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass with the motion table (buffer length, teleport distance, extrapolation cap,
  turn rate, speed thresholds).
- Suite: states 100 ms apart, 1 m apart; a frame at every 16 ms between them draws the body at a position that moves
  forward every frame, never back, never more than 0.25 m per frame.
- Suite: a jump of more than the teleport distance snaps once and keeps interpolating afterwards.
- Suite: no state for 300 ms: the body moves on for at most one send interval, then stops.
- Suite: a remote body at walking speed plays `walk`, at running speed `run`, standing `idle`; it turns toward its
  movement with the turn rate.
- Suite: a creature driven by `relay_creature_state` uses the same component and passes the same frame test.
- Net harness step: two clients; one walks a straight line, the other's recorded positions of it have no step above
  the per-frame bound.

Done: the fabric's `RemoteMotion` world system (`fabric/gameplay/remote_motion.js`, `tools/check_remote_motion.js`)
holds the send intervals, buffers, extrapolation caps, teleport distance, turn rate and the walk/run thresholds, which
`Locomotion` now reads for the local player as well. One track, `src/networking/remote_motion.gd`, plays the host's
states back a buffer behind on a playback clock that only moves forward (it follows the measured gap between arrivals,
so a far body's sparser states stay smooth; a pause is not a gap), extrapolates at most `extrapolateMaxMs`, and
treats the carried distance as a correction that eases out (so a stop followed by the relay's keepalive never turns
the body round, and a creature the host stops sending eases back to its last state), and snaps once past
`teleportDistanceM` (100 m, validated against a 90 m/s flier over the relay's 750 ms far gap). Facing and the
locomotion speed come only from segments between two host states. Remote
avatars are driven every frame by `PeerWiring.tick_remote_avatars` (position, yaw at the turn rate, locomotion from
the played-back speed); client creatures by `CreatureSlice.tick_motion` (box and model, in an exact anchored frame).
The client used to report its body every 30 physics ticks (0.5 s) against a 100 ms buffer, so a remote body held and
then jumped; it now reports every `players.sendIntervalMs` (100 ms, buffered 200 ms since the host's relay flush is
also 100 ms; the crowd stress bots follow), an unchanged report only every 500 ms. A creature farther
than `farDistanceM` from every player is sent at most every `farSendIntervalMs`. The player relay carries positions
only (a fixed binary entry), so `fall` on a remote player is inferred from a steep, fast drop rather than a sent move
state; the track already takes an air flag for when the wire carries one. The harness has one client, so its step
`remote_walk_smooth` has the host walk a line and the client check its recorded avatar of it.

## Phase 295 — Equipment categories and traits replace tools (fabric)

Decided by the owner on 2026-11-20: there are no tools that cannot be used in combat. Every held item is equipment
of a **category** (knife, sword, axe, hammer, mace, spear, pick, shovel, and so on), and what it can do in the world
follows from its **traits**, not from a tool type. The `toolType` and `harvestTool` fields and the "tool" concept go
away.

- Fabric first (this phase is a fabric PR, no GDScript): an `EQUIPMENT_CATEGORIES` table (id, hands, the attack clip
  family from Phase 287, default traits) and a `TRAITS` table: `Sharp`, `Blunt` with a `heavy` grade, `Piercing`,
  and room for more. Each equipment item names its category and its traits; a material may add or raise a trait.
- Damage: each trait maps to a damage type (slashing for Sharp, blunt for Blunt, piercing for Piercing), and an
  item's combat damage is the sum of its traits' shares. Armour's existing blunt and slashing descriptions become
  numbers against these types.
- Work by trait, in one `WORK_TRAITS` table:
  - **Felling a tree** needs `Sharp` together with `Blunt (heavy)`. Every axe has both, so any axe fells trees;
    something with only one of the two fells nothing, or very slowly (the table says which).
  - **Mining rock** needs `Piercing` together with `Blunt`, as a pick has.
  - **Dissecting a creature** needs the knife category (every knife can dissect).
  - Digging, lock picking and the rest of today's `toolType` uses get a rule each in the same table.
  - The work speed comes from how strongly the item has the needed traits, with Phase 290's work times kept as the
    baseline for the item that today does that job.
- Picks are the weakest weapons: a pick has Blunt and Piercing but the lowest combat damage multiplier of any
  category; the table sets each category's combat multiplier.
- Every existing tool (stone and ferrite and veilsteel picks and axes, shovels, knives, bone tools, lockpicks) is
  rewritten as equipment of a category with traits, keeping its recipe, durability and repair.
- Validators: a work rule names only known traits or categories; every item that today has a `toolType` or
  `harvestTool` can still do that job under the new rules (no regression in what a player can do); no item
  declares `toolType` or `harvestTool`.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass with the category, trait and work tables; generated docs list each
  category, its traits and what it can do.
- The validator rejects an item with `toolType` or `harvestTool`, a category or trait not in the tables, and a work
  rule naming an unknown trait.
- A check proves each former tool can still do its former job: every former axe fells, every former pick mines,
  every former knife dissects.
- A check proves picks have the lowest combat multiplier of all categories.
- Generated content names (categories, traits) are in the in-project catalog in both `en` and `pt_BR`.

Done (2026-11-22). `fabric/gameplay/equipment.js` holds the `Equipment` world system: `traits` (Sharp → slashing,
Blunt with a `light`/`heavy` grade → blunt, Piercing → piercing, and Broad, a shovel's flat head, → blunt),
`categories` (knife, sword, greatsword, axe, hammer, mace, spear, pick, shovel, saw, lockpick, bow: hands, Phase 287
clip family, combat multiplier, default traits), `materialTraits` (veilsteel raises the traits of its working part by
0.5) and `workTraits` (fell, mine, dig, build, pickLock, dissect, cutBone; each a list of ways, a category and/or
traits with a minimum grade, and a speed; an item that matches no way works as bare hands where bare hands can).
Every former tool and weapon declares `equipmentCategory` and `traits` (`{ <Trait>: { strength, grade? } }`, strength
1.0 = the forged item); armour declares `protection` per damage type. Each equipment item gets the derived `works`
and `combatDamage` fields. Until Phase 296 the runtime still reads `toolType`, `harvestTool`, `efficiency` and
`WorkTimes.toolSpeeds`: `items/index.js` derives them from the work table (the bridge; the validator reads the
authored items from `items/authored.js`, where none is declared). The derived values are exactly today's (an axe
cuts bone at half speed only from strength 1.0, so the stone axe still does not). Every held item is equipment (the
ferrite shield is a `shield`) and every worn piece has protection numbers. The
validator (and `tools/check_equipment.js` in CI) rejects a declared `toolType`/`harvestTool`, an unknown category or
trait, a work rule naming an unknown trait or category, a category whose multiplier is not above the pick's, a pick
that out-hits another item of its working material, a former tool slower at its former job (`formerJobs`), and an
item doing two old tool classes (the bridge reads one). `equipment.*`, `trait.*`, `work.*`, `grade.*` and `damage.*` names are
in `locale/content.csv` (en, pt_BR). The generated Equipment page lists each category, its traits and what it can do.

## Phase 296 — Work and combat by trait: no more tools in the game

Runtime for Phase 295. Everything that today asks for a `toolType` or `harvestTool` asks the work table instead.

- One rules function, `EquipmentRules.can_do(item, work)` and `work_speed(item, work)`, read from the fabric tables;
  `InventorySlice.find_tool`, `TreeSlice` felling, mining, digging, dissecting (`harvest`), chest lock picking,
  crafting's tool checks, the tutorial's tool tags and `RigTree.attack_clip_for` all call it, and none of them reads
  `toolType` again.
- The held item's traits set its combat damage and damage type on the host; armour reduces by damage type.
- The attack clip comes from the category (Phase 287's chains), not from whether the item is a tool.
- UI: the item tooltip shows the category, the traits and what the item can do (fell, mine, dissect…), all
  localized; the word "tool" is gone from the UI catalog.
- Saves: an item saved before this phase loads as the same equipment.
- Remove the Phase 295 bridge: `items/index.js` stops deriving `toolType`, `harvestTool` and `efficiency`, and
  `WorkTimes.toolSpeeds` gives way to `Equipment.workTraits`; the fabric validators that still read the bridge
  (work times, stone tools, chests, tutorial, harvest) read the work table instead.

**Acceptance criteria**
- A grep test fails on any `toolType` or `harvestTool` read in `src/`.
- Suite: any axe fells a tree; an item with Sharp but not Blunt (heavy) does not (or does at the table's slow speed);
  a pick mines rock; an item with Piercing but no Blunt does not; any knife dissects a creature; a sword does not
  dissect unless it is in the knife category.
- Suite (host): a pick's hit deals less damage than any other category's item of the same tier, and deals blunt and
  piercing damage; armour with blunt protection reduces the blunt share.
- Suite: an inventory saved before this phase loads with every item able to do what it did before.
- Suite: tooltip strings exist in both locales; no UI string contains the word "tool" as a category.
- Playtest bot `tutorial` and `fight` steps pass with the new rules.

Done (2026-11-22). `EquipmentRules` (`src/character/equipment_rules.gd`) reads the fabric's `Equipment` tables:
`spec_of`, `can_do(item, work)`, `work_speed(item, work)` (the same way-matching as the fabric, material raise
included), `works_of`, `harvest_work`, `combat_damage`, `clip_family`, `player_hit`, `creature_hit`, `protection` and
`armour_factor`. `InventorySlice.find_for_work(work)` replaces `find_tool` (the fastest usable held item for a work);
felling, mining and digging (`WorkTime.actions[..].work`, the item's work speed, else bare hands), building
(`Structure.buildWork`, refusal `build_required`), lock picking (`ChestsAndDoors.locks.work`), the chest destruction
method, harvesting (`CarcassRules.tools_of`, `Equipment.harvestWorks`), the tutorial's tags (the equipment category),
the crafting window's `work_gear` tab and `ComboChain.weapon_class` / `RigTree.attack_clip_for` (the category's clip
family; `CombatCombos.twoHandedItems` is gone) all go through it. The Phase 295 bridge is removed: no item carries
`toolType`, `harvestTool` or `efficiency`, `WorkTimes.toolSpeeds` is gone, and the work-time, stone-tool, chest,
tutorial and harvest validators read the items' `works`. On the host a player's hit deals the held item's
`combatDamage` × `Equipment.combatScale` (2.5), empty hands `Equipment.unarmed` (4 blunt; every item hits harder, the
validator checks), a creature's `baseDamage` split by `Equipment.creatureDamageShares`; a hit on a player keeps
Σ share × (1 − protection) of each type, the protection from the registry's worn set (host-validated at equip).
The inventory tooltip shows the category, the traits with their grades and what the item can do (`ui.tip_*`, en and
pt_BR), and the UI catalog no longer calls anything a tool (the suite checks both columns). Suite
`equipment_trait_tests.gd` covers the criteria, including a grep of `src/` for `toolType`/`harvestTool`.

## Phase 297 — Finding servers nearby: dual-stack IPv6, a status port and LAN discovery

Filed by the owner on 2026-11-22. Today a player joins by typing an address (main menu → Join server). The host
already listens on IPv4 and IPv6: `create_server` binds Godot's default `*` address as one dual-stack socket
(checked on Godot 4.7: a client reaches it on `::1`), but nothing tests that, and a bracketed IPv6 address
does not pass the Join form's rule. The port is fixed: the client always dials `DEFAULT_PORT` (7777), and an
address typed as `10.0.0.2:7777` passes the Join form's rule but is then handed to ENet whole, as a host name.
This phase is the base the server list (298, 299) builds on.

- **Address and port.** One parser (replacing `RecentServers.valid_address`, still shared by the Join form,
  `--client` and the recent-servers file) splits an address into host and port: `host`, `host:port`,
  `1.2.3.4:port`, `[v6]:port`, and a bare IPv6 literal, which never carries a port (`2001:db8::1` is the whole
  host). No port means `DEFAULT_PORT`. A host takes `--port <n>` (default 7777).
- **Dual-stack.** A listen host and a dedicated server keep the default `*` bind (dual-stack, and IPv4 alone where
  the OS has no IPv6), now covered by a test. `--bind <addr>` overrides it. The Join screen accepts IPv6 literals
  (`[2001:db8::1]:7777` and bare `2001:db8::1`), and a host name that resolves to both families is tried IPv6
  first, then IPv4 after 250 ms (Happy Eyeballs, RFC 8305), keeping whichever answers first. IPv6 does not lower
  latency; it matters because a self-hoster behind IPv4 CGNAT, common in Brazil, can be reached on IPv6 with only a
  firewall rule and no port forward.
- **Status port.** Every host answers a small UDP status query on a second port (default the game port + 1,
  `--status-port`, `0` turns it off). The answer: protocol version, game version, the game port, a world name,
  players online and max players. Names are the host's text, so they are shown as given, never
  translated; every label around them is an `I18n.t()` key. Anti-abuse: a query must be padded to at least the
  answer's size so the port cannot amplify a spoofed request; answers are rate-limited per source address; the
  answer has a fixed size cap; malformed queries are dropped without a reply.
- **Protocol version.** The status answer and the join handshake carry a protocol version. A client refuses to
  join a host whose version it does not speak and says so with a reason key (today an old client connects and
  misbehaves).
- **LAN discovery.** The Join screen sends the status query to the IPv4 broadcast address and the IPv6
  all-nodes link-local multicast group (`ff02::1`) on the default status port (broadcast enabled on the socket; the
  multicast query sent once per interface from `IP.get_local_interfaces()`, since a link-local group needs a
  scope), and lists every host that answers under "On this network", with its players and round-trip time,
  once per host even when it answers on both families. A row joins on click, using the game port from the
  answer.
- **Client round-trip.** The same query, sent to a known address, gives the ping shown beside each recent server.

**Acceptance criteria**
- Suite: the address parser accepts IPv4 and host names with and without a port, bracketed IPv6 with and
  without a port, and bare IPv6 (no port), returning the host and port for each; it rejects malformed input
  (a bad port, unclosed brackets, a scheme or path) with the existing `menu.join.error_address` key; `--client`,
  the Join form and the recent-servers loader agree on every case (the Phase 223 one-rule test).
- Suite: the status codec round-trips; a query smaller than the answer gets no reply; a query over the size cap
  or with a bad version gets no reply; the per-address rate limit drops the excess.
- Suite: a client with protocol version N refuses a host advertising N+1 with a reason key present in `en` and
  `pt_BR`.
- Net harness: a host and a client on `::1` (IPv6 loopback) connect and play the existing harness steps; the
  same on `127.0.0.1`. A LAN discovery query on loopback finds the harness host. Skipped with a logged reason on
  a runner without IPv6.
- Every new UI string is in `locale/ui.csv` in both columns.

**Done** (2026-11-24). `src/networking/net_address.gd` is the one address rule (`RecentServers.valid_address` is gone):
`parse` returns host, port and family for `host`, `host:port`, `[v6]:port`, `[v6]` and a bare IPv6 literal, and refuses
a scheme, path, whitespace, a zone (`%eth0`), an unclosed bracket and a port outside 1–65535 with
`menu.join.error_address`; `--client`, the Join form and the recent-servers loader all call it. A host takes `--port`,
`--bind` (default `*`, one dual-stack socket), `--status-port` (default the game port + 1, `0` off) and `--world-name`
(`BootWiring.parse_host_args` / `host_options`; a menu world answers with its own name). The status wire
(`src/networking/server_status.gd`) is binary and fixed-size: a query padded to the answer's 192 bytes (at most 512),
an answer of exactly 192 with the nonce echoed, protocol, game port, players, max players, a per-process instance id,
the game version and the world name (cut to their byte caps on a character boundary, control characters dropped).
`StatusServer` (a child of the networking slice while hosting) drops short, oversized, foreign and other-format
queries without a reply and answers at most 4 per source address and 200 in all per second. `PROTOCOL_VERSION` (1)
rides the status answer, a `server_hello` the host sends on connect, and every `join_intent` / `roster_intent`; a host
refuses an intent of another protocol (or none) with `protocol_refused` and drops the peer 0.5 s later, and a client
leaves on either with `menu.join.fail_protocol_newer` / `_older` (`GameBus.join_refused`). `ServerProbe` is the client
socket: queries matched to their nonce (a stray answer is ignored), names resolved on the resolver queue, LAN rows
merged by instance (one row per host, joined on its IPv4 address, at most 32, a faster newcomer replacing the slowest
row). The Join page lists "On this network" (world, players, round trip; another protocol listed but disabled),
re-asks every 3 s and drops a host silent for 7 s; Search again starts the list empty; a ping sits beside each recent
server. `ServerConnector.resolve_join` (a coroutine, one frame at a time: the window never freezes) resolves a name on
the resolver queue and races both families on the status query (IPv6, then IPv4 250 ms later, first answer wins, the
resolver's first address after 1 s) rather than on ENet, since a losing ENet attempt would leave a half-open peer on
the host. The status port's 200 answers a second are shared by all sources, so a spoofed flood can starve discovery
(not the game port) while it lasts: accepted for a convenience port. One deviation: Godot 4.7's sockets carry no IPv6 scope id (`ff02::1%eth0` is
accepted and the zone dropped, checked on this machine), so the `ff02::1` query goes out once, on the OS's default
multicast interface, not once per interface; IPv4 broadcast covers the rest of a LAN. Suite `discovery_tests.gd`
(parser, one rule, codec, query rules, rate limit, protocol refusal and wire, LAN rows and the Join page, Happy
Eyeballs, host flags, real dual-stack ENet and status sockets on `127.0.0.1` and `::1`, catalog); net harness step
`lan_discovery`, and the harness runs on both loopbacks in CI (`NET_HARNESS_ADDRESS`, a matrix; `::1` skipped with a
logged reason on a runner without it; `NET_HARNESS_PORT` moves it off 7777).

## Phase 298 — The server list: a registry and the Join screen's public list

Needs Phase 297. A server that wants to be public announces itself to a registry, and the Join screen lists the
public servers.

- **Registry role.** A new headless boot role, `--registry [port]`, in the same Godot build (no second stack to
  maintain). It keeps an in-memory table of public servers and answers list queries over TCP with
  length-prefixed JSON, every message size-capped.
- **Heartbeat.** A dedicated server started with `--public` (and a listen host that ticks "Show in server list")
  sends a heartbeat every 30 s over TCP (so its source address cannot be spoofed): game port, status port,
  world name, region tag, protocol version, players, max players. A dual-stack host heartbeats over IPv4 and
  over IPv6, and the registry lists each family's address it has verified. The registry takes the IP from the
  heartbeat's source, never from its body, and lists a server only after it answers a status query sent back
  to that IP and status port (so a heartbeat cannot list someone else's IP).
  An entry missing three heartbeats is dropped. Heartbeats are rate-limited per address, with a cap on servers
  per address.
- **Registry list.** The registries a client and a server use are a list in settings, seeded from a file in the
  repository (`config/registries.json`) so a community can run its own; empty means no public list.
- **Join screen.** A "Public servers" tab: the client fetches the list, then queries each server's status port
  itself (bounded parallelism, timeouts) and shows name, players, ping, version and a "can't join: other
  version" mark. Sort by ping or players, filter by text and "hide full". Clicking a row fills the address and
  joins. The list is cached on disk and shown at once on the next open while it refreshes.
- Region tags and every column header, filter and error are `I18n.t()` keys; dates and numbers go through the
  locale formatter.

**Acceptance criteria**
- Suite: the registry table adds an entry only after a successful back-probe; drops it after three missed
  heartbeats; ignores an address in the heartbeat body; enforces the per-address cap and rate limit; caps
  message size.
- Suite: list codec round-trip; a list over the cap is truncated, not trusted.
- Net harness: a registry, two `--public` hosts and a client on loopback; the client's list shows both hosts
  with players and ping; one host stops and drops out of the list within 100 s; the client joins the other
  from the list.
- Suite: every new key exists in both `en` and `pt_BR`.

**Done** (2026-11-24). `--registry [port]` (`BootWiring.start_registry`, default TCP 7700, dual-stack) is a headless
process holding `RegistryTable` and nothing else. The wire (`src/networking/registry_wire.gd`) is one length-prefixed
JSON frame each way per connection (`RegistryExchange`): a request at most 1 KiB, a list reply at most 64 KiB and 256
entries, each exchange on a 5 s deadline; a frame over its cap is never read past its length. The table keys an entry
by the connection's source IP and the heartbeat's game port (an `ip`/`address`/`host` in the body is never read),
lists it only after a status query sent back to that IP and the heartbeat's status port is answered from that IP
naming that game port (a new status port is probed again; an unverified entry whose probe goes unanswered is dropped
at once), re-asks a listed entry's status port on each heartbeat and lists the player counts of that answer, never the
heartbeat's, drops it 92 s after its last heartbeat (three missed 30 s heartbeats plus 2 s), and caps, per address
bucket (an IPv4 address or an IPv6 /64), 4 servers, 8 heartbeats per 30 s, 4 open connections and 20 list queries per
10 s; in all 4,096 entries (256 unverified) and 64 connections. The list reply is encoded once per table change. A host heartbeats with `--public` (a dedicated server) or "Show in server list" on the Play page (a
listen host, with a region picked beside it), over TCP to each registry's first IPv6 and first IPv4 address (`RegistryClient.families`), and only with
its status port open; `--region <tag>` (`sa`, `na`, `eu`, `af`, `as`, `oc`, shown as `menu.region.*`) and `--save-dir`
(a second server on one machine) came with it. The registries are `--registries a,b`, else the player's list under
`registries` in `user://settings.json` (edited on the Public servers tab), else `config/registries.json` (empty: no
public list until a community runs one; exported with the game). The Join page has two tabs; Public servers
(`src/menu/public_servers.gd`) shows the cached list (`user://server_list.json`, read back through the same decoder)
at once, fetches every 15 s while open, queries each server's status port itself (16 at a time, 2 s timeout; an answer
from another IP or naming another game port is ignored; servers never heard from are asked first, in random order),
shows a dual-stack host once (an IPv4 and an IPv6 row on one game port whose answers agree), with world, region,
players, ping and version, and lets a row be joined only once the server answered this client on this protocol
(another protocol is marked "Can't join: other version");
sorts by ping or players, filters by name or region and hides full servers; a row fills the address and joins.
Numbers go through `I18n.number`. Suite `registry_tests.gd` (table rules, wire caps, list codec and truncation, real
loopback registry on 127.0.0.1 and ::1, the tab, boot flags, registry list, catalog); `tools/registry_harness.sh` (CI
job `registry-harness`, both loopbacks): a registry, two `--public` servers and a `--menu-public-join` client: both
listed with players and ping, the stopped one leaves the list 90 s after it stopped, the client joins the other from
it. Folded in #744: `ServerConnector`'s preload no longer shares a line in `game_root.gd`, and the two-client harness
already runs under a 480 s CI deadline (a full local run is about 5 min). Two-family dedupe on the client is by the
status answer, so a registry may list a host twice; a server that mirrors another's live status answer can still
pose as its other family until Phase 299 signs entries.

## Parked phases

Parked by the owner on 2026-11-10 (Phases 227, 228 and 230 were un-parked on 2026-12-11 and moved above). Their specs are
kept as written so a phase can be picked up again; check each against the phases done since before un-parking it. Phase 236 was un-parked on
2026-12-17 and its spec moved above.

## Phase 231 — Cosmetics bound to the key

- A cosmetic is owned by a **grant** signed by an issuer key. The official shop's public key is
  pinned in the game (the suite pins a test issuer key in its place). A host may add its own issuer
  key for cosmetics earned in its world; those show in that world and in worlds whose import policy
  trusts that host, and an unknown issuer's grant is refused. Phase 227 fixed the algorithms: the shop's grants are
  `ed25519+mldsa65` (`places.cosmeticGrant`, long-lived), a host's grants use its own host key (`places.hostGrant`,
  `ed25519`). Verifying ML-DSA needs native code (`withoutNative: unavailable`), so this phase decides how a build
  without the native library treats a shop grant (a GDScript ML-DSA verifier, or shop cosmetics need the native build).
- On join the client presents its grants. The host verifies each signature and that the grant's
  owner key is the key that signed the join nonce (Phase 228). A grant held by another key is
  refused, so copying a friend's grant file does nothing.
- Cosmetics travel to every world whatever the import policy, because they have no economic effect.
  They are applied only to the owner's own characters.
- Trade, drop, chest, loot and gift paths refuse a cosmetic. It never becomes an inventory item.
- Cosmetic names and the refusal reasons are keys shown through `I18n.t()`.

**Acceptance criteria**
- A suite test: a grant signed by the pinned shop key for the joining key is accepted and the
  cosmetic shows on that player's character. The same grant presented by another key is refused, and
  so is a grant with a bad signature or an unknown issuer.
- A suite test: trading, dropping, storing in a chest and gifting a cosmetic are all refused by the
  host.
- A suite test asserts every cosmetic name and refusal key exists in both `en` and `pt_BR`.
- A net harness step: a client joins host B (policy `local`) and its cosmetics are present; a second
  client given a copy of the first's grant files has none.

## Phase 233 — Flowing water: a bounded cellular automaton on edited chunks

Deferred since Phase 51, now possible because Phase 137 has a dirty-chunk pass for falling sand and
Phase 217 has fresh water. Today water is a static surface: a pit dug beside a lake stays dry and a
dam does nothing.

- **Fabric first** (separate PR): a `FluidFlow` table with the levels a cell can hold (8), the cells
  updated per tick per chunk, the flow budget per tick for the whole server, how far a source spreads
  over flat ground before it stops, and which materials water passes (none of the solids, sand
  falls through as in Phase 137).
- **Runtime:** water cells live only in chunks a player has edited near water. The static sea, lakes
  and rivers act as infinite sources at their surface; an edit that opens a hole in a shore, river
  bed or sea floor marks the chunk dirty and water flows in, down then sideways, level by level. A
  dam (a placed block) stops it; removing the dam starts it again. Untouched land never runs the
  automaton, so a fresh world costs nothing.
- **Authority:** the host runs the automaton on the server tick, deterministic per chunk (fixed
  update order, no floats in the cell state). Clients receive per-chunk water deltas through the
  existing chunk record sync, scoped to peers in range, and never compute flow themselves.
- **Persistence:** water cells are saved with the chunk's edits in the region store, so a flooded
  pit is still flooded after a restart. A chunk that settles (no change over a whole pass) leaves
  the dirty set.
- Swimming (`PlayerSlice._swimming_now`) and creature paths read the water cells as they read the
  static surface. Water cells are meshed with the fresh-water material (ice in a frozen chunk, where
  flow is off).

**Acceptance criteria**
- `npm run validate` and `check-drift` pass; a `tools/check_fluid.js` rejects a table with zero
  levels, a negative budget or an unknown material, and CI runs it.
- A suite test digs a channel from a lake into a dry pit and, after N host ticks, the pit holds water
  level with the lake; placing a block across the channel first leaves it dry.
- A suite test runs the same edits twice from the same seed and gets identical water cells
  (determinism), and asserts a world with no edits near water has an empty dirty set.
- A suite test asserts a settled chunk leaves the dirty set and that the tick's cell updates never
  exceed the fabric budget.
- A suite test saves a flooded chunk, reloads the region and finds the same water cells; a player
  in the flooded pit reports the swimming state.
- A net harness step: the host floods a pit and a client in range receives the water cells; a client
  out of range receives none.

## Phase 246 — The regional bake: 2 m erosion detail in 4 km regions

The planet bake decides the large shapes. Carved ridges, gullies and sediment fans need erosion at
metres, which a whole planet cannot afford (about 250 TB at 2 m).

- The planet is split into fixed 4 km regions. A region is baked at 2 m cells when a body comes near
  it: the region it is in, then its neighbours along the body's heading. The planet bake is the input
  (heights, river paths), and regions overlap by a margin blended across, so borders do not show.
- Native and fixed-point, so the host and every client bake the same region from the same seed
  without sending terrain. A client too slow to keep up asks the host for the baked region
  (compressed heights, a few MB).
- Baked regions are kept on disk (host: next to the region store; client: in the Phase 244 cache), so
  a region is baked once per machine.
- Heights from the regional bake replace the detail noise inside baked regions. Before a region is
  baked, a chunk there is not built from noise: it waits, and the region is queued ahead of the body.
  Recorded chunks keep their records (the stable-world rule). Bump `WORLDGEN_VERSION`.

**Acceptance criteria**
- A suite test bakes the same region twice, with 1 and with 8 threads, and gets identical bytes.
- A suite test bakes two neighbouring regions and finds heights along the shared border equal within
  one height step.
- A suite test: a region's baked rivers follow the planet bake's paths within one 2 km cell.
- A net harness step: a client bakes a region, the host bakes it too, and their hashes match. A client
  started with `--no-regional-bake` receives it from the host.
- The playtest `flight` step meets its budgets with the regional bake on (the bake runs ahead of the
  body).

## Deferred (in priority order)

- **Own launcher and website accounts** (owner, 2026-12-11) — the Steam build updates through SteamPipe and
  never patches itself (Steam's file verification would undo it). When the game's website sells it, a launcher
  for that channel downloads releases signed with a hybrid Ed25519 + ML-DSA-65 key kept offline, and checks both
  signatures before running anything. The website serves HTTPS with the hybrid `X25519MLKEM768` key exchange
  (a recent Caddy does it by default), hashes passwords with Argon2id, and its accounts hold the player keys of
  Phase 227, with Steam login as one linked sign-in method rather than the identity itself.

- **Fast travel beyond waystones** — a planet takes about 4.5 days to walk around (Phase 238: 2,000 km; the open continent is crossed in about a day and a half). Phase 125 added
  waystones, Phase 216 mounts, and boats and roads are Phases 234–235. Ships for crossing oceans
  between continents remain.
- **Physics ragdolls** — Phase 157 animates deaths with a host-chosen landing spot and authored
  clips, so the headless server stays deterministic. A client-only ragdoll blend on top is later
  polish.
- **Public wiki deployment** — done in Phase 258 (filed 2026-11-12; deferred from Phase 9 until then).
- **Voxel techniques from GDVoxelPlayground** — <https://github.com/JorisAR/GDVoxelPlayground>
  (MIT) was evaluated and not adopted wholesale: it ray-marches a fixed 128³ GPU grid, which does
  not fit an unbounded streamed world with a headless server. Worth borrowing later, CPU-side and
  deterministic: **WFC** for ruins, villages and dungeons, and a **brick occupancy map** if meshing
  becomes the bottleneck.
- **Ruins (was Phase 339)** (deferred by the owner, 2026-12-17) — deterministic WFC ruins stored in chunk records
  with a loot chest. Ruins only make sense once the game has a history of the world (who lived where, and what
  happened to them) for them to come from; filed again after such a system exists, built on it. Its spec is in git
  history (ROADMAP.md before this change).
- **Raids** (dropped 2026-10-31, was Phase 200) — a warned, bounded creature attack on a village. Not wanted for now. Its spec is in git history (ROADMAP.md before PR #540).
- **Clan skills** — abilities (such as teleporting every member to one place) for the two or three members who contribute most to a clan. Contribution is to be defined, probably as a share of members' experience given to the clan. Clan tiers (Phase 210) give nothing until then.
- **Elder buildings** — buildings only a clan's top contributors can build. To be designed.
- **Settlement against settlement** — Phase 205 lets anyone destroy a structure they do not own. Organized sieges, wars and disputes between clans need governance and fairness rules first.
- **Fishing and Farming** (owner, 2026-11-14) — two more `gathering` skills (Phase 274). Neither
  system exists yet; each skill is added with its system so no skill is filed without an XP source.
- **Real cross-region multiplayer run** — Phase 135 emulates WAN profiles in the harness. A run
  between real regions remains.
- **Automatic LOD mesh decimation** — simplified meshes are hand-authored (Phase 23).
- **Dynamic impostor re-bake** — impostor billboards are baked offline. A live re-bake on palette
  change is deferred from Phase 23.
- **Server sharding (last, not before maturity)** — split the authoritative simulation across
  servers by region once one headless server (Phase 27) with spatial hashing (Phase 28) and
  interest management (Phase 29) saturates. No structural change is needed before then. Revisit
  when Brazil-region load approaches one server's ceiling.
