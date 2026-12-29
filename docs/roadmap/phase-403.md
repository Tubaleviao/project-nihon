# Phase 403 — Dropped items look like what they are, and E picks them up

Owner's playtest, 2026-12-29: items dropped on the ground are hard to see and hard to pick up. The owner wants each item to
have its own shape on the ground and to show the E prompt when the player is near, as loose stones and branches do.

What the code does today:

- `LootSlice._make_pickup_visual` draws every dropped item as the same 0.25 m box, with a colour hashed from the item's id.
- E does not know dropped items: `InteractTarget.gather` takes loose items, stations, locks, vehicles and carcasses. A
  dropped item is taken only by a left click with the pointer exactly on its 0.4 m box.
- Most items have a model (`models/items/<Id>.glb.raw`). Raw materials do not (`Thornwood`, `Ashite`, `Soil`).

## Tasks

**The look**
- A pickup draws its item's model (`AssetOverlay.item_model_key`), lying on the ground: seated by its bounds as
  `LooseItemSlice` seats a branch (`seat_lift`), with a turn seeded by the pickup id so host and client agree. Items too
  small to see at the default camera are drawn larger, up to a fabric or constant minimum size; big ones (a station) are
  drawn smaller, up to a maximum.
- Every item and material that can be dropped gets a placeholder model at its key from the generators
  (`tools/gen_item_assets.py`): a log, a rock lump, a heap for soil and sand, a cut of meat, a folded hide, an ore
  lump in the ore's colour. The production models follow in the art repository, filed there as an `autopilot-dependency`
  issue.
- With no model that loads, the fallback is the item's icon on an upright card, not a coloured box.
- A stack shows its count in the prompt, and a soft marker (a ring or glint on the ground) keeps a drop visible in tall
  grass and at night. Nodes are shared by item type where many lie together, and the marker stops at a fixed distance.

**E**
- `InteractTarget.gather` takes a `pickup` candidate, and `InteractInput` acts on it with the existing `pickup_requested`
  path. The prompt is `[E]`, "Pick up", the item's name and `×N` for a stack.
- E offers a drop within the loose items' reach (`pickReachMetres`). The click path keeps its own, longer one
  (`PlayerSlice.PICKUP_RANGE`). Both send the same `pickup_intent`, which carries only the id, and the host keeps its one
  distance check for both (`LootWiring.on_pickup_intent`). The message gets no "taken with E" field: a client could set it as
  it likes, so the host must not choose a reach by it.
- With several drops in reach, E takes the one nearest the centre of the screen, as for loose items, and the next press takes
  the next. A full pack says so and leaves the item.

**Acceptance criteria**

- Suite: a pickup of each droppable item and material builds its own model, and no two of a branch, a log, a stone, an ingot,
  a sword and a chest share a mesh; an absent key falls back to the icon card, never to a box.
- Suite (asset audit): every droppable id has a placeholder model at its key.
- Suite: every drawn pickup is within the minimum and maximum size, and its lowest point is on the ground.
- Suite: a pickup in reach is E's target and its prompt names the item and its count; out of reach there is no prompt; E sends
  exactly one request for the targeted id; two in reach are taken one per press, nearest the screen centre first.
- Suite: the host refuses a take from beyond its own limit, an unknown id and an over-rate request, and a full pack keeps the
  item on the ground.
- Net harness: the host drops an item, a client takes it with E, and both sides lose the node.
- Playtest bot: the session drops an item, takes it back with E and saves a screenshot of the drop.
- A server or headless boot builds no visual nodes for pickups; the headless suite is green on both boot paths; every new key
  exists in `en` and `pt_BR`.
