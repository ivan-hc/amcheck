#!/usr/bin/env bash
# Tests for the OpenGL and Vulkan probe. Needs gcc, docker, and the images
# amcheck-req-gl and amcheck-req-xvfb. Builds its own fixtures.
# Exit 0 only when every case matches.
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/probe-test.XXXXXX") || exit 1
cleanup() {
  docker run --rm -v "$work":/w amcheck-req-gl:local sh -c 'rm -rf /w/* /w/.[!.]* 2>/dev/null' >/dev/null 2>&1 || true
  rm -rf "$work" 2>/dev/null || true
}
trap cleanup EXIT
fail=0
check() {  # check <name> <want> <got>
  if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi
}

cat > "$work/gl.c" <<'C'
#include <dlfcn.h>
#include <stdio.h>
#include <unistd.h>
int main(void) {
  void *h = dlopen("libGL.so.1", RTLD_NOW);
  if (!h) { fprintf(stderr, "%s\n", dlerror()); return 1; }
  sleep(300);
  return 0;
}
C
cat > "$work/vk.c" <<'C'
#include <dlfcn.h>
#include <stdio.h>
#include <unistd.h>
typedef int VkResult;
typedef struct {
  int sType; const void *pNext; unsigned flags; const void *pAppInfo;
  unsigned enabledLayerCount; const char *const *ppLayers;
  unsigned enabledExtensionCount; const char *const *ppExts;
} VkInfo;
typedef VkResult (*create_fn)(const VkInfo *, const void *, void **);
int main(void) {
  void *h = dlopen("libvulkan.so.1", RTLD_NOW);
  if (!h) { fprintf(stderr, "%s\n", dlerror()); return 1; }
  create_fn f = (create_fn)dlsym(h, "vkCreateInstance");
  if (!f) return 2;
  VkInfo info = {1, 0, 0, 0, 0, 0, 0, 0};   /* VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO */
  void *inst = 0;
  VkResult r = f(&info, 0, &inst);
  fprintf(stderr, "vkCreateInstance %d\n", r);
  sleep(300);
  return 0;
}
C
cat > "$work/none.c" <<'C'
#include <unistd.h>
int main(void) { sleep(300); return 0; }
C
cat > "$work/missing.c" <<'C'
#include <dlfcn.h>
#include <stdio.h>
int main(void) {
  void *h = dlopen("libnosuchthing.so.9", RTLD_NOW);
  if (!h) { fprintf(stderr, "%s\n", dlerror()); return 1; }
  return 0;
}
C
cat > "$work/glerr.c" <<'C'
#include <stdio.h>
int main(void){ fprintf(stderr, "glXCreateContext failed: no framebuffer config\n"); return 3; }
C
cat > "$work/exits.c" <<'C'
int main(void) { return 3; }
C
fx="$work/opt"
for n in gl vk none missing exits glerr; do mkdir -p "$fx/fx-$n"; gcc -o "$fx/fx-$n/fx-$n" "$work/$n.c" -ldl || { echo "gcc failed for $n"; exit 1; }; done

run() {  # run <app> -> "opengl=<v> vulkan=<v>"
  rm -rf "$work/out-$1"
  PROBE_SECS=6 bash "$here/probe-run.sh" "$fx" "fx-$1" "fx-$1" "$work/out-$1" >/dev/null 2>&1
  cat "$work/out-$1/probe-fx-$1" 2>/dev/null
}
check "GL fixture loads libGL: opengl yes, no vulkan" "opengl=yes vulkan=no opengl_missing=- vulkan_missing=-" "$(run gl)"
check "Vulkan fixture creates an instance: vulkan yes, no opengl" "opengl=no vulkan=yes opengl_missing=- vulkan_missing=-" "$(run vk)"
check "program with no GL or Vulkan: both no" "opengl=no vulkan=no opengl_missing=- vulkan_missing=-" "$(run none)"
check "loader stops on a missing library: needs_libraries_from_host" "opengl=needs_libraries_from_host vulkan=needs_libraries_from_host opengl_missing=libnosuchthing.so.9 vulkan_missing=libnosuchthing.so.9" "$(run missing)"
check "program exits with no loader error and no init error: both no" "opengl=no vulkan=no opengl_missing=- vulkan_missing=-" "$(run exits)"
check "GL init error printed, exit 3: opengl yes (the app tried GL)" "opengl=yes vulkan=no opengl_missing=- vulkan_missing=-" "$(run glerr)"

[ "$fail" -eq 0 ] && echo "all probe tests passed"
exit "$fail"
