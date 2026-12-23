#!/usr/bin/env bash
# Phase 253: the failure rate per CI job over the last 40 completed runs of `main`.
# Prints one line per job (failed / total) and exits 1 when any job fails in more than
# GATE_MAX_PCT percent (default 10) of the runs it appeared in. Needs `gh` and `jq`, and
# GH_TOKEN (or a logged-in gh) with read access to Actions.
#
# Phase 393: a cancelled or timed-out job is not green. Runs of `main` never cancel each other, so a cancelled job had
# no runner or hung, and what needed it was skipped; it counts as failed. A job none of the newest GATE_CURRENT runs
# has (default 10) was removed or renamed: it is printed, not gated.
# GATE_RUNS=40 GATE_MAX_PCT=10 GATE_REPO=owner/name tools/check_gate_health.sh
# tools/check_gate_health.sh --self-test
set -u
CURRENT="${GATE_CURRENT:-10}"

# stdin: run index (1 = the newest) <tab> job <tab> conclusion. One line per job; exits 1 when one is over the limit.
judge() {
  awk -F'\t' -v max="$1" -v current="$CURRENT" '
    NF == 3 {
      if ($1 <= current) live[$2] = 1
      if ($3 == "success") total[$2]++
      else if ($3 == "failure" || $3 == "cancelled" || $3 == "timed_out") { total[$2]++; failed[$2]++ }
      if ($3 == "cancelled") cancelled[$2]++
    }
    END {
      bad = 0
      for (j in total) {
        pct = 100 * failed[j] / total[j]
        flag = pct > max ? (live[j] ? "  <-- over " max "%" : "  (no longer run)") : ""
        note = cancelled[j] ? sprintf(", %d of them cancelled", cancelled[j]) : ""
        printf "%-50s %2d/%2d failed (%.0f%%%s)%s\n", j, failed[j], total[j], pct, note, flag
        if (pct > max && live[j]) bad = 1
      }
      exit bad
    }' | sort
  return "${PIPESTATUS[0]}"
}

if [ "${1:-}" = --self-test ]; then
  bad=0
  CURRENT=2
  want() {   # expected exit, then "run|job|conclusion" rows
    printf '%s\n' "${@:2}" | tr '|' '\t' | judge 10 > /dev/null; got=$?
    [ "$got" -eq "$1" ] || { echo "gate health self-test: exit $got, expected $1 for: ${*:2}"; bad=1; }
  }
  want 0 '1|suite|success' '2|suite|success' '3|suite|success'
  want 1 '1|suite|failure' '2|suite|success' '3|suite|success'
  want 1 '1|native|cancelled' '2|native|success' '3|native|success'
  want 1 '1|native|timed_out' '2|native|success'
  want 0 '1|export|skipped' '2|export|success' '3|export|success'
  want 0 '1|suite|success' '2|suite|success' '3|native (macos)|cancelled' '4|native (macos)|cancelled'
  [ "$bad" -eq 0 ] && echo "gate health self-test: ok"
  exit "$bad"
fi
RUNS="${GATE_RUNS:-40}"
MAX_PCT="${GATE_MAX_PCT:-10}"
REPO="${GATE_REPO:-${GITHUB_REPOSITORY:-$(gh repo view --json nameWithOwner -q .nameWithOwner)}}"
WORKFLOW="${GATE_WORKFLOW:-ci.yml}"

case "$RUNS" in ''|*[!0-9]*|0) echo "gate health: GATE_RUNS must be a positive number, got '$RUNS'"; exit 2;; esac

# The API caps per_page at 100, so larger windows are read page by page.
ids=""
page=1
while :; do
  per_page=$(( RUNS < 100 ? RUNS : 100 ))
  batch=$(gh api "repos/$REPO/actions/workflows/$WORKFLOW/runs?branch=main&event=push&status=completed&per_page=$per_page&page=$page" \
    --jq '.workflow_runs[].id') || { echo "gate health: could not list runs (page $page)"; exit 2; }
  [ -n "$batch" ] || break
  ids+="$batch"$'\n'
  [ "$(printf '%s' "$ids" | grep -c .)" -ge "$RUNS" ] && break
  page=$(( page + 1 ))
done
ids=$(printf '%s' "$ids" | grep . | head -n "$RUNS")
[ -n "$ids" ] || { echo "gate health: no completed runs found"; exit 2; }

rows=""
run=0
for id in $ids; do
  run=$(( run + 1 ))
  # A failed call (rate limit, network) would silently drop this run from the counts and could hide a
  # flaky gate, so it stops the check instead.
  jobs=$(gh api "repos/$REPO/actions/runs/$id/jobs?per_page=100" \
    --jq ".jobs[] | select(.conclusion != null) | \"$run\\t\\(.name)\\t\\(.conclusion)\"") \
    || { echo "gate health: could not list the jobs of run $id"; exit 2; }
  rows+="$jobs"$'\n'
done

printf '%s' "$rows" | judge "$MAX_PCT"
