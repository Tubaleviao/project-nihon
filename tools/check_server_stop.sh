#!/usr/bin/env bash
# Phase 386 — SIGTERM to `tools/run_server.sh` saves the world before the server quits. Boots a server on a fresh user
# directory, sends the signal, and requires the full save, exit code 0 and no journal left behind.
#   GODOT=/path/to/godot tools/check_server_stop.sh
set -u
cd "$(dirname "$0")/.." || exit 1
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export XDG_DATA_HOME="$work/xdg"
port="${CHECK_PORT:-19733}"
tools/run_server.sh --port "$port" --status-port "$((port + 1))" > "$work/log" 2>&1 &
pid=$!
fail() { echo "::error::$1"; kill -TERM "$pid" 2>/dev/null; for _ in $(seq 15); do kill -0 "$pid" 2>/dev/null || break; sleep 1; done; tail -n 40 "$work/log"; exit 1; }
for _ in $(seq 120); do
	grep -q "\[Server\] listening on port" "$work/log" && break
	kill -0 "$pid" 2>/dev/null || fail "the server died while booting"
	sleep 1
done
grep -q "\[Server\] listening on port" "$work/log" || fail "the server never listened"
kill -TERM "$pid"
code=1
for _ in $(seq 60); do
	if ! kill -0 "$pid" 2>/dev/null; then wait "$pid"; code=$?; break; fi
	sleep 1
done
[ "$code" -eq 0 ] || fail "the server did not stop cleanly within 60 s of SIGTERM"
sed -n '/stop requested/,$p' "$work/log" | grep -q "\[Server\] world saved" || fail "no save after SIGTERM"
[ -z "$(find "$XDG_DATA_HOME" -name '*.journal')" ] || fail "a save journal was left behind"
echo "SIGTERM: the world was saved and the server quit"
