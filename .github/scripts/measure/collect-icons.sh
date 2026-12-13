#!/usr/bin/env bash
# Phase 5: collect the icon of every app measured in this run and add it to the site
# checkout when the site has no icon for that app.
# Usage: collect-icons.sh <icons-root> <site-root> <out-dir>
#   <icons-root>  per-app directories from the chunk runs: <icons-root>/<app>/<files>
#   <site-root>   a git checkout of the site repo (its icons/ is checked)
#   <out-dir>     receives the new PNGs as icons/<app>.png and a manifest
# Env: MAGICK (default: magick, then convert) - ImageMagick 7 or 6.
#
# Rules:
#   - an app whose icons/<app>.png already exists on the site is left alone
#   - the icon file named exactly after the app is preferred (the one the
#     .desktop launcher references), else the largest image by pixel area
#   - the result is a PNG that fits in 128x128 (site rule: 128x128 or smaller),
#     aspect kept; an icon smaller than the box is upscaled to fill it, and
#     an SVG is rendered at 128 instead of being a bitmap upscale
#   - an app without a usable icon is reported in the manifest, not failed
# Exit 0 unless the arguments or the site checkout are wrong.
set -uo pipefail

if [ "$#" -ne 3 ]; then
  echo "usage: collect-icons.sh <icons-root> <site-root> <out-dir>" >&2
  exit 2
fi
icons_root=$1 site=$2 out=$3
[ -d "$icons_root" ] || { echo "collect-icons: no icons dir $icons_root" >&2; exit 1; }
[ -d "$site/icons" ] || { echo "collect-icons: no $site/icons (not a site checkout?)" >&2; exit 1; }
mkdir -p "$out/icons" || exit 1

if [ -z "${MAGICK:-}" ]; then
  if command -v magick >/dev/null 2>&1; then MAGICK=magick
  elif command -v convert >/dev/null 2>&1; then MAGICK=convert
  else
    echo "collect-icons: ImageMagick not found (install imagemagick)" >&2
    exit 1
  fi
fi
# ImageMagick 6 has no "magick" driver for the subcommands
if [ "$MAGICK" = magick ]; then IDENTIFY="$MAGICK identify"; else IDENTIFY=identify; fi

manifest="$out/icons.txt"
: > "$manifest"
added=0 kept=0 skipped=0

# What to hand to ImageMagick for a file. Extensionless icons are common (AM
# stores .DirIcon as icons/<app>), and an SVG that starts with an XML comment
# or prolog is not detected from its content: name the format explicitly then.
input_spec() {  # input_spec <file>
  local f=$1
  if $IDENTIFY "${f}[0]" >/dev/null 2>&1; then printf '%s\n' "$f"; return; fi
  if head -c 4096 "$f" 2>/dev/null | grep -q '<svg'; then printf 'svg:%s\n' "$f"; return; fi
  printf '%s\n' "$f"
}

# pixel area of an image, 0 when it cannot be read
area() {  # area <input-spec>
  local dims w h
  dims=$($IDENTIFY -format '%w %h' "${1}[0]" 2>/dev/null) || { echo 0; return; }
  read -r w h <<< "$dims"
  case "$w$h" in *[!0-9]*|'') echo 0; return ;; esac
  echo $((w * h))
}

for dir in "$icons_root"/*/; do
  [ -d "$dir" ] || continue
  app=$(basename "$dir")
  # the site icon name is the app name, all lowercase
  name=$(printf '%s' "$app" | tr '[:upper:]' '[:lower:]')
  if [ -e "$site/icons/$name.png" ]; then
    echo "$app kept: site already has icons/$name.png" >> "$manifest"
    kept=$((kept + 1))
    continue
  fi
  # candidates: regular files and symlinks to them, hidden files excluded
  best="" best_area=0
  for f in "$dir"/*; do
    [ -e "$f" ] || continue
    [ -f "$f" ] || continue
    a=$(area "$(input_spec "$f")")
    [ "$a" -gt 0 ] || continue
    if [ "$(basename "$f")" = "$app" ]; then
      best=$f; best_area=$a
      break
    fi
    if [ "$a" -gt "$best_area" ]; then best=$f; best_area=$a; fi
  done
  if [ -z "$best" ]; then
    echo "$app skipped: no readable image in $dir" >> "$manifest"
    skipped=$((skipped + 1))
    continue
  fi
  tmp="$out/icons/.$name.png.tmp"
  # -resize 128x128 keeps aspect and fits the box either way: larger icons
  # shrink, smaller ones upscale to touch the box. An SVG is rendered at
  # density first, so a small SVG is drawn at 128, not bitmap-upscaled.
  spec=$(input_spec "$best")
  rc=0
  if [ "${spec#svg:}" != "$spec" ] || head -c 4096 "$best" 2>/dev/null | grep -q '<svg'; then
    "$MAGICK" -density 256 "$spec[0]" -resize '128x128' -strip "PNG32:$tmp" 2>>"$out/icons.log" || rc=$?
  else
    "$MAGICK" "$spec[0]" -resize '128x128' -strip "PNG32:$tmp" 2>>"$out/icons.log" || rc=$?
  fi
  if [ "$rc" -ne 0 ]; then
    echo "$app skipped: conversion failed ($(basename "$best"))" >> "$manifest"
    rm -f "$tmp"
    skipped=$((skipped + 1))
    continue
  fi
  # Guard: the site rule is 128x128 or smaller. Check the written file, not the command.
  dims=$($IDENTIFY -format '%w %h' "${tmp}[0]" 2>/dev/null)
  read -r w h <<< "$dims"
  if [ -z "${w:-}" ] || [ "${w:-0}" -gt 128 ] || [ "${h:-0}" -gt 128 ]; then
    echo "$app skipped: conversion produced ${dims:-no readable PNG}, not 128x128 or smaller" >> "$manifest"
    rm -f "$tmp"
    skipped=$((skipped + 1))
    continue
  fi
  mv "$tmp" "$out/icons/$name.png" || { echo "$app skipped: cannot write icons/$name.png" >> "$manifest"; skipped=$((skipped + 1)); continue; }
  echo "$app added: icons/$name.png from $(basename "$best")" >> "$manifest"
  added=$((added + 1))
done

echo "collect-icons: $added added, $kept kept, $skipped skipped" | tee -a "$manifest"
cat "$manifest"
