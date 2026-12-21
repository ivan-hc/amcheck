#!/usr/bin/env bash
# Tests for update-wm-class-list.sh: the single "app : class" list, the *
# automation marker, and the keep-user-authored rule. Pure files: no network.
# Exit 0 only when all checks pass.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/wm-list-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1"; echo "     want: [$2]"; echo "     got:  [$3]"; fail=1; fi; }

list="$work/list"
cat > "$list" <<'EOF'
thunderbird : thunderbird
firefox : *old-class
multi : hand
emptyfile : 
foo : *x
foo-bar : *y
EOF
res="$work/wm-class"
cat > "$res" <<'EOF'
thunderbird source=binary desktop=thunderbird.desktop class=thunderbird
firefox source=reverse-dns desktop=org.mozilla.firefox.desktop class=org.mozilla.firefox
newapp source=binary desktop=- class=newapp
spaced source=binary desktop=- class=foo bar
multi source=binary desktop=multi.desktop class=overwritten
emptyfile source=binary desktop=- class=filled
foo-bar source=binary desktop=- class=z
definedapp defined=already.desktop desktop=definedapp.desktop
../evil source=binary desktop=- class=evil
EOF

out=$(bash "$here/update-wm-class-list.sh" "$list" "$res")
check "the merged list: user lines kept, starred replaced, new added, sorted LC_ALL=C" \
  "$(cat <<'EOF'
emptyfile : 
firefox : *org.mozilla.firefox
foo : *x
foo-bar : *z
multi : hand
newapp : *newapp
spaced : *foo bar
thunderbird : thunderbird
EOF
)" "$(cat "$list")"
check "an app name that is a prefix of another is not confused" "foo : *x" "$(grep '^foo : ' "$list")"
check "a defined record writes nothing" "0" "$(grep -c '^definedapp : ' "$list")"
check "a path-traversal app name writes nothing" "0" "$(grep -c evil "$list")"
check "first run summary" "wm-class-list: 4 written, 0 unchanged, 3 kept, 2 ignored" "$(printf '%s\n' "$out" | tail -n 1)"

out=$(bash "$here/update-wm-class-list.sh" "$list" "$res")
check "second run: nothing written" "wm-class-list: 0 written, 4 unchanged, 3 kept, 2 ignored" "$(printf '%s\n' "$out" | tail -n 1)"
check "second run: the list is byte-identical" "same" \
  "$(printf '%s\n' "emptyfile : " "firefox : *org.mozilla.firefox" "foo : *x" "foo-bar : *z" "multi : hand" "newapp : *newapp" "spaced : *foo bar" "thunderbird : thunderbird" | cmp -s - "$list" && echo same || echo changed)"

# a missing list file is created; its directory must exist
mkdir -p "$work/fresh"
bash "$here/update-wm-class-list.sh" "$work/fresh/new.list" "$res" >/dev/null
check "a missing list file is created with the entries, sorted" "emptyfile : *filled" "$(head -n 1 "$work/fresh/new.list")"
bash "$here/update-wm-class-list.sh" "$work/no-dir/x.list" "$res" >/dev/null 2>&1
check "a missing directory is refused" "1" "$?"
bash "$here/update-wm-class-list.sh" "$list" "$work/missing" >/dev/null 2>&1
check "a missing census file is refused" "1" "$?"

[ "$fail" -eq 0 ] && echo "all update-wm-class-list tests passed"
exit "$fail"
