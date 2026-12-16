#!/usr/bin/env bash
# Regression test for requires-static-tree.sh. Runs on the host (no docker): a tree whose
# last executable is statically linked. ldd exits 1 on it; the check must still succeed.
# Fixtures come from test-apps (ensure_test_apps).
# Usage: test-static-tree.sh [path-to-requires-static-tree.sh]
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
script=${1:-$here/requires-static-tree.sh}
work=$(mktemp -d "${TMPDIR:-/tmp}/static-tree-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }
test_apps_dir="$(cd "$here/../../.." && pwd)/test-apps"
. "$test_apps_dir/lib.sh"
ensure_test_apps "$work/test-apps"
# the script sources lib-main.sh from its own directory, so run a copy beside it
mkdir -p "$work/bin" && cp "$script" "$work/bin/requires-static-tree.sh" && cp "$here/lib-main.sh" "$work/bin/"
script="$work/bin/requires-static-tree.sh"
mkdir -p "$work/tree"
cp "$TEST_APPS_BIN/clean" "$work/tree/dyn-bin"
cp "$TEST_APPS_BIN/clean-static" "$work/tree/zz-static"   # sorts last: ldd fails on it
bash "$script" "$work/tree" > "$work/out.txt" 2> "$work/err.txt"; rc=$?
check "helper ran (no sourcing or command errors)" "0" "$(grep -c "command not found\|No such file" "$work/err.txt")"
check "static executable last: check exits 0" "0" "$rc"
check "static executable last: no missing sonames reported" "" "$(cat "$work/out.txt")"
[ "$fail" -eq 0 ] && echo "all static-tree tests passed"
exit "$fail"
