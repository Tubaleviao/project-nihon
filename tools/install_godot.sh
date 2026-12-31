#!/usr/bin/env bash
# The shell of .github/actions/godot: Godot 4.7-stable into /tmp/godot, or its export templates into place. The archives
# are checked by tools/fetch_verified.sh on every run, one restored from the cache included.
#   tools/install_godot.sh godot|templates
# A new Godot version changes the URLs and checksums here and the paths in the workflows. The action's cache keys carry
# this file's hash, so another version never restores the old archives.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
release=https://github.com/godotengine/godot/releases/download/4.7-stable
case "${1:-}" in
  godot)
    "$here/fetch_verified.sh" "$release/Godot_v4.7-stable_linux.x86_64.zip" \
      0b1a6c54c2c619c12e169fe9241edda4b81080b519451cec2984bf0d2c6cb73c /tmp/godot/godot.zip
    unzip -q -o /tmp/godot/godot.zip -d /tmp/godot
    chmod +x /tmp/godot/Godot_v4.7-stable_linux.x86_64
    ;;
  templates)
    "$here/fetch_verified.sh" "$release/Godot_v4.7-stable_export_templates.tpz" \
      9714459dc071907c0f3d5f17d608faf69e7cda21331fc5d39c4503ffa4e99eec /tmp/godot/templates.tpz
    into="$HOME/.local/share/godot/export_templates/4.7.stable"
    mkdir -p "$into"
    unzip -q -o /tmp/godot/templates.tpz -d /tmp/godot/templates
    cp -R /tmp/godot/templates/templates/. "$into/"
    ;;
  *)
    echo "usage: tools/install_godot.sh godot|templates" >&2
    exit 2
    ;;
esac
