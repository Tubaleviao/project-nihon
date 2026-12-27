# Roadmap history — Phase 228

Completed phase, archived from [the roadmap](../roadmap/README.md). See the [index](README.md).

---

## Phase 228 — Keypair identity at runtime ✅ Done

Un-parked by the owner on 2026-12-11. Checked against the phases done since it was parked: since Phase 226 the
claim is an **account** and the session's player id is a **character** id (`registry_accounts.gd`,
`CharacterRoster`), so the key identifies the account, and characters keep their ids. Phase 323 already encrypts
the traffic; this phase is what stops a relay or a copied id from being reused. Keys, fingerprints and signatures
use Phase 227's algorithm tags, and a host refuses a tag outside its accepted list.

- The client creates its keypair on first boot (`user://identity/`, private key file readable only
  by the user where the OS allows it) and reuses it after that. Losing the file means a new player,
  as losing a save does.
- Every host gets its own signing key here (`user://` for a listen host, the save folder for a
  dedicated server) and a world id; Phase 230 reuses them. If Phase 299 is done first, it has already
  made them: reuse its key and world id instead of minting new ones.
- The join handshake: the client sends its public key, the host replies with its own public key and
  a single-use nonce with an expiry, and the client signs `join | host key fingerprint | nonce`.
  Binding the host's key into the signed message stops a malicious host from relaying a nonce from
  another host and replaying the victim's answer there. The host verifies the signature and that the
  fingerprint is its own before binding the peer, and accepts no other intent from the peer until
  then. It refuses a key already bound to a live peer, an expired or reused nonce, an oversized key,
  a signature over another host's fingerprint and a bad signature, and it rate-limits failed
  attempts per address. Refusals reach the client as reason keys shown through `I18n.t()`.
- The roster keys **accounts** by the key fingerprint; character ids and the records keyed by them are
  unchanged. The cached-id claim is removed.
- **Migration:** an existing save's minted `player_id` records are bound once to the first key
  that joins and presents the old cached id. After that the old id is refused. The old id is a
  bearer secret only its client holds (the friend code never reveals it), so this is no weaker than
  today. A dedicated server logs every binding.
- The friend code (Phase 222 moves it to the map) keeps working; it does not reveal the key.

**Acceptance criteria**
- A suite test generates a key, signs a host nonce, and joins. Another test fails to join with: a
  replayed nonce, an expired nonce, a signature from another key, a signature over another host's
  key fingerprint, a key held by a live peer, and a key over the size limit. A peer that sends a
  gameplay intent before the handshake completes has it dropped. The refusal reason keys exist in
  both `en` and `pt_BR`.
- A suite test loads a pre-Phase-228 save, joins with the old cached id and a new key, finds the
  same record, and is refused when it presents the same old id with a second key.
- A net harness step: a client joins with its key, disconnects, reconnects and gets the same
  record. A second client that copies the first's public key but not its private key is refused.

**Done** (2026-12-12). The client's key (`src/networking/player_key.gd`) is made on first boot in
`user://identity/player_key.json` (owner-only, written via `HostKey.save_owner_only`; an unreadable file is moved
aside to `.bad-<unix time>`), or under `--identity-dir <user://…/>` for a second client on one machine. Hosts reuse
Phase 299's key and world id. The handshake (`src/networking/join_auth.gd`): the client's `key_hello` (algorithm tag,
public key hex, protocol and build) is answered `key_challenge` (the host's public key, a 32-byte nonce live 30 s,
both from `PlayerKeyIdentity`), the client signs `join|<host fingerprint>|<nonce hex>` in `key_proof`, and the host
answers `key_accepted` or `key_refused` with a reason shown as `menu.join.key_<reason>` (en and pt_BR) and drops the
peer shortly after. Refused: an algorithm outside the accepted list (`algorithm`), a key over 32 bytes (`keySize`) or
not hex (`keyInvalid`), a key a live peer holds (`keyInUse`), an unknown, reused or expired nonce (`nonceUnknown`,
`nonceUsed`, `nonceExpired`), a proof naming another host's fingerprint (`wrongHost`), a bad signature
(`badSignature`, which also catches a signature over another host's fingerprint) and, past 5 refusals in 60 s from
one address, everything from it before any verify (`rateLimited`). `keyInUse` is not counted and does not drop the
peer: a client that reconnects before its old connection timed out keeps retrying its hello until it has. The packet router reads nothing from a peer but
`key_hello` / `key_proof` until it is keyed (`unkeyed_dropped` counts the drops); a retried hello gets the same nonce,
and a keyed peer's hello is answered as accepted. `PROTOCOL_VERSION` is 4. The roster stores each account's key
fingerprint (`key` in the account's entry; `CharacterRoster.account_of_key`), a keyed connection's account is its
key's (a new key mints an account bound to it), and neither the join nor the roster intent carries an id any more.
Migration (`RegistryAccounts.bind_key`): the proof carries the id a pre-Phase-228 build cached (`legacy_id`, read
from `user://identity.json`, which is no longer written); an account with no key is bound to the first key that
presents it (logged as `[Server] account … bound to player key …`), after which that id is refused with another key
(`legacyBound`; the client stops sending it to that host for the run, but never deletes the file on a host's word)
and no longer claims anything without a key.

Residual risk (review): the binding of the host's fingerprint stops a relay only when the client knows which key to
expect. A public-list join expects the listed row's key and refuses a challenge naming any other before it signs
(`menu.join.fail_host_key`); a remembered server whose key changed is warned about on the Join screen first. A typed
address on first contact is trust-on-first-use: DTLS does not authenticate the host (no CA for community servers) and
Godot exposes no DTLS channel binding, so an on-path relay there is not stopped. The cached pre-Phase-228 id still
rides the proof to every host joined, as it rode every join before; once its own host binds it, it is worthless. Suite
`join_key_tests.gd`; net harness step `key_identity`: a second connection from the client process with the client's
public key and another private seed is refused with `badSignature` and binds nothing, then the client rejoins with
its key to the same record. The `spawn_near_friend` harness step now rejoins with a fresh key, since the same key is
the same player.
