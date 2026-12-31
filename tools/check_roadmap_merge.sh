#!/usr/bin/env bash
# Phase 401 — two branches that each finish a different phase merge into main in either order without a conflict.
# Plays it in a temporary repository holding this checkout's docs/, with two of its open phases.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mapfile -t specs < <(cd "$here/docs/roadmap" && ls phase-*.md | head -n 2)
[ "${#specs[@]}" -eq 2 ] || { echo "check_roadmap_merge: fewer than two open phases, nothing to check"; exit 0; }

cd "$tmp"
git init -q -b main .
git config user.name test; git config user.email test@example.invalid; git config core.autocrlf false
mkdir -p docs
cp -R "$here/docs/roadmap" "$here/docs/roadmap-history" docs/
git add -A; git commit -q -m base

for i in 0 1; do # finish a phase the way CONTRIBUTING.md says: move its spec to the history folder
  git checkout -q -b "phase$i" main
  n="${specs[$i]#phase-}"
  git mv "docs/roadmap/${specs[$i]}" "docs/roadmap-history/phases-$n"
  echo "Done: notes for this phase." >> "docs/roadmap-history/phases-$n"
  git commit -qam "finish ${specs[$i]}"
done

for order in "phase0 phase1" "phase1 phase0"; do
  git checkout -q --detach main
  for b in $order; do
    git merge -q --no-edit "$b" > /dev/null || { echo "check_roadmap_merge: conflict merging $order" >&2; exit 1; }
  done
  node "$here/tools/check_roadmap.js" "$tmp" > /dev/null
done
echo "check_roadmap_merge: ok"
