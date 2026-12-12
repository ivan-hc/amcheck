#!/usr/bin/env bash
# Tests for install-budget.sh: one budget shared by all install attempts of an app.
# Exit 0 only when every case matches.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
budget=${BUDGET_FILE:-$here/install-budget.sh}
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }

. "$budget"
install_deadline_set 3
left=$(install_left)
check "fresh budget: time left is positive" "yes" "$([ "$left" -gt 0 ] && [ "$left" -le 3 ] && echo yes || echo no)"
sleep 4
left=$(install_left)
check "budget spent after the time passes: zero or less" "yes" "$([ "$left" -le 0 ] && echo yes || echo no)"
install_left >/dev/null
second=$(install_left)
check "the budget does not restart when read again" "yes" "$([ "$second" -le 0 ] && echo yes || echo no)"

# install_attempt: a timed-out am whose child keeps its output open must not hold the attempt
fakebin=$(mktemp -d); trap 'rm -rf "$fakebin"' EXIT
cat > "$fakebin/am" <<'FAKE'
#!/usr/bin/env bash
# a child in its own session keeps stdout and stderr open after am is stopped: timeout signals
# only the process group, and a root child started through sudo is outside it
setsid sleep 60 &
sleep 60
FAKE
chmod +x "$fakebin/am"
install_deadline_set 2
t0=$(date +%s)
PATH="$fakebin:$PATH" install_attempt 1 zz-app "$fakebin/log" >/dev/null 2>&1
rc=$?
elapsed=$(( $(date +%s) - t0 ))
check "install_attempt: returns at the budget (under 15 s), not when the child exits" "yes" "$([ "$elapsed" -lt 15 ] && echo yes || echo no)"
check "install_attempt: reports the timeout status 124" "124" "$rc"

[ "$fail" -eq 0 ] && echo "all install-budget tests passed"
exit "$fail"
