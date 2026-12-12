#!/usr/bin/env bash
# Requirements step for one app, with a time limit covering the whole step (requires-run.sh,
# then probe-run.sh when it applies). On expiry the app gets no requirements record: the output
# directory is emptied and requirements-timeout-<app> is written in its place. Its SIZE is not
# touched (measure-app.sh ran before this step), so the app stays sized.
# Usage: requirements-timed.sh <opt-root> <install-dir> <app> <gui yes|no> <out-dir> <limit-seconds>
# Exit 0 in every case that is not a usage error: a timeout or a failing check must not end the chunk.
# Env: REQ_SCRIPTS_DIR  directory of requires-run.sh and probe-run.sh (default: this directory; tests)
#      REQ_CLEAN_IMAGES images whose containers are removed on expiry (default: the requirement images;
#                       empty disables the cleanup, for tests without docker)
#      GITHUB_STEP_SUMMARY  summary file, when set
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
scripts=${REQ_SCRIPTS_DIR:-$here}

if [ "$#" -ne 6 ]; then
  echo "usage: requirements-timed.sh <opt-root> <install-dir> <app> <gui yes|no> <out-dir> <limit-seconds>" >&2
  exit 2
fi
root=$1 dir=$2 app=$3 gui=$4 out=$5 limit=$6
case "$limit" in ''|*[!0-9]*) echo "requirements-timed: limit must be whole seconds" >&2; exit 2 ;; esac
summary=${GITHUB_STEP_SUMMARY:-/dev/null}
start=$(date +%s)
remaining() { echo $(( limit - ($(date +%s) - start) )); }

# A child that hit the limit exits 124 (timeout) or 137 (killed after the grace period).
expired() {  # expired <status>
  [ "$1" -eq 124 ] || [ "$1" -eq 137 ]
}

expire() {  # expire <stage>
  local stage=$1 img ids
  echo "requirements timeout for $app during $stage after ${limit}s: no requirements record" | tee -a "$summary"
  # The step runs one app at a time on a disposable runner: any container still running from a
  # requirement image belongs to this app. Killing the client does not always stop its container.
  if command -v docker >/dev/null 2>&1; then
    for img in ${REQ_CLEAN_IMAGES-amcheck-req-base:local amcheck-req-xvfb:local amcheck-req-gl:local amcheck-req-fuse:local amcheck-req-evidence:local}; do
      ids=$(docker ps -q --filter "ancestor=$img" 2>/dev/null || true)
      # shellcheck disable=SC2086  # word splitting of the ids is intended
      [ -n "$ids" ] && docker rm -f $ids >/dev/null 2>&1 || true
    done
  fi
  rm -rf "$out" && mkdir -p "$out"
  : > "$out/requirements-timeout-$app"
  exit 0
}

mkdir -p "$out" || exit 1

left=$(remaining)
[ "$left" -gt 0 ] || expire "start"
timeout -k 30 "$left" bash "$scripts/requires-run.sh" "$root" "$dir" "$app" "$gui" "$out"
rc=$?
expired "$rc" && expire "requires-run"
[ "$rc" -eq 0 ] || echo "requirement check failed for $app, no requires record" | tee -a "$summary"

# the probe is a runtime check: skipped when ldd already found missing libraries (as before)
if [ "$gui" = yes ] && [ ! -e "$out/static-missing-$app" ]; then
  left=$(remaining)
  [ "$left" -gt 0 ] || expire "probe"
  timeout -k 30 "$left" bash "$scripts/probe-run.sh" "$root" "$dir" "$app" "$out"
  rc=$?
  expired "$rc" && expire "probe"
  [ "$rc" -eq 0 ] || echo "probe failed for $app, no probe record" | tee -a "$summary"
fi
exit 0
