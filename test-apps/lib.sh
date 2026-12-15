# shellcheck shell=bash
# Source this to get ensure_test_apps: reuse $TEST_APPS_BIN if complete, else build into a fallback dir.
ensure_test_apps() {  # ensure_test_apps <fallback-dir>
  # reused only when complete: build.sh and pull.sh write .complete last, after every required fixture
  if [ -n "${TEST_APPS_BIN:-}" ] && [ -f "${TEST_APPS_BIN:-}/.complete" ]; then
    TEST_APPS_SHARED=1
    export TEST_APPS_BIN TEST_APPS_SHARED
    return 0
  fi
  local fallback=${1:-}
  if [ -z "$fallback" ]; then
    echo "ensure_test_apps: fallback dir required when TEST_APPS_BIN is not populated" >&2
    return 1
  fi
  local here
  here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || return 1
  bash "$here/build.sh" "$fallback" || return 1
  TEST_APPS_BIN=$fallback
  TEST_APPS_SHARED=0
  export TEST_APPS_BIN TEST_APPS_SHARED
}
