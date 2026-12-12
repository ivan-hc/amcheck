#!/usr/bin/env bash
# Phase 4: pack the app files that write-back.sh changed into one tar.xz.
# Usage: pack-app-fields.sh <site-root> <results-dir> <out-dir>
#   <site-root>    a git checkout of the site repo, after write-back.sh ran
#   <results-dir> holds write-back.txt and excluded (from the sweep)
#   <out-dir>      receives pla-app-fields.tar.xz and manifest.txt
# Env: AM_SHA (the AM commit the sweep used), RUNNER_IMAGE (free text).
#
# The archive keeps the apps/<name> paths, so it unpacks over the site repo.
# The manifest is a separate file: unpacking it over the site would add it
# to the repo root. Exit 0 with no archive when no app file changed.
# Exit 1 when the archive fails verification (its members must be exactly
# the changed apps/ files, each recorded "written" in write-back.txt).
set -euo pipefail

if [ "$#" -ne 3 ]; then
  echo "usage: pack-app-fields.sh <site-root> <results-dir> <out-dir>" >&2
  exit 2
fi
site=$1 res=$2 out=$3
mkdir -p "$out"
site=$(cd "$site" && pwd) || exit 1
res=$(cd "$res" && pwd) || exit 1
out=$(cd "$out" && pwd) || exit 1
[ -d "$site/.git" ] || { echo "pack-app-fields: $site is not a git checkout" >&2; exit 1; }
[ -f "$res/write-back.txt" ] || { echo "pack-app-fields: no $res/write-back.txt (run write-back.sh first)" >&2; exit 1; }
mkdir -p "$out"

# changed app files: tracked files modified or new under apps/
changed=$(git -C "$site" status --porcelain -- apps | awk '$1 != "D" {print $2}' | sort -u)
count=$(printf '%s' "$changed" | grep -c . || true)

site_sha=$(git -C "$site" rev-parse HEAD)
utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)
manifest="$out/manifest.txt"
{
  echo "pla-app-fields manifest"
  echo "generated_utc: $utc"
  echo "am_sha: ${AM_SHA:-unknown}"
  echo "runner_image: ${RUNNER_IMAGE:-unknown}"
  echo "site_sha: $site_sha"
  echo "changed_files: $count"
  echo "--- write-back"
  cat "$res/write-back.txt"
  echo "--- excluded by the sweep (not tested, or blocklisted)"
  if [ -s "$res/excluded" ]; then cat "$res/excluded"; else echo "(none)"; fi
} > "$manifest"

if [ "$count" -eq 0 ]; then
  echo "pack-app-fields: no app file changed, no archive written" | tee -a "$manifest"
  exit 0
fi

# every changed file must have passed write-back: a "written" line for it
while IFS= read -r f; do
  name=${f#apps/}
  # exact field match: app names are not regular expressions (uhk.agent has a dot)
  if ! awk -v n="$name" '$1 == n && $2 == "written" {found=1} END {exit !found}' "$res/write-back.txt"; then
    echo "pack-app-fields: $f changed but write-back.txt has no 'written' line for it" >&2
    exit 1
  fi
done <<< "$changed"

# fixed mtime and owner: the same input gives the same bytes
epoch=$(git -C "$site" log -1 --format=%ct HEAD)
archive="$out/pla-app-fields.tar.xz"
# shellcheck disable=SC2086
printf '%s\n' "$changed" | tar --sort=name --owner=0 --group=0 --numeric-owner \
  --mtime="@$epoch" -C "$site" -T - -cf - | xz -T1 -9 > "$archive"

# verify: the members are exactly the changed files
want=$(printf '%s\n' "$changed" | sort)
got=$(tar -tJf "$archive" | sort)
if [ "$want" != "$got" ]; then
  echo "pack-app-fields: archive members differ from the changed files" >&2
  diff <(printf '%s\n' "$want") <(printf '%s\n' "$got") >&2 || true
  rm -f "$archive"
  exit 1
fi

echo "pack-app-fields: $count file(s) in $archive" | tee -a "$manifest"
sha256sum "$archive" | tee -a "$manifest"
