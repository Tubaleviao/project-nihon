#!/usr/bin/env bash
# Phase 253: the failure rate per CI job over the last 40 completed runs of `main`.
# Prints one line per job (red / total) and exits 1 when any job is red in more than
# GATE_MAX_PCT percent (default 10) of the runs it appeared in. Needs `gh`, and
# GH_TOKEN (or a logged-in gh) with read access to Actions.
# GATE_RUNS=40 GATE_MAX_PCT=10 GATE_REPO=owner/name tools/check_gate_health.sh
#
# Phase 393: only `success` is green. A cancelled or timed-out job gave no verdict, and the jobs that need it were
# skipped, so it counts as red like a failure. Skipped and neutral jobs are not counted: they were not asked.
#   tools/check_gate_health.sh --self-test   prove it on canned runs, without the network
set -u

if [ "${1:-}" = --self-test ]; then
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  # A `gh` that answers with 10 runs; the last one's `native` job ends as $FAKE.
  cat > "$tmp/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in
  *"/jobs?"*) [ "$FAKE" = apierror ] && exit 1
    case "$*" in *runs/10/*) c="$FAKE" ;; *) c=success ;; esac
    printf 'native\t%s\nfabric\tsuccess\ndocs\tskipped\n' "$c" ;;
  *) seq 1 10 ;;
esac
GH
  chmod +x "$tmp/gh"
  bad=0
  expect() { # <conclusion> <max pct> <exit status> <line the output must hold>
    out="$(PATH="$tmp:$PATH" FAKE="$1" GATE_RUNS=10 GATE_MAX_PCT="$2" GATE_REPO=a/b bash "$0" 2>&1)"; got=$?
    if [ "$got" -ne "$3" ] || ! grep -q "$4" <<< "$out"; then
      echo "self-test: $1 at $2%: exit $got, expected $3 and \"$4\"; got: $out" >&2; bad=1
    fi
  }
  expect success 5 0 '^native .* 0/10 red'
  expect failure 5 1 '^native .* 1/10 red.*over 5%'
  expect cancelled 5 1 '^native .* 1/10 red.*1 cancelled.*over 5%'
  expect timed_out 5 1 '^native .* 1/10 red.*over 5%'
  expect skipped 5 0 '^native .* 0/ 9 red'
  expect cancelled 10 0 '^native .* 1/10 red'
  expect apierror 5 2 'could not list the jobs'
  if PATH="$tmp:$PATH" FAKE=success GATE_RUNS=10 GATE_REPO=a/b bash "$0" | grep -q '^docs'; then
    echo "self-test: a job that was always skipped is counted" >&2; bad=1
  fi
  [ "$bad" -eq 0 ] && echo "check_gate_health self-test: ok"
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
for id in $ids; do
  # A failed call (rate limit, network) would silently drop this run from the counts and could hide a
  # flaky gate, so it stops the check instead.
  jobs=$(gh api "repos/$REPO/actions/runs/$id/jobs?per_page=100" \
    --jq '.jobs[] | "\(.name)\t\(.conclusion)"') \
    || { echo "gate health: could not list the jobs of run $id"; exit 2; }
  rows+="$jobs"$'\n'
done

printf '%s' "$rows" | awk -F'\t' -v max="$MAX_PCT" '
  NF == 2 && $2 != "skipped" && $2 != "neutral" && $2 != "null" {
    total[$1]++
    if ($2 != "success") failed[$1]++
    if ($2 == "cancelled") cancelled[$1]++
  }
  END {
    bad = 0
    for (j in total) {
      pct = 100 * failed[j] / total[j]
      flag = pct > max ? "  <-- over " max "%" : ""
      note = cancelled[j] ? ", " cancelled[j] " cancelled" : ""
      printf "%-50s %2d/%2d red (%.0f%%%s)%s\n", j, failed[j], total[j], pct, note, flag
      if (pct > max) bad = 1
    }
    exit bad
  }' | sort
exit "${PIPESTATUS[1]}"
