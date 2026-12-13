#!/usr/bin/env bash
# Tests for collect-icons.sh. Needs ImageMagick (magick or convert). Exit 0 only when all pass.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/icons-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }

if command -v magick >/dev/null 2>&1; then M=magick; elif command -v convert >/dev/null 2>&1; then M=convert; else
  echo "skip: ImageMagick not installed"; exit 0
fi

# width/height of a PNG
dims() {
  if [ "$M" = magick ]; then $M identify -format '%wx%h' "$1[0]" 2>/dev/null
  else identify -format '%wx%h' "$1[0]" 2>/dev/null; fi
}

# a site checkout with one existing icon
site="$work/site"; mkdir -p "$site/icons"
$M -size 64x64 xc:red "png:$site/icons/has-icon.png"

# extracted icons, per app
ic="$work/icons"
mkdir -p "$ic/has-icon" "$ic/no-icon" "$ic/big" "$ic/small" "$ic/multi" "$ic/xpm" "$ic/svg" "$ic/junk" "$ic/smallsvg"
$M -size 32x32 xc:blue "png:$ic/has-icon/has-icon"               # site already has one: kept
$M -size 300x150 xc:green "png:$ic/big/big"                      # too wide: shrunk to fit 128x128
$M -size 48x48 xc:purple "png:$ic/small/small"                   # smaller than 128x128: upscaled to fit
$M -size 160x80 xc:black "png:$ic/multi/multi"                   # file named after the app...
$M -size 300x300 xc:white "png:$ic/multi/extra.png"              # ...wins over a larger extra
{ printf '/* XPM */\nstatic char *x[] = {\n"150 150 1 1",\n"a c #ff0000",\n'
  row=$(printf 'a%.0s' $(seq 1 150))
  for i in $(seq 1 149); do printf '"%s",\n' "$row"; done
  printf '"%s"};\n' "$row"; } > "$ic/xpm/xpm.xpm"               # non-png input
# an extensionless SVG that starts with an XML comment, like craft-port's icon:
# content sniffing fails, so the script must name the format itself
printf '<!-- SPDX-License-Identifier: GPL-3.0-or-later -->\n<svg xmlns="http://www.w3.org/2000/svg" width="128" height="128" viewBox="0 0 128 128"><rect x="8" y="8" width="112" height="112" fill="#3366cc"/></svg>\n' > "$ic/svg/svg"
printf '<svg xmlns="http://www.w3.org/2000/svg" width="48" height="48" viewBox="0 0 48 48"><rect x="4" y="4" width="40" height="40" fill="#cc6633"/></svg>\n' > "$ic/smallsvg/smallsvg"  # small SVG: rendered at 128
printf 'not an image\n' > "$ic/junk/junk"                        # unreadable as an image

svg_expected="no"
if command -v rsvg-convert >/dev/null 2>&1; then svg_expected="128x128"; fi

out="$work/out"
MAGICK=$M bash "$here/collect-icons.sh" "$ic" "$site" "$out" > "$work/log.txt" 2>&1; rc=$?
check "exit 0 with one unreadable icon" "0" "$rc"
check "existing site icon is not touched" "no" "$(test -f "$out/icons/has-icon.png" && echo yes || echo no)"
check "oversized icon fits 128x128" "128x64" "$(dims "$out/icons/big.png")"
check "icon smaller than 128x128 is upscaled to fit" "128x128" "$(dims "$out/icons/small.png")"
check "file named after the app wins over a larger extra" "128x64" "$(dims "$out/icons/multi.png")"
check "xpm input becomes a png" "128x128" "$(dims "$out/icons/xpm.png")"
check "svg input becomes a png (rsvg delegate)" "$svg_expected" "$(if [ -f "$out/icons/svg.png" ]; then dims "$out/icons/svg.png"; else echo no; fi)"
check "small svg is rendered at 128x128" "$svg_expected" "$(if [ -f "$out/icons/smallsvg.png" ]; then dims "$out/icons/smallsvg.png"; else echo no; fi)"
check "unreadable icon is skipped" "no" "$(test -f "$out/icons/junk.png" && echo yes || echo no)"
check "manifest reports the skip" "yes" "$(grep -q '^junk skipped:' "$out/icons.txt" && echo yes || echo no)"
check "no temporary files left" "" "$(find "$out/icons" -name '.*' | paste -sd' ' -)"

# no icon at all for an app: reported, not failed
rm -rf "$ic/junk"; mkdir -p "$ic/empty"
MAGICK=$M bash "$here/collect-icons.sh" "$ic" "$site" "$out" >/dev/null 2>&1; rc=$?
check "empty icon dir is not a failure" "0 no" "$rc $([ -e "$out/icons/empty.png" ] && echo yes || echo no)"

# a site checkout without icons/ must be refused
mkdir -p "$work/not-site"
MAGICK=$M bash "$here/collect-icons.sh" "$ic" "$work/not-site" "$work/out2" >/dev/null 2>&1; rc=$?
check "site without icons/ is refused" "1" "$rc"

[ "$fail" -eq 0 ] && echo "all icon tests passed"
exit "$fail"
