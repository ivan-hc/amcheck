#!/bin/bash
# Aggregate one run's chunk outputs into the tracked results lists.
# Single source of truth, called by the "Process log results" step and by
# the Push-step retry path (which rebuilds the same aggregation on a fresh
# base after losing a push race). CWD must be the workspace root.
# Byte order matters (comm --check-order downstream): pin C locale so this
# behaves identically on any runner or local machine.
export LC_ALL=C
# sibling scripts are found from this script's location, not the caller's CWD
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p results
rm -f failing
for LogFile in results/out-* results/job-*/out-*; do
  echo '-----------------------------------------------------------------'
  echo "$LogFile out"
  echo '-----------------------------------------------------------------'
  [ -f "$LogFile" ] && cat "$LogFile"
  echo '-----------------------------------------------------------------'
  [ -f "$LogFile" ] || continue
  jobdir=$(dirname "$LogFile")
  appname=$(basename "$LogFile" | cut -d'-' -f2-)
  echo '-----------------------------------------------------------------'
  echo "$appname"
  echo '-----------------------------------------------------------------'
  KoFile="$jobdir/ko-$appname"
  OkFile="$jobdir/ok-$appname"
  SkipFile="$jobdir/skip-$appname"
  if [[ -f "$KoFile" ]]; then
    echo "$appname" | tee -a failing results/excluded
    rm -f "$KoFile"
    # A retested app that fails again must not linger in tested.
    if [ -f results/tested ]; then grep -vxF "$appname" results/tested > results/tested.tmp || true; mv results/tested.tmp results/tested; fi
    cat "$LogFile" | grep -E '(^.*=.*$|^.*----.*$)' >> results/log
    sort -u results/excluded -o results/excluded
    sort -u failing -o failing
    git add results/excluded
  elif [[ -f "$SkipFile" ]]; then
    # Policy skip (blocklist/static): not a failure, but the app stays out
    # of the tested set. Recorded in excluded (the don't-retest list) without
    # touching the failing record, so the verdict job stays green on skips.
    echo "$appname" >> results/excluded
    rm -f "$SkipFile"
    if [ -f results/tested ]; then grep -vxF "$appname" results/tested > results/tested.tmp || true; mv results/tested.tmp results/tested; fi
    cat "$LogFile" | grep -E '(^.*=.*$|^.*----.*$)' >> results/log
    sort -u results/excluded -o results/excluded
    git add results/excluded
  else
    if [[ -f "$OkFile" ]]; then
      cat "$LogFile" | grep -E '(^.*=.*$|^.*----.*$)' >> results/log
      echo "$appname" >> results/tested
      # A retested app that passes now must leave the excluded list.
      if [ -f results/excluded ]; then grep -vxF "$appname" results/excluded > results/excluded.tmp || true; mv results/excluded.tmp results/excluded; fi
    else
      # No marker: the install died before verdict (runner lost, step
      # timeout, set -e abort). Partial output is not evidence: leave the
      # app unlisted so the next sweep retries it instead of recording a
      # false tested. Trace stays in this job's log (out file echoed above).
      echo "NO-MARKER: $appname has output but neither ok nor ko marker; leaving unlisted for retry"
    fi
  fi
  echo '-----------------------------------------------------------------' >> results/log
  rm -f "$LogFile" "$jobdir/log-$appname" "$jobdir/ok-$appname" "$jobdir/skip-$appname"
done
sort -u results/tested -o results/tested
# Apps measured in THIS run: results/run-apps, written after the rebuild below.
# Not kept across runs, so it holds this run's apps only.
run_apps_tmp=$(mktemp)
# Size records from measured runs (one line per app, latest run wins).
# Consumed here, before results/ is rebuilt below.
for SizeFile in results/size-* results/job-*/size-*; do
  [ -f "$SizeFile" ] || continue
  sizeapp=$(awk '{print $1; exit}' "$SizeFile")
  echo "$sizeapp" >> "$run_apps_tmp"
  if [ -f results/sizes ]; then awk -v a="$sizeapp" '$1 != a' results/sizes > results/sizes.tmp && mv results/sizes.tmp results/sizes; fi
  cat "$SizeFile" >> results/sizes
  rm -f "$SizeFile"
done
[ -f results/sizes ] && sort -u results/sizes -o results/sizes
# results/sized: every app with a size record. Derived from results/sizes, so the
# two cannot disagree. The sweep measures apps that are not in this list.
if [ -f results/sizes ]; then
  awk '{print $1}' results/sizes | LC_ALL=C sort -u > results/sized
fi
# Requirement records from measured runs (one line per app, latest run wins):
#   results/requires      "<app> <REQUIRES entries>"
#   results/requires-raw  "<app> <sonames the loader reported>"
#   results/probes        "<app> opengl=<v> vulkan=<v>"
#   results/evidence      "<app> MAIN=.. NEEDED=.. DLOPEN=.. BUNDLED=.." (evidence.sh)
# Consumed here, before results/ is rebuilt below.
upsert_line() {  # upsert_line <file> <app> <line>
  local f=$1 a=$2 line=$3
  if [ -f "$f" ]; then awk -v a="$a" '$1 != a' "$f" > "$f.tmp" && mv "$f.tmp" "$f"; fi
  printf '%s\n' "$line" >> "$f"
}
# Two layouts: the chunk outputs in place, and the same after the artifact merge.
for ReqDir in results/req-* results/job-*/req-*; do
  [ -d "$ReqDir" ] || continue
  reqapp=${ReqDir##*/req-}
  echo "$reqapp" >> "$run_apps_tmp"
  # Latest run wins, for every app measured in this run. The app's older records are removed
  # first, then this run's files are added. A step that failed or hit the time limit (requirements-timed.sh)
  # writes no file, so nothing from an earlier run stands in for it. Its size is not touched.
  for f in requires requires-raw probes evidence; do
    if [ -f "results/$f" ]; then
      awk -v a="$reqapp" '$1 != a' "results/$f" > "results/$f.tmp" && mv "results/$f.tmp" "results/$f"
    fi
  done
  if [ -f "$ReqDir/requires-$reqapp" ]; then
    upsert_line results/requires "$reqapp" "$reqapp $(paste -sd' ' "$ReqDir/requires-$reqapp")"
  fi
  if [ -f "$ReqDir/requires-raw-$reqapp" ]; then
    upsert_line results/requires-raw "$reqapp" "$reqapp $(paste -sd' ' "$ReqDir/requires-raw-$reqapp")"
  fi
  # results/static-missing: one app per line, latest run wins. The app was measured
  # in this run, so its line is replaced: removed, then added back if the ldd check
  # found missing libraries this time.
  if [ -f results/static-missing ]; then
    awk -v a="$reqapp" '$0 != a' results/static-missing > results/static-missing.tmp && mv results/static-missing.tmp results/static-missing
  fi
  if [ -e "$ReqDir/static-missing-$reqapp" ]; then
    printf '%s\n' "$reqapp" >> results/static-missing
  fi
  if [ -f "$ReqDir/evidence-$reqapp" ]; then
    upsert_line results/evidence "$reqapp" "$(cat "$ReqDir/evidence-$reqapp")"
  fi
  if [ -f "$ReqDir/probe-$reqapp" ]; then
    upsert_line results/probes "$reqapp" "$reqapp $(paste -sd' ' "$ReqDir/probe-$reqapp")"
  fi
  rm -rf "$ReqDir"
done
for f in requires requires-raw probes static-missing evidence; do
  [ -f "results/$f" ] && sort -u "results/$f" -o "results/$f"
done
# StartupWMClass census: the desktop evidence kept by the chunks (wm-<app>/)
# becomes one record per app, latest run wins. wm-class.sh needs no container.
for WmDir in results/wm-* results/job-*/wm-*; do
  [ -d "$WmDir" ] || continue
  wmapp=${WmDir##*/wm-}
  wmfallback=$(cat "$WmDir/exec-fallback" 2>/dev/null || true)
  wmrec=$(bash "$here/scripts/measure/wm-class.sh" --app "$wmapp" --exec-fallback "$wmfallback" \
    --desktops "$WmDir/desktops" --am-desktops "$WmDir/am-desktops" 2>/dev/null || true)
  if [ -n "$wmrec" ]; then upsert_line results/wm-class "$wmapp" "$wmrec"; fi
  rm -rf "$WmDir"
done
[ -f results/wm-class ] && sort -u results/wm-class -o results/wm-class
mkdir -p /tmp/keep
for f in tested tested.prev excluded log sizes sized requires requires-raw probes static-missing evidence wm-class; do
  [ -f "results/$f" ] && cp "results/$f" "/tmp/keep-$f"
done
rm -rf results
mkdir -p results
for f in tested tested.prev excluded log sizes sized requires requires-raw probes static-missing evidence wm-class; do
  [ -f "/tmp/keep-$f" ] && cp "/tmp/keep-$f" "results/$f"
done
# results/run-apps: the apps this run measured, sorted, one per line (may be empty)
LC_ALL=C sort -u "$run_apps_tmp" | grep -v '^$' > results/run-apps || : > results/run-apps
rm -f "$run_apps_tmp"
git add -A results
if git status --porcelain -- results | grep -v -e 'results/tested$' -e 'results/tested.prev$' -e 'results/excluded$' -e 'results/log$' -e 'results/sizes$' -e 'results/sized$' -e 'results/requires$' -e 'results/requires-raw$' -e 'results/probes$' -e 'results/static-missing$' -e 'results/run-apps$' -e 'results/evidence$' -e 'results/wm-class$' | grep -q '^A '; then
  echo "unexpected new tracked file under results/"
  exit 1
fi
