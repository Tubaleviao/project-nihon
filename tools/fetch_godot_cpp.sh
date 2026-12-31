#!/bin/sh
# Pinned godot-cpp checkout into native/godot-cpp (gitignored). Phase 166.
# godot-cpp has no 4.7 tag; an extension built against 4.5 loads in 4.7
# (compatibility_minimum = "4.5" in native/nihon_native.gdextension).
# Pinned by commit, which names the content (a tag can be moved): this is the tag godot-4.5-stable. To move it, take the
# commit from `git ls-remote https://github.com/godotengine/godot-cpp 'refs/tags/<tag>*'`.
set -eu
COMMIT=e83fd0904c13356ed1d4c3d09f8bb9132bdc6b77
DIR="$(cd "$(dirname "$0")/.." && pwd)/native/godot-cpp"
if [ -d "$DIR/.git" ]; then
	have="$(git -C "$DIR" rev-parse HEAD 2>/dev/null || echo "an unfinished checkout")"
	if [ "$have" = "$COMMIT" ]; then
		exit 0
	fi
	# Not removed here: it may hold somebody's work.
	echo "fetch_godot_cpp: $DIR is at $have, not at the pinned $COMMIT: delete it and run this again" >&2
	exit 1
fi
git init -q "$DIR"
git -C "$DIR" fetch -q --depth 1 https://github.com/godotengine/godot-cpp "$COMMIT"
git -C "$DIR" -c advice.detachedHead=false checkout -q FETCH_HEAD
echo "fetch_godot_cpp: $DIR at $COMMIT"
