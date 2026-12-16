#!/usr/bin/env bash
# Find the oldest open site PR that this run can append its commit to, instead
# of opening a new PR. Prints "<number><tab><head-branch>" for the first usable
# candidate, or nothing when there is none; the caller then opens a new PR.
# Candidates are open PRs against main whose head is a same-repo branch this
# job created (amcheck/size-requirements-*). A candidate is skipped when its
# head branch no longer exists or it conflicts with main: either would strand
# the appended commit, so falling back to a fresh PR from main is safer.
# Diagnostics go to stderr; stdout is the machine-readable result.
# Usage: find-open-pr.sh
# Env: SITE_REPO   site repo as "owner/name" (required)
#      GH_TOKEN    token gh uses (set by the caller)
set -euo pipefail

repo=${SITE_REPO:?SITE_REPO is not set}

candidates=$(gh pr list --repo "$repo" --base main --state open --limit 100 \
  --json number,headRefName,isCrossRepository \
  --jq '[.[] | select(.isCrossRepository == false)
          | select(.headRefName | startswith("amcheck/size-requirements-"))]
         | sort_by(.number) | .[] | [.number, .headRefName] | @tsv')

while IFS=$'\t' read -r number head; do
  [ -n "$number" ] || continue
  # The name ends up in a checkout ref and a push target: accept only what this job generates
  # (amcheck/size-requirements-<run>-<attempt>), nothing a PR author could shape.
  if ! printf '%s' "$head" | grep -Eq '^amcheck/size-requirements-[0-9]+-[0-9]+$'; then
    echo "skipping PR #$number: head branch name $head is not one this job creates" >&2
    continue
  fi
  # Head branch deleted under a still-open PR: nothing to check out or push to.
  if ! gh api --silent "repos/$repo/git/ref/heads/$head" >/dev/null 2>&1; then
    echo "skipping PR #$number: head branch $head is gone" >&2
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
