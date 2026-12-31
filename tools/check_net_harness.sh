#!/usr/bin/env bash
# Proves that tools/net_harness.sh catches what it says it does, without the engine: a stand-in for Godot prints the
# lines each side would (tests of the driver, not of the game).
#
#   tools/check_net_harness.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
FAILURES=0

# The stand-in. It prints `$CASE_DIR/<host|client>.txt`; a `sleep` line in there keeps the side running, `exit <n>` ends it.
cat >"$WORK/godot" <<'FAKE'
#!/usr/bin/env bash
role=client
case " $* " in *" --net-harness host "*) role=host ;; esac
while IFS= read -r line; do
  case "$line" in
    "sleep "*) exec sleep "${line#sleep }" ;;
    "exit "*) exit "${line#exit }" ;;
    *) printf '%s\n' "$line" ;;
  esac
done <"$CASE_DIR/$role.txt"
FAKE
chmod +x "$WORK/godot"

free_port() {  # a UDP port that is free with the one after it
  local port
  for port in $(seq 20100 2 20998); do
    if ! grep -qE ":($port|$((port + 1))) " < <(ss -lun 2>/dev/null); then
      echo "$port"
      return
    fi
  done
}
PORT="$(free_port)"

PLAN="handshake,chop,spawn_near_friend,late_a*,late_b"

begin() {  # name: a run that passes, for the case to spoil
  export CASE_DIR="$WORK/$1"   # the stand-in reads it
  mkdir -p "$CASE_DIR"
  local role
  for role in host client; do
    printf '%s\n' \
      "[Server] listening on port $PORT" \
      "HARNESS ready ok $role" \
      "HARNESS profile ok loopback" \
      "HARNESS plan ok $PLAN" \
      "HARNESS handshake ok id" \
      "HARNESS chop refused none" \
      "HARNESS spawn_near_friend ok near-friend" \
      "HARNESS late_a ok $role" \
      "HARNESS late_b ok same" \
      "HARNESS done ok $role" >"$CASE_DIR/$role.txt"
  done
}

keep_until() {  # role step: that side's lines before it reports `step`
  sed -i "/^HARNESS $2 /,\$d" "$CASE_DIR/$1.txt"
}

check() {  # wanted-exit [wanted text ...] [-- unwanted text ...]
  local name want="$1" out rc wanted=1 text started
  name="$(basename "$CASE_DIR")"
  shift
  started=$SECONDS
  out="$(GODOT="$WORK/godot" NET_PROFILE="" NET_HARNESS_WORLD="" NET_HARNESS_ADDRESS="" \
    NET_HARNESS_PORT="$PORT" NET_HARNESS_TIMEOUT=20 NET_HARNESS_ABORT_GRACE=1 NET_HARNESS_LOGDIR="$CASE_DIR/logs" \
    "$ROOT/tools/net_harness.sh" 2>&1)"
  rc=$?
  local before=$FAILURES
  if [ "$rc" -ne "$want" ]; then
    echo "::error::check_net_harness: $name exited $rc, expected $want"
    FAILURES=$((FAILURES + 1))
  fi
  if [ $((SECONDS - started)) -ge 15 ]; then
    echo "::error::check_net_harness: $name waited for the deadline"
    FAILURES=$((FAILURES + 1))
  fi
  for text in "$@"; do
    if [ "$text" = "--" ]; then
      wanted=0
    elif [ "$wanted" = 1 ] && ! grep -qF -- "$text" <<<"$out"; then
      echo "::error::check_net_harness: $name did not say '$text'"
      FAILURES=$((FAILURES + 1))
    elif [ "$wanted" = 0 ] && grep -qF -- "$text" <<<"$out"; then
      echo "::error::check_net_harness: $name said '$text'"
      FAILURES=$((FAILURES + 1))
    fi
  done
  if [ "$FAILURES" -ne "$before" ]; then
    printf '%s\n' "$out" | sed 's/^/    /'
  else
    echo "check_net_harness: ok   $name"
  fi
}

begin passing_run
check 0 "passed — 5/5 steps" -- "::error::"

begin step_fails
sed -i 's/^HARNESS chop refused none/HARNESS chop fail seen/; $a exit 1' "$CASE_DIR/host.txt"
check 1 "chop — host reported 'fail'" "host exited 1"

begin step_missing
sed -i '/^HARNESS late_b/d' "$CASE_DIR/client.txt"
check 1 "late_b — host='ok(same)' client='missing()'"

begin step_twice
sed -i 's/^HARNESS late_b ok same/&\n&/' "$CASE_DIR/client.txt"
check 1 "late_b — reported twice"

begin sides_disagree
sed -i 's/^HARNESS late_b ok same/HARNESS late_b ok other/' "$CASE_DIR/client.txt"
check 1 "late_b — the two sides disagree" -- "late_a — "

# Every step reports ok and both sides exit 0: only the log says the game broke.
for error in "SCRIPT ERROR: Invalid call. Nonexistent function 'x' in base 'Nil'." "SCRIPT ERROR: Parse Error: Unexpected token"; do
  for role in host client; do
    begin "script_error_${role}_$(cksum <<<"$error" | cut -d' ' -f1)"
    sed -i "/^HARNESS chop/a $error" "$CASE_DIR/$role.txt"
    check 1 "$role logged 1 script error(s)" "$error" -- "handshake — "
  done
done

# An error the game logs on purpose (`push_error`) is not a script error.
begin logged_error
sed -i '/^HARNESS chop/a ERROR: [Net] refused a packet over the cap' "$CASE_DIR/host.txt"
check 0 "passed — 5/5 steps"

# The client fails its identity step and quits; the host still waits in the step before it.
begin client_aborts
keep_until client spawn_near_friend
printf '%s\n' "HARNESS spawn_near_friend fail not_near" "HARNESS aborted fail spawn_near_friend" "HARNESS done ok client" "exit 1" >>"$CASE_DIR/client.txt"
keep_until host chop
echo "sleep 300" >>"$CASE_DIR/host.txt"
check 1 "aborted at the identity step 'spawn_near_friend'" "host stopped after 1s" "chop  (host=not reached" \
  "spawn_near_friend — host='missing()' client='fail(not_near)'" -- "late_a — " "late_b — " "host did not finish"

# The host fails first: the client is the one stopped.
begin host_aborts
keep_until host spawn_near_friend
printf '%s\n' "HARNESS spawn_near_friend fail no_new_identity" "HARNESS aborted fail spawn_near_friend" "HARNESS done ok host" "exit 1" >>"$CASE_DIR/host.txt"
keep_until client late_a
echo "sleep 300" >>"$CASE_DIR/client.txt"
check 1 "aborted at the identity step 'spawn_near_friend'" "client stopped after 1s" \
  "spawn_near_friend — host reported 'fail' (no_new_identity)" -- "late_a — " "late_b — " "client did not finish"

if [ "$FAILURES" -ne 0 ]; then
  echo "check_net_harness: $FAILURES problem(s)"
  exit 1
fi
echo "check_net_harness: all cases passed"
