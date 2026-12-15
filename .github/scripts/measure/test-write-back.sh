#!/usr/bin/env bash
# Tests for Phase 3 (write-back.sh). Needs docker with the site tool image.
# Inputs are golden outputs of real runs, listed with their sources in
# fixtures/write-back/SOURCES.txt. The site files are real app files from the
# site repo; fx-gl is a test-only copy of zk under another name.
# Exit 0 only when all checks pass.
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
G="$here/fixtures/write-back"
image=${SITE_TOOL_IMAGE:-registry.gitlab.com/kazam0180/pla-site-tool@sha256:9023cf7721922b7640da1cbd65f9777bf98a1192c37de4e821b788e4df72ada6}
site_src=${SITE_SRC:-$here/fixtures/app-files}
work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/wb-test.XXXXXX") || exit 1
cleanup() {
  docker run --rm -v "$work":/w --entrypoint sh "$image" -c 'rm -rf /w/* /w/.[!.]* 2>/dev/null' >/dev/null 2>&1 || true
  rm -rf "$work" 2>/dev/null || true
}
trap cleanup EXIT
fail=0
check() {  # check <name> <want> <got>
  if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1"; echo "     want: [$2]"; echo "     got:  [$3]"; fail=1; fi
}
fields() { grep -E '^# (SIZE|REQUIRES):' "$1" | paste -sd'|' -; }

# results directory: the golden files of each app, concatenated
res="$work/results"; mkdir -p "$res"
cat "$G/007/sizes" "$G/zk/sizes" "$G/fx-gl/sizes" "$G/fx-skip/sizes" > "$res/sizes"
cat "$G/007/requires-raw" "$G/zk/requires-raw" "$G/fx-gl/requires-raw" "$G/fx-skip/requires-raw" > "$res/requires-raw"
cat "$G/007/probes" "$G/fx-gl/probes" "$G/fx-skip/probes" > "$res/probes"
cat "$G/fx-gl/evidence" > "$res/evidence"
# apps whose ldd check found missing libraries (golden: from the run)
cat "$G/007/static-missing" 2>/dev/null > "$res/static-missing" || : > "$res/static-missing"

# site: real app files, one test-only copy, and one planted bad size
site="$work/site"; mkdir -p "$site/apps"
cp "$site_src/007-nightfire-remastered" "$site/apps/007-nightfire-remastered"
cp "$site_src/zk" "$site/apps/zk"
cp "$site_src/zk" "$site/apps/fx-gl"
cp "$site_src/zk" "$site/apps/bad-dload"
# fx-skip: listed in the skip list, with a hand-set REQUIRES that must survive write-back
cp "$site_src/zk" "$site/apps/fx-skip"
sed -i '/^# SITES:/a # REQUIRES: Hand set' "$site/apps/fx-skip"
# fx-gl: several kinds in the record ("+" between kinds, "_" inside one)
sed -i 's/^\(fx-gl .*\)$/\1 kind=Static_Binary+Portable_Bundle/' "$res/sizes"
printf 'bad-dload dload=abc install=- appimage=no ai_file=- ai_bytes=-\n' >> "$res/sizes"
printf 'bad-dload libz.so.1\n' >> "$res/requires-raw"
for f in 007-nightfire-remastered zk fx-gl bad-dload fx-skip; do cp "$site/apps/$f" "$work/before-$f"; done

# relative paths on purpose: docker -v with a relative path names a volume
(cd "$work" && REQ_SKIP_FILE="$G/skip-list" SITE_TOOL_IMAGE="$image" bash "$here/write-back.sh" site results > "$work/run.txt" 2>&1)
echo "write-back exit $?"

# 1. measured OpenGL-less app, host libraries: SIZE, then the real entries and the marker
# missing libraries carry a leading "*" (fields.sh); FUSE2 and the marker do not
star_libs=$(for w in $(cut -d' ' -f2- "$G/007/requires"); do printf '*%s ' "$w"; done)
want_007="# SIZE: 130520867|# REQUIRES: FUSE2 ${star_libs}Host_Libraries"
check "007: SIZE and REQUIRES from the real run" "$want_007" "$(fields "$site/apps/007-nightfire-remastered")"

# 1b. KIND from the record is written before SIZE, with its spaces restored (007 is an AppImage here)
check "007: KIND written before SIZE" "# KIND: AppImage" "$(grep -E '^# KIND: ' "$site/apps/007-nightfire-remastered")"

# 1c. several kinds: joined with ", ", spaces restored
check "fx-gl: several kinds written as a list" "# KIND: Static Binary, Portable Bundle" "$(grep -E '^# KIND: ' "$site/apps/fx-gl")"

# 2. archive app, measured and nothing needed: SIZE with install, no REQUIRES line
check "zk: SIZE with install, no REQUIRES line" "# SIZE: 11082007 19434125" "$(fields "$site/apps/zk")"

# 3. GL fixture: probe confirmed OpenGL, libGL soname dropped. dload 0, so no SIZE line.
# Its static evidence names and ships libvulkan.so.1 and the probe said vulkan=no, so Vulkan is assumed yes.
check "fx-gl: OpenGL and assumed Vulkan, no SIZE (dload 0)" "# REQUIRES: OpenGL Vulkan" "$(fields "$site/apps/fx-gl")"
check "fx-gl: manifest records the assumption" "1" "$(grep -c '^fx-gl assumed vulkan=yes: libvulkan.so.1 ' "$res/write-back.txt")"

# 3b. skip list: the SIZE is written, the hand-set REQUIRES stays, and the manifest says so
check "fx-skip: SIZE written, hand-set REQUIRES kept" "# SIZE: 1000|# REQUIRES: Hand set" "$(fields "$site/apps/fx-skip")"
check "fx-skip: manifest records the kept requirements" "1" "$(grep -c '^fx-skip kept: listed in the requirements skip list' "$res/write-back.txt")"

# 4. planted: a non-numeric download size is refused and the file restored
check "bad-dload: restored byte for byte" "same" "$(cmp -s "$work/before-bad-dload" "$site/apps/bad-dload" && echo same || echo changed)"
check "bad-dload: listed as rejected" "1" "$(grep -c '^bad-dload rejected' "$res/write-back.txt")"

# 5. the manifest: 3 written + 1 rejected + fx-skip written + fx-skip kept, and one assumption line
check "manifest lines" "7" "$(grep -c . "$res/write-back.txt")"

# 6. every written file still passes the site's validator
for f in 007-nightfire-remastered zk fx-gl; do
  check "validate-apps passes: $f" "ok" "$(docker run --rm -v "$site":/site -w /site --entrypoint sh "$image" -c "pla-site-tool -i apps/$f validate-apps >/dev/null 2>&1 && echo ok || echo fail")"
done

# per-run: with a run-apps file, only the listed apps are written
site2="$work/site2"; mkdir -p "$site2/apps"
cp "$site_src/007-nightfire-remastered" "$site2/apps/007-nightfire-remastered"
cp "$site_src/zk" "$site2/apps/zk"
res2="$work/results2"; rm -rf "$res2"; cp -r "$res" "$res2"
printf '007-nightfire-remastered\n' > "$work/run-apps"
(cd "$work" && SITE_TOOL_IMAGE="$image" bash "$here/write-back.sh" site2 results2 run-apps > "$work/run2.txt" 2>&1)
check "per-run: listed app written" "1" "$(grep -c '^# SIZE' "$site2/apps/007-nightfire-remastered")"
check "per-run: unlisted app left unchanged" "same" "$(cmp -s "$site_src/zk" "$site2/apps/zk" && echo same || echo changed)"
check "per-run: manifest has no line for the unlisted app" "0" "$(grep -c '^zk ' "$res2/write-back.txt")"

[ "$fail" -eq 0 ] && echo "all write-back tests passed"
exit "$fail"
