# Roadmap history — Phase 321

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
