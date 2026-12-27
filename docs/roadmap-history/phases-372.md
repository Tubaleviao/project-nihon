# Roadmap history — Phase 372

## Phase 372 — Every gathered item shows in the chat

Owner's request, 2026-12-21: everything the player gathers should appear in the chat window. Only loose pickups have
an event with a quantity (`GameBus.item_picked_up`); mining, digging, chopping, foraging, carcass harvest and fishing
reach the client only as a new inventory (`inventory_synced`).

**Done (2026-12-23):** the host emits `GameBus.items_gathered(player_id, work, items, dropped)` once per gathering work
(`src/chat/gathered.gd`; works `dig`, `fell`, `pickup`, `harvest`, `fish`) with the counts banked and what did not fit;
a remote gatherer gets it as a `gathered` packet, sent to that peer alone and checked on arrival. The chat shows one
line per work, stored as a key and params ("Gathered: +4 Soil, +1 Loose stone", "No room for: ..."), replacing the
separate harvest and catch messages. "Show what you gather in the chat" in the Game options turns it off. A placed
block taken apart, crafting, trades and chest moves tell nothing. Tests: `gathered_tests.gd`, `newcomer_grounds_tests.gd`
and the harness step `dig_brush_synced` (the digger's machine shows its line, the host's player none).

- The host tells the owner what each gathering work gave: a `gathered` packet / `GameBus.items_gathered(owner,
  items)` from the places that bank gathered items (pickup, dig and mine banking, felling, foraging, carcass harvest,
  fishing), with the item ids and counts actually banked (what did not fit and was dropped is said too).
- The chat adds a system line in the player's locale (`chat.gathered`, `{0}` count, `{1}` item name key), merging the
  items of one work into one line ("+4 Soil, +1 Flint"). Only the owner sees it. A setting in the Game options tab
  turns these lines off (on by default).
- Crafting, trades, chest moves and the starting kit are not gathering and add no line.

**Acceptance criteria**
- Suite: a dig, a fell, a pickup, a harvest and a catch each emit one gathered event to the owner with the banked
  counts; a full pack's dropped rest is reported as dropped; a craft emits none; the chat line is a key with params in
  every locale; the setting off adds no line.
- Net harness: a client digs and gets its gathered line; a second client gets none.
