#!/usr/bin/env bash
# Tests for kind.sh: the KIND of an installed app. Fixtures come from test-apps (ELF headers patched
# here). A fixture that cannot be built fails the run.
# Exit 0 only when every case matches.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/kind.sh"
work=$(mktemp -d "${TMPDIR:-/tmp}/kind-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/emptybin"; export AM_BIN_DIR="$work/emptybin"
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }
need() { if [ -z "${TEST_APPS_BIN:-}" ] || [ ! -e "$TEST_APPS_BIN/$1" ]; then echo "FAIL fixture: $1 could not be built"; fail=1; return 1; fi; return 0; }
test_apps_dir="$(cd "$here/../../.." && pwd)/test-apps"
. "$test_apps_dir/lib.sh"
ensure_test_apps "$work/test-apps"
for fixture in clean clean-static libshipped.so use-shipped use-shipped-norpath; do need "$fixture"; done

# ELF header copied from a real binary, bytes 8-9 replaced with the given marker
elf_with_marker() {  # elf_with_marker <file> <marker>
  cp /bin/true "$1" && printf '%s' "$2" | dd of="$1" bs=1 seek=8 conv=notrunc status=none
}

# 1. RunImage, AppImage, AppBundle: the marker at bytes 8-9
t=$work/ri; mkdir -p "$t/ri-app"; elf_with_marker "$t/ri-app/ri-app" RI
check "RunImage: ELF with RI at bytes 8-9" "RunImage" "$(app_kind "$t/ri-app" ri-app)"
t=$work/ai; mkdir -p "$t/ai-app"; elf_with_marker "$t/ai-app/ai-app" AI
check "AppImage: ELF with AI at bytes 8-9" "AppImage" "$(app_kind "$t/ai-app" ai-app)"
# Type 1 AppImage (AI\x01): KIND rule is AI at bytes 8-9, any type
t=$work/ai1; mkdir -p "$t/ai1-app"; elf_with_marker "$t/ai1-app/ai1-app" AI; printf '\x01' | dd of="$t/ai1-app/ai1-app" bs=1 seek=10 conv=notrunc status=none
check "Type 1 AppImage (AI at bytes 8-9): AppImage" "AppImage" "$(app_kind "$t/ai1-app" ai1-app)"
t=$work/ab; mkdir -p "$t/ab-app"; elf_with_marker "$t/ab-app/ab-app" AB
check "AppBundle: ELF with AB at bytes 8-9" "AppBundle" "$(app_kind "$t/ab-app" ab-app)"

# 2. AppImage wrapped by an AM launcher script under the app's name
t=$work/wrap; mkdir -p "$t/wrap-app" "$work/wrapbin"
elf_with_marker "$t/wrap-app/wrap-app.real" AI
printf '#!/bin/sh\nexec "$(dirname "$0")/wrap-app.real" "$@"\n' > "$t/wrap-app/wrap-app"; chmod +x "$t/wrap-app/wrap-app"
ln -sf "$t/wrap-app/wrap-app" "$work/wrapbin/wrap-app"
check "AppImage beside a launcher script: AppImage, not Script" "AppImage" "$(AM_BIN_DIR=$work/wrapbin app_kind "$t/wrap-app" wrap-app)"

# 3. Script: starts with a shebang
t=$work/scr; mkdir -p "$t/scr-app"; printf '#!/usr/bin/env python3\nprint(1)\n' > "$t/scr-app/scr-app"; chmod +x "$t/scr-app/scr-app"
check "Script: starts with #!" "Script" "$(app_kind "$t/scr-app" scr-app)"

# 4. Library: no main file, AM remove file names usr/local/lib
t=$work/lib; mkdir -p "$t/lib-app"; printf 'rm -R -f /opt/lib-app\nrm -f /usr/local/lib/libx.so\n' > "$t/lib-app/remove"
printf 'x' > "$t/lib-app/libx.so.1"
check "Library: no main, remove file names usr/local/lib" "Library" "$(app_kind "$t/lib-app" lib-app)"

# an ELF readelf cannot parse is unknown, not static
t=$work/bad; mkdir -p "$t/bad-app"; { printf '\x7fELF'; head -c 60 /dev/zero; } > "$t/bad-app/bad-app"
check "unparseable ELF: unknown, not Static Binary" "unknown" "$(app_kind "$t/bad-app" bad-app)"

# 5. nothing recognised: other
t=$work/oth; mkdir -p "$t/oth-app"; printf 'plain data\n' > "$t/oth-app/oth-app"
check "other: a plain file with no marker" "other" "$(app_kind "$t/oth-app" oth-app)"

# 6. ELF split by DT_NEEDED: static, portable bundle (library shipped), binary (library not shipped)
if command -v gcc >/dev/null 2>&1; then
  t=$work/elf; mkdir -p "$t/static-app" "$t/bundle-app/lib" "$t/host-app" "$work/elfbin"
  cp "$TEST_APPS_BIN/clean-static" "$t/static-app/static-app"
  cp "$TEST_APPS_BIN/libshipped.so" "$t/bundle-app/lib/libshipped.so"
  # use-shipped is built with -Wl,-rpath,'$ORIGIN/lib', so the lib/ subdir layout still resolves
  cp "$TEST_APPS_BIN/use-shipped" "$t/bundle-app/bundle-app"
  cp "$TEST_APPS_BIN/use-shipped-norpath" "$t/host-app/host-app"
  # the host binary links the library, but this tree does not ship it
  check "Static Binary: no DT_NEEDED" "Static Binary" "$(AM_BIN_DIR=$work/elfbin app_kind "$t/static-app" static-app)"
  check "Portable Bundle: dynamic binary, the tree ships its library" "Portable Bundle" "$(AM_BIN_DIR=$work/elfbin app_kind "$t/bundle-app" bundle-app)"
  check "Binary: dynamic, the tree ships no library (needs the host)" "Binary" "$(AM_BIN_DIR=$work/elfbin app_kind "$t/host-app" host-app)"
else
  echo "FAIL fixture: test-apps could not be built (gcc is not installed)"; fail=1
fi

# Portable Bundle without a library named by the main file: the launcher needs only libc, and the
# tree ships its own shared library (firefox: libxul.so is loaded at run time, not in NEEDED)
t=$work/ffl; mkdir -p "$t/ff-app/lib"
cp "$TEST_APPS_BIN/libshipped.so" "$t/ff-app/lib/libxul.so"
cp "$TEST_APPS_BIN/clean" "$t/ff-app/ff-app"
check "Portable Bundle: launcher names only libc, the tree ships a library" "Portable Bundle" "$(app_kind "$t/ff-app" ff-app)"

# 7-Zip shape: AM links /usr/local/bin/<app> to the dynamic binary; the static one is a sibling
t=$work/z; mkdir -p "$t/z-app" "$work/amlinks"
cp "$TEST_APPS_BIN/clean" "$t/z-app/7zz"
cp "$TEST_APPS_BIN/clean-static" "$t/z-app/7zzs"
ln -sf "$t/z-app/7zz" "$work/amlinks/z-app"
check "launcher link decides the main file: the dynamic 7zz, not the static sibling" "Binary" "$(AM_BIN_DIR=$work/amlinks app_kind "$t/z-app" z-app)"

# multiple mains of different kinds (7-Zip shape: static 7zzs linked too): listed once, in fixed order.
# The static sibling is now linked as its own entry; both binaries are mains.
ln -sf "$t/z-app/7zzs" "$work/amlinks/z-app-static"
check "static + dynamic mains: both kinds listed" "Static Binary, Binary" "$(AM_BIN_DIR=$work/amlinks app_kind "$t/z-app" z-app)"
# same kind twice collapses to one
t=$work/dup; mkdir -p "$t/dup-app" "$work/amlinks2"
cp "$TEST_APPS_BIN/clean" "$t/dup-app/a"
cp "$TEST_APPS_BIN/clean" "$t/dup-app/b"
ln -sf "$t/dup-app/a" "$work/amlinks2/dup-app"; ln -sf "$t/dup-app/b" "$work/amlinks2/dup-extra"
check "two binaries of one kind: listed once" "Binary" "$(AM_BIN_DIR=$work/amlinks2 app_kind "$t/dup-app" dup-app)"

# planted: the AppImage check removed from app_kind: the RunImage/AppImage/AppBundle cases must fail
planted=$work/planted.sh
sed "s/4149) echo \"AppImage\"; return 0 ;;//" "$here/kind.sh" > "$planted"
sed "s/\[ \"\$elf\" = 7f454c46 \] && \[ \"\$ai\" = 4149 \]/false/" "$here/lib-main.sh" > "$work/lib-main.sh"
if cmp -s "$here/kind.sh" "$planted"; then echo "FAIL planted: sed did not change kind.sh"; fail=1
else
  . "$planted"
  t=$work/pl; mkdir -p "$t/ai-app"; elf_with_marker "$t/ai-app/ai-app" AI
  if [ "$(app_kind "$t/ai-app" ai-app)" = "AppImage" ]; then echo "FAIL planted: AppImage still detected"; fail=1
  else echo "ok   planted (AppImage check removed): the AppImage case fails"; fi
  . "$here/kind.sh"
fi

[ "$fail" -eq 0 ] && echo "all kind tests passed"
exit "$fail"
