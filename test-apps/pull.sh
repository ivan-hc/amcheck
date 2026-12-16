#!/usr/bin/env bash
# Pull the published test-apps image and copy the fixtures into <outdir>.
# Usage: bash test-apps/pull.sh <outdir>
# Env: TEST_APPS_IMAGE  image name (default ghcr.io/<owner>/amcheck-test-apps, owner from
#                       GITHUB_REPOSITORY_OWNER, lowercased)
#      TEST_APPS_TAG    tag (default: the content hash of the sources, hash.sh)
# Exit 1 when the image or the tag does not exist, or when a required fixture is missing:
# the caller decides what to do (the gate builds locally and says so).
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
[ "$#" -eq 1 ] || { echo "usage: bash test-apps/pull.sh <outdir>" >&2; exit 2; }
out=$1
if [ -n "${TEST_APPS_IMAGE:-}" ]; then
  image=$TEST_APPS_IMAGE
else
  owner=${GITHUB_REPOSITORY_OWNER:?the repository owner is not set (GITHUB_REPOSITORY_OWNER)}
  image=ghcr.io/$(printf '%s' "$owner" | tr '[:upper:]' '[:lower:]')/amcheck-test-apps
fi
tag=${TEST_APPS_TAG:-$(bash "$here/hash.sh")} || exit 1
ref=$image:$tag

docker pull -q "$ref" >/dev/null || { echo "pull: $ref is not available" >&2; exit 1; }
name=test-apps-$$
docker create --name "$name" "$ref" /none >/dev/null || { echo "pull: cannot create a container from $ref" >&2; exit 1; }
rm -rf "$out"; mkdir -p "$out" || { docker rm -f "$name" >/dev/null 2>&1; exit 1; }
docker cp "$name:/." "$out" >/dev/null; rc=$?
docker rm -f "$name" >/dev/null 2>&1
# docker cp of a container root brings its mount points and .dockerenv along
rm -rf "${out:?}/dev" "${out:?}/etc" "${out:?}/proc" "${out:?}/sys" "${out:?}/.dockerenv"
[ "$rc" -eq 0 ] || { echo "pull: copying out of $ref failed" >&2; exit 1; }

missing=""
while IFS= read -r f; do
  [ -n "$f" ] || continue
  [ -e "$out/$f" ] || missing="$missing $f"
done < "$here/required.txt"
if [ -n "$missing" ]; then
  echo "pull: $ref lacks:$missing" >&2
  exit 1
fi
: > "$out/.complete"
echo "pulled $ref"
