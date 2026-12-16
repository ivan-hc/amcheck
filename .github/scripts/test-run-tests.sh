#!/usr/bin/env bash
# Tests for run-tests.sh: status, order, concurrency, failure reporting.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/run-tests-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }
printf 'sleep 2; echo a-out\n' > "$work/a.sh"
printf 'sleep 2; echo b-out\n' > "$work/b.sh"
printf 'echo c-out; exit 3\n' > "$work/c.sh"
printf 'sleep 2\n' > "$work/d.sh"

s=$SECONDS; bash "$here/run-tests.sh" "$work/a.sh" "$work/b.sh" "$work/d.sh" > "$work/o1" 2>&1; rc=$?; el=$((SECONDS - s))
check "all passing: exit 0" 0 "$rc"
check "three 2 s scripts run side by side (took ${el}s, serial would be 6)" 1 "$([ "$el" -le 4 ] && echo 1 || echo 0)"
check "output is in the order given" "a-out b-out" "$(grep -E '^[ab]-out' "$work/o1" | paste -sd' ' -)"
bash "$here/run-tests.sh" "$work/a.sh" "$work/c.sh" > "$work/o2" 2>&1; rc=$?
check "one failing script: exit 1" 1 "$rc"
check "the failure names the script and its status" 1 "$(grep -c "::error::$work/c.sh failed (exit 3)" "$work/o2")"
check "the failing script's output is shown" 1 "$(grep -c '^c-out' "$work/o2")"
bash "$here/run-tests.sh" "$work/missing.sh" > "$work/o3" 2>&1; rc=$?
check "a script that does not exist fails the run" 1 "$rc"
bash "$here/run-tests.sh" -j 1 "$work/a.sh" "$work/b.sh" > "$work/o4" 2>&1; rc=$?
check "-j 1 works and passes" 0 "$rc"
bash "$here/run-tests.sh" > /dev/null 2>&1; check "no scripts: usage error" 2 "$?"
[ "$fail" -eq 0 ] && echo "all run-tests tests passed"
exit "$fail"
