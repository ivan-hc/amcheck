#!/usr/bin/env bash
# Tests for the test-apps tooling: hash.sh, build.sh, lib.sh (ensure_test_apps) and pull.sh.
# Host only: pull.sh runs against a fake docker that logs its calls. Needs gcc (build.sh).
# Exit 0 only when every case matches.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
apps=$(cd "$here/../../.." && pwd)/test-apps
work=$(mktemp -d "${TMPDIR:-/tmp}/test-apps-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }

# hash.sh
h1=$(bash "$apps/hash.sh")
check "hash: 12 hex characters" 1 "$(printf '%s' "$h1" | grep -cE '^[0-9a-f]{12}$')"
check "hash: stable" "$h1" "$(bash "$apps/hash.sh")"
cp -r "$apps" "$work/copy"
printf '/* changed */\n' >> "$work/copy/src/gl.c"
check "hash: a changed fixture gives another tag" 1 "$([ "$(bash "$work/copy/hash.sh")" != "$h1" ] && echo 1 || echo 0)"
rm -rf "$work/copy" && cp -r "$apps" "$work/copy" && printf 'extra\n' >> "$work/copy/required.txt"
check "hash: a changed required list gives another tag" 1 "$([ "$(bash "$work/copy/hash.sh")" != "$h1" ] && echo 1 || echo 0)"

# build.sh: every required fixture, then the marker
bash "$apps/build.sh" "$work/built" >/dev/null 2>&1; rc=$?
check "build: exits 0" 0 "$rc"
missing=""
while IFS= read -r f; do [ -n "$f" ] && [ ! -e "$work/built/$f" ] && missing="$missing $f"; done < "$apps/required.txt"
check "build: every required fixture exists" "" "$missing"
check "build: writes the completion marker" 1 "$([ -f "$work/built/.complete" ] && echo 1 || echo 0)"
CC=false bash "$apps/build.sh" "$work/failed" >/dev/null 2>&1; rc=$?
check "build: a failing compiler exits non-zero" 1 "$([ "$rc" -ne 0 ] && echo 1 || echo 0)"
check "build: a failed build leaves no marker" 0 "$([ -f "$work/failed/.complete" ] && echo 1 || echo 0)"

# lib.sh: ensure_test_apps
ens() {  # ens <lib.sh> <preset-dir> -> "<shared> <bin-dir-is-preset>"
  ( unset TEST_APPS_BIN TEST_APPS_SHARED; [ -n "$2" ] && export TEST_APPS_BIN=$2
    # shellcheck disable=SC1090
    . "$1"; ensure_test_apps "$work/fb-$RANDOM" >/dev/null 2>&1
    echo "$TEST_APPS_SHARED $([ "$TEST_APPS_BIN" = "$2" ] && echo preset || echo other)" )
}
mkdir -p "$work/full" && : > "$work/full/.complete"
check "ensure: a complete preset dir is reused, nothing built" "1 preset" "$(ens "$apps/lib.sh" "$work/full")"
mkdir -p "$work/partial" && cp "$work/built/gl" "$work/built/clean" "$work/partial/"
check "ensure: gl and clean without the marker are a partial build: rebuilt elsewhere" "0 other" "$(ens "$apps/lib.sh" "$work/partial")"
check "ensure: no preset dir: built into the fallback" "0 other" "$(ens "$apps/lib.sh" "")"

# pull.sh against a fake docker
mkdir -p "$work/bin"
cat > "$work/bin/docker" <<'EOF'
#!/bin/sh
echo "$*" >> "$DOCKER_LOG"
case "$1" in
  pull) [ "${FAKE_PULL_FAIL:-0}" = 1 ] && exit 1; exit 0 ;;
  cp) cp -a "$FAKE_SRC"/. "$3" ;;
esac
exit 0
EOF
chmod +x "$work/bin/docker"
pull() {  # pull <outdir> [env...] -> exit status
  local out=$1; shift
  : > "$work/log"
  env PATH="$work/bin:$PATH" DOCKER_LOG="$work/log" FAKE_SRC="${FAKE_SRC:-$work/built}" "$@" bash "$apps/pull.sh" "$out" >/dev/null 2>&1; echo $?
}
check "pull: succeeds with a complete image" 0 "$(pull "$work/p1" GITHUB_REPOSITORY_OWNER=Kazam0180)"
check "pull: image name is lowercase owner, tag is the content hash" "pull -q ghcr.io/kazam0180/amcheck-test-apps:$h1" "$(grep '^pull' "$work/log")"
check "pull: the container is removed" 1 "$(grep -c '^rm -f' "$work/log")"
check "pull: writes the marker" 1 "$([ -f "$work/p1/.complete" ] && echo 1 || echo 0)"
check "pull: TEST_APPS_IMAGE and TEST_APPS_TAG override" "pull -q reg.example/x:v9" "$(pull "$work/p2" TEST_APPS_IMAGE=reg.example/x TEST_APPS_TAG=v9 >/dev/null; grep '^pull' "$work/log")"
check "pull: a missing image exits 1" 1 "$(pull "$work/p3" GITHUB_REPOSITORY_OWNER=o FAKE_PULL_FAIL=1)"
mkdir -p "$work/short"; cp -a "$work/built"/. "$work/short/"; rm -f "$work/short/vk" "$work/short/.complete"
check "pull: an image lacking a required fixture exits 1" 1 "$(FAKE_SRC=$work/short pull "$work/p4" GITHUB_REPOSITORY_OWNER=o)"
check "pull: ...and writes no marker" 0 "$([ -f "$work/p4/.complete" ] && echo 1 || echo 0)"

# planted: lib.sh without the marker rule reuses the partial dir, so the partial-dir case must fail
sed 's| \&\& \[ -f "\${TEST_APPS_BIN:-}/.complete" \]||' "$apps/lib.sh" > "$work/lib-planted.sh"
if cmp -s "$apps/lib.sh" "$work/lib-planted.sh"; then echo "FAIL planted: sed did not change lib.sh"; fail=1
else
  got=$(ens "$work/lib-planted.sh" "$work/partial")
  if [ "$got" = "0 other" ]; then echo "FAIL planted: the partial-dir case cannot fail"; fail=1; else echo "ok   planted: without the marker rule a partial dir is reused ($got)"; fi
fi

[ "$fail" -eq 0 ] && echo "all test-apps tests passed"
exit "$fail"
