#!/usr/bin/env bash
# Runtime check, run inside the base container with DISPLAY set to Xvfb.
# Usage: requires-runtime.sh <tree> <app> <seconds>
# Runs the app's main file for <seconds>, keeps its stderr, and prints each
# soname the dynamic loader reports as missing. The full stderr goes to
# stderr so the run log holds the evidence.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=lib-main.sh
. "$here/lib-main.sh"

if [ "$#" -ne 3 ]; then
  echo "usage: requires-runtime.sh <tree> <app> <seconds>" >&2
  exit 2
fi
tree=$1 app=$2 secs=$3
main=$(find_main "$tree" "$app") || { echo "requires-runtime: no main file for $app" >&2; exit 1; }
err=$(mktemp)
timeout -k 5 "$secs" "$main" >/dev/null 2>"$err" </dev/null
rc=$?
cat "$err" >&2
{
  # ld.so while starting the program: "error while loading shared libraries: X: ..."
  sed -n 's/.*error while loading shared libraries: \([^:]*\):.*/\1/p' "$err"
  # dlopen() failures in the program: "X: cannot open shared object file"
  sed -n 's/^\(lib[^:[:space:]]*\): cannot open shared object file.*/\1/p' "$err"
} | sort -u
echo "requires-runtime: exit $rc" >&2
rm -f "$err"
