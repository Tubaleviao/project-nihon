# Roadmap history — Phase 230

Completed phase, archived from [the roadmap](../roadmap/README.md). See the [index](README.md).

---

## Phase 230 — Characters across worlds ✅ Done

Un-parked by the owner on 2026-12-11; needs Phase 228. Checked against the phases done since it was parked:
a delta is issued per **character** (Phase 226) under the account's key, and the gear tiers of Phase 229 are what
keep an imported master's skills from skipping the new world's early game. Deltas are files, so a post-quantum
or hybrid signature (Phase 227) fits; their size counts toward the import's file-size cap.

- Each host signs with the key and world id from Phase 228.
- While a portable character is in a world, the host sends it a signed **progress delta** for the
  skill XP gained there since the last delta: at every autosave and on a clean logout or host
  shutdown. A dropped connection cannot be sent to, so it loses at most one autosave interval. The
  client stores the deltas in `user://characters/<id>/`. The skill XP never comes from the client;
  it comes from the host's signature over the host's own count.
- **Import:** joining a world with policy `trusted` or `open`, the client presents the character's
  name, appearance and its deltas. Skill XP comes only from verified deltas, never from a
  client-held total. The host verifies every signature, refuses a delta whose player key is not the
  key that signed the join (Phase 228), keeps only issuers its policy accepts, skips deltas it signed
  itself (its own record already holds that XP), skips duplicates by (issuer, sequence) and adds the
  XP. It records the applied (issuer, sequence) pairs per player key in its save, so presenting the
  same deltas on the next join adds nothing. The character arrives with its name, appearance, skills
  and cosmetics, and with no items, research, books or memberships. A world with policy `local`
  ignores the import and offers a fresh character.
- **Going home:** the home world applies its own policy the same way, so XP earned at a friend's
  comes back only if home is `trusted` with that friend's host key (or `open`). A `local` home
  keeps only its own XP.
- **`open` trusts anyone who runs a host**, since anyone can make a host key and sign any count. It
  is never the default, the options window says so, and it is bounded like every import.
- The import is bounded: a maximum number of deltas, a maximum file size, a cap on XP per delta and
  on XP imported per key per day (both from the fabric), and a rate limit on imports per key.
- The policy is a host setting in the options window (Phase 225) and a `--import-policy` flag for a
  dedicated server. All text through `I18n.t()`.

**Acceptance criteria**
- A suite test: host A signs a delta, host B with policy `trusted` listing A imports it and finds
  the XP. With policy `local` the character starts fresh. With `trusted` not listing A, the delta is
  ignored.
- A suite test refuses a delta with a bad signature, a delta issued to another player key, a
  duplicate (issuer, sequence), XP over the per-delta or per-day cap, and an import over the size
  or count limit. None of them changes the record. Presenting an already applied delta set on a
  second join, or a delta the importing host signed itself, adds no XP.
- A suite test asserts an imported character has an empty inventory, no research and no clan.
- A net harness step: a client plays on host A, gains skill XP, leaves, joins host B (`trusted` with
  A) and has the XP, then goes back to A (`trusted` with B) and has the XP earned on B.

**Implementation notes (as built)**
- `src/networking/progress_delta.gd` (sign and verify), `character_import.gd` (policy, bounds, ledger),
  `portability_host.gd` (issues deltas from a per-key baseline, imports at join, saves `portability.json` beside the
  host key), `delta_store.gd` (client files in `user://characters/<id>/`; `current.json` names the character whose
  deltas are presented). Deltas ride `progress_delta` (host to client) and the `deltas` field of `join_intent`.
- XP the host imported is added to the issuer baseline, so it is never issued back as if earned there.
- Follow-ups (#866): a character carries what it imported. The client records, per character, the characters whose
  deltas the join presented (`origins.json`) and presents them with its own, so A to B to C keeps A's XP (each world
  still judges every delta by its own policy; the ledger stops a delta counting twice). The client keeps deltas only
  for the character the host assigned it (once per connection), on a pinned link whose key was accepted, at most 256
  characters and 4 issuers per character. The host's ledger is a sequence watermark per (key, issuer, character),
  applied in ascending order and never evicted: past 16,384 keys a new key's import is refused whole
  (`import.refused.full`). A fresh issuer state numbers from the unix clock, so an evicted one never reuses sequences.
  Known limit: a join presents a character's newest 64 deltas, so older ones are never imported.
- `--import-policy local|trusted|open` and repeatable `--trusted-host <fingerprint>`; the Play page has the same
  choice (the `open` option is labelled unsafe, with a tooltip).
- The suite's `_test_world_trip` plays A to B and back to A with two host services; the net harness step
  `progress_delta` covers the real socket (issue, client keeps it, a foreign-signed delta presented on rejoin is
  imported by an `open` host). The harness has one host process, so A to B to A is the suite's test.
- Not done: the character's name and appearance are not carried to a new world; a character made in a new world is
  still made on its creation screen. Deltas are sent at autosave and shutdown, and not on a clean single-player logout.
