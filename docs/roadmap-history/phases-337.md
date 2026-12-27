# Roadmap history — Phase 337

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
