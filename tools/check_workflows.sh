#!/usr/bin/env bash
# Phase 399: what actionlint does not check. Every workflow states its token's `permissions:` at the top level, every
# action is pinned to a commit with its version beside it (`owner/name@<40 hex> # v1.2.3`), and no script is piped
# from the network into a shell (curl or wget, also when the command continues on the next line).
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
  expect "everything writable, quoted" 1 "permissions: \"write-all\"\n"
  expect "a tag" 1 "$ok      - uses: a/b@v4\n"
  expect "a named step's tag" 1 "$ok      - name: x\n        uses: a/b@v4\n"
  expect "a commit without its version" 1 "$ok      - uses: a/b@$sha\n"
  expect "a piped script" 1 "$ok      - run: curl -fsSL https://x.test/i.sh | bash\n"
  expect "a substituted script" 1 "$ok      - run: bash <(curl -fsSL https://x.test/i.sh)\n"
  expect "a script piped through sudo" 1 "$ok      - run: curl https://x.test/i.sh | sudo -E bash\n"
  expect "a script from wget" 1 "$ok      - run: wget -qO- https://x.test/i.sh | sh\n"
  expect "a script as a command string" 1 "$ok      - run: sh -c \"\$(curl https://x.test/i.sh)\"\n"
  expect "a URL with a fragment" 1 "$ok      - run: curl https://x.test/i.sh#v1 | bash\n"
  expect "a pipe after a backslash" 1 "$ok      - run: |\n          curl https://x.test/i.sh \\\\\n            | bash\n"
  expect "a pipe at the end of a line" 1 "$ok      - run: |\n          curl https://x.test/i.sh |\n            bash\n"
  expect "a checksum pipe passes" 0 "$ok      - run: curl https://x.test/f | sha256sum\n"
  expect "a commented command passes" 0 "$ok      # not: curl https://x.test/i.sh | bash\n"
  if [ "$bad" -eq 0 ]; then echo "check_workflows self-test passed"; fi
  exit "$bad"
fi

root="${1:-.github}"
fail=0
# The file's commands as "<line>: <text>", comment lines dropped and a command continued on the next line joined.
commands() {
  awk 'buf == "" && /^[ \t]*#/ { next }
       { if (buf == "") n = NR
         if (sub(/\\$/, "")) { buf = buf $0; next }
         buf = buf $0
         if (buf ~ /(curl|wget)[ \t].*[|][ \t]*$/) next
         print n ": " buf; buf = "" }
       END { if (buf != "") print n ": " buf }' "$1"
}
piped='(curl|wget)\b.*[^|]\| *(sudo +(-[^ ]+ +)*)?(ba)?sh\b'
substituted='(^|[^[:alnum:]_.-])(bash|sh|source|eval)( +-[[:alpha:]]+)* +"?(<\(|\$\() *(curl|wget)\b'
shopt -s nullglob
workflows=("$root"/workflows/*.yml "$root"/workflows/*.yaml)
if [ "${#workflows[@]}" -eq 0 ]; then echo "::error::no workflow in $root/workflows"; exit 1; fi
for f in "${workflows[@]}"; do
  if ! grep -qE '^permissions:' "$f" || grep -qE "^ *permissions: *[\"']?write-all" "$f"; then
    echo "::error file=$f::no top-level permissions: block, or write-all"
    fail=1
  fi
done
for f in "${workflows[@]}" "$root"/actions/*/action.yml "$root"/actions/*/action.yaml; do
  if hits="$(grep -nE '^ *(- +)?uses:' "$f" | grep -vE 'uses: +(\./[^ ]+|[^ @]+@[0-9a-f]{40} # v[0-9]+(\.[0-9]+)*)$')"; then
    echo "::error file=$f::not pinned to a commit with its version:"; echo "$hits"
    fail=1
  fi
  if hits="$(commands "$f" | grep -E "$piped|$substituted")"; then
    echo "::error file=$f::runs a script straight from the network:"; echo "$hits"
    fail=1
  fi
done
if [ "$fail" -eq 0 ]; then echo "check_workflows: ${#workflows[@]} workflows ok"; fi
exit "$fail"
