# Roadmap history — Phase 332

## Phase 332 — Books move to a Writing Station (done)

Owner's playtest: the technology window lists books with a write button. Pressing it says "Voce precisa estar na estação
certa para escrever isto" without naming the station. Books leave that window. Writing gets its own window, opened at a
Writing Station the player builds.

- Fabric first (separate PR): a `writing_station` structure with a build recipe at the tier the owner picks in the PR
  (early by default), and a station-work entry for writing. Each book names the station it is written at. The station's
  name and the "needs station" text are content keys.
- Runtime: the technology window shows books read-only. No write button; each book names the station that writes it,
  localized. The Writing Station window opens with E at a built station. It lists the books the character knows, with
  a write action.
- Writing is a host-timed work, like crafting. It consumes the book's inputs and yields the written book item. The host
  checks the station is in reach and the book is known.
- A refusal names the station through its key ("needs the Writing Station"), not a generic message.

**Acceptance criteria**
- `npm run validate` and `check-drift` pass; `tools/check_writing_station.js` (in CI) rejects a book whose station is not
  a defined structure.
- Suite: the technology window has no write action (source audit).
- Suite (host): writing a book at a station in reach consumes the inputs and yields the book; out of reach, or with no
  station built, the reason key names the Writing Station.
- Suite: the Writing Station window lists only the books the character knows, and the list is rebuilt when one is learned.
- Suite: every new key exists in both `en` and `pt_BR`.
- Net harness step: a client writes a book at a station and receives it.
