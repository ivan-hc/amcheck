#!/usr/bin/env bash
# Run gate test scripts side by side and report each one.
# Usage: run-tests.sh [-j N] <test-script>...
# Each script runs in its own process with its output captured; when all are done the outputs are
# printed in the order given, each under a log group with its duration and exit status.
# Exit 0 only when every script exits 0. A script that cannot start counts as failed.
# The scripts must not share state: each test builds its own temp dir (mktemp) and its own
# docker container names, which is what the measure tests do.
set -uo pipefail
jobs=4
if [ "${1:-}" = -j ]; then jobs=${2:?-j needs a number}; shift 2; fi
[ "$#" -gt 0 ] || { echo "usage: run-tests.sh [-j N] <test-script>..." >&2; exit 2; }
out=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/run-tests.XXXXXX") || exit 1
trap 'rm -rf "$out"' EXIT

one() {  # one <index> <script>: run it, record status and seconds
  local i=$1 t=$2 start=$SECONDS rc
  bash "$t" > "$out/$i.log" 2>&1 < /dev/null
  rc=$?
  echo "$rc $((SECONDS - start))" > "$out/$i.rc"
}
export -f one
export out

i=0
for t in "$@"; do
  i=$((i + 1))
  printf '%s\0%s\0' "$i" "$t"
done | xargs -0 -n 2 -P "$jobs" bash -c 'one "$1" "$2"' _

fail=0
i=0
for t in "$@"; do
  i=$((i + 1))
  if [ -s "$out/$i.rc" ]; then read -r rc secs < "$out/$i.rc"; else rc=127; secs=0; fi
  echo "::group::$t (exit $rc, ${secs}s)"
  cat "$out/$i.log" 2>/dev/null
  echo "::endgroup::"
  if [ "$rc" -ne 0 ]; then echo "::error::$t failed (exit $rc)"; fail=1; fi
done
exit "$fail"
