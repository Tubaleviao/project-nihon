#!/usr/bin/env bash
# Exits 0 when, between BASE and HEAD, project.godot changed only its `config/version` line (or not at
# all), and 1 otherwise. A release PR bumps that line and CHANGELOG.md; CI (`changes` in ci.yml) and the
# Release dry run (`version` in release.yml) use this to skip the checks such a PR cannot affect.
#   tools/version_only_change.sh <base>
#   tools/version_only_change.sh --self-test
set -euo pipefail

version_only() {
  local base="$1" lines
  lines=$(git diff -U0 "$base" HEAD -- project.godot) || return 1
  # Every added or removed line, minus the file headers, must be a config/version line.
  ! grep -E '^[+-]' <<< "$lines" | grep -vE '^(\+\+\+|---) ' | grep -qvE '^[+-]config/version="[^"]*"$'
}

if [ "${1:-}" = --self-test ]; then
  tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
  cd "$tmp"; git init -q; git config user.email t@t; git config user.name t
  printf '[application]\n\nconfig/name="X"\nconfig/version="0.1.0"\n' > project.godot
  git add .; git commit -qm a; base=$(git rev-parse HEAD)
  version_only "$base" || { echo "✗ unchanged project.godot is not version-only"; exit 1; }
  sed -i 's/0.1.0/0.2.0/' project.godot; git commit -qam b
  version_only "$base" || { echo "✗ a version bump is not version-only"; exit 1; }
  sed -i 's/"X"/"Y"/' project.godot; git commit -qam c
  if version_only "$base"; then echo "✗ a name change counts as version-only"; exit 1; fi
  if version_only deadbeef 2>/dev/null; then echo "✗ a bad base counts as version-only"; exit 1; fi
  echo "version_only_change self-test: ok"
  exit 0
fi

[ $# -eq 1 ] || { echo "usage: $0 <base> | --self-test" >&2; exit 2; }
version_only "$1"
