#!/usr/bin/env bash
# Guard for the shared-X-server bug (debug run 47363008652): every app launch in probe-run.sh
# and requires-run.sh must be preceded by start_xvfb, inside the launch loop. This is a text
# check of the scripts, not a behaviour test: fixtures do not reproduce the sharing.
# Usage: test-xvfb-per-launch.sh [dir-with-the-scripts]
set -u
here=$(cd "$(dirname "$0")" && pwd)
dir=${1:-$here}
work=$(mktemp -d "${TMPDIR:-/tmp}/xvfb-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }

# For one script: app launches under X (the container that runs probe-inside.sh or
# requires-runtime.sh), and how many of them come right after a start_xvfb call in the same loop.
count() {  # count <script> -> "<launches> <with-start>"
  awk '
    /start_xvfb \|\|/ { lastStart = NR }
    /docker run --rm --network none/ { flag = (NR - lastStart <= 8) ? 1 : 0; next }
    /probe-inside\.sh|requires-runtime\.sh/ { launches++; if (flag) withstart++; flag = 0 }
    END { print launches+0, withstart+0 }' "$1"
}
for s in probe-run.sh requires-run.sh; do
  read -r l w <<< "$(count "$dir/$s")"
  check "$s: every app launch has its own X server ($w of $l)" "$l $l" "$l $w"
done

# planted: drop the start_xvfb call from probe-run.sh and the check must fail
mkdir -p "$work/p" && cp "$dir"/probe-run.sh "$dir"/requires-run.sh "$work/p/"
sed -i 's/^    start_xvfb || {.*/    true/' "$work/p/probe-run.sh"
read -r l w <<< "$(count "$work/p/probe-run.sh")"
if [ "$l" -gt 0 ] && [ "$w" -lt "$l" ]; then echo "ok   planted: probe without start_xvfb is caught"; else echo "FAIL planted probe was not caught ($w of $l)"; fail=1; fi

[ "$fail" -eq 0 ] && echo "all xvfb-per-launch tests passed"
exit "$fail"
