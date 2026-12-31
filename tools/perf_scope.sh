#!/usr/bin/env bash
# Which parts of perf.yml a run plays (its `scope` job): prints `clan=true|false` (the clan loop) and `perf=true|false`
# (everything timed), as lines for $GITHUB_OUTPUT.
#   EVENT=<event name> ACTION=<pull request action> LABEL=<the label just added> LABELLED=<true: carries `perf`> \
#     tools/perf_scope.sh [<base commit, default HEAD^1>]
#   tools/perf_scope.sh --self-test   prove each case
#
# A push, the nightly run and a manual one play everything. A pull request plays the timed jobs when it carries the label
# `perf`, and the clan loop when it also touches anything the dedicated server or its bots load.
# Opening a pull request with the label on it fires `opened` and one `labeled` per label, at the same second, and the two
# runs do not cancel each other (perf.yml's `concurrency`): `opened` leaves the timed jobs to `labeled`, which plays
# everything (it may also cancel an earlier run's clan loop, so it never leaves that out). Another label plays nothing.
set -euo pipefail

# Whether the file names on stdin (one a line) reach the clan loop: the game's code but its tests (the server's boot
# script preloads src/ui, src/menu and src/audio too), the scenario itself, and what puts Godot on the runner.
reaches_clan_loop() {
  local f
  while IFS= read -r f; do
    case "$f" in
      src/tests/stress_*|tools/stress_*|tools/perf_scope.sh|.github/workflows/perf.yml) return 0 ;;
      .github/actions/godot/*|tools/fetch_verified.sh|tools/install_godot.sh) return 0 ;;
      src/tests/*) ;;
      src/*|godot/*|project.godot|main.gd|Main.tscn) return 0 ;;
    esac
  done
  return 1
}

# scope <event> <action> <label just added> <carries perf> <base commit>
scope() {
  local event="$1" action="$2" label="$3" labelled="$4" base="$5" files matched=true
  if [ "$event" != pull_request ]; then echo "clan=true"; echo "perf=true"; return; fi
  if [ "$action" = labeled ] && [ "$label" != perf ]; then echo "clan=false"; echo "perf=false"; return; fi
  # --no-renames: a file moved out of a folder that counts is listed under its old name too. A diff that cannot be read
  # counts as a match.
  if files="$(git diff --no-renames --name-only "$base" HEAD)" && ! reaches_clan_loop <<< "$files"; then matched=false; fi
  case "$action" in
    opened) echo "clan=$matched"; echo "perf=false" ;;
    labeled) echo "clan=true"; echo "perf=true" ;;
    *)
      if [ "$labelled" = true ]; then echo "clan=true"; else echo "clan=$matched"; fi
      echo "perf=$labelled" ;;
  esac
}

if [ "${1:-}" = --self-test ]; then
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  bad=0
  git init -q "$tmp"
  cd "$tmp"
  git config user.email test@example.invalid
  git config user.name test
  git config commit.gpgsign false
  git config core.hooksPath /dev/null
  git config diff.renames true
  mkdir -p src/world
  seq 1 40 > src/world/a.gd
  git add -A; git commit -qm base
  change() { # <file> : HEAD becomes one commit past the base that adds it
    git checkout -q --detach base-tag
    mkdir -p "$(dirname "$1")"
    echo x > "$1"
    git add -A; git commit -qm change
  }
  git tag base-tag
  expect() { # <what> <clan> <perf> <event> <action> <label> <labelled> [<base>]
    local got want="clan=$2 perf=$3"
    got="$(scope "$4" "$5" "$6" "$7" "${8:-HEAD^1}" 2>/dev/null | tr '\n' ' ')"
    if [ "${got% }" != "$want" ]; then echo "::error::perf_scope self-test: $1: ${got% }, want $want"; bad=1; fi
  }
  change docs/a.md
  expect "a push plays everything" true true push "" "" ""
  expect "the nightly run plays everything" true true schedule "" "" ""
  expect "prose needs nothing" false false pull_request synchronize "" false
  expect "the label asks for everything" true true pull_request synchronize "" true
  expect "a reopened pull request keeps its label" true true pull_request reopened "" true
  expect "opening leaves the label to its own event" false false pull_request opened "" true
  expect "the label's event plays everything" true true pull_request labeled perf true
  expect "another label plays nothing" false false pull_request labeled docs true
  expect "an unreadable diff counts as a match" true false pull_request synchronize "" false no-such-commit
  for f in src/world/b.gd src/ui/ui_slice.gd src/menu/local_worlds.gd src/audio/audio_wiring.gd godot/x.tres project.godot main.gd \
      src/tests/stress_bots.gd tools/stress_clan.sh .github/workflows/perf.yml .github/actions/godot/action.yml \
      tools/fetch_verified.sh tools/install_godot.sh tools/perf_scope.sh; do
    change "$f"
    expect "$f needs the clan loop" true false pull_request synchronize "" false
    expect "$f: opening plays it" true false pull_request opened "" true
  done
  for f in src/tests/suites/a_tests.gd assets/a.png .github/workflows/ci.yml tools/check_uids.sh; do
    change "$f"
    expect "$f does not need the clan loop" false false pull_request synchronize "" false
  done
  git checkout -q --detach base-tag
  mkdir -p src/tests
  git mv src/world/a.gd src/tests/a.gd; git commit -qm move
  if [ "$(git diff --name-only HEAD^1 HEAD)" != src/tests/a.gd ]; then echo "::error::perf_scope self-test: the move is not a rename"; bad=1; fi
  expect "a file moved out of the game counts" true false pull_request synchronize "" false
  if [ "$bad" -eq 0 ]; then echo "perf_scope self-test passed"; fi
  exit "$bad"
fi

scope "${EVENT:?}" "${ACTION:-}" "${LABEL:-}" "${LABELLED:-false}" "${1:-HEAD^1}"
