#!/usr/bin/env bash
# Guard: reading an app must never block. A wrapper script that names /dev/stdout (trans: awk code
# inside a bash script) made kind detection run `head -c 4 /dev/stdout`, which waits forever.
# Every check runs under a time limit; rc 124 means it hung.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/no-hang-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }

mkfifo "$work/fifo"
# run <lib-dir> <function> <path>: exit status of the helper under a 10 s limit
run() { timeout 10 bash -c '. "$1/lib-main.sh"; "$2" "$3"' _ "$1" "$2" "$3" </dev/null >/dev/null 2>&1; echo $?; }
for fn in is_elf is_appimage is_ai_marker is_script; do
  check "$fn: a FIFO is refused, not read" 1 "$(run "$here" $fn "$work/fifo")"
  check "$fn: /dev/stdout is refused, not read" 1 "$(run "$here" $fn /dev/stdout)"
done

# the trans shape: a bash script in the tree, awk code naming /dev/stdout, a FIFO of the tree, a missing file
t=$work/tree; mkdir -p "$t" "$work/bin"
mkfifo "$t/pipe"
printf '#!/usr/bin/env bash\nawk '"'"'BEGIN { print "x" > "/dev/stdout"; print "y" > "/dev/stderr" }'"'"'\ncat %s/pipe /dev/stdin /proc/self/fd/0 %s/missing\n' "$t" "$t" > "$t/trans"
chmod +x "$t/trans"; ln -sf "$t/trans" "$work/bin/trans"
kind=$(AM_BIN_DIR=$work/bin timeout 20 bash -c '. "$1/kind.sh"; app_kind "$2" trans' _ "$here" "$t" 2>/dev/null </dev/null); rc=$?
check "app_kind of the trans shape finishes" 0 "$rc"
check "app_kind of the trans shape is Script" "Script" "$kind"
AM_BIN_DIR=$work/bin timeout 20 bash -c '. "$1/lib-main.sh"; find_mains "$2" trans >/dev/null' _ "$here" "$t" </dev/null 2>/dev/null; check "find_mains of the trans shape finishes" 0 "$?"
printf '12\thttps://x\n' > "$work/dlog"
AM_BIN_DIR=$work/bin timeout 30 bash "$here/measure-app.sh" "$work" tree trans "$work/dlog" "$work/size" </dev/null >/dev/null 2>&1; rc=$?
check "measure-app of the trans shape finishes" 0 "$rc"
check "measure-app records kind=Script" 1 "$(grep -c 'kind=Script' "$work/size" 2>/dev/null)"

# a file that starts with NUL bytes (a damaged download) is read without a shell warning
head -c 64 /dev/zero > "$work/zeros"; : >> "$work/zeros"
w=$( . "$here/lib-main.sh"; is_script "$work/zeros"; is_elf "$work/zeros" ) 2>&1
check "a file of NUL bytes gives no shell warning" "" "$w"

# planted: without the regular-file guard the FIFO check must hang or fail
mkdir -p "$work/p"; grep -v '^  \[ -f "\$1" \] || return 1$' "$here/lib-main.sh" > "$work/p/lib-main.sh"
if cmp -s "$here/lib-main.sh" "$work/p/lib-main.sh"; then echo "FAIL planted: the guard lines were not found"; fail=1
else
  got=$(run "$work/p" is_ai_marker "$work/fifo")
  if [ "$got" != 1 ]; then echo "ok   planted: without the guard a FIFO is no longer refused (rc $got)"; else echo "FAIL planted: the FIFO check cannot fail"; fail=1; fi
fi

[ "$fail" -eq 0 ] && echo "all no-hang tests passed"
exit "$fail"
