#!/usr/bin/env bash
# Guard: every job that checks out AM takes the commit from the am-ref job (resolved once per
# run), so matrix chunks cannot drift onto different install scripts. Text check of the workflow.
# Usage: test-am-ref.sh [workflow-file]
set -u
here=$(cd "$(dirname "$0")" && pwd)
wf=${1:-$here/../workflows/_amcheck-core.yml}
work=$(mktemp -d "${TMPDIR:-/tmp}/am-ref-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }

# one AM checkout = a "repository: ${{ env.REPO }}" line; its ref line must follow it
audit() {  # audit <file> -> "<checkouts> <with am-ref ref> <other uses of an AM ref>"
  awk '
    /repository: \$\{\{ env\.REPO \}\}/ { n++; getline nxt; if (nxt ~ /ref: \$\{\{ needs\.am-ref\.outputs\.sha \}\}/) ok++ }
    /env\.AM_REF|\$\{\{ inputs\.am_ref \}\}.*ref:/ { other++ }
    END { print n+0, ok+0, other+0 }' "$1"
}
read -r n ok other <<< "$(audit "$wf")"
check "every AM checkout uses the am-ref SHA ($ok of $n)" "$n $n 0" "$n $ok $other"
[ "$n" -ge 3 ] || { echo "FAIL: expected at least 3 AM checkouts, found $n"; fail=1; }

# a job that uses the am-ref output lists am-ref in its needs
miss=$(awk '
  /^  [a-z-]+:$/ { job = $1; hasneed[job] = 0 }
  /^    needs:.*am-ref/ { hasneed[job] = 1 }
  /needs\.am-ref\.outputs\.sha/ { uses[job] = 1 }
  END { for (j in uses) if (!hasneed[j]) printf "%s ", j }' "$wf")
check "every job using the am-ref output needs am-ref" "" "$miss"

# the input defaults to empty (latest commit), not a fixed SHA
def=$(awk '/^      am_ref:/ { f = 1 } f && /default:/ { print $2; exit }' "$wf")
check "am_ref defaults to empty" '""' "$def"

# planted: a checkout with a fixed ref must be caught
sed '0,/ref: \${{ needs.am-ref.outputs.sha }}/s//ref: 0123456789abcdef0123456789abcdef01234567/' "$wf" > "$work/p.yml"
read -r pn pok _ <<< "$(audit "$work/p.yml")"
if [ "$pok" -lt "$pn" ]; then echo "ok   planted: a checkout with a fixed ref is caught"; else echo "FAIL planted: not caught ($pok of $pn)"; fail=1; fi

[ "$fail" -eq 0 ] && echo "all am-ref tests passed"
exit "$fail"
