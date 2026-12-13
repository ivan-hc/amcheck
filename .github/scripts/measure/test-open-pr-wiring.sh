#!/usr/bin/env bash
# Guard: every workflow that calls the reusable core (_amcheck-core.yml) must pass open_pr through,
# and must declare open_pr as a dispatch input. A caller without it silently runs with open_pr off.
# Text check of the workflow files, with a planted copy that must fail.
# Usage: test-open-pr-wiring.sh [workflows-dir]
set -u
here=$(cd "$(dirname "$0")" && pwd)
dir=${1:-$here/../../workflows}
work=$(mktemp -d "${TMPDIR:-/tmp}/open-pr-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }

# wiring <dir>: "<callers> <callers passing open_pr> <dispatch callers declaring open_pr>"
wiring() {
  local d=$1 f callers=0 passing=0 declared=0
  for f in "$d"/*.yml; do
    grep -q '_amcheck-core.yml' "$f" || continue
    callers=$((callers + 1))
    grep -Eq '^ +open_pr: \$\{\{.*inputs\.open_pr' "$f" && passing=$((passing + 1))
    grep -Eq '^ +open_pr:$' "$f" && declared=$((declared + 1))
  done
  echo "$callers $passing $declared"
}

read -r c p d <<< "$(wiring "$dir")"
check "every caller of the core passes open_pr ($p of $c)" "$c $c" "$c $p"
check "every caller declares open_pr as a dispatch input ($d of $c)" "$c $c" "$c $d"
check "at least one caller exists" "yes" "$([ "$c" -ge 1 ] && echo yes || echo no)"

# planted: the pass-through removed from the manual workflow must be caught
mkdir -p "$work/wf" && cp "$dir"/*.yml "$work/wf/"
sed -i '/open_pr: \${{ inputs.open_pr == true/d' "$work/wf/AMCHECK-manual-and-upload-icons.yml"
read -r pc pp pd <<< "$(wiring "$work/wf")"
if [ "$pp" -lt "$pc" ]; then echo "ok   planted (pass-through removed): caught ($pp of $pc pass it)"; else echo "FAIL planted: removal not caught"; fail=1; fi
: "$pd"

# The icons that open-pr adds to the site travel as icons-chunk-* artifacts: the chunk
# uploads them, the open-pr job downloads them. Losing either half silently drops icons.
core="$dir/_amcheck-core.yml"
check "chunk uploads icons when open_pr is on" "yes" \
  "$(grep -Eq 'inputs\.upload_icons \|\| inputs\.open_pr' "$core" && echo yes || echo no)"
check "open-pr downloads icons-chunk-*" "yes" \
  "$(grep -Eq 'pattern: icons-chunk-\*' "$core" && echo yes || echo no)"
check "open-pr commits icons with apps" "yes" \
  "$(grep -Eq 'git add -- apps icons' "$core" && echo yes || echo no)"
# planted: the upload condition narrowed back to upload_icons must be caught
cp "$core" "$work/core.yml"
sed -i 's/inputs\.upload_icons || inputs\.open_pr == .true./inputs.upload_icons/' "$work/core.yml"
if grep -Eq 'inputs\.upload_icons \|\| inputs\.open_pr' "$work/core.yml"; then echo "FAIL planted: upload condition change not caught"; fail=1
else echo "ok   planted (icons upload narrowed): caught"; fi

# The requirement images come from the registry now: both jobs that need them run
# pull-requirement-images.sh, whose own test covers what it pulls and retags
# (test-pull-requirement-images.sh). Here: the wiring only. Count invocations, not
# mentions: the script name also appears in comments.
calls() { grep -Ex ' *bash [^ ]*/pull-requirement-images\.sh' "$1" | grep -c .; }
check "both measure jobs pull the requirement images" "2" "$(calls "$core")"
check "core no longer builds the requirement images" "no" \
  "$(grep -Eq 'docker build .*amcheck-req' "$core" && echo yes || echo no)"
# planted: one of the two pull calls removed must be caught
cp "$core" "$work/core.yml"
sed -i '/^ *bash amcheck\/.github\/scripts\/measure\/pull-requirement-images\.sh$/d' "$work/core.yml"
if [ "$(calls "$work/core.yml")" -lt 2 ]; then echo "ok   planted (one pull call removed): caught"; else echo "FAIL planted: pull call removal not caught"; fail=1; fi
pinning() {  # pinning <dir> -> number of callers passing req_images_tag
  local d=$1 f n=0
  for f in "$d"/*.yml; do
    grep -q '_amcheck-core.yml' "$f" || continue
    grep -Eq '^ +req_images_tag: \$\{\{ inputs\.req_images_tag' "$f" && n=$((n + 1))
  done
  echo "$n"
}
pp=$(pinning "$dir")
check "every caller passes req_images_tag ($pp of $c)" "$c" "$pp"
# planted: the pin removed from a caller must be caught
sed -i '/req_images_tag: \${{ inputs.req_images_tag/d' "$work/wf/AMCHECK.yml"
if [ "$(pinning "$work/wf")" -lt "$c" ]; then echo "ok   planted (req_images_tag removed): caught"; else echo "FAIL planted: req_images_tag removal not caught"; fail=1; fi

[ "$fail" -eq 0 ] && echo "all open_pr wiring tests passed"
exit "$fail"
