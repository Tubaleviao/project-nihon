# Roadmap history — Phase 295

## Phase 295 — Equipment categories and traits replace tools (fabric)

Decided by the owner on 2026-11-20: there are no tools that cannot be used in combat. Every held item is equipment
of a **category** (knife, sword, axe, hammer, mace, spear, pick, shovel, and so on), and what it can do in the world
follows from its **traits**, not from a tool type. The `toolType` and `harvestTool` fields and the "tool" concept go
away.

- Fabric first (this phase is a fabric PR, no GDScript): an `EQUIPMENT_CATEGORIES` table (id, hands, the attack clip
  family from Phase 287, default traits) and a `TRAITS` table: `Sharp`, `Blunt` with a `heavy` grade, `Piercing`,
  and room for more. Each equipment item names its category and its traits; a material may add or raise a trait.
- Damage: each trait maps to a damage type (slashing for Sharp, blunt for Blunt, piercing for Piercing), and an
  item's combat damage is the sum of its traits' shares. Armour's existing blunt and slashing descriptions become
  numbers against these types.
- Work by trait, in one `WORK_TRAITS` table:
  - **Felling a tree** needs `Sharp` together with `Blunt (heavy)`. Every axe has both, so any axe fells trees;
    something with only one of the two fells nothing, or very slowly (the table says which).
  - **Mining rock** needs `Piercing` together with `Blunt`, as a pick has.
  - **Dissecting a creature** needs the knife category (every knife can dissect).
  - Digging, lock picking and the rest of today's `toolType` uses get a rule each in the same table.
  - The work speed comes from how strongly the item has the needed traits, with Phase 290's work times kept as the
    baseline for the item that today does that job.
- Picks are the weakest weapons: a pick has Blunt and Piercing but the lowest combat damage multiplier of any
  category; the table sets each category's combat multiplier.
- Every existing tool (stone and ferrite and veilsteel picks and axes, shovels, knives, bone tools, lockpicks) is
  rewritten as equipment of a category with traits, keeping its recipe, durability and repair.
- Validators: a work rule names only known traits or categories; every item that today has a `toolType` or
  `harvestTool` can still do that job under the new rules (no regression in what a player can do); no item
  declares `toolType` or `harvestTool`.

**Acceptance criteria**
- `npm run validate` / `check-drift` pass with the category, trait and work tables; generated docs list each
  category, its traits and what it can do.
- The validator rejects an item with `toolType` or `harvestTool`, a category or trait not in the tables, and a work
  rule naming an unknown trait.
- A check proves each former tool can still do its former job: every former axe fells, every former pick mines,
  every former knife dissects.
- A check proves picks have the lowest combat multiplier of all categories.
- Generated content names (categories, traits) are in the in-project catalog in both `en` and `pt_BR`.

Done (2026-11-22). `fabric/gameplay/equipment.js` holds the `Equipment` world system: `traits` (Sharp → slashing,
Blunt with a `light`/`heavy` grade → blunt, Piercing → piercing, and Broad, a shovel's flat head, → blunt),
`categories` (knife, sword, greatsword, axe, hammer, mace, spear, pick, shovel, saw, lockpick, bow: hands, Phase 287
clip family, combat multiplier, default traits), `materialTraits` (veilsteel raises the traits of its working part by
0.5) and `workTraits` (fell, mine, dig, build, pickLock, dissect, cutBone; each a list of ways, a category and/or
traits with a minimum grade, and a speed; an item that matches no way works as bare hands where bare hands can).
Every former tool and weapon declares `equipmentCategory` and `traits` (`{ <Trait>: { strength, grade? } }`, strength
1.0 = the forged item); armour declares `protection` per damage type. Each equipment item gets the derived `works`
and `combatDamage` fields. Until Phase 296 the runtime still reads `toolType`, `harvestTool`, `efficiency` and
`WorkTimes.toolSpeeds`: `items/index.js` derives them from the work table (the bridge; the validator reads the
authored items from `items/authored.js`, where none is declared). The derived values are exactly today's (an axe
cuts bone at half speed only from strength 1.0, so the stone axe still does not). Every held item is equipment (the
ferrite shield is a `shield`) and every worn piece has protection numbers. The
validator (and `tools/check_equipment.js` in CI) rejects a declared `toolType`/`harvestTool`, an unknown category or
trait, a work rule naming an unknown trait or category, a category whose multiplier is not above the pick's, a pick
that out-hits another item of its working material, a former tool slower at its former job (`formerJobs`), and an
item doing two old tool classes (the bridge reads one). `equipment.*`, `trait.*`, `work.*`, `grade.*` and `damage.*` names are
in `locale/content.csv` (en, pt_BR). The generated Equipment page lists each category, its traits and what it can do.
