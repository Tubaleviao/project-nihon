# Roadmap history — Phase 280

## Phase 280 — The hotbar item in the hand

Owner's playtest, 2026-11-19: putting an item in the hotbar and selecting it shows nothing in the character's
hand. Today `hotbar.selected_item()` only feeds station placement; held meshes exist only for worn equipment
(`CharacterSlice._attach_equipment`, Phase 153, `socket_weapon_r/l`).

- The selected hotbar slot is the held item: its model (`AssetOverlay.item_model_key`, the box fallback when absent)
  is attached to `socket_weapon_r`, replacing the main-hand equipment mesh while the slot holds something other
  than the equipped main-hand item; an empty slot shows the equipped main hand (or nothing).
- Two-handed carries and stations (Phase 268) keep their own pose; a station in the slot shows its carried
  form in both hands, not a full-size station.
- The held item is shown to other players. The hotbar is client-side UI (`src/ui/hotbar.gd` `slots` holds item ids,
  saved locally), so the host has no slot to check: the client sends the selected item id (or empty), and the host
  checks the player holds at least one of it in their inventory and that it is holdable (an item, not a skill
  entry), rate-limits changes, and syncs the held item id to peers in range. The host re-checks on inventory
  change: when the held item leaves the inventory, the host clears it and syncs empty (trust boundary).
- `RigTree.attack_clip_for` and the work swing (Phase 281) read the held item, so a pick held from the hotbar
  swings as a tool.
- Each item's grip (offset and rotation at the socket) comes from the item's model (a `grip` node when present,
  else the model origin); no per-item offsets in code. Art: the item meshes exist (assets A8, A11, A21, A34).

**Acceptance criteria**
- Suite: selecting a slot with an item attaches that item's mesh under `socket_weapon_r`; selecting an empty slot
  restores the main-hand equipment mesh; a missing model key gives the box fallback; switching slots frees the old
  mesh (no orphans); a `grip` node offsets the mesh.
- Suite (host): a held-item message naming an item the player does not have, an unknown id or a skill entry is
  refused and syncs nothing; more changes than the rate limit in a second are dropped; dropping or using up the
  last held item syncs empty.
- Net harness step: client B sees client A's held item id change when A selects another slot.
