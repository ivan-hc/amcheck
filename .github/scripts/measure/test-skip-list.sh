#!/usr/bin/env bash
# Tests for skip-list.sh: anchored matching of the requirements skip list. Pure, no docker.
# Exit 0 only when every case matches.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/skip-list.sh"
work=$(mktemp -d "${TMPDIR:-/tmp}/skip-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }

list="$work/list"
printf '# comment\n\n^wine$\n^zk$\n' > "$list"

requirements_skipped wine "$list"; check "exact name is skipped" "0" "$?"
requirements_skipped zk "$list"; check "second exact name is skipped" "0" "$?"
requirements_skipped prime-wine "$list"; check "substring is not skipped (prime-wine vs ^wine\$)" "1" "$?"
requirements_skipped zk-notes "$list"; check "prefix is not skipped (zk-notes vs ^zk\$)" "1" "$?"
requirements_skipped wine-tools "$list"; check "longer name is not skipped" "1" "$?"
requirements_skipped "# comment" "$list"; check "comment line is not an app" "1" "$?"
requirements_skipped "" "$list"; check "empty app name is not skipped" "1" "$?"

: > "$work/empty"
requirements_skipped wine "$work/empty"; check "empty list skips nothing" "1" "$?"
requirements_skipped wine "$work/missing"; check "missing list skips nothing" "1" "$?"

skip_list_check "$list"; check "anchored list passes the check" "0" "$?"
skip_list_check "$work/missing"; check "missing list passes the check (empty)" "0" "$?"
printf '^wine$\nkiwix\n' > "$work/bad1"
skip_list_check "$work/bad1" 2>/dev/null; check "unanchored line fails the check" "1" "$?"
printf '^wine\n' > "$work/bad2"
skip_list_check "$work/bad2" 2>/dev/null; check "line without the end anchor fails the check" "1" "$?"
printf '^a^b$\n' > "$work/bad3"
skip_list_check "$work/bad3" 2>/dev/null; check "two start anchors fail the check" "1" "$?"

[ "$fail" -eq 0 ] && echo "all skip-list tests passed"
exit "$fail"
