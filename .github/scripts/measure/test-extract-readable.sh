#!/usr/bin/env bash
# Guard for the extracted tree's mode (run 47479023842: video-cut evidence failed with
# "cd: .../squashfs-root: Permission denied"). --appimage-extract run as root in a container
# leaves squashfs-root root-owned with mode 0700, and evidence-run.sh enters that tree on the
# host. Every extraction must be followed by chmod -R a+rX on the tree. Text check of the two
# extraction points (requires-static.sh, single-run.sh), with a planted copy that must fail.
# Usage: test-extract-readable.sh [dir-with-the-scripts]
set -u
here=$(cd "$(dirname "$0")" && pwd)
dir=${1:-$here}
work=$(mktemp -d "${TMPDIR:-/tmp}/extract-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }

# number of --appimage-extract lines in a script that are followed by chmod -R a+rX on the same line
readable() {  # readable <script> -> "<extractions> <with-chmod>"
  awk '
    /--appimage-extract >/ { n++; if ($0 ~ /chmod -R a\+rX/) c++ }
    END { print n+0, c+0 }' "$1"
}
for s in requires-static.sh single-run.sh; do
  read -r n c <<< "$(readable "$dir/$s")"
  check "$s: every extraction is followed by chmod -R a+rX ($c of $n)" "$n $n" "$n $c"
done

# planted: a copy whose chmod is removed must fail the check
mkdir -p "$work/p" && cp "$dir/requires-static.sh" "$dir/single-run.sh" "$work/p/"
sed -i 's/ \&\& chmod -R a+rX squashfs-root//; s/ \&\& chmod -R a+rX \/work\/squashfs-root//' "$work/p/requires-static.sh" "$work/p/single-run.sh"
read -r pn pc <<< "$(readable "$work/p/single-run.sh")"
if [ "$pc" = "$pn" ]; then echo "FAIL planted: chmod removal not detected"; fail=1; else echo "ok   planted: chmod removal is detected ($pc of $pn)"; fi

[ "$fail" -eq 0 ] && echo "all extract-readable tests passed"
exit "$fail"
