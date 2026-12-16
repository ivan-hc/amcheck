#!/usr/bin/env bash
# Tests for launch-once.sh, the one-launch step of the single path. Needs docker
# and the images amcheck-req-gl and amcheck-req-xvfb. Fixtures are built by
# test-apps (test-apps/build.sh, test-apps/lib.sh) and copied from $TEST_APPS_BIN:
# a root with an AppRun script that runs a compiled program.
# Exit 0 only when every case matches.
# Usage: test-single.sh [path-to-launch-once.sh]   (a mutant is passed for the planted run)
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
launch=$(cd "$(dirname "${1:-$here/launch-once.sh}")" && pwd)/$(basename "${1:-$here/launch-once.sh}")
gl_img=${PROBE_GL_IMAGE:-amcheck-req-gl:local}
xvfb_img=${REQ_XVFB:-amcheck-req-xvfb:local}
work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/single-test.XXXXXX") || exit 1
xdir="$work/x11"; xname="single-test-x-$$"; mkdir -p "$xdir"
cleanup() {
  docker rm -f "$xname" >/dev/null 2>&1 || true
  docker run --rm -v "$work":/w "$gl_img" sh -c 'rm -rf /w/* /w/.[!.]* 2>/dev/null' >/dev/null 2>&1 || true
  rm -rf "$work" 2>/dev/null || true
}
trap cleanup EXIT
test_apps_dir="$(cd "$here/../../.." && pwd)/test-apps"
source "$test_apps_dir/lib.sh"
ensure_test_apps "$work/test-apps"
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }

for n in gl vk none missing exits glerr; do
  mkdir -p "$work/fx-$n"
  cp "$TEST_APPS_BIN/$n" "$work/fx-$n/bin"
  printf '#!/bin/sh\nexec "$(dirname "$0")/bin" "$@"\n' > "$work/fx-$n/AppRun"
  chmod +x "$work/fx-$n/AppRun" "$work/fx-$n/bin"
done

docker run -d --rm --name "$xname" -v "$xdir":/tmp/.X11-unix "$xvfb_img" \
  Xvfb :99 -screen 0 1280x800x24 +extension GLX +render -noreset >/dev/null || { echo "could not start Xvfb"; exit 1; }
for _ in $(seq 1 30); do [ -S "$xdir/X99" ] && break; sleep 1; done
[ -S "$xdir/X99" ] || { echo "Xvfb socket never appeared"; exit 1; }

run() {  # run <fixture> -> the two result lines, joined
  docker run --rm --network none \
    -e DISPLAY=:99 -e LIBGL_ALWAYS_SOFTWARE=1 -e LIBGL_DRI3_DISABLE=1 \
    -e VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json \
    -v "$work/fx-$1":/app:ro -v "$xdir":/tmp/.X11-unix -v "$launch":/scripts/launch-once.sh:ro \
    "$gl_img" bash /scripts/launch-once.sh /app 2 2>/dev/null | paste -sd'|' -
}
# every fixture runs at the same time (they are independent containers on one Xvfb)
for n in gl vk none exits glerr missing; do run "$n" > "$work/res-$n" & done
wait
res() { cat "$work/res-$1"; }
check "GL fixture: opengl yes, vulkan no" \
  "launched=yes loader_error=no missing=-|opengl=yes vulkan=no opengl_missing=- vulkan_missing=-" "$(res gl)"
check "Vulkan fixture: vulkan yes, opengl no" \
  "launched=yes loader_error=no missing=-|opengl=no vulkan=yes opengl_missing=- vulkan_missing=-" "$(res vk)"
check "no GL, no Vulkan: both no" \
  "launched=yes loader_error=no missing=-|opengl=no vulkan=no opengl_missing=- vulkan_missing=-" "$(res none)"
check "exits 3, no loader error, no init error: both no" \
  "launched=no loader_error=no missing=-|opengl=no vulkan=no opengl_missing=- vulkan_missing=-" "$(res exits)"
check "GL init error printed, exit 3: opengl yes" \
  "launched=no loader_error=no missing=-|opengl=yes vulkan=no opengl_missing=- vulkan_missing=-" "$(res glerr)"
check "missing dlopen library: needs_libraries_from_host with its name" \
  "launched=no loader_error=yes missing=libnosuchthing.so.9|opengl=needs_libraries_from_host vulkan=needs_libraries_from_host opengl_missing=libnosuchthing.so.9 vulkan_missing=libnosuchthing.so.9" "$(res missing)"

[ "$fail" -eq 0 ] && echo "all single-launch tests passed"
exit "$fail"
