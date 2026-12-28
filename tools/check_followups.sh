#!/usr/bin/env bash
# Phase 173 — the follow-up debt cap. Counts open `autopilot-followup` issues via `gh` and exits 1
# when there are more than the cap (default 10, override with FOLLOWUP_CAP). Autopilot runs it
# before it opens a new feature phase. An issue also labelled `human-verification` (a visual check, a
# playtest) is not counted (Phase 393): no agent can close it.
#
#   tools/check_followups.sh            # repo of the current checkout
#   REPO=Tubaleviao/project-nihon tools/check_followups.sh
#   tools/check_followups.sh --self-test
set -uo pipefail

if [ "${1:-}" = --self-test ]; then
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  # A `gh` that answers the call this script makes with one line per issue: its labels.
  printf '#!/usr/bin/env bash\nprintf "%%b" "$FAKE"\n' > "$tmp/gh"
  chmod +x "$tmp/gh"
  bad=0
  expect() { # <issues> <exit status>
    PATH="$tmp:$PATH" FAKE="$1" FOLLOWUP_CAP=1 bash "$0" > /dev/null 2>&1; got=$?
    [ "$got" -eq "$2" ] || { echo "self-test: exit $got, expected $2, for: $1" >&2; bad=1; }
  }
  expect '' 0
  expect 'autopilot-followup\n' 0
  expect 'autopilot-followup\nautopilot-followup,bug\n' 1
  expect 'autopilot-followup\nautopilot-followup,human-verification\nhuman-verification,autopilot-followup\n' 0
  [ "$bad" -eq 0 ] && echo "check_followups self-test: ok"
  exit "$bad"
fi

CAP="${FOLLOWUP_CAP:-10}"
REPO_ARGS=()
if [ -n "${REPO:-}" ]; then
  REPO_ARGS=(-R "$REPO")
fi

if ! labels="$(gh issue list "${REPO_ARGS[@]}" --label autopilot-followup --state open --limit 500 --json labels --jq '.[] | [.labels[].name] | join(",")')"; then
  echo "check_followups: could not list issues (is gh authenticated?)" >&2
  exit 2
fi

count="$(grep . <<< "$labels" | grep -cvE '(^|,)human-verification(,|$)')"
echo "check_followups: $count open autopilot-followup issues (cap $CAP)"
if [ "$count" -gt "$CAP" ]; then
  echo "check_followups: over the cap — burn the backlog down before a new feature phase" >&2
  exit 1
fi
