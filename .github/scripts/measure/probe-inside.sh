#!/usr/bin/env bash
# Probe, run inside the software-GL container with Xvfb on DISPLAY.
# Usage: probe-inside.sh <tree> <app> <seconds> <opengl|vulkan>
# Launches the app's mains (find_mains) in two windows and reports one result:
#   window 1  the primary main (find_main) alone, as a single-main app would run
#   window 2  every other main together, each with its own HOME, one shared window
# The cost is at most 2 x <seconds> whatever the number of mains. The primary
# never shares an X client slot or a HOME with a helper.
# Reports:
#   launched  yes when any main (or a child) is still alive and wrote no
#             loader error; no only when no main launched. A helper that
#             exits immediately (pandoc-style CLI helpers) cannot mask a
#             main that did launch.
#   libs      union of the GL or Vulkan libraries mapped into any main's tree
#   missing   the first soname any main's loader reported missing, or "-"
#   verdict   needs_libraries_from_host  any main stopped on a missing library
#             yes  the API library is mapped by any main, or a main printed an
#                  init error for this API
#             no   anything else: exit 0, a crash, a timeout (no init error)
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
app_args_load
case "$api" in opengl | vulkan) ;; *) echo "probe-inside: api must be opengl or vulkan" >&2; exit 2 ;; esac
mains=$(find_mains "$tree" "$app") || mains=""
[ -n "$mains" ] || { echo "probe-inside: no main file for $app" >&2; exit 1; }
primary=$(find_main "$tree" "$app") || primary=""
[ -n "$primary" ] || { echo "probe-inside: no main file for $app" >&2; exit 1; }

if [ "$api" = opengl ]; then
  init_pat='(glx|egl|libgl|opengl|gl context|mesa).*(error|fail|unable|could not|cannot)|(error|fail|unable|could not|cannot).*(glx|egl|libgl|opengl|gl context)'
else
  init_pat='(vulkan|vkcreate|vk_error).*(error|fail|unable|could not|cannot|not supported)|(error|fail|unable|could not|cannot).*(vulkan|vkcreate|vk_error)'
fi

workdir=$(mktemp -d "${TMPDIR:-/tmp}/probe-inside.XXXXXX") || exit 1
trap 'rm -rf "$workdir"' EXIT

# ppid_map: "pid ppid" for every process. The ppid is the field after the last ")" because
# the command name in /proc/<pid>/stat may hold spaces ("Web Content").
ppid_map() {
  local s c pp
  for s in /proc/[0-9]*/stat; do
    c=${s#/proc/}; c=${c%/stat}
    pp=$(sed 's/.*) //' "$s" 2>/dev/null | awk '{print $2}')
    case "$pp" in '' | *[!0-9]*) continue ;; esac
    printf '%s %s\n' "$c" "$pp"
  done
}

# descendants_of <pid> <mapfile>: <pid> and every process whose ancestor chain reaches it
descendants_of() {
  local queue="$1" map=$2 seen="" p c
  while [ -n "$queue" ]; do
    set -- $queue
    p=$1; shift; queue="$*"
    seen="$seen $p"
    for c in $(awk -v par="$p" '$2 == par {print $1}' "$map"); do queue="$queue $c"; done
  done
  echo $seen
}

# analyse <slot> <pid>: reads the process tree once the window has elapsed
# and writes <workdir>/res-<slot> (launched, loader_error, verdict, missing), libs-<slot>, err-<slot>.
analyse() {
  local slot=$1 pid=$2 map=$3 err="$workdir/stderr-$1" pids p alive=no loader_error=no missing libs launched verdict
  pids=$(descendants_of "$pid" "$map")
  for p in $pids; do [ -d "/proc/$p" ] && alive=yes; done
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
  if [ "$api" = opengl ]; then
    if printf '%s\n' $libs | grep -qE '^libGL\.so\.1(\.|$)|^libEGL\.so|^libGLX|^libGLESv2\.so'; then verdict=yes; else verdict=no; fi
  else
    if printf '%s\n' $libs | grep -qE '^libvulkan\.so\.1(\.|$)' && printf '%s\n' $libs | grep -qE '^libvulkan_lvp\.so'; then verdict=yes; else verdict=no; fi
  fi
  if grep -qiE "$init_pat" "$err"; then verdict=yes; fi
  if [ "$loader_error" = yes ]; then verdict=needs_libraries_from_host; fi
  printf '%s %s %s\n%s\n' "$launched" "$loader_error" "$verdict" "$missing" > "$workdir/res-$slot"
  printf '%s\n' "$libs" > "$workdir/libs-$slot"
  head -n 5 "$err" > "$workdir/err-$slot" 2>/dev/null
}

# run_window <first-slot> <isolate yes|no> <main>...: launch every main from this shell,
# wait one window, read one process map, analyse each, then stop every process tree.
run_window() {
  local slot=$1 isolate=$2 m i n=0 pid map="$workdir/ppids-$1" p pids_of=""
  shift 2
  for m in "$@"; do
    i=$((slot + n)); n=$((n + 1))
    if [ "$isolate" = yes ]; then
      mkdir -p "$workdir/home-$i"
      HOME="$workdir/home-$i" "$m" ${APP_ARGS[@]+"${APP_ARGS[@]}"} >/dev/null 2>"$workdir/stderr-$i" </dev/null &
    else
      "$m" ${APP_ARGS[@]+"${APP_ARGS[@]}"} >/dev/null 2>"$workdir/stderr-$i" </dev/null &
    fi
    pids_of="$pids_of $i:$!"
  done
  sleep "$secs"
  ppid_map > "$map"
  for p in $pids_of; do analyse "${p%%:*}" "${p##*:}" "$map"; done
  for p in $pids_of; do
    for i in $(descendants_of "${p##*:}" "$map"); do kill "$i" 2>/dev/null; done
  done
  sleep 1
  ppid_map > "$map"
  for p in $pids_of; do
    for i in $(descendants_of "${p##*:}" "$map"); do kill -9 "$i" 2>/dev/null; done
    wait "${p##*:}" 2>/dev/null
  done
  return 0
}

others=()
while IFS= read -r m; do
  [ -n "$m" ] || continue
  case "$m" in /*) ;; *) m="$tree/$m" ;; esac
  [ "$m" = "$primary" ] || others+=("$m")
done <<< "$mains"

run_window 0 no "$primary"
nslots=1
if [ "${#others[@]}" -gt 0 ]; then
  run_window 1 yes "${others[@]}"
  nslots=$((1 + ${#others[@]}))
fi

agg_launched=no agg_loader=no have_yes=no have_needs=no first_missing=- agg_libs="" first_err=""
i=0
while [ "$i" -lt "$nslots" ]; do
  res="$workdir/res-$i"
  if [ -f "$res" ]; then
    read -r l le vd < "$res"
    ms=$(sed -n '2p' "$res")
    [ "$l" = yes ] && agg_launched=yes
    [ "$le" = yes ] && agg_loader=yes
    case "$vd" in
      yes) have_yes=yes ;;
      needs_libraries_from_host) have_needs=yes ;;
    esac
    if [ "$first_missing" = "-" ] && [ -n "$ms" ] && [ "$ms" != "-" ]; then first_missing=$ms; fi
    agg_libs="$agg_libs $(cat "$workdir/libs-$i" 2>/dev/null)"
    if [ -z "$first_err" ] && [ "$l" = no ] && [ -s "$workdir/err-$i" ]; then first_err=$(cat "$workdir/err-$i"); fi
  fi
  i=$((i + 1))
done
if [ "$have_needs" = yes ]; then agg_verdict=needs_libraries_from_host
elif [ "$have_yes" = yes ]; then agg_verdict=yes
else agg_verdict=no; fi
agg_libs=$(printf '%s\n' $agg_libs | sort -u | paste -sd' ' -)
echo "launched=$agg_launched loader_error=$agg_loader verdict=$agg_verdict missing=$first_missing"
echo "libs=$agg_libs"
[ "$agg_launched" = no ] && [ -n "$first_err" ] && printf '%s\n' "$first_err" >&2
exit 0
