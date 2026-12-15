#!/usr/bin/env bash
# Requirement check for one installed app. Runs on the sweep host, which must
# have docker. Each check runs in a fresh container from the minimal base.
#
# Usage: requires-run.sh <opt-root> <install-dir> <app> <gui yes|no> <out-dir>
# Output in <out-dir>:
#   requires-raw-<app>  missing sonames, as the loader reported them
#   requires-<app>      REQUIRES entries, one per soname (soname-name.sh)
# A soname is kept only if BOTH runs report it (the control).
#
# Env: REQ_BASE   base image   (default amcheck-req-base:local)
#      REQ_XVFB   Xvfb image   (default amcheck-req-xvfb:local)
#      REQ_SECS   seconds the GUI app runs (default 30)
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=lib-main.sh
. "$here/lib-main.sh"
user_flags=$(run_user_flags)

if [ "$#" -ne 5 ]; then
  echo "usage: requires-run.sh <opt-root> <install-dir> <app> <gui yes|no> <out-dir>" >&2
  exit 2
fi
root=$1 dir=$2 app=$3 gui=$4 out=$5
tree="$root/$dir"
[ -d "$tree" ] || { echo "requires-run: no directory $tree" >&2; exit 1; }
case "$gui" in yes | no) ;; *) echo "requires-run: gui must be yes or no" >&2; exit 2 ;; esac
# mount mode needs libfuse2 in the static and runtime container; extract mode must not have it
base=${REQ_BASE:-$([ "${REQ_APPIMAGE_MODE:-single}" = mount ] && echo amcheck-req-fuse:local || echo amcheck-req-base:local)}
xvfb_img=${REQ_XVFB:-amcheck-req-xvfb:local}
secs=${REQ_SECS:-30}
mkdir -p "$out" || exit 1
# Resolve the mains on the host (the /usr/local/bin links live there); in the
# container the tree appears as /app, so pass paths relative to the tree.
treeroot=$(cd "$tree" && pwd -P)
mains_rel=""
while IFS= read -r m; do
  [ -n "$m" ] || continue
  mains_rel="${mains_rel:+$mains_rel$'\n'}${m#"$treeroot"/}"
done <<< "$(find_mains "$tree" "$app" 2>/dev/null || true)"
# How AppImages run inside containers. single (default): one extraction and one launch (single-run.sh).
# extract: the AppImage is extracted
# or run with APPIMAGE_EXTRACT_AND_RUN=1, no FUSE. mount: the container gets FUSE
# (privileged: SYS_ADMIN, /dev/fuse, AppArmor unconfined) and the AppImage runs from
# its FUSE mount, with no extraction.
mode=${REQ_APPIMAGE_MODE:-single}
case "$mode" in
  extract) appimage_flags="-e REQ_APPIMAGE_MODE=extract"; appimage_env="-e APPIMAGE_EXTRACT_AND_RUN=1" ;;
  mount) appimage_flags="-e REQ_APPIMAGE_MODE=mount --device /dev/fuse --cap-add SYS_ADMIN --security-opt apparmor=unconfined"; appimage_env="" ;;
  single) appimage_flags="-e REQ_APPIMAGE_MODE=single"; appimage_env="" ;;
  *) echo "REQ_APPIMAGE_MODE must be extract, mount or single" >&2; exit 2 ;;
esac
# single: one extraction, one static pass, one launch (single-run.sh writes all outputs)
if [ "$mode" = single ]; then
  exec bash "$here/single-run.sh" "$root" "$dir" "$app" "$gui" "$out"
fi

work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/req.XXXXXX") || exit 1
xdir="$work/x11"
xname="req-x-$$"
mkdir -p "$xdir"
cleanup() {
  docker rm -f "$xname" >/dev/null 2>&1 || true
  # Files written by root inside a container cannot be removed by the host
  # user, so the delete runs in a container too.
  docker run --rm -v "$work":/w "$base" sh -c 'rm -rf /w/* /w/.[!.]* 2>/dev/null' >/dev/null 2>&1 || true
  rm -rf "$work" 2>/dev/null || true
}
trap cleanup EXIT

# 1. static check (ldd), twice. It runs in the base container with the
#    AppImage's own libraries on LD_LIBRARY_PATH, so the runner's libraries
#    cannot satisfy it.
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

for run in 1 2; do
  runwork="$work/run$run"
  mkdir -p "$runwork/extract"
  docker run --rm --network none $appimage_flags -e "REQ_MAINS_REL=$mains_rel" \
    -v "$tree":/app:ro -v "$runwork/extract":/work -v "$here":/scripts:ro \
    "$base" bash /scripts/requires-static.sh /app "$app" /work \
    > "$runwork/static.txt" 2> "$runwork/static.err" || {
      echo "requires-run: static check failed in run $run, see $runwork/static.err" >&2
      cat "$runwork/static.err" >&2
      exit 1; }
  cp "$runwork/static.err" "$out/static-run$run-$app.log" 2>/dev/null || true
done
comm -12 <(sort -u "$work/run1/static.txt") <(sort -u "$work/run2/static.txt") | grep -v '^$' > "$work/static-missing"

if [ -s "$work/static-missing" ]; then
  # ldd found libraries the app needs and the bundle does not carry. The
  # runtime check and the probe are skipped: their results would only add
  # to this list.
  cp "$work/static-missing" "$out/requires-raw-$app"
  : > "$out/static-missing-$app"
  echo "requires $app: ldd reports missing libraries, runtime check skipped"
else
  # 2. runtime check (GUI apps only), twice. The static check found nothing.
  for run in 1 2; do
    runwork="$work/run$run"
    : > "$runwork/runtime.txt"
    if [ "$gui" = yes ]; then
      # a fresh X server for every launch: a second client on a shared server behaves differently
      start_xvfb || { echo "requires-run: Xvfb did not start for run $run" >&2; exit 1; }
      docker run --rm --network none $user_flags $appimage_flags -e "REQ_MAINS_REL=$mains_rel" -e "REQ_APP_ARGS=$(app_args_text "$app")" \
        -e DISPLAY=:99 -e LIBGL_ALWAYS_SOFTWARE=1 -e LIBGL_DRI3_DISABLE=1 \
        $appimage_env \
        -v "$tree":/app:ro -v "$xdir":/tmp/.X11-unix -v "$here":/scripts:ro \
        "$base" bash /scripts/requires-runtime.sh /app "$app" "$secs" \
        > "$runwork/runtime.txt" 2> "$runwork/runtime.err"
      cp "$runwork/runtime.err" "$out/runtime-run$run-$app.log" 2>/dev/null || true
      echo "runtime run $run for $app, first stderr lines:" >&2
      head -n 5 "$runwork/runtime.err" >&2 2>/dev/null || true
    fi
    sort -u "$runwork/runtime.txt" > "$runwork/union.txt"
  done
  comm -12 "$work/run1/union.txt" "$work/run2/union.txt" | grep -v '^$' > "$out/requires-raw-$app" || true
fi

# static evidence (what the main executable names): NEEDED, DLOPEN strings, named bundled libs.
# Written next to the verdicts; not written into REQUIRES.
ev_root=$work/run1/extract/squashfs-root
[ -d "$ev_root" ] || ev_root=$tree
bash "$here/evidence-run.sh" "$ev_root" "$app" "$out/evidence-$app" \
  || echo "requires-run: evidence failed for $app" >&2
if [ -s "$out/requires-raw-$app" ]; then
  while IFS= read -r s; do bash "$here/soname-name.sh" "$s"; done < "$out/requires-raw-$app" \
    | sort -u | paste -sd' ' - > "$out/requires-$app"
else
  : > "$out/requires-$app"
fi
echo "requires $app: raw=[$(paste -sd' ' "$out/requires-raw-$app" 2>/dev/null)] entries=[$(cat "$out/requires-$app")] static_missing=$([ -e "$out/static-missing-$app" ] && echo yes || echo no)"
