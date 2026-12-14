#!/usr/bin/env bash
# Tests for probe-inside.sh on the host (no docker, no X server): the probe only reads /proc.
# Fixtures are real processes: a program linked to a fake libEGL.so.1 stands in for a GL app.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/probe-inside-test.XXXXXX") || exit 1
# the planted probe cannot see a child it misses, so that child outlives it: stop everything run from $work
trap 'pkill -f -- "$work" 2>/dev/null; rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }
if ! command -v gcc >/dev/null 2>&1; then echo "FAIL fixture: gcc is not installed"; exit 1; fi

# a fake EGL, a program linked to it (the "GL app"), and a program with a missing library
printf 'int eglFake(void){return 1;}\n' > "$work/egl.c"
printf 'extern int eglFake(void);\n#include <unistd.h>\nint main(void){eglFake();sleep(60);return 0;}\n' > "$work/gl.c"
printf 'int main(void){return 0;}\n' > "$work/quick.c"
mkdir -p "$work/lib" "$work/bin"
gcc -shared -fPIC -Wl,-soname,libEGL.so.1 -o "$work/lib/libEGL.so.1" "$work/egl.c" || { echo "FAIL fixture: libEGL"; exit 1; }
printf 'int gone(void){return 2;}\n' > "$work/gone.c"
gcc -shared -fPIC -Wl,-soname,libgone.so.1 -o "$work/lib/libgone.so.1" "$work/gone.c" || { echo "FAIL fixture: libgone"; exit 1; }
printf 'extern int gone(void);\nint main(void){return gone();}\n' > "$work/miss.c"

probe() {  # probe <tree> <app> <bindir> -> the two output lines, newline replaced by |
  AM_BIN_DIR=$3 timeout 60 bash "${PROBE:-$here/probe-inside.sh}" "$1" "$2" 2 opengl 2>/dev/null | paste -sd'|' -
}

# 1. a process whose name holds a space maps the GL library: the verdict must see it
t=$work/spaced; mkdir -p "$t/lib" "$work/b1"
cp "$work/lib/libEGL.so.1" "$t/lib/"
gcc -o "$t/Web Content" "$work/gl.c" -L"$t/lib" -l:libEGL.so.1 -Wl,-rpath,'$ORIGIN/lib' || { echo "FAIL fixture: spaced child"; exit 1; }
printf '#!/bin/sh\nd=$(dirname "$0")\n"$d/Web Content" &\nwait\n' > "$t/spaced"; chmod +x "$t/spaced"
ln -sf "$t/spaced" "$work/b1/spaced"
out=$(probe "$t" spaced "$work/b1")
case "$out" in *"verdict=yes"*"libEGL.so.1"*) check "child named 'Web Content' is in the process tree" ok ok ;; *) check "child named 'Web Content' is in the process tree" ok "$out" ;; esac

# 2. a helper main that exits at once does not hide the main that launched
t=$work/multi; mkdir -p "$t/lib" "$work/b2"
cp "$work/lib/libEGL.so.1" "$t/lib/"
gcc -o "$t/zmain" "$work/gl.c" -L"$t/lib" -l:libEGL.so.1 -Wl,-rpath,'$ORIGIN/lib' || { echo "FAIL fixture: main"; exit 1; }
gcc -o "$t/acli" "$work/quick.c" || { echo "FAIL fixture: cli"; exit 1; }
ln -sf "$t/acli" "$work/b2/acli"; ln -sf "$t/zmain" "$work/b2/zmain"
out=$(probe "$t" multi "$work/b2")
case "$out" in "launched=yes "*"verdict=yes"*) check "exiting helper does not mask the launched main" ok ok ;; *) check "exiting helper does not mask the launched main" ok "$out" ;; esac

# 3. at most two windows for any number of mains: eight long-lived mains take far less than eight windows
t=$work/many; mkdir -p "$t" "$work/b3"
for n in 1 2 3 4 5 6 7 8; do cp "$work/gl.c" "$work/gl$n.c"; sed -i 's/eglFake();//; s/extern int eglFake(void);//' "$work/gl$n.c"; gcc -o "$t/m$n" "$work/gl$n.c"; ln -sf "$t/m$n" "$work/b3/m$n"; done
start=$(date +%s)
probe "$t" many "$work/b3" >/dev/null
el=$(( $(date +%s) - start ))
# one window is 2s + 1s of stopping: two windows are 6s, eight sequential windows would be 24s
if [ "$el" -le 14 ]; then check "eight mains in at most two windows" ok ok; else check "eight mains in at most two windows (took ${el}s)" ok slow; fi

# 4. a main whose library is missing: needs_libraries_from_host, missing named
t=$work/miss; mkdir -p "$t" "$work/b4" "$work/misslib"
cp "$work/lib/libgone.so.1" "$work/misslib/"
gcc -o "$t/miss" "$work/miss.c" -L"$work/misslib" -l:libgone.so.1 || { echo "FAIL fixture: miss"; exit 1; }
ln -sf "$t/miss" "$work/b4/miss"
out=$(probe "$t" miss "$work/b4")
case "$out" in *"verdict=needs_libraries_from_host missing=libgone.so.1"*) check "missing library reported" ok ok ;; *) check "missing library reported" ok "$out" ;; esac

# 5. exit status is 0 when the probe ran, whatever launched says
AM_BIN_DIR=$work/b2 timeout 60 bash "$here/probe-inside.sh" "$work/multi" multi 2 opengl >/dev/null 2>&1; check "exit 0 after a launched probe" 0 "$?"
AM_BIN_DIR=$work/b4 timeout 60 bash "$here/probe-inside.sh" "$work/miss" miss 2 opengl >/dev/null 2>&1; check "exit 0 after a failed launch" 0 "$?"

# planted: the old ppid read (field 4) must fail check 1, so the check can fail
mkdir -p "$work/planted"
awk '/pp=\$\(sed / { print "    pp=$(awk '"'"'{print $4}'"'"' \"$s\")"; next } { print }' "$here/probe-inside.sh" > "$work/planted/probe-inside.sh"
cp "$here/lib-main.sh" "$work/planted/"
if cmp -s "$here/probe-inside.sh" "$work/planted/probe-inside.sh"; then echo "FAIL planted: sed did not change probe-inside.sh"; fail=1
else
  out=$(PROBE="$work/planted/probe-inside.sh" probe "$work/spaced" spaced "$work/b1")
  case "$out" in *"verdict=yes"*) echo "FAIL planted: the field-4 ppid read still passes check 1"; fail=1 ;; *) echo "ok   planted: field-4 ppid read fails check 1" ;; esac
fi

[ "$fail" -eq 0 ] && echo "all probe-inside tests passed"
exit "$fail"
