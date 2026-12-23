#!/usr/bin/env bash
# Phase 173 — the follow-up debt cap. Counts open `autopilot-followup` issues via `gh` and exits 1
# when there are more than the cap (default 10, override with FOLLOWUP_CAP). Autopilot runs it
# before it opens a new feature phase.
#
# Phase 393 — a check that needs a person at the keyboard (how something looks, a playtest question) is labelled
# `human-verification` instead: autopilot cannot close it, so it is never counted, and one that carries the wrong
# label is named here with the command that moves it.
#
#   tools/check_followups.sh            # repo of the current checkout
#   REPO=Tubaleviao/project-nihon tools/check_followups.sh
#   tools/check_followups.sh --self-test
set -uo pipefail

CAP="${FOLLOWUP_CAP:-10}"

# stdin: number <tab> comma-separated labels <tab> title. Prints the misfiled visual checks and the count; exits 1 over the cap.
judge() {
  awk -F'\t' -v cap="$CAP" '
    NF < 3 { next }
    ("," $2 ",") ~ /,human-verification,/ { human++; next }
    tolower($3) ~ /visual check|^playtest:/ {
      human++
      printf "check_followups: #%s is a visual check: gh issue edit %s --add-label human-verification --remove-label autopilot-followup\n", $1, $1
      next
    }
    { count++ }
    END {
      printf "check_followups: %d open autopilot-followup issues (cap %d), %d for a person not counted\n", count, cap, human
      if (count > cap) { print "check_followups: over the cap — burn the backlog down before a new feature phase"; exit 1 }
    }'
}

if [ "${1:-}" = --self-test ]; then
  bad=0
  CAP=2
  want() {   # expected exit, then issue lines
    printf '%b\n' "${@:2}" | judge > /dev/null; got=$?
    [ "$got" -eq "$1" ] || { echo "check_followups self-test: exit $got, expected $1 for: ${*:2}"; bad=1; }
  }
  want 0 '1\tautopilot-followup\tFollow-ups from PR #1' '2\tautopilot-followup\tFollow-ups from PR #2'
  want 1 '1\tautopilot-followup\ta' '2\tautopilot-followup\tb' '3\tautopilot-followup\tc'
  want 0 '1\tautopilot-followup\ta' '2\tautopilot-followup\tb' '3\tautopilot-followup\tVisual check: the axe' '4\tautopilot-followup,human-verification\tc'
  [ "$bad" -eq 0 ] && echo "check_followups self-test: ok"
  exit "$bad"
fi

REPO_ARGS=()
if [ -n "${REPO:-}" ]; then
  REPO_ARGS=(-R "$REPO")
fi

if ! issues="$(gh issue list "${REPO_ARGS[@]}" --label autopilot-followup --state open --limit 500 --json number,labels,title \
    --jq '.[] | "\(.number)\t\([.labels[].name] | join(","))\t\(.title)"')"; then
  echo "check_followups: could not list issues (is gh authenticated?)" >&2
  exit 2
fi
printf '%s\n' "$issues" | judge
