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
app_args_load
mains=$(find_mains "$tree" "$app") || mains=""
[ -n "$mains" ] || { echo "requires-runtime: no main file for $app" >&2; exit 1; }
outall=$(mktemp)
while IFS= read -r main; do
  [ -n "$main" ] || continue
  case "$main" in /*) ;; *) main="$tree/$main" ;; esac
  err=$(mktemp)
  timeout -k 5 "$secs" "$main" ${APP_ARGS[@]+"${APP_ARGS[@]}"} >/dev/null 2>"$err" </dev/null
  rc=$?
  cat "$err" >&2
  {
    sed -n 's/.*error while loading shared libraries: \([^:]*\):.*/\1/p' "$err"
    sed -n 's/^\(lib[^:[:space:]]*\): cannot open shared object file.*/\1/p' "$err"
  } >> "$outall"
  echo "requires-runtime: $main exit $rc" >&2
  rm -f "$err"
done <<< "$mains"
sort -u "$outall"
rm -f "$outall"
