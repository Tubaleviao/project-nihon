# Roadmap history — Phase 353

## Phase 353 — The controls window lists controls only: no tutorial switch, no language button (done)

Owner's playtest, 2026-12-17: the controls window (opened from the Game options tab since Phase 327; built in
`src/ui/ui_slice.gd` `_build_controls_content` / `_refill_controls`, opened by `ui_windows.gd`
`_on_controls_requested`) still shows the tutorial on/off switch and the language buttons. Both live in the Game tab of the options window
(`src/ui/options_window.gd`), so the controls window repeats them.

- The controls window shows only the controls list (Phase 327's two columns under `controls.cat.*`) and its close
  button. The tutorial switch and the language row are removed from it; the Game tab keeps them unchanged.
- Locale keys used only by the removed rows are deleted from every catalog (no orphan keys).

**Acceptance criteria**
- Suite: the built controls window has no tutorial toggle and no language button (searched by node name and by
  catalog key); the Game options tab still has both and they still work (toggling the tutorial, switching locale).
- Locale check: every locale has the same keys; no key left unused.
