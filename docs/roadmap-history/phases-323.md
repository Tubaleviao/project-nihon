# Roadmap history — Phase 323

Completed phase, archived from [the roadmap](../roadmap/README.md). See the [index](README.md).

---

## Phase 323 — Encrypted game traffic: ENet over DTLS ✅ Done

Filed by the owner on 2026-12-11. The game's ENet traffic is plaintext (`net_session.gd` `create_server`,
`networking_slice.gd` `create_client`). Until Phase 228 the join intent carries the account id, which is a bearer
secret (`registry_accounts.gd`): anyone who can read the traffic (shared Wi-Fi, a router on the path) can copy it
and enter as that player. Chat travels in clear as well.

- **Host:** a self-signed certificate and key, made once with Godot's `Crypto` and kept beside the host's data
  (`user://` for a listen host, the save folder for a dedicated server), reused after that.
  `dtls_server_setup(TLSOptions.server(key, cert))` runs on the ENet host before any peer connects.
- **Client:** `dtls_client_setup` with `TLSOptions.client_unsafe()`, since community servers have no CA-signed
  certificate. This stops passive eavesdropping (the shared Wi-Fi case) but not an active man-in-the-middle.
  Phase 228 closes that: its signed join binds the host's key and leaves nothing a relay can reuse. This phase
  does not add a certificate-pinning scheme that 228 would replace.
- **Mandatory.** No plaintext fallback and no switch to turn it off. `ServerStatus.PROTOCOL_VERSION` goes up by
  one, so an older client sees the mismatch in the status answer (Phase 297) and the Join screen's
  `menu.join.fail_protocol_*` reason, rather than a DTLS handshake that silently fails.
- The status port, LAN discovery and registry traffic stay plaintext: they carry only public listing data,
  which Phase 299 signs.
- **Post-quantum:** Godot's DTLS (mbedTLS) has no post-quantum key exchange. Recorded movement has little value
  later, so the classical handshake is accepted; recorded chat is the exception. Revisit when a hybrid
  (`X25519MLKEM768`-style) DTLS or a custom hybrid handshake is available to Godot.

**Acceptance criteria**
- Suite: the host's certificate is created on the first boot and the same one is loaded on the second; a
  missing or unreadable file makes a new one and logs it.
- Net harness step: the client reaches the host through a recording UDP relay in the harness; the join
  completes, and no recorded datagram contains the claimed account id or a chat line sent during the step.
- Net harness step: a plaintext ENet client (no DTLS) connecting to the host's port never receives a
  `server_hello`, and the host binds no player for it.
- `PROTOCOL_VERSION` is 2 and the discovery suite's protocol tests pass with it; the `--server` boot,
  `tools/net_harness.sh` and the Perf workflow's stress and playtest gates pass.

**Done (2026-12-11).** `src/networking/host_tls.gd` makes the host's RSA-2048 key and self-signed certificate once
(one owner-only `host_dtls.pem`, written to a temporary file and renamed into place; the save folder of a dedicated server, `user://` for a listen host, chosen by
`BootWiring.tls_dir`), loads them after that, and replaces a missing or unreadable pair with a logged warning.
`NetSession.host` sets up `dtls_server_setup` before any peer connects and refuses to host when it cannot;
`NetSession.join` sets up `dtls_client_setup` with `TLSOptions.client_unsafe()` before the first service call.
`ServerStatus.PROTOCOL_VERSION` is 2, and `ServerConnector.join` reads the host's status answer before dialling a
typed address, so a host of another protocol is refused with its reason instead of a DTLS handshake that never ends. Suite: `host_tls_tests.gd`. Net harness: `dtls_relay_join` (the client rejoins
through a recording UDP relay, `net_harness_tls.gd`) and `dtls_plaintext_refused`.
