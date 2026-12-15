#!/usr/bin/env bash
# Tests for find_mains/find_main (lib-main.sh), run on the host (no docker).
# Covers renamed mains, bin/ mains, whole-tool links (rg), wrapper scripts,
# multi-link apps, and the legacy fallback. Exit 0 only when all pass.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/lib-main.sh"
work=$(mktemp -d "${TMPDIR:-/tmp}/find-mains-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }

rm -rf "$work/bin" && mkdir -p "$work/bin"

# fixture builder: <app> <tree-subpath> <link-name> ; binary is /bin/true copy
fx() {  # fx <app> <relpath> <linkname>
  local app=$1 rel=$2 link=$3
  mkdir -p "$(dirname "$work/tree-$app/$rel")" "$work/bin" 2>/dev/null
  cp /bin/true "$work/tree-$app/$rel" 2>/dev/null || printf 'x' > "$work/tree-$app/$rel"
  chmod +x "$work/tree-$app/$rel" 2>/dev/null
  ln -sf "$work/tree-$app/$rel" "$work/bin/$link"
}
fm() { AM_BIN_DIR="$work/bin" find_mains "$1" "$2" 2>/dev/null | sed "s|^$1/||" | paste -sd' ' -; }
f1() { AM_BIN_DIR="$work/bin" find_main "$1" "$2" 2>/dev/null | sed "s|^$1/||"; }

# renamed main (archisteamfarm shape)
fx archisteamfarm ArchiSteamFarm archisteamfarm
check "renamed main resolves via link" "ArchiSteamFarm" "$(fm "$work/tree-archisteamfarm" archisteamfarm)"
check "find_main is the first main" "ArchiSteamFarm" "$(f1 "$work/tree-archisteamfarm" archisteamfarm)"

# subdir main (btop shape)
fx btop bin/btop btop
check "bin/<app> main resolves" "bin/btop" "$(fm "$work/tree-btop" btop)"

# whole-tool links (ripgrep shape): link name rg, app name ripgrep; still a main of the tree
fx ripgrep rg rg
check "link name need not match app name" "rg" "$(fm "$work/tree-ripgrep" ripgrep)"

# wrapper script: link -> script that execs bin/<app> (i3lock-color / openarena shape)
mkdir -p "$work/tree-openarena" "$work/bin"
cp /bin/true "$work/tree-openarena/openarena.x86_64"; chmod +x "$work/tree-openarena/openarena.x86_64"
printf '#!/bin/sh\nexec %s/openarena.x86_64 "$@"\n' "$work/tree-openarena" > "$work/tree-openarena/wrap.sh"; chmod +x "$work/tree-openarena/wrap.sh"
ln -sf "$work/tree-openarena/wrap.sh" "$work/bin/openarena"
check "wrapper script resolves its binary" "wrap.sh openarena.x86_64" "$(AM_BIN_DIR="$work/bin" find_mains "$work/tree-openarena" openarena | sed "s|^$work/tree-openarena/||" | paste -sd' ' -)"

# wrapper via $(dirname "$0") (wrap-app shape): the sibling .real must resolve
mkdir -p "$work/tree-wrapapp"
cp /bin/true "$work/tree-wrapapp/wrapapp.real"; printf AI | dd of="$work/tree-wrapapp/wrapapp.real" bs=1 seek=8 conv=notrunc status=none
printf '#!/bin/sh\nexec "$(dirname "$0")/wrapapp.real" "$@"\n' > "$work/tree-wrapapp/wrapapp"; chmod +x "$work/tree-wrapapp/wrapapp"
ln -sf "$work/tree-wrapapp/wrapapp" "$work/bin/wrapapp"
check "dirname wrapper resolves its binary" "wrapapp wrapapp.real" "$(AM_BIN_DIR="$work/bin" find_mains "$work/tree-wrapapp" wrapapp | sed "s|^$work/tree-wrapapp/||" | paste -sd' ' -)"

# multi-link app (pandoc shape): three links into the tree, all mains, deduped
fx pandoc bin/pandoc pandoc
fx pandoc bin/pandoc-lua pandoc-lua
fx pandoc bin/pandoc-server pandoc-server
check "every link into the tree is a main" "bin/pandoc bin/pandoc-lua bin/pandoc-server" "$(fm "$work/tree-pandoc" pandoc)"

# legacy fallback: no links, file named after the app
rm -f "$work/bin/pandoc" "$work/bin/pandoc-lua" "$work/bin/pandoc-server"
mkdir -p "$work/tree-legacy"; cp /bin/true "$work/tree-legacy/legacy"; chmod +x "$work/tree-legacy/legacy"
check "legacy fallback: <app> file" "legacy" "$(fm "$work/tree-legacy" legacy)"

# wrapper idioms: $HERE after readlink, ${0%/*}, and a single-quoted /opt/<app> path
mkdir -p "$work/tree-idioms/bin" "$work/bin3"
for n in one two three; do cp /bin/true "$work/tree-idioms/bin/$n"; chmod +x "$work/tree-idioms/bin/$n"; done
printf '#!/bin/sh\nHERE="$(dirname "$(readlink -f "$0")")"\n"$HERE/bin/one" "${0%%/*}/bin/two"\nexec '"'"'/opt/idioms/bin/three'"'"' "$@"\n' > "$work/tree-idioms/run"; chmod +x "$work/tree-idioms/run"
ln -sf "$work/tree-idioms/run" "$work/bin3/idioms"
check "HERE, \${0%/*} and quoted /opt/<app> wrapper idioms" "bin/one bin/three bin/two run" "$(AM_BIN_DIR="$work/bin3" find_mains "$work/tree-idioms" idioms | sed "s|^$work/tree-idioms/||" | sort | paste -sd' ' -)"

# a link pointing outside the tree is not a main of the tree
mkdir -p "$work/tree-out" "$work/elsewhere" "$work/bin4"
cp /bin/true "$work/elsewhere/other"; ln -sf "$work/elsewhere/other" "$work/bin4/outside"
check "link outside the tree is not a main" "" "$(AM_BIN_DIR="$work/bin4" find_mains "$work/tree-out" outside | paste -sd' ' -)"

# a tree path holding a space
mkdir -p "$work/tree sp/bin" "$work/bin5"; cp /bin/true "$work/tree sp/bin/spc"; ln -sf "$work/tree sp/bin/spc" "$work/bin5/spc"
check "tree path with a space" "bin/spc" "$(AM_BIN_DIR="$work/bin5" find_mains "$work/tree sp" spc | sed "s|^$work/tree sp/||")"

# REQ_MAINS_REL overrides the scan; a missing path in it is skipped
check "REQ_MAINS_REL: only existing listed paths" "bin/spc" "$(REQ_MAINS_REL=$'bin/spc\nbin/nothere' AM_BIN_DIR="$work/none" find_mains "$work/tree sp" spc | sed "s|^$work/tree sp/||" | paste -sd' ' -)"

# planted: without the in-tree filter a link outside the tree would be a main
planted="$work/planted-lib-main.sh"
sed 's/^_inside_tree() {/_inside_tree() { return 0/' "$here/lib-main.sh" > "$planted"
if cmp -s "$here/lib-main.sh" "$planted"; then echo "FAIL planted: sed did not change lib-main.sh"; fail=1
else
  got=$( . "$planted"; AM_BIN_DIR="$work/bin4" find_mains "$work/tree-out" outside | paste -sd' ' -)
  if [ -n "$got" ]; then echo "ok   planted: without _inside_tree the outside link is a main"; else echo "FAIL planted: the outside-link check cannot fail"; fail=1; fi
fi

# AM launcher outside the tree (openarena): a regular file in the bin dir, APP=<name>, exec /opt/$APP/$APP.x86_64
mkdir -p "$work/tree-oa/openarena" "$work/bin6"
cp /bin/true "$work/tree-oa/openarena/openarena.x86_64"; chmod +x "$work/tree-oa/openarena/openarena.x86_64"
cp /bin/true "$work/tree-oa/openarena/oa_ded.x86_64"; chmod +x "$work/tree-oa/openarena/oa_ded.x86_64"
printf '#!/bin/sh\nAPP=openarena\nexec /opt/$APP/$APP.x86_64\n' > "$work/bin6/openarena"; chmod +x "$work/bin6/openarena"
check "launcher script outside the tree names the main through APP=" "openarena.x86_64" "$(AM_BIN_DIR="$work/bin6" find_mains "$work/tree-oa/openarena" openarena | sed "s|^$work/tree-oa/openarena/||")"
# the same launcher does not claim another app's tree
mkdir -p "$work/tree-oa/other"; cp /bin/true "$work/tree-oa/other/openarena.x86_64"
check "launcher script of one app is not a main of another tree" "" "$(AM_BIN_DIR="$work/bin6" find_mains "$work/tree-oa/other" other | paste -sd' ' -)"
printf '#!/bin/sh\nexec /usr/bin/env true readme\n' > "$work/bin6/stranger"; chmod +x "$work/bin6/stranger"; : > "$work/tree-oa/openarena/readme"
check "a bare word in an outside script does not match a tree file" "openarena.x86_64" "$(AM_BIN_DIR="$work/bin6" find_mains "$work/tree-oa/openarena" openarena | sed "s|^$work/tree-oa/openarena/||")"

# nested wrapper-dir shape (claims-$APP/$APP but binary one level down): link resolves anyway
mkdir -p "$work/tree-nested/nested"
cp /bin/true "$work/tree-nested/nested/binary"; chmod +x "$work/tree-nested/nested/binary"
ln -sf "$work/tree-nested/nested/binary" "$work/bin/nested"
check "nested binary resolves via link" "nested/binary" "$(fm "$work/tree-nested" nested)"

# AppImage main wins over an alphabetically-earlier CLI main (legacy find_main contract)
mkdir -p "$work/tree-order" "$work/bin2"
cp /bin/true "$work/tree-order/cli"; chmod +x "$work/tree-order/cli"
cp /bin/true "$work/tree-order/zapp"; printf 'AI' | dd of="$work/tree-order/zapp" bs=1 seek=8 conv=notrunc status=none; printf '\x02' | dd of="$work/tree-order/zapp" bs=1 seek=10 conv=notrunc status=none
ln -sf "$work/tree-order/cli" "$work/bin2/aaa-cli"; ln -sf "$work/tree-order/zapp" "$work/bin2/zapp"
check "find_mains lists CLI first" "cli zapp" "$(AM_BIN_DIR="$work/bin2" find_mains "$work/tree-order" orderapp | sed "s|^$work/tree-order/||" | paste -sd' ' -)"
check "find_main: AppImage main wins" "zapp" "$(AM_BIN_DIR="$work/bin2" find_main "$work/tree-order" orderapp | sed "s|^$work/tree-order/||")"
check "find_appimage finds the AppImage main" "zapp" "$(AM_BIN_DIR="$work/bin2" find_appimage "$work/tree-order" orderapp | sed "s|^$work/tree-order/||")"
check "find_appimage empty for non-AppImage tree" "fail" "$(AM_BIN_DIR="$work/bin" find_appimage "$work/tree-btop" btop >/dev/null 2>&1 && echo ok || echo fail)"

# no main at all
mkdir -p "$work/tree-empty"
check "no main: empty result" "" "$(fm "$work/tree-empty" empty)"
check "no main: find_main fails" "fail" "$(AM_BIN_DIR="$work/bin" find_main "$work/tree-empty" empty >/dev/null 2>&1 && echo ok || echo fail)"

[ "$fail" -eq 0 ] && echo "all find_mains tests passed"
exit "$fail"
