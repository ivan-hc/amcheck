#!/usr/bin/env bash
# Tests for pack-app-fields.sh (Phase 4). No docker needed: the site is a
# scratch git repo built from real app files. Exit 0 only when all pass.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
src=${SITE_SRC:-$here/fixtures/app-files}
work=$(mktemp -d "${TMPDIR:-/tmp}/pack-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }

mksite() {  # mksite <dir>: a git repo with apps/zk and apps/007 committed
  local d=$1
  mkdir -p "$d/apps" && cp "$src/zk" "$d/apps/zk" && cp "$src/007-nightfire-remastered" "$d/apps/007-nightfire-remastered"
  git -C "$d" init -q && git -C "$d" config user.email t@t && git -C "$d" config user.name t
  git -C "$d" add -A && git -C "$d" commit -qm base
}

# case 1: zk changed and written; 007 unchanged and rejected
s1="$work/s1"; mksite "$s1"
printf '# SIZE: 11082007 19434125\n' >> "$s1/apps/zk"
mkdir -p "$work/r1"
printf 'zk written size=11082007 19434125 requires=-\n007-nightfire-remastered rejected: validate-apps: test\n' > "$work/r1/write-back.txt"
printf 'excluded-app\n' > "$work/r1/excluded"
AM_SHA=b3c1851 RUNNER_IMAGE=test bash "$here/pack-app-fields.sh" "$s1" "$work/r1" "$work/o1" >/dev/null
check "archive holds exactly the changed app" "apps/zk" "$(tar -tJf "$work/o1/pla-app-fields.tar.xz" 2>/dev/null | paste -sd' ' -)"
check "manifest is outside the archive" "yes" "$(test -f "$work/o1/manifest.txt" && ! tar -tJf "$work/o1/pla-app-fields.tar.xz" | grep -q manifest && echo yes)"
check "manifest records the AM sha and the rejection" "yes" "$(grep -q '^am_sha: b3c1851' "$work/o1/manifest.txt" && grep -q '^007-nightfire-remastered rejected' "$work/o1/manifest.txt" && echo yes)"
check "manifest records the excluded app" "yes" "$(grep -qx 'excluded-app' "$work/o1/manifest.txt" && echo yes)"

# case 2: deterministic: a second run gives the same archive bytes
AM_SHA=b3c1851 RUNNER_IMAGE=test bash "$here/pack-app-fields.sh" "$s1" "$work/r1" "$work/o1b" >/dev/null
check "same input, same archive bytes" "$(sha256sum < "$work/o1/pla-app-fields.tar.xz")" "$(sha256sum < "$work/o1b/pla-app-fields.tar.xz")"

# case 3: nothing changed: no archive, exit 0
s3="$work/s3"; mksite "$s3"; mkdir -p "$work/r3"; : > "$work/r3/write-back.txt"
bash "$here/pack-app-fields.sh" "$s3" "$work/r3" "$work/o3" >/dev/null; rc=$?
check "no change: exit 0, no archive" "0 no" "$rc $(test -f "$work/o3/pla-app-fields.tar.xz" && echo yes || echo no)"

# planted: a changed file with no 'written' line must be refused
s4="$work/s4"; mksite "$s4"
printf '# SIZE: 1 2\n' >> "$s4/apps/zk"
mkdir -p "$work/r4"; printf 'zk rejected: test\n' > "$work/r4/write-back.txt"
bash "$here/pack-app-fields.sh" "$s4" "$work/r4" "$work/o4" >/dev/null 2>&1; rc=$?
check "planted: changed file not marked written is refused" "1" "$rc"

# planted: app names are not regular expressions. "uhk.agent" is changed but only
# "uhkXagent" is marked written: a regex match would pass the dot as "any character".
s6="$work/s6"; mkdir -p "$s6/apps"; git -C "$s6" init -q && git -C "$s6" config user.email t@t && git -C "$s6" config user.name t
cp "$src/zk" "$s6/apps/uhk.agent"; cp "$src/zk" "$s6/apps/uhkXagent"; git -C "$s6" add -A && git -C "$s6" commit -qm base
printf '# SIZE: 1 2\n' >> "$s6/apps/uhk.agent"
mkdir -p "$work/r6"; printf 'uhkXagent written size=1 2 requires=-\n' > "$work/r6/write-back.txt"
bash "$here/pack-app-fields.sh" "$s6" "$work/r6" "$work/o6" >/dev/null 2>&1; rc=$?
check "regex-like name: uhk.agent is not covered by uhkXagent" "1" "$rc"

# planted: a file outside apps/ changed is not packed (only apps/ is looked at)
s5="$work/s5"; mksite "$s5"
echo x >> "$s5/README.md"; printf '# SIZE: 11082007 19434125\n' >> "$s5/apps/zk"
mkdir -p "$work/r5"; printf 'zk written size=11082007 19434125 requires=-\n' > "$work/r5/write-back.txt"
AM_SHA=x bash "$here/pack-app-fields.sh" "$s5" "$work/r5" "$work/o5" >/dev/null
check "README change is not in the archive" "apps/zk" "$(tar -tJf "$work/o5/pla-app-fields.tar.xz" | paste -sd' ' -)"

[ "$fail" -eq 0 ] && echo "all pack tests passed"
exit "$fail"
