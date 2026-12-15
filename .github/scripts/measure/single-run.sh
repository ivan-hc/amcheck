#!/usr/bin/env bash
# Single-extraction requirement path (REQ_APPIMAGE_MODE=single). Called by requires-run.sh
# with the same arguments and writing the same files as the extract path:
#   1. extract the AppImage once (base container, no FUSE);
#   2. static ldd once on the extracted tree (base container);
#   3. if ldd found nothing missing and the app is a GUI app: one launch of the extracted
#      AppRun under Xvfb with software GL and lavapipe (GL container). Its maps give both
#      probe verdicts, and its stderr gives the loader's missing library.
# A non-AppImage app (for example an archive install) has no AppRun, so it takes the
# extract path unchanged.
# Usage: single-run.sh <opt-root> <install-dir> <app> <gui yes|no> <out-dir>
# Env: SINGLE_SECS (launch window, default 20), REQ_BASE, PROBE_GL_IMAGE, REQ_XVFB.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=lib-main.sh
. "$here/lib-main.sh"
user_flags=$(run_user_flags)

if [ "$#" -ne 5 ]; then
  echo "usage: single-run.sh <opt-root> <install-dir> <app> <gui yes|no> <out-dir>" >&2
  exit 2
fi
root=$1 dir=$2 app=$3 gui=$4 out=$5
tree="$root/$dir"
[ -d "$tree" ] || { echo "single-run: no directory $tree" >&2; exit 1; }
case "$gui" in yes | no) ;; *) echo "single-run: gui must be yes or no" >&2; exit 2 ;; esac
mkdir -p "$out" || exit 1

main=$(find_appimage "$tree" "$app") || main=""
if [ -z "$main" ]; then
  echo "single-run: $app is not an AppImage, using the extract path" >&2
  exec env REQ_APPIMAGE_MODE=extract bash "$here/requires-run.sh" "$root" "$dir" "$app" "$gui" "$out"
fi
mainname=${main##*/}

base=${REQ_BASE:-amcheck-req-base:local}
gl_img=${PROBE_GL_IMAGE:-amcheck-req-gl:local}
xvfb_img=${REQ_XVFB:-amcheck-req-xvfb:local}
secs=${SINGLE_SECS:-20}

work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/single.XXXXXX") || exit 1
xdir="$work/x11"
xname="single-x-$$"
mkdir -p "$xdir" "$work/ext"
cleanup() {
  docker rm -f "$xname" >/dev/null 2>&1 || true
  docker run --rm -v "$work":/w "$base" sh -c 'rm -rf /w/* /w/.[!.]* 2>/dev/null' >/dev/null 2>&1 || true
  rm -rf "$work" 2>/dev/null || true
}
trap cleanup EXIT

# 1. extract once: the AppImage writes squashfs-root into the working directory. The tree is
# root-owned and mode 0700; chmod opens it for the host, which reads it for evidence.
docker run --rm --network none -v "$tree":/app:ro -v "$work/ext":/work -w /work "$base" \
  sh -c "\"/app/$mainname\" --appimage-extract >/work/extract.log 2>&1 && chmod -R a+rX /work/squashfs-root" || true
x="$work/ext/squashfs-root"
[ -d "$x" ] || { echo "single-run: extraction produced no tree for $app" >&2; exit 1; }

# 2. static ldd once, on the extracted tree
docker run --rm --network none -v "$x":/tree:ro -v "$here":/scripts:ro "$base" \
  bash /scripts/requires-static-tree.sh /tree > "$work/static.txt" 2> "$work/static.err" || {
    echo "single-run: static check failed for $app" >&2; cat "$work/static.err" >&2; exit 1; }
cp "$work/static.err" "$out/static-run1-$app.log" 2>/dev/null || true
grep -v '^$' "$work/static.txt" | sort -u > "$work/static-missing"

raw="$work/raw"
if [ -s "$work/static-missing" ]; then
  # ldd found missing libraries: they are the requirements; no launch (as the extract path)
  cp "$work/static-missing" "$raw"
  : > "$out/static-missing-$app"
  echo "single-run: ldd reports missing libraries for $app, launch skipped" >&2
else
  : > "$raw"
  if [ "$gui" = yes ]; then
    # 3. one launch under Xvfb
    docker run -d --rm --name "$xname" -v "$xdir":/tmp/.X11-unix "$xvfb_img" \
      Xvfb :99 -screen 0 1280x800x24 +extension GLX +render -noreset >/dev/null || {
        echo "single-run: could not start Xvfb sidecar" >&2; exit 1; }
    for _ in $(seq 1 30); do [ -S "$xdir/X99" ] && break; sleep 1; done
    [ -S "$xdir/X99" ] || { echo "single-run: Xvfb socket never appeared" >&2; exit 1; }
    docker run --rm --network none $user_flags -e "REQ_APP_ARGS=$(app_args_text "$app")" \
      -e DISPLAY=:99 -e LIBGL_ALWAYS_SOFTWARE=1 -e LIBGL_DRI3_DISABLE=1 \
      -e VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json \
      -v "$x":/app:ro -v "$xdir":/tmp/.X11-unix -v "$here":/scripts:ro \
      "$gl_img" bash /scripts/launch-once.sh /app "$secs" > "$work/launch.txt" 2> "$work/launch.err"
    cp "$work/launch.err" "$out/runtime-run1-$app.log" 2>/dev/null || true
    echo "single launch for $app, first stderr lines:" >&2
    head -n 5 "$work/launch.err" >&2 2>/dev/null || true
    lmiss=$(sed -n 's/^launched=[a-z]* loader_error=[a-z]* missing=\([^ ]*\)$/\1/p' "$work/launch.txt" | head -n 1)
    [ -n "$lmiss" ] && [ "$lmiss" != - ] && echo "$lmiss" > "$raw"
    sed -n '2p' "$work/launch.txt" | sed 's/ *$//' > "$out/probe-$app"
    if [ ! -s "$out/probe-$app" ]; then
      echo "single-run: launch produced no verdict for $app" >&2
      rm -f "$out/probe-$app"
    fi
  fi
fi

# static evidence from the same extracted tree (see requires-run.sh)
bash "$here/evidence-run.sh" "$x" "$app" "$out/evidence-$app" || echo "single-run: evidence failed for $app" >&2
cp "$raw" "$out/requires-raw-$app"
if [ -s "$raw" ]; then
  while IFS= read -r s; do bash "$here/soname-name.sh" "$s"; done < "$raw" \
    | sort -u | paste -sd' ' - > "$out/requires-$app"
else
  : > "$out/requires-$app"
fi
echo "requires $app: raw=[$(paste -sd' ' "$raw")] entries=[$(cat "$out/requires-$app")] mode=single"
