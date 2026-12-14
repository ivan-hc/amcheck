#!/usr/bin/env bash
# Phase 3: write measured SIZE and REQUIRES into the site's app files.
# Usage: write-back.sh <site-root> <results-dir>
#   <results-dir> holds the aggregated files from aggregate-results.sh:
#     sizes, requires-raw, probes.
# Writes <results-dir>/write-back.txt, one line per app:
#   <app> written size=<..> requires=<..>
#   <app> rejected: <reason>      the file was restored from its backup
#   <app> skipped: <reason>       nothing was measured for it, or no file
# Each written file must pass the site's own validate-apps, and its
# convert-app JSON must carry the values written. Otherwise it is restored.
#
# Env: SITE_TOOL_IMAGE  (default registry.gitlab.com/kazam0180/pla-site-tool@sha256:9023cf7721922b7640da1cbd65f9777bf98a1192c37de4e821b788e4df72ada6)
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=fields.sh
. "$here/fields.sh"
# shellcheck source=skip-list.sh
. "$here/skip-list.sh"
# apps listed here keep their hand-set REQUIRES (REQ_SKIP_FILE overrides the list: tests)
SKIP_LIST=${REQ_SKIP_FILE:-$here/../../amcheck-requirements-skip.txt}
skip_list_check "$SKIP_LIST" || { echo "write-back: bad requirements skip list $SKIP_LIST" >&2; exit 1; }

if [ "$#" -ne 2 ] && [ "$#" -ne 3 ]; then
  echo "usage: write-back.sh <site-root> <results-dir> [run-apps-file]" >&2
  exit 2
fi
site=$1 res=$2
# docker -v needs absolute paths: a relative "site" would name a volume
site=$(cd "$site" && pwd) || exit 1
res=$(cd "$res" && pwd) || exit 1
apps_dir="$site/apps"
[ -d "$apps_dir" ] || { echo "write-back: no $apps_dir" >&2; exit 1; }
image=${SITE_TOOL_IMAGE:-registry.gitlab.com/kazam0180/pla-site-tool@sha256:9023cf7721922b7640da1cbd65f9777bf98a1192c37de4e821b788e4df72ada6}
manifest="$res/write-back.txt"
: > "$manifest"

work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/write-back.XXXXXX") || exit 1
cleanup() {
  docker run --rm -v "$work":/w --entrypoint sh "$image" -c 'rm -rf /w/* /w/.[!.]* 2>/dev/null' >/dev/null 2>&1 || true
  rm -rf "$work" 2>/dev/null || true
}
trap cleanup EXIT
mkdir -p "$work/orig" "$work/json" "$work/log"

line_for() {  # line_for <file> <app> -> the rest of the line after the app name
  local f=$1 a=$2
  [ -f "$f" ] || return 1
  awk -v a="$a" '$1 == a { sub(/^[^ ]+ ?/, ""); print; found=1; exit } END { exit !found }' "$f"
}

# Optional third argument: the apps measured in this run (results/run-apps). Only
# those are written, so the archive holds this run's changes and nothing else.
# Without it every measured app in the results is written (cumulative).
run_filter=${3:-}
if [ -n "$run_filter" ]; then
  [ -f "$run_filter" ] || { echo "write-back: no run-apps file $run_filter" >&2; exit 1; }
  run_filter=$(cd "$(dirname "$run_filter")" && pwd)/$(basename "$run_filter")
fi
apps=$( { awk '{print $1}' "$res/sizes" 2>/dev/null; awk '{print $1}' "$res/requires-raw" 2>/dev/null; } | sort -u)
if [ -n "$run_filter" ]; then
  apps=$(printf '%s\n' $apps | grep -Fxf "$run_filter" || true)
fi
[ -n "$apps" ] || { echo "write-back: nothing measured in $res" | tee -a "$manifest"; exit 0; }

declare -A size_val req_words written
for app in $apps; do
  file="$apps_dir/$app"
  if [ ! -f "$file" ]; then
    echo "$app skipped: no app file $file" >> "$manifest"; continue
  fi
  rec=$(line_for "$res/sizes" "$app" || true)
  if [ -n "$rec" ]; then
    size_val[$app]=$(size_field "$rec" || true)
  fi
  raw=$(line_for "$res/requires-raw" "$app" || true)
  if requirements_skipped "$app" "$SKIP_LIST"; then
    echo "$app kept: listed in the requirements skip list, REQUIRES left as it is" >> "$manifest"
  elif [ -n "$raw" ] || awk -v a="$app" '$1 == a {found=1} END {exit !found}' "$res/requires-raw" 2>/dev/null; then
    tr ' ' '\n' <<< "$raw" | grep -v '^$' > "$work/raw-$app" || true
    probe=$(line_for "$res/probes" "$app" || true)
    # static evidence rule (fields.sh): a no or unknown verdict with the library named and shipped
    ev=$(line_for "$res/evidence" "$app" || true)
    probe_out=$(assume_from_evidence "$probe" "$ev")
    probe=$(printf '%s\n' "$probe_out" | sed -n '1p')
    printf '%s\n' "$probe_out" | tail -n +2 | while IFS= read -r reason; do
      [ -n "$reason" ] && echo "$app $reason" >> "$manifest"
    done
    fuse=$(_field_value fuse2 "${rec:-}" || echo no)
    ldd_missing=no
    if [ -f "$res/static-missing" ] && grep -Fqx "$app" "$res/static-missing"; then ldd_missing=yes; fi
    # words already on the site line: a versioned OpenGL_*/Vulkan_* there is kept (fields.sh)
    existing=$(sed -n 's/^# REQUIRES: //p' "$file" | head -n 1)
    req_words[$app]=$(requires_words "$work/raw-$app" "$probe" "$fuse" "$ldd_missing" "$existing")
  fi
  # KIND is written like SIZE: from the measurement, no run of the app needed. "unknown" is never
  # written. The record stores in-kind spaces as underscores and multiple kinds joined by "+"
  # (measure-app.sh). The convert check below
  # compares SIZE and REQUIRES only; the pinned site tool ignores KIND in its JSON, so the line is
  # kept in the site file and takes effect when a site tool that reads it is pinned.
  kind_val=""
  if [ -n "$rec" ]; then
    kind_raw=$(_field_value kind "$rec" || true)
    if [ -n "$kind_raw" ] && [ "$kind_raw" != unknown ]; then kind_val=$(printf '%s' "$kind_raw" | sed 's/+/, /g; s/_/ /g'); fi
  fi
  cp "$file" "$work/orig/$app"
  args=()
  [ -n "$kind_val" ] && args+=(--kind "$kind_val")
  [ -n "${size_val[$app]:-}" ] && args+=(--size "${size_val[$app]}")
  [ -n "${req_words[$app]+x}" ] && args+=(--requires "${req_words[$app]}")
  if [ "${#args[@]}" -eq 0 ]; then
    echo "$app skipped: nothing measured to write" >> "$manifest"; continue
  fi
  if bash "$here/write-app-fields.sh" "$file" "${args[@]}" 2> "$work/log/write-$app.txt"; then
    written[$app]=1
  else
    cp "$work/orig/$app" "$file"
    echo "$app rejected: write-app-fields failed: $(head -c 200 "$work/log/write-$app.txt")" >> "$manifest"
  fi
done

# One container run checks every written file: validate-apps and convert-app.
# Run as root; /site is the working copy, so convert-app's output goes to /out.
if [ "${#written[@]}" -gt 0 ]; then
  names=$(printf '%s\n' "${!written[@]}" | sort | paste -sd' ' -)
  docker run --rm -e APPS="$names" -v "$site":/site -v "$work":/out -w /site --entrypoint sh "$image" -c '
    mkdir -p /out/json /out/log
    for f in $APPS; do
      if pla-site-tool -i "apps/$f" validate-apps > "/out/log/validate-$f.txt" 2>&1; then
        echo "validate $f ok"
      else
        echo "validate $f fail"
      fi
      pla-site-tool -i "apps/$f" -o /out/json convert-app > "/out/log/convert-$f.txt" 2>&1 || echo "convert $f fail"
    done' > "$work/check.txt" 2>&1 || true

  for app in "${!written[@]}"; do
    reason=""
    if ! grep -Fqx "validate $app ok" "$work/check.txt"; then
      reason="validate-apps: $(grep -v '^$' "$work/log/validate-$app.txt" 2>/dev/null | tail -n 3 | tr '\n' ' ')"
    elif [ ! -s "$work/json/$app.json" ]; then
      reason="convert-app produced no JSON"
    else
      if [ -n "${size_val[$app]:-}" ]; then
        read -r d i <<< "${size_val[$app]}"
        if [ -n "${i:-}" ]; then want_size=$(jq -cnS --arg d "$d" --arg i "$i" '{dload:($d|tonumber),install:($i|tonumber)}')
        else want_size=$(jq -cnS --arg d "$d" '{dload:($d|tonumber)}'); fi
        got_size=$(jq -cS '.size // null' "$work/json/$app.json")
        [ "$want_size" = "$got_size" ] || reason="size: wrote $want_size, json has $got_size"
      fi
      if [ -z "$reason" ] && [ -n "${req_words[$app]+x}" ]; then
        # shellcheck disable=SC2086
        want_req=$(jq -cn --args '$ARGS.positional' ${req_words[$app]})
        got_req=$(jq -c '.requires // []' "$work/json/$app.json")
        [ "$want_req" = "$got_req" ] || reason="requires: wrote $want_req, json has $got_req"
      fi
    fi
    if [ -n "$reason" ]; then
      cp "$work/orig/$app" "$apps_dir/$app"
      echo "$app rejected: $reason" >> "$manifest"
    else
      req_shown="-"
      [ -n "${req_words[$app]+x}" ] && req_shown="[${req_words[$app]}]"
      echo "$app written size=${size_val[$app]:--} requires=$req_shown" >> "$manifest"
    fi
  done
fi
sort -o "$manifest" "$manifest"
cat "$manifest"
