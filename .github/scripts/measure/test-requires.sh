#!/usr/bin/env bash
# Tests for the requirement check. Needs gcc and docker. Builds its own
# fixtures, so it runs the same way on a dev machine and on the runner.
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
mkdir -p "$fx/fx-dlopen" "$fx/fx-link" "$fx/fx-clean" "$work/stub"
cat > "$work/dlopen.c" <<'C'
#include <dlfcn.h>
#include <stdio.h>
int main(void) {
  void *h = dlopen("libGL.so.1", RTLD_NOW);
  if (!h) { fprintf(stderr, "%s\n", dlerror()); return 1; }
  return 0;
}
C
printf 'int foo_stub(void){return 0;}\n' > "$work/stub/foo.c"
printf 'int main(void){return 0;}\n' > "$work/clean.c"
printf 'extern int foo_stub(void);\nint main(void){return foo_stub();}\n' > "$work/link.c"
gcc -shared -Wl,-soname,libfoo.so.3 -o "$work/stub/libfoo.so.3" "$work/stub/foo.c" || { echo "gcc failed"; exit 1; }
gcc -o "$fx/fx-dlopen/fx-dlopen" "$work/dlopen.c" -ldl || exit 1
gcc -o "$fx/fx-link/fx-link" "$work/link.c" -L "$work/stub" -l:libfoo.so.3 || exit 1
gcc -o "$fx/fx-clean/fx-clean" "$work/clean.c" || exit 1
rm -f "$work/stub/libfoo.so.3"   # the link must fail at run time, as a missing library does

out="$work/out"
REQ_SECS=5 bash "$here/requires-run.sh" "$fx" fx-dlopen fx-dlopen yes "$out" >/dev/null 2>&1
check "dlopen of missing libGL is reported at runtime" "GL1" "$(cat "$out/requires-fx-dlopen" 2>/dev/null)"
bash "$here/requires-run.sh" "$fx" fx-link fx-link no "$out" >/dev/null 2>&1
check "link to missing libfoo.so.3 is reported statically" "foo3" "$(cat "$out/requires-fx-link" 2>/dev/null)"
check "ldd missing library: runtime check skipped (marker written)" "yes" "$(test -e "$out/static-missing-fx-link" && echo yes || echo no)"
check "dlopen fixture: ldd clean, runtime check ran (no marker)" "no" "$(test -e "$out/static-missing-fx-dlopen" && echo yes || echo no)"
bash "$here/requires-run.sh" "$fx" fx-clean fx-clean no "$out" >/dev/null 2>&1
check "clean program has no requirements" "" "$(cat "$out/requires-fx-clean" 2>/dev/null)"

# The two-run control (intersection) is not exercised here: fixtures are
# deterministic, so both runs always agree. It is checked by reading the code
# in requires-run.sh and by the real-app runs.

[ "$fail" -eq 0 ] && echo "all requirement tests passed"
exit "$fail"
