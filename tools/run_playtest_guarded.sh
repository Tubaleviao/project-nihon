#!/usr/bin/env bash
# Run a playtest command and let its verdict stand if the process hangs at exit.
#
# Phase 320: a `--playtest-bot` run sometimes prints its verdict line (`[Playtest] PASS` or
# `[Playtest] FAIL`), has already written playtest/report.json, and then hangs at shutdown until
# `timeout` kills it, which failed the job although the run was valid. This wrapper:
#   - runs the command with stdout+stderr going to <log> (optionally also streamed to stdout);
#   - watches the log for the verdict line; if the process is still alive <grace_s> seconds
#     after the verdict, it records the thread stacks of every Godot descendant to <log>.stacks
#     (gdb, else per-thread comm/wchan), kills the process tree and exits with the verdict
#     (0 for PASS, 1 for FAIL);
#   - otherwise it exits with the command's own exit status.
#
# Usage:
#   tools/run_playtest_guarded.sh [--stream] <log> <grace_s> -- <command...>
#   tools/run_playtest_guarded.sh --self-test

VERDICT_RE='^\[Playtest\] (PASS|FAIL)$'

# alive PID: true while the process exists and is not a zombie (a zombie still answers kill -0).
alive() {
  local st
  st=$(sed -n 's/.*) \(.\).*/\1/p' "/proc/$1/stat" 2>/dev/null)
  [ -n "$st" ] && [ "$st" != Z ]
}

# descendants PID: every descendant pid, children before their own children.
descendants() {
  local c
  for c in $(pgrep -P "$1" 2>/dev/null); do
    echo "$c"
    descendants "$c"
  done
}

# collect_stacks LOG DESCENDANT_PIDS: gdb backtraces and thread states of each Godot process.
collect_stacks() {
  local stacks=$1 pids=$2 d comm t gdb_cmd
  : > "$stacks"
  for d in $pids; do
    comm=$(cat "/proc/$d/comm" 2>/dev/null)
    case "$comm" in Godot*) ;; *) continue ;; esac
    {
      echo "== pid $d"
      if command -v gdb >/dev/null 2>&1; then
        if sudo -n true >/dev/null 2>&1; then gdb_cmd="sudo -n gdb"; else gdb_cmd=gdb; fi
        timeout 120 $gdb_cmd -p "$d" -batch -ex 'thread apply all bt' 2>&1
      else
        echo "gdb not installed"
      fi
      for t in /proc/"$d"/task/*; do
        [ -d "$t" ] || continue
        echo "tid $(basename "$t") comm=$(cat "$t/comm" 2>/dev/null) wchan=$(cat "$t/wchan" 2>/dev/null)"
      done
    } >> "$stacks"
  done
  if [ ! -s "$stacks" ]; then
    echo "no Godot process among the descendants" > "$stacks"
  fi
}

self_test() {
  local self d fail=0 start end rc
  self=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")
  d=$(mktemp -d) || return 1

  # a) verdict PASS, then the process hangs: must exit 0 within the window, with a warning.
  start=$(date +%s)
  "$self" "$d/a.log" 2 -- bash -c 'echo "[Playtest] PASS"; sleep 600' > "$d/a.out" 2>&1
  rc=$?
  end=$(date +%s)
  [ "$rc" -eq 0 ] || { echo "self-test a: exit $rc, expected 0"; fail=1; }
  grep -q '::warning::' "$d/a.out" || { echo "self-test a: no ::warning:: line"; fail=1; }
  [ $((end - start)) -lt 20 ] || { echo "self-test a: took $((end - start)) s, the hung sleep was not killed"; fail=1; }

  # b) verdict FAIL, then the process hangs: must exit 1.
  "$self" "$d/b.log" 2 -- bash -c 'echo "[Playtest] FAIL"; sleep 600' > "$d/b.out" 2>&1
  rc=$?
  [ "$rc" -eq 1 ] || { echo "self-test b: exit $rc, expected 1"; fail=1; }

  # c) no verdict, the process exits 3 by itself: must exit 3 with its output in the log.
  "$self" "$d/c.log" 2 -- bash -c 'echo hello; exit 3' > "$d/c.out" 2>&1
  rc=$?
  [ "$rc" -eq 3 ] || { echo "self-test c: exit $rc, expected 3"; fail=1; }
  grep -q '^hello$' "$d/c.log" || { echo "self-test c: output missing from the log"; fail=1; }

  rm -rf "$d"
  if [ "$fail" -ne 0 ]; then
    echo "run_playtest_guarded self-test FAILED"
    return 1
  fi
  echo "run_playtest_guarded self-test ok"
  return 0
}

usage() {
  echo "usage: $0 [--stream] <log> <grace_s> -- <command...>" >&2
  echo "       $0 --self-test" >&2
  exit 2
}

if [ "${1:-}" = "--self-test" ]; then
  self_test
  exit $?
fi

stream=0
if [ "${1:-}" = "--stream" ]; then
  stream=1
  shift
fi
[ $# -ge 2 ] || usage
log=$1
grace=$2
shift 2
[ "${1:-}" = "--" ] || usage
shift
[ $# -ge 1 ] || usage

: > "$log"
"$@" > "$log" 2>&1 &
pid=$!

tailpid=""
if [ "$stream" -eq 1 ]; then
  tail -n +1 -f --pid="$pid" "$log" &
  tailpid=$!
fi

verdict=""
verdict_t=0
hung=0
while alive "$pid"; do
  if [ -z "$verdict" ] && grep -qE "$VERDICT_RE" "$log"; then
    verdict=$(grep -oE "$VERDICT_RE" "$log" | tail -n 1 | sed -E 's/.*(PASS|FAIL)$/\1/')
    verdict_t=$(date +%s)
  fi
  if [ -n "$verdict" ] && [ $(( $(date +%s) - verdict_t )) -ge "$grace" ]; then
    hung=1
    break
  fi
  sleep 1
done

if [ "$hung" -eq 1 ]; then
  stacks="$log.stacks"
  desc=$(descendants "$pid")
  collect_stacks "$stacks" "$pid $desc"   # the root too: a shell may exec the Godot binary itself
  kill -9 $desc "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
  echo "::warning::the playtest process was still running $grace s after its verdict ($verdict): killed; thread stacks in $stacks"
  cat "$stacks" >> "$log"
  [ -n "$tailpid" ] && wait "$tailpid"
  [ "$verdict" = PASS ] && exit 0
  exit 1
fi

wait "$pid"
rc=$?
[ -n "$tailpid" ] && wait "$tailpid"
exit "$rc"
