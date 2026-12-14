#!/usr/bin/env bash
# Static check, run inside the minimal base container.
# Usage: requires-static.sh <tree> <app> <work-dir>
# Prints each missing soname once, sorted. Exit 0 on success, 1 on bad input.
#   - AppImage: extract into <work-dir> first, then check the extracted tree.
#   - otherwise: check the executables in <tree>.
# Bundled libraries are on LD_LIBRARY_PATH, so a soname that the app ships
# is not reported.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=lib-main.sh
. "$here/lib-main.sh"

if [ "$#" -ne 3 ]; then
  echo "usage: requires-static.sh <tree> <app> <work-dir>" >&2
  exit 2
fi
tree=$1 app=$2 work=$3
[ -d "$tree" ] || { echo "requires-static: no tree $tree" >&2; exit 1; }
mkdir -p "$work" || exit 1

mains=$(find_mains "$tree" "$app") || mains=""
[ -n "$mains" ] || { echo "requires-static: no main file for $app" >&2; exit 1; }
# the AppImage main (any, not the first by link order)
main=$(find_appimage "$tree" "$app") || main=""
root=$tree
mount_pid=""
if [ -n "$main" ]; then
  if [ "${REQ_APPIMAGE_MODE:-extract}" = mount ]; then
    # --appimage-mount keeps the image mounted and prints nothing useful, so the
    # mount point is read from its log. The mount is removed when this script ends.
    "$main" --appimage-mount > "$work/mount.log" 2>&1 &
    mount_pid=$!
    for _ in $(seq 1 30); do
      root=$(grep -o '/tmp/\.mount_[^ ]*' "$work/mount.log" 2>/dev/null | head -n 1)
      [ -n "$root" ] && [ -d "$root" ] && break
      sleep 1
    done
    [ -n "$root" ] && [ -d "$root" ] || { echo "requires-static: AppImage did not mount for $main" >&2; cat "$work/mount.log" >&2; exit 1; }
    trap '[ -n "$mount_pid" ] && kill "$mount_pid" 2>/dev/null; true' EXIT
  else
    # the tree is root-owned and mode 0700 after extraction; the host reads it for evidence, so open it up
    (cd "$work" && "$main" --appimage-extract >/dev/null 2>&1 && chmod -R a+rX squashfs-root) || {
      echo "requires-static: --appimage-extract failed for $main" >&2
      exit 1
    }
    root="$work/squashfs-root"
  fi
fi

libdirs=$(find "$root" -type f -name '*.so*' -printf '%h\n' 2>/dev/null | sort -u | paste -sd: -)

exes=$(find "$root" -type f -perm -u+x 2>/dev/null | sort)
check_one() {  # check_one <exe>: missing sonames of one executable
  is_elf "$1" || return 0
  (LD_LIBRARY_PATH="$libdirs" ldd "$1" 2>/dev/null || true) | awk '/=> not found/ {print $1}'
}
{
  # every main (host-resolved via REQ_MAINS_REL, else the scan), then the rest of the tree
  while IFS= read -r m; do
    [ -n "$m" ] || continue
    check_one "$m"
  done <<< "$mains"
  while IFS= read -r exe; do
    [ -n "$exe" ] || continue
    check_one "$exe"
  done <<< "$exes"
} | sort -u
