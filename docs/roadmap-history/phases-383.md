# Roadmap history — Phase 383

## Phase 383 — A world that cannot be read is never overwritten

A corrupt `world.json` boots a fresh world that the first save then overwrites (stations, clans, structures, chests and the roster are lost), and a failed write still replaces the good file. Review of 2026-12-22, issues #946, #956.

Done: `PersistenceSlice.world_unreadable` tells an unreadable `world.json` (there, but not a non-empty JSON object) from
a missing one. `BootWiring.refuse_unreadable_world` stops the boot before the bake: a dedicated server exits 1, a world
opened from the menu returns there, and the log names the newest verified snapshot (`--restore-backup`) and the record
the last save replaced. No world save or save job writes while the record is unreadable. Every save file goes through
`SaveTxn.write_bytes`, which reads the length back before any rename. The replaced world record is kept as
`world.json.prev` until the next good save (its own name, because recovery restores or sweeps a `.bak`). No fsync:
Godot 4.7 has no binding for it, so a machine power loss can still tear the newest file; the boot check and `.prev` are
what remain then.

- `_read_json` tells a missing file from an unreadable one. An unreadable world refuses to boot with a clear log line (or restores the newest good backup, behind a flag), and is never overwritten.
- Every `store_*` result is checked; the temp file is renamed only after a successful flush (fsync where the platform has it); the `.bak` is kept until the next good save.

**Acceptance criteria**
- Suite: a truncated `world.json` does not boot a fresh world and the file's bytes are unchanged afterwards; a simulated write failure leaves the previous file in place.
