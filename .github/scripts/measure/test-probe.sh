#!/usr/bin/env bash
# Tests for the OpenGL and Vulkan probe. Needs docker and the images
# amcheck-req-gl and amcheck-req-xvfb. Fixtures are built by test-apps
# (test-apps/build.sh, test-apps/lib.sh) and copied from $TEST_APPS_BIN.
# Exit 0 only when every case matches.
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/probe-test.XXXXXX") || exit 1
cleanup() {
  docker run --rm -v "$work":/w amcheck-req-gl:local sh -c 'rm -rf /w/* /w/.[!.]* 2>/dev/null' >/dev/null 2>&1 || true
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

fx="$work/opt"
for n in gl vk none missing exits glerr; do mkdir -p "$fx/fx-$n"; cp "$TEST_APPS_BIN/$n" "$fx/fx-$n/fx-$n"; done

run() {  # run <app> -> "opengl=<v> vulkan=<v>"
  rm -rf "$work/out-$1"
  PROBE_SECS=2 bash "$here/probe-run.sh" "$fx" "fx-$1" "fx-$1" "$work/out-$1" >/dev/null 2>&1
  cat "$work/out-$1/probe-fx-$1" 2>/dev/null
}
# every fixture is probed at the same time: probe-run.sh gives each call its own Xvfb container
for n in gl vk none missing exits glerr; do run "$n" > "$work/res-$n" & done
wait
res() { cat "$work/res-$1"; }
check "GL fixture loads libGL: opengl yes, no vulkan" "opengl=yes vulkan=no opengl_missing=- vulkan_missing=-" "$(res gl)"
check "Vulkan fixture creates an instance: vulkan yes, no opengl" "opengl=no vulkan=yes opengl_missing=- vulkan_missing=-" "$(res vk)"
check "program with no GL or Vulkan: both no" "opengl=no vulkan=no opengl_missing=- vulkan_missing=-" "$(res none)"
check "loader stops on a missing library: needs_libraries_from_host" "opengl=needs_libraries_from_host vulkan=needs_libraries_from_host opengl_missing=libnosuchthing.so.9 vulkan_missing=libnosuchthing.so.9" "$(res missing)"
check "program exits with no loader error and no init error: both no" "opengl=no vulkan=no opengl_missing=- vulkan_missing=-" "$(res exits)"
check "GL init error printed, exit 3: opengl yes (the app tried GL)" "opengl=yes vulkan=no opengl_missing=- vulkan_missing=-" "$(res glerr)"

[ "$fail" -eq 0 ] && echo "all probe tests passed"
exit "$fail"
