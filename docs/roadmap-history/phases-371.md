# Roadmap history — Phase 371

## Phase 371 — E skins a carcass

Owner's request, 2026-12-21: skinning a creature is on X; it should be E, the interact key (Phase 311). Today
`player_slice.gd` binds KEY_X to `_try_carcass(true)` (harvest) and Z to carry/drop, and `InteractInput` knows
pickups, stations, chests and doors but not carcasses.

**Done.** A carcass in harvest reach with something left on it is an interact target (`InteractInput.bodies_near`, `InteractTarget.gather`): the prompt reads "[E] Skin <creature>" and E sends the harvest intent. The interactable nearest the aim still wins, so a pickup nearer the aim takes E, and a carcass the held item can work wins over a held rod's cast (one it cannot work is not a target). A target behind the camera is not offered. X does nothing (and may be bound to a hotbar box); Z keeps carry and drop. The `hud.carcass.*` texts hold no key letters: `CarcassHover.prompt` passes them from `InputLabels`. The controls row for E and the tutorial's harvest step name it.

- Tests in `interact_key_tests.gd`: one intent on E and none on X, target choice, and the texts in every locale with a catalog audit.

- A carcass in reach is an interact target (`InteractInput.refresh`): E starts its harvest, with the E hint naming
  it ("Skin <creature>"). A loose pickup nearer the aim wins, as today; a carcass wins over a held rod's cast.
- X no longer harvests; Z keeps carry/drop. The controls window and the tutorial's hunting chapter name E.
- No KEY_E literal in the handlers (the `interact_key_tests` audit): the binding goes through `InputLabels`.
- The carcass hints in `locale/ui.csv` have the keys written into the text (`hud.carcass.harvest` "X: harvest {0} ·
  Z: carry", `hud.carcass.needs`, `hud.carcass.empty`, `hud.carcass.carrying`, en and pt_BR). They become key-free
  text with the key letters passed as params from `InputLabels` (E for the harvest, Z for carry), and the X harvest
  hint goes.

**Acceptance criteria**
- Suite: E aimed at a carcass in reach sends one harvest intent; X sends none; a pickup nearer the aim takes E; the
  hint and the controls row name E in every locale; the tutorial hunting step's text names E; no `hud.carcass.*`
  value in any locale has a key letter written into it (a catalog audit).
