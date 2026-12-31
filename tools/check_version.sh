#!/usr/bin/env bash
# Phase 400 — the version is written once and copied nowhere by hand without a check: `package.json` and
# `package-lock.json` must name the version of project.godot (`application/config/version`), and that version must be
# the latest `v*` release tag or a newer one (a release PR bumps it before the tag exists).
#
#   tools/check_version.sh              # this repository, tags read from origin (local tags when it has none)
#   tools/check_version.sh --files-only # only that the three files agree (a tag's or a manual release run,
#                                       # which may rebuild an older release)
#   tools/check_version.sh --self-test  # proves the check rejects each kind of mismatch
set -uo pipefail

json_version() {   # file jq-path
  node -e 'const d = JSON.parse(require("fs").readFileSync(process.argv[1])); const v = process.argv[2] ? d.packages[""].version : d.version; console.log(v || "")' "$1" "${2:-}"
}

# The newest major.minor.patch among `refs/tags/v…` lines on stdin, or "".
latest_of() {
  sed -nE 's#.*refs/tags/v([0-9]+\.[0-9]+\.[0-9]+)$#\1#p' | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1
}

# check <dir> <latest tag's version, or --files-only>
check() {
  local dir="$1" latest="$2" v got newest
  v="$(awk '/^\[/{ app = ($0 == "[application]") } app && /^config\/version=/{ sub(/^config\/version="/, ""); sub(/"$/, ""); print; exit }' "$dir/project.godot")"
  [ -n "$v" ] || { echo "check_version: $dir/project.godot has no application/config/version" >&2; return 1; }
  for got in "package.json:$(json_version "$dir/package.json")" "package-lock.json:$(json_version "$dir/package-lock.json")" \
      "package-lock.json's root package:$(json_version "$dir/package-lock.json" root)"; do
    if [ "${got##*:}" != "$v" ]; then
      echo "check_version: ${got%:*} says '${got##*:}', project.godot says '$v' (npm version $v --no-git-tag-version --allow-same-version)" >&2
      return 1
    fi
  done
  if [ "$latest" = "--files-only" ]; then echo "check_version: $v everywhere"; return 0; fi
  [ -n "$latest" ] || { echo "check_version: no v* release tag to compare with" >&2; return 1; }
  newest="$(printf 'refs/tags/v%s\nrefs/tags/v%s\n' "$v" "$latest" | latest_of)"
  if [ "$newest" != "$v" ]; then
    echo "check_version: the latest release is v$latest, but this tree says $v" >&2
    return 1
  fi
  if [ "$v" = "$latest" ]; then echo "check_version: $v everywhere, the latest release"; else echo "check_version: $v everywhere, newer than the latest release v$latest"; fi
}

if [ "${1:-}" = "--self-test" ]; then
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  write() {   # godot package lock lock-root
    printf '[application]\n\nconfig/version="%s"\n' "$1" > "$tmp/project.godot"
    printf '{"name":"x","version":"%s"}' "$2" > "$tmp/package.json"
    printf '{"name":"x","version":"%s","packages":{"":{"version":"%s"}}}' "$3" "$4" > "$tmp/package-lock.json"
  }
  expect() {   # want(0/1) latest what
    check "$tmp" "$2" > /dev/null 2>&1; local rc=$?
    [ "$rc" = "$1" ] || { echo "check_version self-test: $3" >&2; exit 1; }
  }
  write 1.10.0 1.10.0 1.10.0 1.10.0; expect 0 1.10.0 "the released version was rejected"
  expect 0 1.9.0 "a release PR's newer version was rejected"
  expect 1 1.11.0 "a version older than the latest release was accepted"
  expect 1 "" "a missing tag was accepted"
  expect 0 --files-only "agreeing files were rejected by --files-only"
  write 1.10.0 0.0.1 1.10.0 1.10.0; expect 1 1.10.0 "a stale package.json was accepted"
  expect 1 --files-only "--files-only accepted a stale package.json"
  # The fix it names works for a stale lock too: npm alone stops when package.json already has the version.
  write 1.10.0 1.10.0 0.0.1 0.0.1
  fix="$(check "$tmp" --files-only 2>&1 | sed -nE 's/.*\((npm version .*)\)$/\1/p')"
  (cd "$tmp" && $fix) > /dev/null 2>&1
  expect 0 --files-only "the suggested '$fix' did not fix a stale lock"
  write 1.10.0 1.10.0 0.0.1 1.10.0; expect 1 1.10.0 "a stale package-lock.json was accepted"
  write 1.10.0 1.10.0 1.10.0 0.0.1; expect 1 1.10.0 "a stale lock root was accepted"
  got="$(printf 'a\trefs/tags/v0.9.0\nb\trefs/tags/v0.10.0\nc\trefs/tags/v0.10.0^{}\nd\trefs/tags/v1.0.0-rc1\n' | latest_of)"
  [ "$got" = "0.10.0" ] || { echo "check_version self-test: the latest tag read as '$got'" >&2; exit 1; }
  echo "check_version self-test: ok"
  exit 0
fi

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [ "${1:-}" = "--files-only" ]; then check "$root" --files-only; exit; fi
tags="$(git -C "$root" ls-remote --tags origin 'v*')" || echo "check_version: cannot read origin's tags, using local ones" >&2
[ -n "$(latest_of <<< "$tags")" ] || tags="$(git -C "$root" show-ref --tags)"
check "$root" "$(latest_of <<< "$tags")"
