#!/usr/bin/env bash
# Phase 393 — reads changed file names on stdin and prints true when the clan loop (tools/stress_clan.sh: bots found a
# clan, specialize, trade and build) plays code or rules among them, else false. perf.yml runs it on such pull requests.
#   tools/perf_areas.sh --self-test
set -u

# Everything the four bots and their server touch; not the client-only folders (menu, ui, audio, tutorial) or art.
CLAN='^(src/(battle|chat|clan|core|crafting|governance|inventory|loot|networking|persistence|player|settlement|structure|technology|terrain|trade|world)/|src/tests/(stress|clan)|tools/stress|fabric/|godot/|project\.godot$|\.github/workflows/perf\.yml$)'

clan_needed() {
  if grep -qE "$CLAN"; then echo true; else echo false; fi
}

if [ "${1:-}" = --self-test ]; then
  bad=0
  want() {
    got=$(printf '%s\n' "${@:2}" | clan_needed)
    [ "$got" = "$1" ] || { echo "perf_areas self-test: got $got, expected $1 for: ${*:2}"; bad=1; }
  }
  want true src/world/trees.gd                 # PR #919: tools only, no bare hands
  want true README.md src/trade/trade_slice.gd
  want true fabric/gameplay/clan.js
  want false README.md docs/DEVELOPMENT.md
  want false src/ui/map_window.gd locale/ui.csv assets/textures/x.png
  [ "$bad" -eq 0 ] && echo "perf_areas self-test: ok"
  exit "$bad"
fi
clan_needed
