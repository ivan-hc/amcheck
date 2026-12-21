#!/usr/bin/env bash
# Regression test for aggregate-results.sh: a multi-line requirement record
# must become one line per app. Runs the real aggregator in a scratch repo.
# Usage: test-aggregate-results.sh [path-to-aggregate-results.sh]
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
agg=${1:-$here/../aggregate-results.sh}
agg=$(cd "$(dirname "$agg")" && pwd)/$(basename "$agg")
work=$(mktemp -d "${TMPDIR:-/tmp}/agg-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }

cd "$work" && git init -q . && git config user.email t@t && git config user.name t
mkdir -p results/job-1/req-app-a results/job-1/req-app-b
echo 0ad > results/tested
# app-a: three sonames, one per line, as requires-run.sh writes them
printf 'libGL.so.1\nlibasound.so.2\nlibnss3.so\n' > results/job-1/req-app-a/requires-raw-app-a
printf 'asound2 nss3\n' > results/job-1/req-app-a/requires-app-a
printf 'opengl=yes vulkan=no\n' > results/job-1/req-app-a/probe-app-a
# app-b: nothing needed
: > results/job-1/req-app-b/requires-raw-app-b
: > results/job-1/req-app-b/requires-app-b
git add -A && git commit -qm base
bash "$agg" >/dev/null 2>&1; echo "aggregator exit $?"

check "raw: one line per app, sonames joined" "app-a libGL.so.1 libasound.so.2 libnss3.so" "$(head -n 1 results/requires-raw)"
check "raw file has exactly one line per app" "2" "$(wc -l < results/requires-raw | tr -d ' ')"
check "requires: one line per app" "2" "$(wc -l < results/requires | tr -d ' ')"
check "probes: one line" "app-a opengl=yes vulkan=no" "$(cat results/probes)"

# static-missing is latest-run-wins: an app flagged in run 1 and clean in run 2 is not listed
cd "$work" || exit 1
mkdir -p results/job-2/req-app-a
: > results/job-2/req-app-a/requires-raw-app-a
: > results/job-2/req-app-a/requires-app-a
printf 'opengl=no vulkan=no\n' > results/job-2/req-app-a/probe-app-a
git add -A && git commit -qm run2
printf 'app-a\n' > results/static-missing   # run 1 flagged app-a (written by the previous run)
git add -A && git commit -qm run1-state
bash "$agg" >/dev/null 2>&1
check "static-missing: app clean in this run is removed" "" "$(grep -x app-a results/static-missing 2>/dev/null)"
mkdir -p results/job-3/req-app-a && printf 'libfoo.so.3\n' > results/job-3/req-app-a/requires-raw-app-a && printf 'foo3\n' > results/job-3/req-app-a/requires-app-a && : > results/job-3/req-app-a/static-missing-app-a
bash "$agg" >/dev/null 2>&1
check "static-missing: flagged again in a later run is listed" "app-a" "$(grep -x app-a results/static-missing 2>/dev/null)"

# results/sized lists every app with a size record, and only those
cd "$work" || exit 1
printf 'app-a dload=1 install=2 appimage=no ai_file=- ai_bytes=- fuse2=no\napp-b dload=0 install=- appimage=no ai_file=- ai_bytes=- fuse2=no\n' > results/sizes
git add -A && git commit -qm sizes-base
bash "$agg" >/dev/null 2>&1
check "sized: one line per app with a size record" "app-a app-b" "$(paste -sd' ' results/sized)"
check "sized: kept across the results reset" "yes" "$(test -f results/sized && echo yes)"
check "sized: no duplicate lines" "2" "$(wc -l < results/sized | tr -d ' ')"

# run-apps: this run's apps only. An app measured in an earlier run stays in
# sizes but must not be in run-apps.
cd "$work" || exit 1
printf 'old-app dload=1 install=2 appimage=no ai_file=- ai_bytes=- fuse2=no\n' >> results/sizes
git add -A && git commit -qm old-app-in-results
mkdir -p results/job-9 && printf 'new-app dload=5 install=6 appimage=no ai_file=- ai_bytes=- fuse2=no\n' > results/job-9/size-new-app
bash "$agg" >/dev/null 2>&1
check "run-apps: only the app measured in this run" "new-app" "$(paste -sd' ' results/run-apps)"
check "run-apps: the older app is still in sizes" "yes" "$(grep -q '^old-app ' results/sizes && echo yes)"
bash "$agg" >/dev/null 2>&1
check "run-apps: empty when nothing was measured" "" "$(cat results/run-apps)"

# evidence: one line per app from its record, latest run wins
cd "$work" || exit 1
mkdir -p results/job-11/req-evapp
printf 'evapp MAIN=shared/bin/evapp NEEDED=libz.so.1 DLOPEN=libGL.so.1 BUNDLED=libz.so.1\n' > results/job-11/req-evapp/evidence-evapp
bash "$agg" >/dev/null 2>&1
check "evidence: the app's line is kept" "evapp MAIN=shared/bin/evapp NEEDED=libz.so.1 DLOPEN=libGL.so.1 BUNDLED=libz.so.1" "$(grep '^evapp ' results/evidence)"
check "evidence: kept across the reset" "yes" "$(test -f results/evidence && echo yes)"

# requirement time limit: an app that timed out in this run loses its older records, keeps its size
cd "$work" || exit 1
printf 'tmo-app dload=7 install=8 appimage=no ai_file=- ai_bytes=- fuse2=no\n' >> results/sizes
printf 'tmo-app OldEntry\nkeep-app KeptEntry\n' > results/requires
printf 'tmo-app libold.so.1\nkeep-app libkept.so.1\n' > results/requires-raw
printf 'tmo-app opengl=yes vulkan=no opengl_missing=- vulkan_missing=-\n' > results/probes
printf 'tmo-app MAIN=old NEEDED=- DLOPEN=- BUNDLED=-\n' > results/evidence
printf 'tmo-app\n' > results/static-missing
git add -A && git commit -qm tmo-base
mkdir -p results/job-12/req-tmo-app && : > results/job-12/req-tmo-app/requirements-timeout-tmo-app
bash "$agg" >/dev/null 2>&1
check "timeout: the app's older requires record is removed" "" "$(grep '^tmo-app ' results/requires)"
check "timeout: the app's older raw record is removed" "" "$(grep '^tmo-app ' results/requires-raw)"
check "timeout: the app's older probe is removed" "" "$(grep '^tmo-app ' results/probes)"
check "timeout: the app's older evidence is removed" "" "$(grep '^tmo-app ' results/evidence)"
check "timeout: the app's static-missing line is removed" "" "$(grep -x tmo-app results/static-missing)"
check "timeout: other apps' records are kept" "keep-app KeptEntry" "$(cat results/requires)"
check "timeout: the app keeps its size" "yes" "$(grep -q '^tmo-app dload=7' results/sizes && echo yes)"
check "timeout: the app is in run-apps (it was measured, so write-back sees it)" "tmo-app" "$(paste -sd' ' results/run-apps)"

# a requirement step that failed (no record files, no marker): the older records of that app are removed too
cd "$work" || exit 1
printf 'fail-app dload=3 install=4 appimage=no ai_file=- ai_bytes=- fuse2=no\n' >> results/sizes
printf 'fail-app OldEntry\nkeep-app KeptEntry\n' > results/requires
printf 'fail-app libold.so.9\n' > results/requires-raw
printf 'fail-app opengl=yes vulkan=no opengl_missing=- vulkan_missing=-\n' > results/probes
printf 'fail-app MAIN=old NEEDED=- DLOPEN=- BUNDLED=-\n' > results/evidence
git add -A && git commit -qm fail-base
mkdir -p results/job-13/req-fail-app && : > results/job-13/req-fail-app/.empty
bash "$agg" >/dev/null 2>&1
check "failed step: the app's older requires record is removed" "" "$(grep '^fail-app ' results/requires)"
check "failed step: the app's older raw record is removed" "" "$(grep '^fail-app ' results/requires-raw)"
check "failed step: the app's older probe is removed" "" "$(grep '^fail-app ' results/probes)"
check "failed step: the app's older evidence is removed" "" "$(grep '^fail-app ' results/evidence)"
check "failed step: other apps' records are kept" "keep-app KeptEntry" "$(cat results/requires)"
check "failed step: the app keeps its size" "yes" "$(grep -q '^fail-app dload=3' results/sizes && echo yes)"

# StartupWMClass census: the desktop evidence kept by a chunk becomes one record
# per app, kept across the results reset and replaced by a later run
cd "$work" || exit 1
mkdir -p results/job-14/wm-wmapp/desktops results/job-14/wm-wmapp/am-desktops
printf 'wmapp\n' > results/job-14/wm-wmapp/exec-fallback
printf '[Desktop Entry]\nExec=wmapp %%U\n' > results/job-14/wm-wmapp/desktops/wmapp.desktop
git add -A && git commit -qm wm-base
bash "$agg" >/dev/null 2>&1
check "wm-class: the derived record is kept" "wmapp source=binary desktop=wmapp.desktop class=wmapp" "$(grep '^wmapp ' results/wm-class)"
check "wm-class: kept across the reset" "yes" "$(test -f results/wm-class && echo yes)"
check "wm-class: the evidence dir is consumed" "no" "$([ -d results/job-14/wm-wmapp ] && echo yes || echo no)"
mkdir -p results/job-15/wm-wmapp/desktops
printf 'wmapp\n' > results/job-15/wm-wmapp/exec-fallback
printf '[Desktop Entry]\nExec=wmapp\n' > results/job-15/wm-wmapp/desktops/org.example.Wmapp.desktop
bash "$agg" >/dev/null 2>&1
check "wm-class: one line per app after a later run" "1" "$(grep -c '^wmapp ' results/wm-class)"
check "wm-class: the later run's reverse-DNS record wins" "wmapp source=reverse-dns desktop=org.example.Wmapp.desktop class=org.example.Wmapp" "$(grep '^wmapp ' results/wm-class)"

[ "$fail" -eq 0 ] && echo "all aggregate tests passed"
exit "$fail"
