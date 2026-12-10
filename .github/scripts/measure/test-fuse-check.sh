#!/usr/bin/env bash
# Tests for fuse-check.sh. Fixtures are built here: the string placed inside,
# across, and beyond the 1000000-byte window. Exit 0 only when all pass.
set -u
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/fuse-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }
msg='AppImages require FUSE to run'

# Random bytes, not zeros: with pipefail set, zero-filled fixtures do not
# reproduce the SIGPIPE false negative that random data does.
mk() {  # mk <file> <offset-of-string> <total-bytes>
  head -c "$3" /dev/urandom > "$1"
  printf '%s' "$msg" | dd of="$1" bs=1 seek="$2" conv=notrunc 2>/dev/null
}
mk "$work/inside" 1001 2000000;   check "string inside the window: yes" "yes" "$(bash "$here/fuse-check.sh" "$work/inside")"
mk "$work/beyond" 1000050 2000000; check "string beyond 1000000 bytes: no (as AM)" "no" "$(bash "$here/fuse-check.sh" "$work/beyond")"
mk "$work/across" 999990 2000000;  check "string crossing the window edge: no (as AM)" "no" "$(bash "$here/fuse-check.sh" "$work/across")"
head -c 2000000 /dev/urandom > "$work/absent";                         check "no string: no" "no" "$(bash "$here/fuse-check.sh" "$work/absent")"
check "missing argument: refused" "2" "$(bash "$here/fuse-check.sh" >/dev/null 2>&1; echo $?)"

[ "$fail" -eq 0 ] && echo "all fuse-check tests passed"
exit "$fail"
