#!/usr/bin/env bash
# Exits 0 when, between BASE and HEAD, project.godot changed only its `config/version` line and package.json and
# package-lock.json only the project's own version (Phase 400; or not at all), and 1 otherwise. A release PR bumps that line and CHANGELOG.md; CI (`changes` in ci.yml) and the
# Release dry run (`version` in release.yml) use this to skip the checks such a PR cannot affect.
#   tools/version_only_change.sh <base>
#   tools/version_only_change.sh --self-test
set -euo pipefail

# A JSON file's content without the project's own version: the top-level `version` and, in the lock, the root
# package's. Any other "version" key (a script, a dependency) stays and so counts as a change.
without_version() {   # rev file
  git show "$1:$2" | node -e 'const d = JSON.parse(require("fs").readFileSync(0)); delete d.version; if (d.packages && d.packages[""]) delete d.packages[""].version; console.log(JSON.stringify(d))'
}

version_only() {
  local base="$1" lines f old new
  lines=$(git diff -U0 "$base" HEAD -- project.godot) || return 1
  # Every added or removed line in a hunk must be a config/version line. The ---/+++ file headers come
  # before the first @@; a removed line that starts with "-- " also reads "--- ", so skip by position.
  awk '/^@@/ { hunk = 1; next }
       hunk && /^[+-]/ && !/^[+-]config\/version="[^"]*"$/ { bad = 1 }
       END { exit bad }' <<< "$lines" || return 1
  for f in package.json package-lock.json; do
    git diff --quiet "$base" HEAD -- "$f" && continue
    old=$(without_version "$base" "$f") && new=$(without_version HEAD "$f") || return 1
    [ "$old" = "$new" ] || return 1
  done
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
  git reset -q --hard "$base"; printf -- '-- x\n' >> project.godot; git commit -qam d; base=$(git rev-parse HEAD)
  sed -i '/^-- x$/d' project.godot; git commit -qam e
  if version_only "$base"; then echo "✗ removing a line that starts with -- counts as version-only"; exit 1; fi
  printf '{\n  "version": "0.1.0",\n  "x": "1"\n}\n' > package.json; git add .; git commit -qm f; base=$(git rev-parse HEAD)
  sed -i 's/0.1.0/0.2.0/' package.json; git commit -qam g
  version_only "$base" || { echo "✗ a package.json version bump is not version-only"; exit 1; }
  sed -i 's/"x": "1"/"x": "2"/' package.json; git commit -qam h
  if version_only "$base"; then echo "✗ a dependency change counts as version-only"; exit 1; fi
  base=$(git rev-parse HEAD)
  printf '{\n  "version": "0.2.0",\n  "x": "2",\n  "scripts": {\n    "version": "node x.js"\n  }\n}\n' > package.json; git commit -qam i
  if version_only "$base"; then echo "✗ a version script counts as version-only"; exit 1; fi
  printf '{"version":"0.1.0","packages":{"":{"version":"0.1.0"},"node_modules/a":{"version":"1.0.0"}}}\n' > package-lock.json
  git add .; git commit -qm j; base=$(git rev-parse HEAD)
  sed -i 's/0.1.0/0.2.0/g' package-lock.json; git commit -qam k
  version_only "$base" || { echo "✗ a lock version bump is not version-only"; exit 1; }
  sed -i 's/1.0.0/1.0.1/' package-lock.json; git commit -qam l
  if version_only "$base"; then echo "✗ a dependency's version counts as version-only"; exit 1; fi
  if version_only deadbeef 2>/dev/null; then echo "✗ a bad base counts as version-only"; exit 1; fi
  echo "version_only_change self-test: ok"
  exit 0
fi

[ $# -eq 1 ] || { echo "usage: $0 <base> | --self-test" >&2; exit 2; }
version_only "$1"
