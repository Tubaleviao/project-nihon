# Roadmap history — Phase 229

## Phase 229 — Skills capped by the gear

- **Fabric first** (separate PR): Phase 227 is parked, so this phase takes over its gear-gated-skills
  part only: every weapon, crafting tool and crafting station gets a `tier` (from `SKILL_TIERS`), each
  combat ability and each recipe a `requiredTier`, with a `tools/check_*.js` that rejects a weapon,
  tool or station with no tier and an ability or recipe with no `requiredTier`. Identity, travel and
  cosmetics stayed in Phase 227 (done since).
  **Done** (the fabric PR, `fabric/gameplay/gear_tiers.js`, `tools/check_gear_tiers.js`): the
  `GearTiers` world system. Equipment carries `tier`, which must be its working part's material tier
  (`materialTiers`: Ashite novice, Ferrite apprentice, Aethermite journeyman, Voidite expert, Veilsteel
  master); each crafting station's item carries `tier` (carpentry bench and forge novice, masonry and
  alchemy benches apprentice, arcane forge journeyman, void-shielded workshop expert, master forge
  master). A recipe's `requiredTier` is at most its highest skill guard and its station's tier, and a
  hand recipe is novice. The tool a recipe uses is set by its station (`stationTools`: forges and the
  masonry bench a hammer, the carpentry bench an axe, the alchemy bench none). **Novice is the floor:**
  empty hands and a missing tool count as novice gear, so every novice recipe and ability needs nothing
  and nothing playable today is lost. Combat abilities are listed per combat skill with their weapon
  categories; an ability's tier is its skill rule's tier (Unarmed: the floor). The validator climbs the
  ladder from bare hands and fails on any recipe no reachable tool and station can make, so two hammers
  join the game: the Ferrite Hammer (apprentice, forge) and the Veilsteel Hammer (master, master forge).
  `abilityGaps` lists the abilities no weapon reaches yet (an expert bow, journeyman and expert shields);
  they stay refused until such gear exists. Refusal keys: `GearTiers.refusals`. With hammers at three tiers only, the
  journeyman arcane-forge and expert workshop recipes need the Veilsteel Hammer a smith makes, so an
  arcanist trades for it or learns smithing; journeyman and expert hammers are later content.
- The weapon, tool, station, ability and recipe tiers load through `GameData`.
- **Combat:** the host decides whether an ability can be used from the skill tier **and** the
  equipped weapon's tier. An ability above the weapon's tier is refused with a localized reason key
  (`combat.refuse.weapon_tier`) and greyed out in the hotbar and skill UI, which show the tier needed.
- **Crafting:** the host decides whether a recipe can be crafted from the crafting skill's tier, the
  tier of the tool it uses (from the crafter's inventory or hand) **and** the tier of the station it
  is crafted at. A recipe above either is refused with `craft.refuse.tool_tier` or
  `craft.refuse.station_tier` and greyed out in the crafting window, which shows the tool or station
  tier needed. The host reads the station's tier from its own placed-structure record, never from the
  client.
- Skill XP still grows with any weapon, tool or station. Only use is capped, so carrying weaker gear
  never loses progress.
- **Done** (the runtime PR): `src/character/gear_tiers.gd` reads the `GearTiers` table from `GameData` (item,
  station, recipe and ability tiers; an item's tier is its own `tier`, else `itemTiers`, else its working
  material's). The runtime had no combat abilities before this phase, so it adds the route they travel:
  `GameBus.ability_intent(ability, instance_id, player_id)` (client → host as the `ability_intent` packet, the
  user bound to the connection) and `ability_resolved`. `CombatWiring.on_ability_intent` checks the skill tier
  (`combat.refuse.skill_tier`) and the wielded weapon's tier (`combat.refuse.weapon_tier`; bare hands and another
  skill's weapon are novice) from the host's own records, tells the user why in their locale, and runs an
  accepted ability as a swing through the plain attack checks (the abilities' own effects are later content).
  A worn-out weapon counts as bare hands, as a worn-out tool does for crafting. A hotbar skill box fires the
  highest ability its skill tier and the wielded weapon both reach at the nearest creature, and is dimmed with the
  refusal in its tooltip when the weapon reaches none (redrawn on `held_item_synced` / `equipment_changed`); the
  skill page lists every ability with its tier and what it needs. `CraftingSlice._check_gear_gate` (after the station gate, in `craft` and `can_craft`) refuses with
  `craft.refuse.tool_tier:<category>:<tier>` (best usable item of the station's tool category, worn or carried)
  or `craft.refuse.station_tier:<type>:<tier>` (the host's own record of the nearby station; stations match by
  exact type and the validator keeps `requiredTier` at or below the station's tier, so this refusal is defensive
  until a station can be made at more than one tier); a novice recipe skips both checks; crafting rows and
  cards carry `required_tier` and `tier_needed`. `I18n.reason_text` renders a dotted reason head as its own key
  and tiers through `ui.tier_*`. Suite `gear_tier_tests.gd` covers the criteria.

**Acceptance criteria**
- A suite test gives a character master Swordsmanship and a novice sword. Novice abilities resolve
  and higher abilities are refused with `combat.refuse.weapon_tier`. With a master sword, all of
  them resolve.
- A suite test gives a character master Smithing. A master-tier recipe is refused with a novice
  hammer at a master forge (`craft.refuse.tool_tier`) and with a master hammer at a novice forge
  (`craft.refuse.station_tier`), and crafts with both at master tier. No materials are consumed by a
  refused craft.
- A suite test: a client that sends an ability intent above its weapon's tier, or a craft intent
  naming a station tier it does not have, is refused by the host. No damage is applied and no item
  is made.
- A suite test: the hotbar and crafting window projections mark an ability or recipe above the
  equipped weapon, held tool or station tier as unavailable and carry the tier needed.
- A suite test asserts the refusal and tier labels are keys in both `en` and `pt_BR`.
