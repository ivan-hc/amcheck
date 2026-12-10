#!/usr/bin/env bash
# Tests for launch-once.sh, the one-launch step of the single path. Needs gcc, docker,
# and the images amcheck-req-gl and amcheck-req-xvfb. Fixtures: a root with an AppRun
# script that runs a compiled program. Exit 0 only when every case matches.
# Usage: test-single.sh [path-to-launch-once.sh]   (a mutant is passed for the planted run)
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
launch=$(cd "$(dirname "${1:-$here/launch-once.sh}")" && pwd)/$(basename "${1:-$here/launch-once.sh}")
gl_img=${PROBE_GL_IMAGE:-amcheck-req-gl:local}
xvfb_img=${REQ_XVFB:-amcheck-req-xvfb:local}
work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/single-test.XXXXXX") || exit 1
xdir="$work/x11"; xname="single-test-x-$$"; mkdir -p "$xdir"
cleanup() {
  docker rm -f "$xname" >/dev/null 2>&1 || true
  docker run --rm -v "$work":/w "$gl_img" sh -c 'rm -rf /w/* /w/.[!.]* 2>/dev/null' >/dev/null 2>&1 || true
  rm -rf "$work" 2>/dev/null || true
}
trap cleanup EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }

cat > "$work/gl.c" <<'C'
#include <dlfcn.h>
#include <stdio.h>
#include <unistd.h>
int main(void){ void*h=dlopen("libGL.so.1",RTLD_NOW); if(!h){fprintf(stderr,"%s\n",dlerror());return 1;} sleep(300); return 0; }
C
cat > "$work/vk.c" <<'C'
#include <dlfcn.h>
#include <stdio.h>
#include <unistd.h>
typedef int VkResult;
typedef struct { int sType; const void *pNext; unsigned flags; const void *pAppInfo; unsigned a; const char *const *b; unsigned c; const char *const *d; } VkInfo;
typedef VkResult (*create_fn)(const VkInfo *, const void *, void **);
int main(void){ void*h=dlopen("libvulkan.so.1",RTLD_NOW); if(!h) return 1; create_fn f=(create_fn)dlsym(h,"vkCreateInstance"); VkInfo i={1,0,0,0,0,0,0,0}; void*x=0; f(&i,0,&x); sleep(300); return 0; }
C
cat > "$work/none.c" <<'C'
#include <unistd.h>
int main(void){ sleep(300); return 0; }
C
cat > "$work/exits.c" <<'C'
int main(void){ return 3; }
C
cat > "$work/glerr.c" <<'C'
#include <stdio.h>
int main(void){ fprintf(stderr, "glXCreateContext failed: no framebuffer config\n"); return 3; }
C
cat > "$work/missing.c" <<'C'
#include <dlfcn.h>
#include <stdio.h>
int main(void){ void*h=dlopen("libnosuchthing.so.9",RTLD_NOW); if(!h){fprintf(stderr,"%s\n",dlerror());return 1;} return 0; }
C
for n in gl vk none missing exits glerr; do
  mkdir -p "$work/fx-$n"
  gcc -o "$work/fx-$n/bin" "$work/$n.c" -ldl || { echo "gcc failed for $n"; exit 1; }
  printf '#!/bin/sh\nexec "$(dirname "$0")/bin" "$@"\n' > "$work/fx-$n/AppRun"
  chmod +x "$work/fx-$n/AppRun" "$work/fx-$n/bin"
done

docker run -d --rm --name "$xname" -v "$xdir":/tmp/.X11-unix "$xvfb_img" \
  Xvfb :99 -screen 0 1280x800x24 +extension GLX +render -noreset >/dev/null || { echo "could not start Xvfb"; exit 1; }
for _ in $(seq 1 30); do [ -S "$xdir/X99" ] && break; sleep 1; done
[ -S "$xdir/X99" ] || { echo "Xvfb socket never appeared"; exit 1; }

run() {  # run <fixture> -> the two result lines, joined
  docker run --rm --network none \
    -e DISPLAY=:99 -e LIBGL_ALWAYS_SOFTWARE=1 -e LIBGL_DRI3_DISABLE=1 \
    -e VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json \
    -v "$work/fx-$1":/app:ro -v "$xdir":/tmp/.X11-unix -v "$launch":/scripts/launch-once.sh:ro \
    "$gl_img" bash /scripts/launch-once.sh /app 6 2>/dev/null | paste -sd'|' -
}
check "GL fixture: opengl yes, vulkan no" \
  "launched=yes loader_error=no missing=-|opengl=yes vulkan=no opengl_missing=- vulkan_missing=-" "$(run gl)"
check "Vulkan fixture: vulkan yes, opengl no" \
  "launched=yes loader_error=no missing=-|opengl=no vulkan=yes opengl_missing=- vulkan_missing=-" "$(run vk)"
check "no GL, no Vulkan: both no" \
  "launched=yes loader_error=no missing=-|opengl=no vulkan=no opengl_missing=- vulkan_missing=-" "$(run none)"
check "exits 3, no loader error, no init error: both no" \
  "launched=no loader_error=no missing=-|opengl=no vulkan=no opengl_missing=- vulkan_missing=-" "$(run exits)"
check "GL init error printed, exit 3: opengl yes" \
  "launched=no loader_error=no missing=-|opengl=yes vulkan=no opengl_missing=- vulkan_missing=-" "$(run glerr)"
check "missing dlopen library: needs_libraries_from_host with its name" \
  "launched=no loader_error=yes missing=libnosuchthing.so.9|opengl=needs_libraries_from_host vulkan=needs_libraries_from_host opengl_missing=libnosuchthing.so.9 vulkan_missing=libnosuchthing.so.9" "$(run missing)"

[ "$fail" -eq 0 ] && echo "all single-launch tests passed"
exit "$fail"
