#!/usr/bin/env bash
# Find the oldest open PR that this run can append its commit to, instead of
# opening a new PR. Prints "<number><tab><head-branch>" for the first usable
# candidate, or nothing when there is none; the caller then opens a new PR.
# Candidates are open PRs against main whose head is a same-repo branch this
# job created (the given prefix). A candidate is skipped when its head branch
# no longer exists or it conflicts with main: either would strand the
# appended commit, so falling back to a fresh PR from main is safer.
# Diagnostics go to stderr; stdout is the machine-readable result.
# Usage: find-open-pr.sh <repo> [branch-prefix]
#   repo           "owner/name" of the repository holding the PRs (required)
#   branch-prefix  prefix of the head branches to reuse
#                  (default: amcheck/size-requirements-)
# Env: GH_TOKEN   token gh uses (set by the caller)
set -euo pipefail

# The repo is an argument; SITE_REPO is accepted for older callers. Never hardcoded.
repo=${1:-${SITE_REPO:-}}
[ -n "$repo" ] || { echo "usage: find-open-pr.sh <repo> [branch-prefix]" >&2; exit 2; }
prefix=${2:-amcheck/size-requirements-}
case "$prefix" in
  ''|*[!A-Za-z0-9/_-]*) echo "find-open-pr: invalid branch prefix '$prefix'" >&2; exit 2 ;;
esac

candidates=$(gh pr list --repo "$repo" --base main --state open --limit 100 \
  --json number,headRefName,isCrossRepository \
  --jq "[.[] | select(.isCrossRepository == false)
          | select(.headRefName | startswith(\"$prefix\"))]
         | sort_by(.number) | .[] | [.number, .headRefName] | @tsv")

while IFS=$'\t' read -r number head; do
  [ -n "$number" ] || continue
  # Head branch deleted under a still-open PR: nothing to check out or push to.
  if ! gh api --silent "repos/$repo/git/ref/heads/$head" >/dev/null 2>&1; then
    echo "skipping PR #$number: head branch $head is gone" >&2
    continue
  fi
  # a head name that is not one this job generates is never returned:
  # it reaches a checkout ref and a push, so anything else is refused
  if ! printf '%s\n' "$head" | grep -Eq "^${prefix}[0-9]+-[0-9]+$"; then
    echo "skipping PR #$number: unexpected head name $head" >&2
    continue
  fi
  if ! mergeable=$(gh pr view "$number" --repo "$repo" --json mergeable --jq .mergeable 2>/dev/null); then
    echo "skipping PR #$number: mergeable state unavailable" >&2
    continue
  fi
  if [ "$mergeable" = CONFLICTING ]; then
    echo "skipping PR #$number: conflicts with main" >&2
    continue
  fi
  printf '%s\t%s\n' "$number" "$head"
  exit 0
done <<< "$candidates"
