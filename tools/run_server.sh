#!/usr/bin/env bash
# Run the dedicated server so that SIGTERM (systemd stop, docker stop, kill) or Ctrl+C saves the world first (Phase 386).
# Godot 4.7 delivers nothing to a script on SIGTERM: the process just dies, with everything since the last autosave. This
# wrapper catches the signal, writes the server's shutdown-request file (`PersistenceSlice.DEFAULT_SHUTDOWN_PATH`, polled
# every few seconds), and waits for the full save and the quit. Give the supervisor at least 60 s before it kills.
#
#   GODOT=/path/to/godot tools/run_server.sh [server args, e.g. --port 7777]
#   SERVER_BIN=/path/to/exported/server tools/run_server.sh [server args]
#   NIHON_USER_DIR: the game's user:// directory, when it is not the platform default.
set -u
cd "$(dirname "$0")/.." || exit 1
user_dir="${NIHON_USER_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/godot/app_userdata/project-nihon}"
request="$user_dir/shutdown_requested"
mkdir -p "$user_dir"
rm -f "$request"   # one left by a server that died before reading it would stop this one at once

if [ -n "${SERVER_BIN:-}" ]; then
	cmd=("$SERVER_BIN" --headless -- --server "$@")
else
	cmd=("${GODOT:-godot}" --headless --path . -- --server "$@")
fi

stop() {
	echo "[run_server] stop requested: saving before quit"
	: > "$request"
}
trap stop TERM INT

# Its own session: Ctrl+C in a terminal goes to the whole foreground group, and must not reach the server directly.
setsid --wait "${cmd[@]}" &   # --wait: setsid must not fork and exit when the caller leads its group
pid=$!
# `wait` returns early when a trapped signal arrives: wait again until the server is really gone.
while :; do
	wait "$pid"
	code=$?
	kill -0 "$pid" 2>/dev/null || break
done
exit "$code"
