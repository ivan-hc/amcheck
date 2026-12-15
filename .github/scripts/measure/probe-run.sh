#!/usr/bin/env bash
# OpenGL and Vulkan probe for one installed GUI app, on the sweep host.
# Usage: probe-run.sh <opt-root> <install-dir> <app> <out-dir>
# Output in <out-dir>:
#   probe-<app>   "opengl=<v> vulkan=<v>"  (v is yes, no or unknown)
#   probe-log-<api>-run<N>-<app>.txt  the probe's own output, per run
# Rule: a verdict is yes or no only when both runs agree. Otherwise unknown.
#   yes      the app launched and loaded the API library, in both runs
#   no       the app launched and did not load it, in both runs
#   needs_libraries_from_host  the loader stopped the app on a missing library
#                              in both runs
#   unknown  the two runs disagree
#
# Env: PROBE_GL_IMAGE  (default amcheck-req-gl:local)
#      REQ_XVFB        (default amcheck-req-xvfb:local)
#      PROBE_SECS      seconds before sampling (default 20)
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=lib-main.sh
. "$here/lib-main.sh"
user_flags=$(run_user_flags)

if [ "$#" -ne 4 ]; then
  echo "usage: probe-run.sh <opt-root> <install-dir> <app> <out-dir>" >&2
  exit 2
fi
root=$1 dir=$2 app=$3 out=$4
tree="$root/$dir"
[ -d "$tree" ] || { echo "probe-run: no directory $tree" >&2; exit 1; }
gl_img=${PROBE_GL_IMAGE:-amcheck-req-gl:local}
xvfb_img=${REQ_XVFB:-amcheck-req-xvfb:local}
secs=${PROBE_SECS:-20}
mkdir -p "$out" || exit 1
# single mode: the single launch of an AppImage already wrote the probe. A non-AppImage
# (archive install) has no single launch, so it takes the extract path, as single-run.sh does.
if [ "${REQ_APPIMAGE_MODE:-single}" = single ]; then
  if ! find_appimage "$tree" "$app" >/dev/null; then
    if find_main "$tree" "$app" >/dev/null; then :; else echo "probe-run: no main file for $app" >&2; exit 1; fi
  else
    echo "probe-run: single mode, the probe for $app was written by requires-run.sh" >&2
    exit 0
  fi
  echo "probe-run: $app is not an AppImage, using the extract path" >&2
  exec env REQ_APPIMAGE_MODE=extract bash "$0" "$@"
fi
# How AppImages run inside containers. single (default) is handled by requires-run.sh; extract: the AppImage is extracted
# or run with APPIMAGE_EXTRACT_AND_RUN=1, no FUSE. mount: the container gets FUSE
# (privileged: SYS_ADMIN, /dev/fuse, AppArmor unconfined) and the AppImage runs from
# its FUSE mount, with no extraction.
mode=${REQ_APPIMAGE_MODE:-single}
case "$mode" in
  extract) appimage_flags="-e REQ_APPIMAGE_MODE=extract"; appimage_env="-e APPIMAGE_EXTRACT_AND_RUN=1" ;;
  mount) appimage_flags="-e REQ_APPIMAGE_MODE=mount --device /dev/fuse --cap-add SYS_ADMIN --security-opt apparmor=unconfined"; appimage_env="" ;;
  *) echo "REQ_APPIMAGE_MODE must be extract or mount" >&2; exit 2 ;;
esac

# Resolve mains on the host; inside the container there are no /usr/local/bin
# links for this app, so pass tree-relative paths (the in-container probe reads them).
treeroot=$(cd "$tree" && pwd -P)
mains_rel=""
while IFS= read -r m; do
  [ -n "$m" ] || continue
  mains_rel="${mains_rel:+$mains_rel$'\n'}${m#"$treeroot"/}"
done <<< "$(find_mains "$tree" "$app" 2>/dev/null || true)"

work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/probe.XXXXXX") || exit 1
xdir="$work/x11"
xname="probe-x-$$"
mkdir -p "$xdir"
cleanup() {
  docker rm -f "$xname" >/dev/null 2>&1 || true
  docker run --rm -v "$work":/w "$gl_img" sh -c 'rm -rf /w/* /w/.[!.]* 2>/dev/null' >/dev/null 2>&1 || true
  rm -rf "$work" 2>/dev/null || true
}
trap cleanup EXIT

# A fresh X server for every launch. Launches that share one server are not
# independent: GIMP maps libGL on the first client on a server and not on a second
# (debug run 47363008652). start_xvfb stops the previous sidecar and waits for the socket.
start_xvfb() {
  docker rm -f "$xname" >/dev/null 2>&1 || true
  rm -rf "$xdir" && mkdir -p "$xdir"
  docker run -d --rm --name "$xname" -v "$xdir":/tmp/.X11-unix "$xvfb_img" \
    Xvfb :99 -screen 0 1280x800x24 +extension GLX +render -noreset >/dev/null || return 1
  for _ in $(seq 1 30); do [ -S "$xdir/X99" ] && return 0; sleep 1; done
  return 1
}

declare -A verdict miss
for api in opengl vulkan; do
  icd=""
  [ "$api" = vulkan ] && icd="/usr/share/vulkan/icd.d/lvp_icd.json"
  for run in 1 2; do
    txt="$out/probe-log-$api-run$run-$app.txt"
    start_xvfb || { echo "probe-run: Xvfb did not start for $api run $run" >&2; exit 1; }
    docker run --rm --network none $user_flags -e "REQ_MAINS_REL=$mains_rel" -e "REQ_APP_ARGS=$(app_args_text "$app")" \
      -e DISPLAY=:99 -e LIBGL_ALWAYS_SOFTWARE=1 -e LIBGL_DRI3_DISABLE=1 \
      $appimage_env $appimage_flags ${icd:+-e VK_ICD_FILENAMES=$icd} \
      -v "$tree":/app:ro -v "$xdir":/tmp/.X11-unix -v "$here":/scripts:ro \
      "$gl_img" bash /scripts/probe-inside.sh /app "$app" "$secs" "$api" > "$txt" 2>&1
    v=$(sed -n 's/.*verdict=\([a-z_]*\).*/\1/p' "$txt" | head -1)
    verdict["$api$run"]=${v:-unknown}
    m=$(sed -n 's/.*missing=\([^ ]*\).*/\1/p' "$txt" | head -1)
    miss["$api$run"]=${m:--}
  done
  a=${verdict[${api}1]}
  b=${verdict[${api}2]}
  if [ "$a" = "$b" ] && [ "$a" != unknown ]; then v=$a; else v=unknown; fi
  verdict[$api]=$v
  # the missing library counts only when both runs name the same one
  if [ "${miss[${api}1]}" = "${miss[${api}2]}" ]; then mv=${miss[${api}1]}; else mv=-; fi
  miss[$api]=$mv
done
echo "opengl=${verdict[opengl]} vulkan=${verdict[vulkan]} opengl_missing=${miss[opengl]} vulkan_missing=${miss[vulkan]}" > "$out/probe-$app"
echo "probe $app: $(cat "$out/probe-$app") (runs: opengl ${verdict[opengl1]}/${verdict[opengl2]}, vulkan ${verdict[vulkan1]}/${verdict[vulkan2]})"
