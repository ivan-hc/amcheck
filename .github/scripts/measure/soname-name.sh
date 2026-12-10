#!/usr/bin/env bash
# Print the REQUIRES entry for each soname given as an argument.
# Rule (Decision 3, as amended):
#   1. strip the leading "lib";
#   2. cut everything from ".so" onward;
#   3. if a version follows ".so.", split it on "." , drop every component
#      that is exactly "0", and join the rest with nothing.
# Examples: libjpeg.so.6 -> jpeg6, libasound.so.2.0.0 -> asound2,
#           libfoo.so.10 -> foo10, libgtk-3.so.0 -> gtk-3, libfoo.so -> foo.
# Digits in the name stay literal. The rule is lossy: keep the real soname
# next to the entry (the sweep writes both).
set -euo pipefail

soname_to_entry() {
  local s=${1#lib}
  local base=${s%%.so*}
  local rest=${s#"$base"}
  local ver=""
  case "$rest" in
    .so.*) ver=${rest#.so.} ;;
  esac
  if [ -z "$ver" ]; then
    printf '%s\n' "$base"
    return 0
  fi
  local kept="" part
  local IFS=.
  for part in $ver; do
    [ "$part" = 0 ] || kept="$kept$part"
  done
  printf '%s%s\n' "$base" "$kept"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  if [ "$#" -eq 0 ]; then
    echo "usage: soname-name.sh <soname>..." >&2
    exit 2
  fi
  for s in "$@"; do soname_to_entry "$s"; done
fi
