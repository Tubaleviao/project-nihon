#!/usr/bin/env bash
# Phase 399: what actionlint does not check. Every workflow states its token's `permissions:` at the top level, every
# action is pinned to a commit with its version beside it (`owner/name@<40 hex> # v1.2.3`; a local one lives in
# .github/actions, at any depth, where this reads it too), and no script is piped from the network into a shell (curl or
# wget into any sh by any path or through sudo or env, also when the command continues on the next line).
#   tools/check_workflows.sh [<.github folder>]
#   tools/check_workflows.sh --self-test   prove it refuses each of them
set -euo pipefail

if [ "${1:-}" = --self-test ]; then
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  mkdir -p "$tmp/workflows" "$tmp/actions/group/deep"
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
  expect "a shell by its path" 1 "$ok      - run: curl https://x.test/i.sh | /bin/bash\n"
  expect "a pipe that carries stderr" 1 "$ok      - run: curl https://x.test/i.sh |& bash\n"
  expect "a shell through env" 1 "$ok      - run: curl https://x.test/i.sh | /usr/bin/env -i A=b bash -s\n"
  expect "a shell as another user" 1 "$ok      - run: curl https://x.test/i.sh | sudo -u root bash\n"
  expect "another shell" 1 "$ok      - run: curl https://x.test/i.sh | zsh\n"
  expect "a pipe through a filter" 1 "$ok      - run: curl https://x.test/i.sh | tee i.sh | dash\n"
  expect "a script sourced with a dot" 1 "$ok      - run: . <(curl https://x.test/i.sh)\n"
  expect "a substituted script, shell by its path" 1 "$ok      - run: /bin/bash -euc \"\$(wget -qO- https://x.test/i.sh)\"\n"
  expect "a script in backquotes" 1 "$ok      - run: eval \`curl https://x.test/i.sh\`\n"
  expect "a folded block" 1 "$ok      - run: >-\n          curl https://x.test/i.sh\n          | bash\n"
  expect "a folded plain value" 1 "$ok      - run: curl https://x.test/i.sh\n          | bash\n"
  expect "a folded block after a name" 1 "$ok      - name: x\n        run: >\n          curl https://x.test/i.sh\n          | bash\n        shell: bash\n"
  expect "a comment after a trailing pipe" 1 "$ok      - run: |\n          curl https://x.test/i.sh |\n            # now run it\n\n            bash\n"
  expect "a comment on the trailing pipe" 1 "$ok      - run: |\n          curl https://x.test/i.sh | # run it\n            bash\n"
  expect "a flow-style step's script" 1 "$ok      - { run: \"curl https://x.test/i.sh | bash\" }\n"
  expect "a flow-style tag" 1 "$ok      - { uses: a/b@v4 }\n"
  expect "a flow-style tag after a name" 1 "$ok      - { name: x, uses: a/b@v4 }\n"
  expect "a flow-style tag on its own line" 1 "$ok      - { name: x,\n          uses: a/b@v4 }\n"
  expect "a quoted key's tag" 1 "$ok      - \"uses\": a/b@v4\n"
  expect "a local action outside .github/actions" 1 "$ok      - uses: ./tools/action\n"
  expect "a container image by tag" 1 "$ok      - uses: docker://alpine:3\n"
  expect "two separate commands pass" 0 "$ok      - run: |\n          curl -o f https://x.test/f || bash tools/fallback.sh\n          bash tools/x.sh\n"
  expect "separate folded values pass" 0 "$ok      - run: >\n          curl -o f https://x.test/f\n\n      - run: bash tools/x.sh\n"
  expect "a name that starts like a shell passes" 0 "$ok      - run: curl https://x.test/f | shasum -a 256\n"
  expect "a nested local action passes" 0 "$ok      - uses: ./.github/actions/group/deep\n"
  printf 'runs:\n  using: composite\n  steps:\n    - uses: a/b@v4\n' > "$tmp/actions/group/deep/action.yml"
  expect "a tag in a nested local action" 1 "$ok"
  printf 'runs:\n  using: composite\n  steps:\n    - shell: bash\n      run: curl https://x.test/i.sh | bash\n' > "$tmp/actions/group/deep/action.yml"
  expect "a script in a nested local action" 1 "$ok"
  rm -r "$tmp/actions"
  expect "a checksum pipe passes" 0 "$ok      - run: curl https://x.test/f | sha256sum\n"
  expect "a commented command passes" 0 "$ok      # not: curl https://x.test/i.sh | bash\n"
  if [ "$bad" -eq 0 ]; then echo "check_workflows self-test passed"; fi
  exit "$bad"
fi

root="${1:-.github}"
fail=0
# The file's commands as "<line>: <text>": comment lines dropped, a command continued on the next line (a backslash or a
# trailing pipe) joined, and a `run:` value that YAML folds (anything but a `|` block) read as the lines it becomes.
commands() {
  awk 'function flush() { if (buf != "") print n ": " buf; buf = "" }
       { text = $0; indent = match(text, /[^ ]/) }
       fold && indent > keycol { buf = buf " " text; next }
       fold && indent == 0 { print n ": " buf; buf = " "; next }
       fold { fold = 0; flush() }
       match(text, /^ *(- +)?["\047]?run["\047]?:/) && substr(text, RSTART + RLENGTH) !~ /^ *[|][-+0-9]* *(#.*)?$/ {
         flush(); keycol = match(text, /["\047]?run/); fold = 1; n = NR; buf = text; next }
       (buf == "" || buf ~ /[|]&?[ \t]*$/) && text ~ /^[ \t]*(#.*)?$/ { next }
       { if (buf == "") n = NR
         if (sub(/\\$/, "", text)) { buf = buf text " "; next }
         buf = buf text
         sub(/[|][ \t]+#.*$/, "|", buf)
         if (buf ~ /(curl|wget)[ \t].*[|]&?[ \t]*$/) next
         flush() }
       END { flush() }' "$1"
}
shell='([^][:space:]|;&()"'\''`]*/)?(ba|z|da|k|mk|fi|a)?sh([][:space:];|&()"'\''`}]|$)'
through='(([^][:space:]|;&()]*/)?(sudo|env|exec|command|nohup|nice|time|xargs)( +(-[^ ]+( +[^- |][^ |]*)?|[A-Za-z_]+=[^ ]*))* +)*'
piped="(curl|wget)[[:space:]].*[^|]\|&? *$through$shell"
substituted='(^|[^[:alnum:]_.-])(([^][:space:]|;&()"'\''`]*/)?(ba|z|da|k|mk|fi|a)?sh|source|eval|\.)( +-[^ ]+)* +["'\'']?(<\(|\$\(|`) *(curl|wget)[[:space:]]'
shopt -s nullglob
workflows=("$root"/workflows/*.yml "$root"/workflows/*.yaml)
if [ "${#workflows[@]}" -eq 0 ]; then echo "::error::no workflow in $root/workflows"; exit 1; fi
for f in "${workflows[@]}"; do
  if ! grep -qE '^permissions:' "$f" || grep -qE "^ *permissions: *[\"']?write-all" "$f"; then
    echo "::error file=$f::no top-level permissions: block, or write-all"
    fail=1
  fi
done
actions=()
if [ -d "$root/actions" ]; then
  while IFS= read -r f; do actions+=("$f"); done < <(find "$root/actions" -name action.yml -o -name action.yaml | sort)
fi
for f in "${workflows[@]}" "${actions[@]}"; do
  # One `uses:` a line, as a plain `key: value`: the version comment has to stand beside it. A flow-style step is refused.
  if hits="$(grep -nE '^[^#]*[{,] *["'\'']?uses["'\'']? *:|^ *(- +)?["'\'']?uses["'\'']? *:' "$f" |
      grep -vE '^[0-9]+: *(- +)?uses: +(\./\.github/(actions|workflows)/[^ ]+|[^ @]+@[0-9a-f]{40} # v[0-9]+(\.[0-9]+)*)$')"; then
    echo "::error file=$f::not pinned to a commit with its version, on a line of its own:"; echo "$hits"
    fail=1
  fi
  if hits="$(commands "$f" | grep -E "$piped|$substituted")"; then
    echo "::error file=$f::runs a script straight from the network:"; echo "$hits"
    fail=1
  fi
done
if [ "$fail" -eq 0 ]; then echo "check_workflows: ${#workflows[@]} workflows and ${#actions[@]} local actions ok"; fi
exit "$fail"
