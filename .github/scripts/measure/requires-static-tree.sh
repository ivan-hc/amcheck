#!/usr/bin/env bash
# Static check on an already-extracted tree, run inside the base container.
# Usage: requires-static-tree.sh <root>
# Prints each soname that an ELF executable in <root> needs and that no file in
# <root> or the base provides, sorted, once. Bundled libraries are on
# LD_LIBRARY_PATH, so the runner's libraries cannot satisfy it.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=lib-main.sh
. "$here/lib-main.sh"
[ "$#" -eq 1 ] || { echo "usage: requires-static-tree.sh <root>" >&2; exit 2; }
root=$1
[ -d "$root" ] || { echo "requires-static-tree: no tree $root" >&2; exit 1; }
libdirs=$(find "$root" -type f -name '*.so*' -printf '%h\n' 2>/dev/null | sort -u | paste -sd: -)
exes=$(find "$root" -type f -perm -u+x 2>/dev/null | sort)
{
  while IFS= read -r exe; do
    [ -n "$exe" ] || continue
    is_elf "$exe" || continue
    (LD_LIBRARY_PATH="$libdirs" ldd "$exe" 2>/dev/null || true) | awk '/=> not found/ {print $1}'
  done <<< "$exes"
} | sort -u
