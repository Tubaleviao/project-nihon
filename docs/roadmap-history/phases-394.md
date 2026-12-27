# Roadmap history — Phase 394

## Phase 394 — Keys and handshakes, hardened

Ed25519 verify accepts small-order and non-canonical keys (GDScript and native); the client acts on host packets before the DTLS certificate is verified; key backups accept any passphrase, PBKDF2 runs at 200k iterations (OWASP: 600k), and the host key file is made owner-only only after creation. Review of 2026-12-22, issues #965, #967, #968.

**Done (2026-12-22).** Both verifiers (`Ed25519.verify_gd`, `NativeEd25519` version 2) refuse a key or R that is small-order or not canonically encoded; S was already checked. A client hears only `server_hello` and `protocol_refused` until the certificate the host's key vouched for is the one its connection runs on (`NetSession.heeds`, at `_rpc_h2c`, the one way in). New key backups are version 2: at least 600,000 iterations and a passphrase of at least 12 characters, 6 of them different; version 1 backups still open at their own 200,000 floor with whatever passphrase they were made with. Host, player, backup and DTLS key files share one writer (`HostKey.save_owner_only`), which creates the file inside a directory already closed to others and renames it into place.

- Reject small-order points and non-canonical encodings in both verifiers.
- Drop host packets until the fingerprint check passes.
- A minimum passphrase strength; 600k iterations, versioned so old backups open; the key file is created owner-only.

**Acceptance criteria**
- Suite: RFC 8032 / small-order test vectors on both verifiers; an old 200k backup restores; the host key file is never readable by others.
