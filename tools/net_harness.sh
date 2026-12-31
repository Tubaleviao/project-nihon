#!/usr/bin/env bash
# Phase 39 — the two-client network harness driver.
#
# Boots one HOST process and one CLIENT process of the real game on loopback, runs the
# scripted session (`--net-harness host` / `--net-harness client`), and fails when:
#
#   • a process exits non-zero, or is still running when the deadline passes;
#   • a side does not report the plan (its `HARNESS plan …` line, the step list it was
#     built with), or the two sides disagree about the plan;
#   • a side misses a step, or reports it twice;
#   • any step reports `fail` — a step whose subject is a refusal reports `refused`,
#     which is a pass, so this is not "did nothing go wrong" but "did the guard hold";
#   • the two sides' `detail` for a step disagree (the comparison channel is the log
#     line, so agreement IS the cross-process assertion);
#   • a side logs a script error: the engine prints it and carries on, so a handler that broke
#     halfway can still leave every step reporting ok.
#
# A side whose identity step fails (`NetHarness.IDENTITY_STEPS`) prints `HARNESS aborted fail <step>`
# and quits: every later step would fail for that reason, one timeout after another. The other side
# then gets NET_HARNESS_ABORT_GRACE seconds and is stopped, and no later step is judged.
#
# The step list is NOT duplicated here: it is read out of the plan line both processes
# print. Adding a step to `NetHarness.steps()` therefore extends what this driver
# checks, and a step one side stops reporting becomes a failure rather than a silent pass.
#
# Usage:
#   tools/net_harness.sh                # $GODOT or `godot` from PATH
#   GODOT=/tmp/godot/Godot_v4.7-stable_linux.x86_64 tools/net_harness.sh
#
# Env knobs: GODOT (binary), NET_HARNESS_TIMEOUT (seconds, default 300; multiplied by the
#            profile's time scale), NET_PROFILE (Phase 135: a link profile from
#            NetworkingSlice.NET_PROFILES — lan, wan_br, wan_bad — passed to BOTH processes as
#            `--net-profile`; unset = loopback, no emulation),
#            NET_HARNESS_LOGDIR (where the two logs land; default a fresh mktemp -d).
#            NET_HARNESS_ADDRESS (Phase 297: the loopback address the client joins, 127.0.0.1 or ::1;
#            default 127.0.0.1. `::1` on a runner with no IPv6 loopback is skipped with a logged reason),
#            NET_HARNESS_WORLD (`baked`: the short baked-world scenario instead of the main one),
#            NET_HARNESS_ABORT_GRACE (seconds the other side keeps after an abort, default 10),
#            NET_HARNESS_PORT (the game port, default 7777; the status port is this + 1).
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT="${GODOT:-godot}"
TIMEOUT_SECS="${NET_HARNESS_TIMEOUT:-300}"
NET_PROFILE="${NET_PROFILE:-}"
PROFILE_ARGS=()
# Phase 387: NET_HARNESS_WORLD=baked runs the short scenario on a world with a planet bake (net_harness_baked.gd).
WORLD_ARGS=()
case "${NET_HARNESS_WORLD:-}" in
  "") ;;
  baked) WORLD_ARGS=(--net-harness-baked) ;;
  *) echo "::error::net-harness: NET_HARNESS_WORLD must be unset or 'baked' (got '$NET_HARNESS_WORLD')" >&2; exit 2 ;;
esac
if [ -n "$NET_PROFILE" ]; then
  PROFILE_ARGS=(--net-profile "$NET_PROFILE")
  # A delayed link needs a longer deadline, in step with the per-step timeouts the two
  # processes scale by the profile's round trip (NetHarness._time_scale).
  # The scale is NetworkingSlice.profile_time_scale (tools/profile_scale.gd prints it), so a new
  # profile in NET_PROFILES needs no edit here.
  SCALE="$("$GODOT" --headless --path "$REPO_ROOT" -s tools/profile_scale.gd -- "$NET_PROFILE" 2>/dev/null | awk '/^PROFILE_SCALE/ {print $2}' | tail -n 1)"
  if [ -z "$SCALE" ]; then
    echo "::error::net-harness: could not read the time scale of profile '$NET_PROFILE'" >&2
    exit 2
  fi
  TIMEOUT_SECS="$(awk -v t="$TIMEOUT_SECS" -v s="$SCALE" 'BEGIN { v = t * s; print (v == int(v)) ? v : int(v) + 1 }')"
fi
NET_ADDRESS="${NET_HARNESS_ADDRESS:-127.0.0.1}"
NET_PORT="${NET_HARNESS_PORT:-7777}"
case "$NET_ADDRESS" in
  127.0.0.1|::1) ;;
  *) echo "::error::net-harness: NET_HARNESS_ADDRESS must be 127.0.0.1 or ::1 (got '$NET_ADDRESS')" >&2; exit 2 ;;
esac
if ! [[ "$NET_PORT" =~ ^[0-9]+$ ]] || [ "$NET_PORT" -lt 1 ] || [ "$NET_PORT" -gt 65534 ]; then
  echo "::error::net-harness: NET_HARNESS_PORT must be 1-65534 (got '$NET_PORT')" >&2
  exit 2
fi
if [ "$NET_ADDRESS" = "::1" ]; then
  CLIENT_ADDRESS="[::1]:$NET_PORT"
  # A runner with IPv6 disabled has no ::1: that is the runner, not a bug in the game, so the run is skipped
  # (exit 0) with the reason in the log rather than failed.
  if ! grep -q '::1/128' < <(ip -6 addr show dev lo 2>/dev/null); then
    echo "net-harness: skipped — this runner has no IPv6 loopback (::1), so the IPv6 run cannot happen here"
    exit 0
  fi
else
  CLIENT_ADDRESS="$NET_ADDRESS:$NET_PORT"
fi
LOGDIR="${NET_HARNESS_LOGDIR:-$(mktemp -d)}"
HOST_LOG="$LOGDIR/net-harness-host.log"
CLIENT_LOG="$LOGDIR/net-harness-client.log"
FAILURES=0

mkdir -p "$LOGDIR"

fail() { echo "::error::net-harness: $*"; FAILURES=$((FAILURES + 1)); }
note() { echo "net-harness: $*"; }

# --- preflight -------------------------------------------------------------

if ! command -v "$GODOT" >/dev/null 2>&1 && [ ! -x "$GODOT" ]; then
  echo "::error::net-harness: Godot binary not found ('$GODOT'). Set GODOT=/path/to/godot." >&2
  exit 2
fi
if [ ! -f "$REPO_ROOT/project.godot" ]; then
  echo "::error::net-harness: $REPO_ROOT does not look like the Godot project." >&2
  exit 2
fi

# A stale server on the port would be joined instead of our host, and the scenario would
# run against a process this driver does not control. Two processes, then, are what the
# port has to be free for; refuse to start otherwise.
# ENet and the status port are UDP (`-u`), so that is the table to read.
if command -v ss >/dev/null 2>&1 && grep -qE ":($NET_PORT|$((NET_PORT + 1))) " < <(ss -lun 2>/dev/null); then
  echo "::error::net-harness: UDP port $NET_PORT or $((NET_PORT + 1)) is already in use — a stale host would be joined instead." >&2
  exit 2
fi

HOST_PID=""
CLIENT_PID=""

cleanup() {
  for pid in "$HOST_PID" "$CLIENT_PID"; do
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
      kill "$pid" 2>/dev/null
      wait "$pid" 2>/dev/null
    fi
  done
}
trap cleanup EXIT

# --- boot the two peers ----------------------------------------------------

note "godot:    $GODOT"
note "logs:     $LOGDIR"
note "timeout:  ${TIMEOUT_SECS}s"
note "profile:  ${NET_PROFILE:-loopback}"
note "address:  $CLIENT_ADDRESS"

# No --quit on either side: the harness quits its own process when the scenario ends,
# which is what makes the exit-code check below mean something. --headless because
# nothing is rendered; the scenario is wire-level.
"$GODOT" --headless --path "$REPO_ROOT" -- --net-harness host --port "$NET_PORT" "${PROFILE_ARGS[@]}" "${WORLD_ARGS[@]}" >"$HOST_LOG" 2>&1 &
HOST_PID=$!

# The host has to be LISTENING before the client joins, or the client's first
# handshake races the socket.
deadline=$(( $(date +%s) + 60 ))
while ! grep -q 'listening on port' "$HOST_LOG" 2>/dev/null; do
  if ! kill -0 "$HOST_PID" 2>/dev/null; then
    fail "the host process exited before it reported a listening line"
    sed -n '1,40p' "$HOST_LOG"
    exit 1
  fi
  if [ "$(date +%s)" -gt "$deadline" ]; then
    fail "the host did not report a listening line within 60s"
    exit 1
  fi
  sleep 0.5
done
note "host listening"

"$GODOT" --headless --path "$REPO_ROOT" -- --net-harness client --client "$CLIENT_ADDRESS" "${PROFILE_ARGS[@]}" "${WORLD_ARGS[@]}" >"$CLIENT_LOG" 2>&1 &
CLIENT_PID=$!

# --- wait for both sides, inside the deadline ------------------------------

# Phase 39 CI flake (2026-12-08): the host printed its `HARNESS done ok host` line, every
# step reported ok on both sides, and then the host process never exited (480 s, twice; the
# same job passed on re-run). The verdict is already in the logs, so the process exit is
# only a second statement of it. Once the done line is in the log, the process gets
# SHUTDOWN_GRACE_SECS to exit by itself; after that it is killed, with a warning, and the
# step asserts below still decide the run. A process that never prints its done line still
# fails at the deadline.
SHUTDOWN_GRACE_SECS="${NET_HARNESS_SHUTDOWN_GRACE:-60}"

ABORT_GRACE_SECS="${NET_HARNESS_ABORT_GRACE:-10}"

wait_for() {  # pid label log other-log
  local pid="$1" label="$2" log="$3" other_log="$4"
  local end=$(( $(date +%s) + TIMEOUT_SECS ))
  local done_at="" aborted_at=""
  while kill -0 "$pid" 2>/dev/null; do
    local now
    now=$(date +%s)
    if [ -z "$done_at" ] && grep -q '^HARNESS done ' "$log" 2>/dev/null; then
      done_at="$now"
    fi
    if [ -n "$done_at" ] && [ $(( now - done_at )) -gt "$SHUTDOWN_GRACE_SECS" ]; then
      echo "::warning::net-harness: $label printed its done line but did not exit within ${SHUTDOWN_GRACE_SECS}s — killed; the step verdicts in its log still decide the run"
      kill -9 "$pid" 2>/dev/null
      wait "$pid" 2>/dev/null
      return 0
    fi
    if [ -z "$aborted_at" ] && grep -q '^HARNESS aborted ' "$other_log" 2>/dev/null; then
      aborted_at="$now"
    fi
    if [ -n "$aborted_at" ] && [ $(( now - aborted_at )) -ge "$ABORT_GRACE_SECS" ]; then
      note "the other side aborted: $label stopped after ${ABORT_GRACE_SECS}s"
      kill -9 "$pid" 2>/dev/null
      wait "$pid" 2>/dev/null
      return 0
    fi
    if [ "$now" -gt "$end" ]; then
      fail "$label did not finish within ${TIMEOUT_SECS}s"
      return 1
    fi
    sleep 0.5
  done
  wait "$pid"
  local rc=$?
  if [ "$rc" -ne 0 ]; then
    fail "$label exited $rc"
  fi
  return 0
}

wait_for "$HOST_PID" "host" "$HOST_LOG" "$CLIENT_LOG"
wait_for "$CLIENT_PID" "client" "$CLIENT_LOG" "$HOST_LOG"
HOST_PID=""
CLIENT_PID=""

# --- assert on the two log streams -----------------------------------------

plan_of() {  # logfile -> comma-joined plan, once
  awk '$1=="HARNESS" && $2=="plan" {print $4}' "$1" | head -n 1
}

steps_reported() {  # logfile step -> how many lines that side printed for it
  awk -v s="$2" '$1=="HARNESS" && $2==s' "$1" | wc -l | tr -d ' '
}

detail_of() {  # logfile step -> detail
  awk -v s="$2" '$1=="HARNESS" && $2==s {print $4}' "$1" | head -n 1
}

HOST_PLAN="$(plan_of "$HOST_LOG")"
CLIENT_PLAN="$(plan_of "$CLIENT_LOG")"

if [ -z "$HOST_PLAN" ] || [ -z "$CLIENT_PLAN" ]; then
  fail "a side never printed its plan line (host='$HOST_PLAN' client='$CLIENT_PLAN')"
  exit 1
fi
if [ "$HOST_PLAN" != "$CLIENT_PLAN" ]; then
  fail "the two sides ran different scenarios"
  note "host   plan: $HOST_PLAN"
  note "client plan: $CLIENT_PLAN"
  exit 1
fi

# Phase 135 — both sides must say which link they ran under, and it must be the one asked for.
WANT_PROFILE="${NET_PROFILE:-loopback}"
for pair in "host:$HOST_LOG" "client:$CLIENT_LOG"; do
  got="$(awk '$1=="HARNESS" && $2=="profile" {print $4}' "${pair#*:}" | head -n 1)"
  if [ "$got" != "$WANT_PROFILE" ]; then
    fail "${pair%%:*} ran under profile '${got:-none}', expected '$WANT_PROFILE'"
  else
    note "${pair%%:*} link profile: $got"
  fi
done

# #1059: a script error is a failure whatever the steps say. The first few lines name the script and the line.
for pair in "host:$HOST_LOG" "client:$CLIENT_LOG"; do
  errors="$(grep -cE 'SCRIPT ERROR|Parse Error|Compile Error' "${pair#*:}")"
  if [ "$errors" -gt 0 ]; then
    fail "${pair%%:*} logged $errors script error(s)"
    grep -nE -A3 'SCRIPT ERROR|Parse Error|Compile Error' "${pair#*:}" | head -n 20
  fi
done

aborted_at_step() {  # logfile -> the identity step that ended that side's run, "" when none did
  awk '$1=="HARNESS" && $2=="aborted" {print $4}' "$1" | head -n 1
}

# The steps an aborted run is judged on: the plan up to the first step a side aborted at.
HOST_ABORT="$(aborted_at_step "$HOST_LOG")"
CLIENT_ABORT="$(aborted_at_step "$CLIENT_LOG")"
STOP_STEP=""

PASSED=0
while IFS=',' read -r entry; do
  [ -z "$entry" ] && continue
  # A `*` suffix in the plan marks a step whose details the two sides may legitimately
  # disagree on (see NetHarness.plan_detail): both verdicts still have to pass, but the
  # details are reported rather than compared.
  compare=1
  case "$entry" in
    *'*') compare=0; step="${entry%\*}" ;;
    *)    step="$entry" ;;
  esac

  if [ -n "$STOP_STEP" ]; then
    break
  fi
  if [ "$step" = "$HOST_ABORT" ] || [ "$step" = "$CLIENT_ABORT" ]; then
    STOP_STEP="$step"
  fi

  # A step reported TWICE is not a pass with a spare line: the scenario is a sequence, so a
  # side that ran one step twice — a re-entered pump, a step table naming a step twice — has
  # not run the scenario either log describes. Checked HERE because everything below reads
  # the first matching line (`head -n 1`): without this, a second line is silently ignored
  # and the step is judged on the first one, which is how this check used to be claimed in
  # the header comment without existing in the code.
  hn="$(steps_reported "$HOST_LOG" "$step")"
  cn="$(steps_reported "$CLIENT_LOG" "$step")"
  if [ "$hn" -gt 1 ] || [ "$cn" -gt 1 ]; then
    fail "$step — reported twice (host=$hn client=$cn)"
    continue
  fi

  h="$(detail_of "$HOST_LOG" "$step")"
  c="$(detail_of "$CLIENT_LOG" "$step")"
  hv="$(awk -v s="$step" '$1=="HARNESS" && $2==s {print $3}' "$HOST_LOG" | head -n 1)"
  cv="$(awk -v s="$step" '$1=="HARNESS" && $2==s {print $3}' "$CLIENT_LOG" | head -n 1)"

  # A side that never reported the step is a failure, not a missing data point: the
  # scenario is a sequence, so a side that stopped early proves nothing about the steps
  # after it.
  if [ -z "$hv" ] || [ -z "$cv" ]; then
    # The side that was stopped may have been a few steps behind the one that aborted.
    if [ -n "$HOST_ABORT$CLIENT_ABORT" ] && [ "$step" != "$STOP_STEP" ]; then
      note "  - $step  (host=${hv:-not reached} client=${cv:-not reached}: the run was stopped)"
      continue
    fi
    fail "$step — host='${hv:-missing}($h)' client='${cv:-missing}($c)'"
    continue
  fi
  # The verdict is each side's own assertion; `ok` and `refused` are both passes
  # (`refused` is what an expected ABSENCE reports).
  case "$hv" in ok|refused) ;; *) fail "$step — host reported '$hv' ($h)"; continue ;; esac
  case "$cv" in ok|refused) ;; *) fail "$step — client reported '$cv' ($c)"; continue ;; esac
  # The only channel between the processes is the log line, so a comparing step's details
  # agreeing IS the cross-process assertion.
  if [ "$compare" = "1" ] && [ "$h" != "$c" ]; then
    fail "$step — the two sides disagree: host='$h' client='$c'"
    continue
  fi
  if [ "$compare" = "1" ]; then
    note "  ✓ $step  (host=$hv client=$cv $h)"
  else
    note "  ✓ $step  (host=$hv $h / client=$cv $c — details not compared)"
  fi
  PASSED=$((PASSED + 1))
done < <(printf '%s\n' "$HOST_PLAN" | tr ',' '\n')

PLANNED="$(printf '%s\n' "$HOST_PLAN" | tr ',' '\n' | grep -c .)"

echo
if [ -n "$HOST_ABORT$CLIENT_ABORT" ]; then
  fail "the run was aborted at the identity step '${STOP_STEP:-$HOST_ABORT$CLIENT_ABORT}'; the steps after it did not run and are not judged"
fi
if [ "$FAILURES" -ne 0 ]; then
  # The two processes' logs are the only place that says WHICH step broke and why, and the
  # step output is what a human (or an agent) reads first — the artifact upload is a second
  # round trip. Both sides' step lines plus the lifecycle lines are short and are printed
  # here so a CI failure is diagnosable without downloading anything.
  echo "net-harness: --- steps (host) ---"
  grep '^HARNESS' "$HOST_LOG" || true
  echo "net-harness: --- steps (client) ---"
  grep '^HARNESS' "$CLIENT_LOG" || true
  echo "net-harness: --- transport events (host) ---"
  grep -E 'disconnected|joined player|listening on port|failed to|connection' "$HOST_LOG" | head -n 40 || true
  echo "net-harness: --- transport events (client) ---"
  grep -E 'disconnected|joined player|listening on port|failed to|connection|no world snapshot' "$CLIENT_LOG" | head -n 40 || true
  echo "net-harness FAILED — $FAILURES problem(s); full logs in $LOGDIR"
  exit 1
fi
echo "net-harness passed — $PASSED/$PLANNED steps agreed across both peers (profile: ${NET_PROFILE:-loopback}, address: $CLIENT_ADDRESS)"
echo "  host log:   $HOST_LOG"
echo "  client log: $CLIENT_LOG"
