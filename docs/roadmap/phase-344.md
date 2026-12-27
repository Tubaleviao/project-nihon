# Phase 344 — Moderation: kick, ban by key, mute, and an audit log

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
