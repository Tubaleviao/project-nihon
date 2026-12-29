#!/usr/bin/env bash
# Phase 399: download a file only if it is the one we expect.
#   tools/fetch_verified.sh <url> <sha256> <dest>
# A file already at <dest> (a restored cache) with the right checksum is kept; a wrong one is downloaded again. Exits 1,
# leaving nothing at <dest>, when the download fails or its checksum differs.
#   tools/fetch_verified.sh --self-test   prove it on local files, without the network
set -euo pipefail

matches() { # <file> <sha256>
  [ -f "$1" ] && [ "$(sha256sum "$1" | cut -d' ' -f1)" = "$2" ]
}

if [ "${1:-}" = --self-test ]; then
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  printf 'the real file' > "$tmp/src"
  printf 'something else' > "$tmp/other"
  good="$(sha256sum "$tmp/src" | cut -d' ' -f1)"
  bad=0
  expect() { # <what> <exit status> <content of dest, or none> <url> <sha256>
    local got=0 have=none
    bash "$0" "$4" "$5" "$tmp/dest" > /dev/null 2>&1 || got=$?
    if [ -f "$tmp/dest" ]; then have="$(cat "$tmp/dest")"; fi
    if [ "$got" -ne "$2" ] || [ "$have" != "$3" ] || [ -e "$tmp/dest.part" ]; then
      echo "::error::fetch_verified self-test: $1: exit $got (want $2), dest holds '$have' (want '$3')"
      bad=1
    fi
  }
  expect "a wrong checksum fails" 1 none "file://$tmp/other" "$good"
  expect "a missing file fails" 1 none "file://$tmp/absent" "$good"
  expect "the right file is kept" 0 "the real file" "file://$tmp/src" "$good"
  expect "a good cached file needs no download" 0 "the real file" "file://$tmp/absent" "$good"
  cp "$tmp/other" "$tmp/dest"
  expect "a bad cached file is replaced" 0 "the real file" "file://$tmp/src" "$good"
  cp "$tmp/other" "$tmp/dest"
  expect "a bad cached file is not used when the download is bad too" 1 none "file://$tmp/other" "$good"
  if [ "$bad" -eq 0 ]; then echo "fetch_verified self-test passed"; fi
  exit "$bad"
fi

if [ "$#" -ne 3 ] || ! [[ "$2" =~ ^[0-9a-f]{64}$ ]]; then
  echo "usage: tools/fetch_verified.sh <url> <sha256> <dest>" >&2
  exit 2
fi
url="$1"; sum="$2"; dest="$3"
if matches "$dest" "$sum"; then
  echo "$dest: already here, checksum ok"
  exit 0
fi
mkdir -p "$(dirname "$dest")"
rm -f "$dest"
if ! curl -fsSL --retry 3 -o "$dest.part" "$url"; then
  rm -f "$dest.part"
  echo "::error::could not download $url"
  exit 1
fi
if ! matches "$dest.part" "$sum"; then
  echo "::error::$url: sha256 is $(sha256sum "$dest.part" | cut -d' ' -f1), expected $sum"
  rm -f "$dest.part"
  exit 1
fi
mv "$dest.part" "$dest"
echo "$dest: downloaded, checksum ok"
