#!/usr/bin/env bash
# Tests for pull-requirement-images.sh. No docker: a fake docker logs its calls.
# Exit 0 only when all pass.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/pull-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }

mkdir -p "$work/bin"
cat > "$work/bin/docker" <<'EOF'
#!/bin/sh
echo "$*" >> "$DOCKER_LOG"
EOF
chmod +x "$work/bin/docker"

# the owner comes from the environment, not from the script: any name works
run() {  # run <env...> -> the logged docker calls
  : > "$work/log"
  env -i PATH="$work/bin:$PATH" DOCKER_LOG="$work/log" GITHUB_REPOSITORY_OWNER=SomeOrg "$@" \
    bash "$here/pull-requirement-images.sh" >/dev/null 2>&1 || return 1
  cat "$work/log"
}

all="$work/all"
out=$(run REQ_IMAGES_TAG=sha-abc) || check "script runs" "0" "$?"
{
  printf 'pull -q ghcr.io/someorg/amcheck-req-base:sha-abc\n'
  printf 'tag ghcr.io/someorg/amcheck-req-base:sha-abc amcheck-req-base:local\n'
  printf 'pull -q ghcr.io/someorg/amcheck-req-xvfb:sha-abc\n'
  printf 'tag ghcr.io/someorg/amcheck-req-xvfb:sha-abc amcheck-req-xvfb:local\n'
  printf 'pull -q ghcr.io/someorg/amcheck-req-gl:sha-abc\n'
  printf 'tag ghcr.io/someorg/amcheck-req-gl:sha-abc amcheck-req-gl:local\n'
  printf 'pull -q ghcr.io/someorg/amcheck-req-evidence:sha-abc\n'
  printf 'tag ghcr.io/someorg/amcheck-req-evidence:sha-abc amcheck-req-evidence:local\n'
} > "$all"
check "the owner from the env, four images pulled and retagged" "$(cat "$all")" "$out"

out=$(run) || true
check "empty tag means latest" "yes" "$(printf '%s\n' "$out" | grep -qx 'pull -q ghcr.io/someorg/amcheck-req-base:latest' && echo yes || echo no)"
out=$(run GITHUB_REPOSITORY_OWNER=MixedCase) || true
check "the owner is lowercased" "yes" "$(printf '%s\n' "$out" | grep -qx 'tag ghcr.io/mixedcase/amcheck-req-gl:latest amcheck-req-gl:local' && echo yes || echo no)"
out=$(run REQ_IMAGES=ghcr.io/someone/other) || true
check "REQ_IMAGES overrides the prefix" "yes" "$(printf '%s\n' "$out" | grep -qx 'tag ghcr.io/someone/other-gl:latest amcheck-req-gl:local' && echo yes || echo no)"

# no owner in the environment: refused, nothing hardcoded as a fallback
: > "$work/log"
env -i PATH="$work/bin:$PATH" DOCKER_LOG="$work/log" bash "$here/pull-requirement-images.sh" >/dev/null 2>&1; rc=$?
check "missing owner is refused" "1" "$rc"
check "nothing is pulled without an owner" "" "$(cat "$work/log")"

# a failing pull must stop the script (set -e), not continue to the next image
cat > "$work/bin/docker" <<'EOF'
#!/bin/sh
echo "$*" >> "$DOCKER_LOG"
case "$*" in pull*amcheck-req-gl:*) exit 1 ;; esac
EOF
chmod +x "$work/bin/docker"
: > "$work/log"
env -i PATH="$work/bin:$PATH" DOCKER_LOG="$work/log" GITHUB_REPOSITORY_OWNER=SomeOrg bash "$here/pull-requirement-images.sh" >/dev/null 2>&1; rc=$?
check "a failed pull fails the script" "1" "$rc"
check "the images after the failed one are not pulled" "no" "$(grep -q 'evidence' "$work/log" && echo yes || echo no)"

[ "$fail" -eq 0 ] && echo "all pull tests passed"
exit "$fail"
