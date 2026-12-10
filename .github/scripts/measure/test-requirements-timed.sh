#!/usr/bin/env bash
# Tests for requirements-timed.sh: the time limit covers the requirement step, and expiry leaves
# no requirements record. Fake requires-run.sh and probe-run.sh stand in for the real ones (no
# docker). Exit 0 only when every case matches.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
wrapper="$here/requirements-timed.sh"
work=$(mktemp -d "${TMPDIR:-/tmp}/req-timed-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }

fakes="$work/fakes"; mkdir -p "$fakes"
# fake programs: each reads its behaviour from a file, so one fake set serves every case
cat > "$fakes/requires-run.sh" <<'EOF'
#!/usr/bin/env bash
# args: root dir app gui out
sleep "$(cat "$FAKE_DIR/requires-sleep" 2>/dev/null || echo 0)"
echo "requires-run" >> "$FAKE_DIR/calls"
printf 'zz-app\n' > "$5/requires-zz-app"
exit "$(cat "$FAKE_DIR/requires-exit" 2>/dev/null || echo 0)"
EOF
cat > "$fakes/probe-run.sh" <<'EOF'
#!/usr/bin/env bash
sleep "$(cat "$FAKE_DIR/probe-sleep" 2>/dev/null || echo 0)"
echo "probe-run" >> "$FAKE_DIR/calls"
printf 'opengl=yes vulkan=no\n' > "$4/probe-zz-app"
exit 0
EOF
chmod +x "$fakes"/*.sh

run() {  # run <gui> <limit> <wrapper-file> -> sets rc, out, elapsed
  local gui=$1 limit=$2 w=$3
  out="$work/out"; rm -rf "$out" "$work/calls" "$work/summary"
  : > "$work/summary"
  t0=$(date +%s)
  FAKE_DIR="$work" REQ_SCRIPTS_DIR="$fakes" REQ_CLEAN_IMAGES="" GITHUB_STEP_SUMMARY="$work/summary" \
    bash "$w" /opt dir zz-app "$gui" "$out" "$limit" > "$work/stdout" 2>&1
  rc=$?
  elapsed=$(( $(date +%s) - t0 ))
}
reset_fakes() { rm -f "$work/requires-sleep" "$work/probe-sleep" "$work/requires-exit"; }

# 1. quick success, GUI app: both records written, no marker
reset_fakes; run yes 30 "$wrapper"
check "success: exit 0" "0" "$rc"
check "success: requires and probe written" "yes" "$(test -f "$out/requires-zz-app" && test -f "$out/probe-zz-app" && echo yes)"
check "success: no timeout marker" "0" "$(ls "$out" | grep -c '^requirements-timeout-' || true)"

# 2. the requires step runs past the limit: no record, marker, exit 0, stops near the limit
reset_fakes; echo 30 > "$work/requires-sleep"; run yes 3 "$wrapper"
check "requires expiry: exit 0" "0" "$rc"
check "requires expiry: marker written" "yes" "$(test -f "$out/requirements-timeout-zz-app" && echo yes)"
check "requires expiry: no requirement record kept" "0" "$(ls "$out" | grep -c -E '^(requires|probe)-' || true)"
check "requires expiry: stopped near the limit (under 10 s for a 3 s limit)" "yes" "$([ "$elapsed" -lt 10 ] && echo yes || echo no)"
check "requires expiry: summary line names the stage" "1" "$(grep -c 'timeout for zz-app during requires-run' "$work/summary")"

# 3. requires finishes, then the probe runs past the remaining time: the requires record is discarded too
reset_fakes; echo 10 > "$work/probe-sleep"; run yes 3 "$wrapper"
check "probe expiry: marker written" "yes" "$(test -f "$out/requirements-timeout-zz-app" && echo yes)"
check "probe expiry: requires record discarded with the rest" "no" "$(test -f "$out/requires-zz-app" && echo yes || echo no)"
check "probe expiry: summary line names the probe" "1" "$(grep -c 'during probe' "$work/summary")"

# 4. CLI app (gui no): the probe never runs, and a slow requires step still expires
reset_fakes; run no 30 "$wrapper"
check "gui no: no probe call" "0" "$(grep -c 'probe-run' "$work/calls" 2>/dev/null || true)"
check "gui no: requires record written" "yes" "$(test -f "$out/requires-zz-app" && echo yes)"

# 5. a failing check (not a timeout) keeps its records and ends the chunk with exit 0
reset_fakes; echo 1 > "$work/requires-exit"; run yes 30 "$wrapper"
check "failing requires: exit 0" "0" "$rc"
check "failing requires: no timeout marker" "0" "$(ls "$out" | grep -c '^requirements-timeout-' || true)"
check "failing requires: message written" "1" "$(grep -c 'requirement check failed for zz-app' "$work/summary")"

# 6. usage errors are refused
reset_fakes; run yes abc "$wrapper"
check "non-numeric limit: exit 2" "2" "$rc"

# planted: the time limit removed from requires-run's call must make case 2 fail
planted="$work/planted.sh"
sed 's/timeout -k 30 "\$left" bash "\$scripts\/requires-run.sh"/bash "$scripts\/requires-run.sh"/' "$wrapper" > "$planted"
if cmp -s "$wrapper" "$planted"; then
  echo "FAIL planted: sed did not change the wrapper"; fail=1
else
  reset_fakes; echo 30 > "$work/requires-sleep"; run yes 3 "$planted"
  # without the limit, requires-run returns late and only the budget check before the probe expires
  if grep -q 'during requires-run' "$work/summary"; then
    echo "FAIL planted: the planted copy still shows the requires-stage expiry (the sed did not remove the limit)"; fail=1
  else
    echo "ok   planted (no limit on requires-run): case 2 would fail, the requires-stage expiry is absent"
  fi
fi

[ "$fail" -eq 0 ] && echo "all requirements-timed tests passed"
exit "$fail"
