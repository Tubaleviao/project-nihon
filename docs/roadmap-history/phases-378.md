# Roadmap history — Phase 378

## Phase 378 — A skinned carcass leaves its bones

Owner's request, 2026-12-21: after skinning a creature the player should see its bones, so it is clear no skin or
meat is left. Today `CarcassSlice.resolve_harvest` removes a carcass whose entries are all worked.

**Done (2026-12-23):** a body whose last entry is worked stays as a skeleton (`CarcassSlice.is_skeleton`: no entry
left) for the fabric's `skeletonSeconds` (120, under every `corpseSeconds`; `check_harvest.js`). It refuses harvest and
carry with "nothing left", a carrier lets go of it, it is saved and synced, and a body with something left is found
before nearer bones. It is drawn from one placeholder per skeleton kind
(`models/carcass/<kind>.glb.raw`, `gen_placeholder_glb.py`), lying as in Phase 377. Tests: `carcass_tests.gd` and the
harness step `carcass_synced` (the client sees the skeleton of a body the host worked off).

- A carcass with nothing left becomes a skeleton: it stays, drawn as bones (a placeholder bone model per skeleton
  kind, generated with the creature placeholders, placeholder rule), in the lying pose of Phase 377, and decays on
  its own, shorter timer (fabric). It offers no harvest and no carry; E on it says nothing is left.
- The state is saved and synced (`to_data` / `from_data`, `view_of` / `apply_view`); `from_data` keeps skeleton
  records instead of dropping empty ones. Entries that need a tool not held still leave the carcass as it was.

**Acceptance criteria**
- Suite: a fully harvested carcass is a skeleton, not removed; it is saved and reloaded as a skeleton; it decays after
  the fabric's time; a harvest intent on it is refused; a partly harvested carcass stays a carcass.
- Net harness: a second client sees the skeleton after the first client skins it.
