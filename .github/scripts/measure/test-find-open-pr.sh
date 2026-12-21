#!/usr/bin/env bash
# Tests for find-open-pr.sh. No network: a fake gh answers pr list/view from a
# JSON fixture (applying the --jq filter the script passes, with real jq) and
# api ref checks from a branch list. Exit 0 only when all pass.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/find-open-pr-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }

command -v jq >/dev/null || { echo "FAIL jq is required to run this test (the fake gh applies --jq with it)"; exit 1; }

mkdir -p "$work/bin"
cat > "$work/bin/gh" <<'EOF'
#!/bin/sh
echo "gh $*" >> "$GH_LOG"
if [ "$1" = pr ] && [ "$2" = list ]; then
  [ "${FAKE_LIST_FAIL:-0}" = 1 ] && exit 1
  shift 2; expr=""
  while [ $# -gt 0 ]; do [ "$1" = --jq ] && { shift; expr=$1; }; shift; done
  jq -r "$expr" "$FAKE_PRS"; exit $?
fi
if [ "$1" = pr ] && [ "$2" = view ]; then
  num=$3; shift 3; expr=""
  while [ $# -gt 0 ]; do [ "$1" = --jq ] && { shift; expr=$1; }; shift; done
  grep -Fxq "$num" "$FAKE_VIEW_FAIL" 2>/dev/null && exit 1
  obj=$(jq -c --argjson n "$num" '.[] | select(.number == $n)' "$FAKE_PRS")
  [ -n "$obj" ] || exit 1
  printf '%s\n' "$obj" | jq -r "$expr"; exit $?
fi
if [ "$1" = api ]; then
  ref=""
  for a in "$@"; do
    case "$a" in repos/*/git/ref/heads/*) ref=${a#repos/*/git/ref/heads/} ;; esac
  done
  [ -n "$ref" ] && grep -Fxq "$ref" "$FAKE_BRANCHES"
  exit $?
fi
echo "fake gh: unhandled call: $*" >&2; exit 1
EOF
chmod +x "$work/bin/gh"

# run_case <prs-json> <branches> <view-fail-numbers> [branch-prefix] -> stdout; rc in $rc
run_case() {
  printf '%s' "$1" > "$work/prs.json"
  printf '%s\n' $2 > "$work/branches"   # word-split is the point: one branch per line
  printf '%s\n' $3 > "$work/view-fail"
  : > "$work/log"
  env -i PATH="$work/bin:$PATH" HOME="$work" GH_LOG="$work/log" \
    FAKE_PRS="$work/prs.json" FAKE_BRANCHES="$work/branches" FAKE_VIEW_FAIL="$work/view-fail" \
    bash "$here/find-open-pr.sh" example/site ${4:+"$4"} 2> "$work/err"
  rc=$?
}

both='amcheck/size-requirements-3-1 amcheck/size-requirements-9-1'
prs='[
  {"number":9,"headRefName":"amcheck/size-requirements-9-1","isCrossRepository":false,"mergeable":"MERGEABLE"},
  {"number":4,"headRefName":"amcheck/size-requirements-4-1","isCrossRepository":true,"mergeable":"MERGEABLE"},
  {"number":2,"headRefName":"someone/branch","isCrossRepository":false,"mergeable":"MERGEABLE"},
  {"number":3,"headRefName":"amcheck/size-requirements-3-1","isCrossRepository":false,"mergeable":"MERGEABLE"}
]'

run_case "$prs" "$both" "" > "$work/out"; out=$(cat "$work/out")
check "oldest same-repo AMCHECK PR wins (cross-repo and foreign heads ignored)" \
  "$(printf '3\tamcheck/size-requirements-3-1')" "$out"
check "clean run exits 0" "0" "$rc"

run_case '[]' "" "" > "$work/out"; out=$(cat "$work/out")
check "no open PRs at all: empty result (caller opens a new PR)" "" "$out"
check "no open PRs exits 0" "0" "$rc"

run_case "$prs" "amcheck/size-requirements-9-1" "" > "$work/out"; out=$(cat "$work/out")
check "oldest head branch deleted: next candidate wins" \
  "$(printf '9\tamcheck/size-requirements-9-1')" "$out"
check "skipped PR is explained on stderr" "yes" \
  "$(grep -q 'skipping PR #3: head branch' "$work/err" && echo yes || echo no)"

conflicting='[
  {"number":3,"headRefName":"amcheck/size-requirements-3-1","isCrossRepository":false,"mergeable":"CONFLICTING"},
  {"number":9,"headRefName":"amcheck/size-requirements-9-1","isCrossRepository":false,"mergeable":"MERGEABLE"}
]'
run_case "$conflicting" "$both" "" > "$work/out"; out=$(cat "$work/out")
check "conflicting oldest PR is skipped for a mergeable one" \
  "$(printf '9\tamcheck/size-requirements-9-1')" "$out"

unknown='[
  {"number":3,"headRefName":"amcheck/size-requirements-3-1","isCrossRepository":false,"mergeable":"UNKNOWN"},
  {"number":9,"headRefName":"amcheck/size-requirements-9-1","isCrossRepository":false,"mergeable":"MERGEABLE"}
]'
run_case "$unknown" "$both" "" > "$work/out"; out=$(cat "$work/out")
check "UNKNOWN mergeable (still computing) is usable, not skipped" \
  "$(printf '3\tamcheck/size-requirements-3-1')" "$out"

run_case "$prs" "$both" "3" > "$work/out"; out=$(cat "$work/out")
check "mergeable lookup failing for the oldest PR: next candidate wins" \
  "$(printf '9\tamcheck/size-requirements-9-1')" "$out"

run_case "$conflicting" "" "" > "$work/out"; out=$(cat "$work/out")
check "every candidate unusable (one gone, one conflicting): empty result" "" "$out"

# a head name that is not one this job generates is never returned (it reaches a checkout ref and a push)
evil='[
  {"number":3,"headRefName":"amcheck/size-requirements-1-1; touch x","isCrossRepository":false,"mergeable":"MERGEABLE"},
  {"number":5,"headRefName":"amcheck/size-requirements-$(id)","isCrossRepository":false,"mergeable":"MERGEABLE"},
  {"number":7,"headRefName":"amcheck/size-requirements-7-1","isCrossRepository":false,"mergeable":"MERGEABLE"}
]'
run_case "$evil" "amcheck/size-requirements-7-1" "" > "$work/out"; out=$(cat "$work/out")
check "hostile head names are skipped, the clean one wins" "$(printf '7\tamcheck/size-requirements-7-1')" "$out"
# planted: without the name check the first hostile name would be returned
sed '/grep -Eq/,/^  fi$/d' "$here/find-open-pr.sh" > "$work/planted.sh"
if cmp -s "$here/find-open-pr.sh" "$work/planted.sh"; then echo "FAIL planted: sed changed nothing"; fail=1
else
  printf '%s' "$evil" > "$work/prs.json"; printf '%s\n' "amcheck/size-requirements-1-1; touch x" > "$work/branches"
  got=$(env -i PATH="$work/bin:$PATH" HOME="$work" SITE_REPO=example/site GH_LOG="$work/log" FAKE_PRS="$work/prs.json" FAKE_BRANCHES="$work/branches" FAKE_VIEW_FAIL=/dev/null bash "$work/planted.sh" 2>/dev/null)
  case "$got" in *touch*) echo "ok   planted: without the name check a hostile name is returned" ;; *) echo "FAIL planted: not caught ($got)"; fail=1 ;; esac
fi

# a failing pr list must fail loudly: silently opening a duplicate PR is worse
printf '%s' "$prs" > "$work/prs.json"; : > "$work/branches"; : > "$work/view-fail"; : > "$work/log"
out=$(env -i PATH="$work/bin:$PATH" HOME="$work" GH_LOG="$work/log" \
  FAKE_PRS="$work/prs.json" FAKE_BRANCHES="$work/branches" FAKE_VIEW_FAIL="$work/view-fail" FAKE_LIST_FAIL=1 \
  bash "$here/find-open-pr.sh" example/site 2>/dev/null)
check "pr list failure exits non-zero rather than reporting 'no PR'" "1" "$([ $? -ne 0 ] && echo 1 || echo 0)"
check "pr list failure prints nothing to reuse" "" "$out"

# the repo is an argument and is never hardcoded
out=$(env -i PATH="$work/bin:$PATH" HOME="$work" GH_LOG="$work/log" \
  FAKE_PRS="$work/prs.json" FAKE_BRANCHES="$work/branches" FAKE_VIEW_FAIL="$work/view-fail" \
  bash "$here/find-open-pr.sh" 2>/dev/null)
check "missing repo argument is refused" "1" "$([ $? -ne 0 ] && echo 1 || echo 0)"

# the prefix selects which branch family is reused (the site PRs vs the WM list PRs)
wm_prs='[
  {"number":7,"headRefName":"amcheck/wm-class-7-1","isCrossRepository":false,"mergeable":"MERGEABLE"},
  {"number":3,"headRefName":"amcheck/size-requirements-3-1","isCrossRepository":false,"mergeable":"MERGEABLE"}
]'
run_case "$wm_prs" "amcheck/wm-class-7-1 amcheck/size-requirements-3-1" "" amcheck/wm-class- > "$work/out"; out=$(cat "$work/out")
check "a prefix selects only its own branch family" "$(printf '7\tamcheck/wm-class-7-1')" "$out"
run_case "$wm_prs" "amcheck/wm-class-7-1 amcheck/size-requirements-3-1" "" > "$work/out"; out=$(cat "$work/out")
check "the default prefix selects the site PRs" "$(printf '3\tamcheck/size-requirements-3-1')" "$out"

[ "$fail" -eq 0 ] && echo "all find-open-pr tests passed"
exit "$fail"
