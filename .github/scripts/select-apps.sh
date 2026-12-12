#!/usr/bin/env bash
# Choose the apps for one sweep run. Prints them, one per line, sorted (C locale).
# Usage: select-apps.sh <appslist> <tested> <sized> <excluded> <measure yes|no>
#   measure no : every app not in <tested>. Installs only; the original rule.
#   measure yes: every app not in <sized> and not in <excluded>. An app is
#                sized once a measured run wrote its size record. Apps tested
#                without measurement stay in the pool until they are sized.
# A missing list file counts as empty. Excluded apps are left out of the measured
# pool: they fail or are blocklisted and would never be sized, so the pool would
# never empty. retest_excluded covers them.
set -euo pipefail
export LC_ALL=C
if [ "$#" -ne 5 ]; then
  echo "usage: select-apps.sh <appslist> <tested> <sized> <excluded> <measure yes|no>" >&2
  exit 2
fi
appslist=$1 tested=$2 sized=$3 excluded=$4 mode=$5

uniq_list() { if [ -f "$1" ]; then sort -u "$1"; fi; }
sorted_apps=$(sort -u "$appslist")
case "$mode" in
  no)
    done_list=$(mktemp); trap 'rm -f "$done_list"' EXIT
    uniq_list "$tested" > "$done_list"
    comm -23 <(printf '%s\n' "$sorted_apps") "$done_list"
    ;;
  yes)
    done_list=$(mktemp); trap 'rm -f "$done_list"' EXIT
    { uniq_list "$sized"; uniq_list "$excluded"; } | sort -u > "$done_list"
    comm -23 <(printf '%s\n' "$sorted_apps") "$done_list"
    ;;
  *)
    echo "select-apps: measure must be yes or no, got '$mode'" >&2
    exit 2
    ;;
esac
