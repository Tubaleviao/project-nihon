# Roadmap history — Phase 347

## Phase 347 — World backups: rotating snapshots, a verified restore, and an integrity check at boot

Filed by autopilot on 2026-12-17. A save is written atomically (`SaveTxn`: temp file, `.bak`, journal, recovery), so a
crash mid-write is safe, but there is only ever one generation of the world: a bad admin command, a griefer's night or
a bug that writes wrong data is permanent. The only copy the server ever keeps aside is the regions folder
`/regenerate` moves away (`AdminWiring._move_regions_aside`).

- `src/persistence/backup_rules.gd` (pure: which snapshots to keep from a list of timestamps under a policy of N
  hourly, N daily and N weekly; the snapshot folder name from a time) and `src/persistence/backup_store.gd` (host:
  copy the save's player, account, settlement and region files into `<save dir>.backups/<stamp>/` (beside the save dir, so worlds never share snapshots) after a
  completed autosave, never during a `SaveTxn`, off the main thread for region files, with a manifest of every file's
  size and SHA-256; then prune by policy). The policy and the disk cap are server settings (`--backup-policy`,
  defaults in the file) with a refusal to start a snapshot that would pass the cap.
- `--restore-backup <stamp>` (a boot flag, dedicated server only): verifies the manifest, moves the current save aside
  like `/regenerate` does, copies the snapshot in and boots; a manifest mismatch refuses the restore and changes
  nothing. `--list-backups` prints the snapshots with their sizes and whether each verifies.
- At boot the host checks each player and account file parses and each region file's header is valid; a broken file
  is reported with its path and, when a verified snapshot has the same file, the log names the restore command.
  It never repairs silently.
- An admin `/backup` command takes a snapshot now (rate-limited); its reply is a key.

**Acceptance criteria**
- [x] Suite: `backup_rules` keeps exactly the policy's hourly, daily and weekly picks from a fixture of timestamps and
  never deletes the newest snapshot.
- [x] Suite (host, temp dir): a snapshot after an autosave copies every save file and its manifest verifies; a snapshot is
  not taken while a `SaveTxn` journal is in flight; pruning respects the policy and the disk cap.
- [x] Suite (host, temp dir): restoring a snapshot gives back byte-identical files and moves the current save aside; a
  snapshot with one altered byte fails verification and the restore changes nothing.
- [x] Suite (host): the boot integrity check reports a truncated player file and a region file with a bad header, and
  names the newest verified snapshot holding it.
- [x] `tools/net_harness.sh` or a boot check in CI: `--server -- --list-backups` exits 0 on an empty save.
- [x] The headless suite is green on both boot paths; every new key exists in `en` and `pt_BR`.
