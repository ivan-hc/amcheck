#!/usr/bin/env bash
# Tests for measure-gate.sh. Exit 0 only when every case matches.
# Usage: test-measure-gate.sh [path-to-gate-script]
set -uo pipefail

gate="${1:-$(dirname "$0")/measure-gate.sh}"
fail=0

expect() {  # expect <want> <mode> <run>
  local want="$1" got rc
  got=$(bash "$gate" "$2" "$3" 2>/dev/null); rc=$?
  if [[ "$rc" -ne 0 || "$got" != "$want" ]]; then
    echo "FAIL mode='$2' run='$3': want '$want', got '$got' rc=$rc"
    fail=1
  fi
}

expect_error() {  # expect_error <mode> <run>
  bash "$gate" "$1" "$2" >/dev/null 2>&1
  if [[ $? -ne 2 ]]; then
    echo "FAIL mode='$1' run='$2': want exit 2"
    fail=1
  fi
}

# auto: true exactly on multiples of 4 (both halves of the rule)
for run in 1 2 3 4 5 6 7 8 9 10 11 12; do
  if (( run % 4 == 0 )); then want=true; else want=false; fi
  expect "$want" auto "$run"
done
expect true "" 8        # empty mode is treated as auto
expect false "" 9
expect true always 1    # always ignores the run number
expect true always 3
expect false never 4    # never ignores the run number
expect false never 8

expect_error bogus 4    # unknown mode refused
expect_error auto ""    # missing run number refused
expect_error auto 12x   # non-numeric run number refused

if [[ "$fail" -eq 0 ]]; then echo "all measure-gate cases passed"; fi
exit "$fail"
