#!/usr/bin/env bash
# Guard: every container that launches an app runs it as an ordinary user (run_user_flags), so
# an app that refuses root is measured, not recorded as "needs nothing". Text check of the
# scripts plus the flag rules; the user itself is seen in the Actions run, not here.
# Usage: test-run-user.sh [dir-with-the-scripts]
set -u
here=$(cd "$(dirname "$0")" && pwd)
dir=${1:-$here}
work=$(mktemp -d "${TMPDIR:-/tmp}/run-user-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }

# count <script> -> "<launch commands> <with user_flags>": a docker run command (continuation
# lines joined) that names a launcher script
count() {
  awk '
    { line = line $0 }
    /\\$/ { sub(/\\$/, "", line); next }
    { if (line ~ /docker run/ && line ~ /(launch-once|requires-runtime|probe-inside)\.sh/) { n++; if (line ~ /\$user_flags/) w++ } line = "" }
    END { print n+0, w+0 }' "$1"
}
for s in single-run.sh requires-run.sh probe-run.sh; do
  read -r l w <<< "$(count "$dir/$s")"
  check "$s: the app launch runs as a user ($w of $l)" "$l $l" "$l $w"
  [ "$l" -gt 0 ] || { echo "FAIL $s: no launch command found, the check cannot see it"; fail=1; }
done

# the flag rules
. "$dir/lib-main.sh"
check "run_user_flags: uid 1000 and a writable HOME by default" "--user 1000:1000 -e HOME=/tmp" "$(REQ_APPIMAGE_MODE=single run_user_flags)"
check "run_user_flags: extract mode too" "--user 1000:1000 -e HOME=/tmp" "$(REQ_APPIMAGE_MODE=extract run_user_flags)"
check "run_user_flags: mount mode stays root (FUSE needs SYS_ADMIN)" "" "$(REQ_APPIMAGE_MODE=mount run_user_flags)"

# planted: drop $user_flags from probe-run.sh and the check must fail
mkdir -p "$work/p"; sed 's/ \$user_flags//' "$dir/probe-run.sh" > "$work/p/probe-run.sh"
read -r l w <<< "$(count "$work/p/probe-run.sh")"
if [ "$l" -gt 0 ] && [ "$w" -lt "$l" ]; then echo "ok   planted: a launch without user_flags is caught"; else echo "FAIL planted launch was not caught ($w of $l)"; fail=1; fi

[ "$fail" -eq 0 ] && echo "all run-user tests passed"
exit "$fail"
