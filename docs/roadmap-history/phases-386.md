# Roadmap history — Phase 386

## Phase 386 — A disconnect saves the newest state, on both sides

The disconnect save races the threaded autosave, so an older player snapshot can land last (a dupe with an item hand-over); and a disconnect saves the player but not the world, so after a SIGTERM or crash chests and the trade partner roll back while the departed player keeps the goods. Review of 2026-12-22, issues #950, #957.

**Done (2026-12-22).** Every player write takes a generation when its data is read; a write older than the one on disk is dropped (`PersistenceSlice._write_player`), so an autosave collected before a disconnect cannot replace the disconnect's record. A save job commits the players in the world's own `SaveTxn`. A trade, a chest move, a market deal or a ground pickup marks its players, and the departure of a marked player saves the world and every online player together before the disconnect goes on; other departures write one record as before. Godot delivers nothing on SIGTERM, so `tools/run_server.sh` runs the server, turns SIGTERM and Ctrl+C into the shutdown request and waits for the full save (a CI step sends the signal). Tests: `disconnect_save_tests.gd`. Limit: a server started without the wrapper still dies at once on SIGTERM and keeps the last save, in which both sides of a hand-over agree.

- Player writes carry a generation; a write older than the last written generation is dropped (or the disconnect save waits for the in-flight autosave).
- A disconnect after a hand-over saves both sides together (`SaveTxn`, as for friendships); SIGTERM runs a full save.

**Acceptance criteria**
- Suite: an autosave snapshot completed after the disconnect save does not replace it; a hand-over then SIGTERM leaves item counts conserved across both records.
