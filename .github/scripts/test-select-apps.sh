#!/usr/bin/env bash
# Tests for select-apps.sh. Exit 0 only when every case passes.
set -u
here=$(cd "$(dirname "$0")" && pwd)
script=${1:-$here/select-apps.sh}
work=$(mktemp -d "${TMPDIR:-/tmp}/select-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }

printf 'a\nb\nc\nd\ne\n' > "$work/apps"
printf 'a\n' > "$work/tested"      # tested without a size (an unmeasured run)
printf 'b\n' > "$work/sized"       # measured
printf 'd\n' > "$work/excluded"    # failed or blocklisted
run() { bash "$script" "$work/apps" "$1" "$2" "$3" "$4" | paste -sd' ' -; }

check "unmeasured run: apps not tested" "b c d e" "$(run "$work/tested" "$work/sized" "$work/excluded" no)"
check "measured run: tested-but-unsized app is still in the pool" "a c e" "$(run "$work/tested" "$work/sized" "$work/excluded" yes)"
check "measured run: sized app is not in the pool" "0" "$(run "$work/tested" "$work/sized" "$work/excluded" yes | grep -cx b)"
check "measured run: excluded app is not in the pool" "0" "$(run "$work/tested" "$work/sized" "$work/excluded" yes | grep -cx d)"
check "missing lists count as empty (first run, all apps)" "a b c d e" "$(run "$work/none" "$work/none" "$work/none" no)"
check "measured first run: all apps" "a b c d e" "$(run "$work/none" "$work/none" "$work/none" yes)"
check "everything sized: empty pool" "" "$(printf 'a\nb\n' > "$work/a2"; printf 'a\nb\n' > "$work/s2"; bash "$script" "$work/a2" "$work/none" "$work/s2" "$work/none" yes | paste -sd' ' -)"
check "bad mode is refused" "2" "$(bash "$script" "$work/apps" "$work/none" "$work/none" "$work/none" maybe >/dev/null 2>&1; echo $?)"
check "wrong argument count is refused" "2" "$(bash "$script" a b >/dev/null 2>&1; echo $?)"

[ "$fail" -eq 0 ] && echo "all select-apps tests passed"
exit "$fail"
