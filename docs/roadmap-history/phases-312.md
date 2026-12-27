# Roadmap history — Phase 312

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
