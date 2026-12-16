#!/usr/bin/env bash
# Tests for the requirement check. Needs docker. Fixtures are built by
# test-apps (test-apps/build.sh, test-apps/lib.sh) and copied from
# $TEST_APPS_BIN, so it runs the same way on a dev machine and on the runner.
# The base and Xvfb images must already exist (see the requirements step);
# defaults are the local tags.
# Exit 0 only when every case matches.
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/req-test.XXXXXX") || exit 1
cleanup() {
  docker run --rm -v "$work":/w "${REQ_BASE:-amcheck-req-base:local}" sh -c 'rm -rf /w/* /w/.[!.]* 2>/dev/null' >/dev/null 2>&1 || true
  rm -rf "$work" 2>/dev/null || true
}
trap cleanup EXIT
test_apps_dir="$(cd "$here/../../.." && pwd)/test-apps"
source "$test_apps_dir/lib.sh"
ensure_test_apps "$work/test-apps"
fail=0
check() {  # check <name> <want> <got>
  if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi
}

# 1. name rule: every example from the plan, plus the edge cases it names
want_names="jpeg6 GL1 vulkan1 X116 stdc++6 asound2 bar21 foo10 gtk-3 foo png1616 baz1 foo1"
got_names=$(bash "$here/soname-name.sh" libjpeg.so.6 libGL.so.1 libvulkan.so.1 libX11.so.6 libstdc++.so.6 libasound.so.2.0.0 libbar.so.2.1.0 libfoo.so.10 libgtk-3.so.0 libfoo.so libpng16.so.16 libbaz.so.0.0.1 libfoo.so.1 | paste -sd' ' -)
check "name rule: examples and edge cases" "$want_names" "$got_names"
check "name rule: libfoo.so.1 and libfoo.so.10 stay distinct" "foo1 foo10" "$(bash "$here/soname-name.sh" libfoo.so.1 libfoo.so.10 | paste -sd' ' -)"

# 2. fixtures: a dlopen of a missing GL library, a link to a missing library, a clean program
fx="$work/opt"
mkdir -p "$fx/fx-dlopen" "$fx/fx-link" "$fx/fx-clean"
cp "$TEST_APPS_BIN/dlgl" "$fx/fx-dlopen/fx-dlopen"
cp "$TEST_APPS_BIN/linkmain" "$fx/fx-link/fx-link"   # linked against soname libfoo.so.3, deliberately NOT copied into the tree: the link must fail at run time, as a missing library does
cp "$TEST_APPS_BIN/clean" "$fx/fx-clean/fx-clean"

out="$work/out"
# the three apps are independent: check them at the same time
REQ_SECS=2 bash "$here/requires-run.sh" "$fx" fx-dlopen fx-dlopen yes "$out" >/dev/null 2>&1 &
bash "$here/requires-run.sh" "$fx" fx-link fx-link no "$out" >/dev/null 2>&1 &
bash "$here/requires-run.sh" "$fx" fx-clean fx-clean no "$out" >/dev/null 2>&1 &
wait
check "dlopen of missing libGL is reported at runtime" "GL1" "$(cat "$out/requires-fx-dlopen" 2>/dev/null)"
check "link to missing libfoo.so.3 is reported statically" "foo3" "$(cat "$out/requires-fx-link" 2>/dev/null)"
check "ldd missing library: runtime check skipped (marker written)" "yes" "$(test -e "$out/static-missing-fx-link" && echo yes || echo no)"
check "dlopen fixture: ldd clean, runtime check ran (no marker)" "no" "$(test -e "$out/static-missing-fx-dlopen" && echo yes || echo no)"
check "clean program has no requirements" "" "$(cat "$out/requires-fx-clean" 2>/dev/null)"

# The two-run control (intersection) is not exercised here: fixtures are
# deterministic, so both runs always agree. It is checked by reading the code
# in requires-run.sh and by the real-app runs.

[ "$fail" -eq 0 ] && echo "all requirement tests passed"
exit "$fail"
