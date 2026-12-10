#!/usr/bin/env bash
# Tests for evidence.sh, run on the host (needs gcc, readelf, strings). Exit 0 only when all pass.
set -u
here=$(cd "$(dirname "$0")" && pwd)
script=${1:-$here/evidence.sh}
work=$(mktemp -d "${TMPDIR:-/tmp}/evidence-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }

mkdir -p "$work/t/shared/bin" "$work/t/shared/lib"
cat > "$work/m.c" <<'C'
#include <zlib.h>
#include <stdio.h>
static const char *names[] = { "renderer_opengl2.so", "libGL.so.1" };
int main(int argc, char **argv) { printf("%d %s\n", (int)compressBound(10), names[argc % 2]); return 0; }
C
gcc -o "$work/t/shared/bin/fixapp" "$work/m.c" -lz 2>/dev/null || { echo "gcc with zlib failed (install zlib1g-dev)"; exit 1; }
: > "$work/t/shared/lib/libGL.so.1"        # named in the strings: bundled, listed
: > "$work/t/shared/lib/libz.so.1"         # NEEDED: bundled, listed
: > "$work/t/shared/lib/libunnamed.so.9"   # named nowhere: left out

out=$(bash "$script" "$work/t" fixapp)
check "MAIN is the app binary" "1" "$(echo "$out" | grep -c 'MAIN=shared/bin/fixapp')"
check "NEEDED lists the DT_NEEDED entries" "1" "$(echo "$out" | grep -c 'NEEDED=.*libz.so.1')"
check "DLOPEN lists renderer and GL names from the strings" "1" "$(echo "$out" | grep -c 'DLOPEN=.*libGL.so.1')"
check "DLOPEN has renderer_opengl2.so" "1" "$(echo "$out" | grep -c 'DLOPEN=.*renderer_opengl2.so')"
check "BUNDLED lists libGL (named) and libz (NEEDED)" "1" "$(echo "$out" | grep -c 'BUNDLED=.*libGL.so.1.*libz.so.1\|BUNDLED=.*libz.so.1.*libGL.so.1')"
check "BUNDLED leaves out an unnamed bundled library" "0" "$(echo "$out" | grep -c 'libunnamed')"
check "a tree with no ELF main gives dashes" "fx MAIN=- NEEDED=- DLOPEN=- BUNDLED=-" "$(mkdir -p "$work/e" && bash "$script" "$work/e" fx)"

# planted: bundling every library in the tree must fail the unnamed-library case
python3 - "$script" "$work/mut.sh" <<'PY'
import sys
s = open(sys.argv[1]).read()
old = 'printf \'%s\\n\' "$named" | grep -qxF "$b" && echo "$b"'
assert s.count(old) == 1, "filter line not found"
open(sys.argv[2], "w").write(s.replace(old, 'echo "$b"'))
PY
if [ "$(bash "$work/mut.sh" "$work/t" fixapp | grep -c libunnamed)" -gt 0 ]; then echo "ok   planted: bundle-all variant is caught"; else echo "FAIL planted variant was not caught"; fail=1; fi

[ "$fail" -eq 0 ] && echo "all evidence tests passed"
exit "$fail"
