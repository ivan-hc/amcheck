#!/usr/bin/env bash
# Build all test-apps fixtures into <outdir>; shared libraries first, then the rest in parallel.
set -uo pipefail

if [ "$#" -ne 1 ]; then
  echo "usage: bash test-apps/build.sh <outdir>" >&2
  exit 2
fi
out=$1
here=$(cd "$(dirname "$0")" && pwd)
src="$here/src"
cc=${CC:-gcc}

mkdir -p "$out" || exit 1
rm -f "$out/.complete"

# Shared libraries first: linkmain and use-shipped* link against them here.
# Tests copy only the binaries into fixture trees; libfoo.so.3 is not shipped there.
"$cc" -shared -fPIC -Wl,-soname,libfoo.so.3 -o "$out/libfoo.so.3" "$src/stub.c" || exit 1
"$cc" -shared -fPIC -Wl,-soname,libshipped.so -o "$out/libshipped.so" "$src/stub.c" || exit 1

pids=()
names=()
launch() {  # launch <target-name> <command...>
  local name=$1
  shift
  "$@" &
  pids+=("$!")
  names+=("$name")
}

launch gl                "$cc" -o "$out/gl" "$src/gl.c" -ldl
launch vk                "$cc" -o "$out/vk" "$src/vk.c" -ldl
launch none              "$cc" -o "$out/none" "$src/none.c"
launch exits             "$cc" -o "$out/exits" "$src/exits.c"
launch glerr             "$cc" -o "$out/glerr" "$src/glerr.c"
launch missing           "$cc" -o "$out/missing" "$src/missing.c" -ldl
launch dlgl              "$cc" -o "$out/dlgl" "$src/dlgl.c" -ldl
launch clean             "$cc" -o "$out/clean" "$src/clean.c"
launch clean-static      "$cc" -static -o "$out/clean-static" "$src/clean.c"
launch linkmain          "$cc" -o "$out/linkmain" "$src/linkmain.c" -L"$out" -l:libfoo.so.3
launch use-shipped       "$cc" -o "$out/use-shipped" "$src/use.c" -L"$out" -lshipped -Wl,-rpath,'$ORIGIN/lib'
launch use-shipped-norpath "$cc" -o "$out/use-shipped-norpath" "$src/use.c" -L"$out" -lshipped
launch evidence-app      "$cc" -o "$out/evidence-app" "$src/evidence.c" -lz

fail=0
for i in "${!pids[@]}"; do
  if ! wait "${pids[$i]}"; then
    if [ "${names[$i]}" = "evidence-app" ]; then
      echo "warning: could not build evidence-app (zlib header/lib missing?); skipping it" >&2
      rm -f "$out/evidence-app"
    else
      echo "FAIL: build of ${names[$i]} failed" >&2
      fail=1
    fi
  fi
done
[ "$fail" -eq 0 ] || exit 1
# last: a directory without this marker is a partial build and is never reused (lib.sh)
: > "$out/.complete"
