# Roadmap history — Phase 287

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
