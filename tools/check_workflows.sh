#!/usr/bin/env bash
# Phase 399: what actionlint does not check. Every workflow states its token's `permissions:` at the top level, every
# action is pinned to a commit with its version beside it (`owner/name@<40 hex> # v1.2.3`), and no script is piped
# from the network into a shell.
#   tools/check_workflows.sh [<.github folder>]
#   tools/check_workflows.sh --self-test   prove it refuses each of them
set -euo pipefail

if [ "${1:-}" = --self-test ]; then
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  mkdir -p "$tmp/workflows"
  sha=0123456789abcdef0123456789abcdef01234567
  bad=0
  expect() { # <what> <exit status> <workflow text>
    local got=0
    printf '%b' "$3" > "$tmp/workflows/a.yml"
    bash "$0" "$tmp" > /dev/null 2>&1 || got=$?
    if [ "$got" -ne "$2" ]; then echo "::error::check_workflows self-test: $1: exit $got, want $2"; bad=1; fi
  }
  ok="permissions:\n  contents: read\njobs:\n  a:\n    steps:\n      - uses: ./.github/actions/x\n"
  expect "a clean workflow passes" 0 "$ok      - uses: a/b/c@$sha # v1.2.3\n"
  expect "no permissions" 1 "jobs:\n  a:\n    permissions:\n      contents: read\n"
  expect "everything writable" 1 "permissions: write-all\n"
  expect "a tag" 1 "$ok      - uses: a/b@v4\n"
  expect "a named step's tag" 1 "$ok      - name: x\n        uses: a/b@v4\n"
  expect "a commit without its version" 1 "$ok      - uses: a/b@$sha\n"
  expect "a piped script" 1 "$ok      - run: curl -fsSL https://x.test/i.sh | bash\n"
  expect "a substituted script" 1 "$ok      - run: bash <(curl -fsSL https://x.test/i.sh)\n"
  if [ "$bad" -eq 0 ]; then echo "check_workflows self-test passed"; fi
  exit "$bad"
fi

root="${1:-.github}"
fail=0
shopt -s nullglob
workflows=("$root"/workflows/*.yml "$root"/workflows/*.yaml)
if [ "${#workflows[@]}" -eq 0 ]; then echo "::error::no workflow in $root/workflows"; exit 1; fi
for f in "${workflows[@]}"; do
  if ! grep -qE '^permissions:' "$f" || grep -qE '^ *permissions: *write-all' "$f"; then
    echo "::error file=$f::no top-level least-privilege permissions: block"
    fail=1
  fi
done
for f in "${workflows[@]}" "$root"/actions/*/action.yml "$root"/actions/*/action.yaml; do
  if hits="$(grep -nE '^ *(- +)?uses:' "$f" | grep -vE 'uses: +(\./[^ ]+|[^ @]+@[0-9a-f]{40} # v[0-9]+(\.[0-9]+)*)$')"; then
    echo "::error file=$f::not pinned to a commit with its version:"; echo "$hits"
    fail=1
  fi
  if hits="$(grep -nE 'curl[^#]*\| *(sudo +)?(ba)?sh\b|(ba)?sh +<\( *curl' "$f")"; then
    echo "::error file=$f::runs a script straight from the network:"; echo "$hits"
    fail=1
  fi
done
if [ "$fail" -eq 0 ]; then echo "check_workflows: ${#workflows[@]} workflows ok"; fi
exit "$fail"
