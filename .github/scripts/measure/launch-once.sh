#!/usr/bin/env bash
# One launch of an extracted AppImage, run inside the GL container with Xvfb on DISPLAY.
# Usage: launch-once.sh <root> <seconds>
# Runs <root>/AppRun, samples after <seconds>, and prints two lines on stdout:
#   launched=<yes|no> loader_error=<yes|no> missing=<soname|->
#   opengl=<v> vulkan=<v> opengl_missing=<soname|-> vulkan_missing=<soname|->
# v is yes, no or needs_libraries_from_host. A verdict is yes when the API library is mapped
# or an init error for that API was printed; otherwise no (exit 0, crash and timeout included).
# A Vulkan library mapping needs libvulkan.so.1 and libvulkan_lvp (lavapipe loads at instance creation).
# The launch stderr goes to stderr (first lines) as evidence.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=lib-main.sh
. "$here/lib-main.sh"
app_args_load
if [ "$#" -ne 2 ]; then
  echo "usage: launch-once.sh <root> <seconds>" >&2
  exit 2
fi
root=$1 secs=$2
[ -x "$root/AppRun" ] || { echo "launch-once: no executable $root/AppRun" >&2; exit 1; }

err=$(mktemp)
APPDIR="$root" "$root/AppRun" ${APP_ARGS[@]+"${APP_ARGS[@]}"} >/dev/null 2>"$err" </dev/null &
top=$!

# every process whose ancestor chain reaches the top process
descendants() {
  local queue="$1" seen="" p s c ppid
  while [ -n "$queue" ]; do
    set -- $queue
    p=$1; shift; queue="$*"
    seen="$seen $p"
    for s in /proc/[0-9]*/stat; do
      c=${s#/proc/}; c=${c%/stat}
      ppid=$(sed 's/.*) //' "$s" 2>/dev/null | awk '{print $2}')
      if [ "$ppid" = "$p" ]; then queue="$queue $c"; fi
    done
  done
  echo $seen
}

sleep "$secs"
pids=$(descendants "$top")
alive=no
for p in $pids; do [ -d "/proc/$p" ] && alive=yes; done

loader_error=no
if grep -qE 'error while loading shared libraries|cannot open shared object file' "$err"; then loader_error=yes; fi
missing=$({ sed -n 's/.*error while loading shared libraries: \([^:]*\):.*/\1/p' "$err"
            sed -n 's/^\(lib[^:[:space:]]*\): cannot open shared object file.*/\1/p' "$err"; } | head -n 1)
missing=${missing:--}

libs=""
for p in $pids; do
  [ -r "/proc/$p/maps" ] || continue
  libs="$libs $(awk '{print $6}' "/proc/$p/maps" 2>/dev/null | grep '\.so' | xargs -r -n1 basename 2>/dev/null)"
done
libs=$(printf '%s\n' $libs | sort -u | paste -sd' ' -)

launched=yes
if [ "$alive" = no ] || [ "$loader_error" = yes ]; then launched=no; fi

has() { printf '%s\n' $libs | grep -qE "$1"; }
# Verdicts (see the header). yes: mapped, or an init error for that API was printed.
# needs_libraries_from_host: the loader stopped the app on a missing library. no otherwise.
gv=no vv=no
if has '^libGL\.so\.1(\.|$)|^libEGL\.so|^libGLX|^libGLESv2\.so'; then gv=yes; fi
if has '^libvulkan\.so\.1(\.|$)' && has '^libvulkan_lvp\.so'; then vv=yes; fi
if grep -qiE '(glx|egl|libgl|opengl|gl context|mesa).*(error|fail|unable|could not|cannot)|(error|fail|unable|could not|cannot).*(glx|egl|libgl|opengl|gl context)' "$err"; then gv=yes; fi
if grep -qiE '(vulkan|vkcreate|vk_error).*(error|fail|unable|could not|cannot|not supported)|(error|fail|unable|could not|cannot).*(vulkan|vkcreate|vk_error)' "$err"; then vv=yes; fi
if [ "$loader_error" = yes ]; then
  gv=needs_libraries_from_host vv=needs_libraries_from_host
fi
gm=-; vm=-
[ "$gv" = needs_libraries_from_host ] && gm=$missing
[ "$vv" = needs_libraries_from_host ] && vm=$missing

echo "launched=$launched loader_error=$loader_error missing=$missing"
echo "opengl=$gv vulkan=$vv opengl_missing=$gm vulkan_missing=$vm"
[ "$launched" = no ] && head -n 5 "$err" >&2
for p in $pids; do kill "$p" 2>/dev/null; done
sleep 1
for p in $pids; do kill -9 "$p" 2>/dev/null; done
wait "$top" 2>/dev/null
rm -f "$err"
