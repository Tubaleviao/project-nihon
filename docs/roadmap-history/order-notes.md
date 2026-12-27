# Why the phases were ordered as they were

The notes kept beside the priority list in `ROADMAP.md` until Phase 401 (2026-12-27). A record of past decisions: the
current order is on the board.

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
