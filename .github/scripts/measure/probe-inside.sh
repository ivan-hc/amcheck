#!/usr/bin/env bash
# Probe, run inside the software-GL container with Xvfb on DISPLAY.
# Usage: probe-inside.sh <tree> <app> <seconds> <opengl|vulkan>
# Launches the app's main file, samples after <seconds>, and reports:
#   launched  yes when the app or a child process is still alive and wrote no
#             loader error; no otherwise
#   libs      the GL or Vulkan libraries mapped into the app's process tree
#   missing   the first soname the loader reported missing, or "-"
#   verdict   yes  the API library is mapped, or an init error for this API was printed
#             no   launched and the API library is not mapped
#             needs_libraries_from_host  the loader stopped the app on a library
#                  the probe image lacks; nothing can be said about GL or Vulkan
#             no       anything else: exit 0, a crash, a timeout (no init error seen)
# maps show resolved file names (libvulkan.so.1.3.275), so patterns match the
# soname followed by a dot or the end of the name.
# opengl maps: libGL.so.1, libEGL.so*, libGLX*, libGLESv2.so*
# vulkan maps: libvulkan.so.1 AND libvulkan_lvp.so (lavapipe; the loader
#   loads the driver only when an instance is created)
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=lib-main.sh
. "$here/lib-main.sh"

if [ "$#" -ne 4 ]; then
  echo "usage: probe-inside.sh <tree> <app> <seconds> <opengl|vulkan>" >&2
  exit 2
fi
tree=$1 app=$2 secs=$3 api=$4
case "$api" in opengl | vulkan) ;; *) echo "probe-inside: api must be opengl or vulkan" >&2; exit 2 ;; esac
main=$(find_main "$tree" "$app") || { echo "probe-inside: no main file for $app" >&2; exit 1; }

out=$(mktemp); err=$(mktemp)
"$main" >"$out" 2>"$err" </dev/null &
root=$!

# every process whose ancestor chain reaches the root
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
pids=$(descendants "$root")
alive=no
for p in $pids; do [ -d "/proc/$p" ] && alive=yes; done

loader_error=no
if grep -qE 'error while loading shared libraries|cannot open shared object file' "$err"; then loader_error=yes; fi

# First library the loader reports missing, in the order it stopped on.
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
# Verdict. yes: the API library is mapped, or the app printed an init error for this API
# (it tried to use the API). needs_libraries_from_host: the loader stopped the app on a
# missing library. no: anything else, including exit 0, a crash, or a timeout.
if [ "$api" = opengl ]; then
  init_pat='(glx|egl|libgl|opengl|gl context|mesa).*(error|fail|unable|could not|cannot)|(error|fail|unable|could not|cannot).*(glx|egl|libgl|opengl|gl context)'
  if has '^libGL\.so\.1(\.|$)|^libEGL\.so|^libGLX|^libGLESv2\.so'; then verdict=yes; else verdict=no; fi
else
  init_pat='(vulkan|vkcreate|vk_error).*(error|fail|unable|could not|cannot|not supported)|(error|fail|unable|could not|cannot).*(vulkan|vkcreate|vk_error)'
  if has '^libvulkan\.so\.1(\.|$)' && has '^libvulkan_lvp\.so'; then verdict=yes; else verdict=no; fi
fi
if grep -qiE "$init_pat" "$err"; then verdict=yes; fi
if [ "$loader_error" = yes ]; then
  # The loader stopped the app on a library the probe image does not have.
  verdict=needs_libraries_from_host
fi

echo "launched=$launched loader_error=$loader_error verdict=$verdict missing=$missing"
echo "libs=$libs"
# stderr is the evidence for a failed launch
[ "$launched" = no ] && head -n 5 "$err" >&2

for p in $pids; do kill "$p" 2>/dev/null; done
sleep 1
for p in $pids; do kill -9 "$p" 2>/dev/null; done
wait "$root" 2>/dev/null
rm -f "$out" "$err"
