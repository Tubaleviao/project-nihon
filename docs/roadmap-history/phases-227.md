# Roadmap history — Phase 227

Completed phase, archived from [the roadmap](../roadmap/README.md). See the [index](README.md).

---

## Phase 227 — Identity and portability in the fabric ✅ Done

Design-only (a fabric PR, no GDScript). Everything after it reads from this phase's entities.

Un-parked by the owner on 2026-12-11; Phase 299 needs its key algorithm. Checked against the phases done since it
was parked: Phase 226 made the account/character split it assumes (`registry_accounts.gd`, `CharacterRoster`), and
Phase 229 already did its gear-gated skills part (dropped below).

- **`PlayerKeyIdentity` decision**, superseding `PlayerIdentityModel`: a player is a public key.
  The client generates a signing keypair once and keeps the private key in `user://`, never sent
  anywhere. The id the host stores is the key's fingerprint. On join the host sends a fresh random
  nonce and the client signs it, so presenting someone else's id without their private key fails.
  It also names the migration of saves keyed by a minted `player_id`, and that every host has a key
  too, whose fingerprint the client signs into the join answer (Phase 228).
- **The key algorithm**, part of the same decision. The candidates and what to record for each (key and
  signature size, a dependency, the headless server, a build without the native library):
  - RSA-3072 through Godot's built-in `Crypto`/`CryptoKey`: no dependency; 384-byte signatures, slow key
    generation; not post-quantum.
  - Ed25519: 32-byte keys, 64-byte signatures; needs native code (the existing GDExtension); not post-quantum.
  - ML-DSA-65 (NIST FIPS 204, post-quantum): about 1.9 KB keys and 3.3 KB signatures; needs native code
    (for example the RustCrypto `ml-dsa` crate or liboqs).
  - Hybrid Ed25519 + ML-DSA-65: both signatures, valid only when both verify; safe while either holds.
  The sizes decide where a signature can go: Phase 299 signs the status answer, which is a fixed
  `ServerStatus.ANSWER_SIZE` (192) bytes and must never be larger than the padded query (amplification), so an
  ML-DSA signature cannot ride there; the join handshake (once per join) and files (progress deltas, grants) can
  carry one. A quantum computer threatens a signature only when it can forge one at the time of use, so a
  classical algorithm today is acceptable **if** the format can move later. Long-lived keys that sign things
  players install or keep (the shop issuer key of Phase 231, a future launcher's release key) should be hybrid
  from the start.
- **Algorithm agility**, whatever is chosen: every public key, fingerprint and signature carries an algorithm tag
  (for example `ed25519:`, `mldsa65:`, `ed25519+mldsa65:`), and a host keeps a list of the algorithms it accepts.
  Adding a post-quantum algorithm later is then a new tag and a new entry in that list, not a migration of every
  save, roster and registry entry.
- **Portability table:** each character field (from Phase 226's character entity) is marked
  `portable` or `world_bound`, following the arc introduction. Technology/research, inventory,
  equipment, books learned, clan membership and owned structures are `world_bound`.
- **World import policy:** `local` (default; every character starts from scratch, as today),
  `trusted` (accepts progress signed by listed host keys), `open` (accepts progress signed by any
  host). A **progress delta** entity: player key, character id, issuing host key, world id, skill
  XP gained per skill, sequence number, and the host's signature.
- **Gear-gated skills:** done in Phase 229 (`fabric/gameplay/gear_tiers.js`, checked by
  `tools/check_gear_tiers.js`); this phase does not repeat it.
- **Bound cosmetics:** a cosmetic entity kind (skin, emote, decoration, pet, per
  `MonetizationModel`) and a **cosmetic grant**: cosmetic id, owner key, issuer key, signature. A
  rule says cosmetics are never items: they have no stack, no trade, no drop, no chest, no loot.
  Cosmetic names are i18n keys, not prose.

**Acceptance criteria**
- `npm run validate` and `npm run check-drift` pass with the new entities, and
  `PlayerIdentityModel` is `superseded`.
- A new `tools/check_portability.js` (and its CI step) rejects a table that marks technology,
  inventory, equipment or owned structures as portable, and a cosmetic that can be traded, dropped
  or stored.
- The same check rejects a `PlayerKeyIdentity` decision with no chosen algorithm, an algorithm tag outside the
  known list, or a signature that the decision places in the status answer while its size exceeds
  `ServerStatus.ANSWER_SIZE`'s budget.

**Outcome.** `fabric/gameplay/portability.js` holds the data, its validator (run by `npm run validate`) and five
entities. `PlayerKeyIdentity` (decision, accepted; `PlayerIdentityModel` is `superseded`, with `supersededBy`) chooses
`ed25519` for every player and host key: 64-byte signatures fit the signed status answer (192 bytes less a 21-byte
header, the 33-byte version field, a 33-byte world name, a tag byte and 12 more bytes of a 16-byte signed nonce leave a
92-byte budget), which RSA-3072's 384 bytes do not,
and a GDScript reference covers a build without the native library (with its own SHA-512: Godot's `HashingContext`
has none). Every key, fingerprint (`<tag>:` + hex SHA-256 of the public key, 16 hex digits shown) and signature carries
its tag; hosts accept `[ed25519]`; long-lived keys (the Phase 231 shop grant issuer) use `ed25519+mldsa65`, while a
host signs its own grants with its host key (`places.hostGrant`). Each algorithm records key and signature size, key
generation speed (RSA-3072 slow), its dependency and how a build without the native library runs it.
`CharacterPortability` marks every character field of `CharacterRoster.ownership`: only `name`, `body`, `skills` and
`skillXp` are portable; it carries the import policies (`local` default, `trusted`, `open`) and the import bounds
Phase 230 enforces. `ProgressDelta`, `Cosmetic` (kinds skin, emote, decoration, pet; never stacked, traded, dropped,
stored, looted or gifted; names `cosmetic.<id>.name`, catalogue empty until 231) and `CosmeticGrant` are the
entities 230 and 231 implement. `tools/check_portability.js` (CI step) proves the validator rejects every case in the
criteria and reads `ANSWER_SIZE`, `VERSION_MAX_BYTES` and the version text offset from `server_status.gd`, so the
budget cannot drift from the code.
