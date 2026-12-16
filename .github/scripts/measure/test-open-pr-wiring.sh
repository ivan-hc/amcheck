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

# Appending to an existing PR instead of opening a new one every run: the job
# looks the PR up (find-open-pr.sh), checks out its head branch, pushes the new
# commit back onto it and only creates a PR on the no-existing-PR path. Losing
# any of these silently restores one-PR-per-run. (find-open-pr.sh itself is
# covered functionally by test-find-open-pr.sh.)
check "open-pr looks up an existing PR" "yes" \
  "$(grep -Fq 'bash amcheck/.github/scripts/measure/find-open-pr.sh' "$core" && echo yes || echo no)"
check "site checkout follows the lookup (PR head, else main)" "yes" \
  "$(grep -Fq "steps.find-pr.outputs.mode == 'existing' && steps.find-pr.outputs.head || 'main'" "$core" && echo yes || echo no)"
check "push goes to HEAD:<target> (existing head or new branch)" "yes" \
  "$(grep -Fq 'git push origin "HEAD:$target"' "$core" && echo yes || echo no)"
check "PR creation is skipped when appending" "yes" \
  "$(grep -Fq "steps.push.outputs.changed == 'true' && steps.find-pr.outputs.mode != 'existing'" "$core" && echo yes || echo no)"
check "appends are serialized across concurrent runs" "yes" \
  "$(grep -Fq 'group: amcheck-open-pr-push' "$core" && echo yes || echo no)"
# planted: the lookup call removed must be caught (the header comment naming
# the script is not enough on its own)
cp "$core" "$work/core.yml"
sed -i '/bash amcheck\/.github\/scripts\/measure\/find-open-pr\.sh/d' "$work/core.yml"
if grep -Fq 'bash amcheck/.github/scripts/measure/find-open-pr.sh' "$work/core.yml"; then echo "FAIL planted: lookup removal not caught"; fail=1
else echo "ok   planted (lookup removed): caught"; fi
# planted: the checkout ref pinned back to main must be caught
cp "$core" "$work/core.yml"
sed -i "s|ref:.*steps.find-pr.outputs.mode.*|ref: main|" "$work/core.yml"
if grep -Eq "^ +ref:.*steps.find-pr.outputs.mode == 'existing'" "$work/core.yml"; then echo "FAIL planted: checkout ref change not caught"; fail=1
else echo "ok   planted (checkout pinned to main): caught"; fi

# Hardening of the append path
check "the push step re-checks the PR is still open" "yes" \
  "$(grep -Fq 'gh pr view "$PR_NUMBER" --repo "$SITE_REPO" --json state' "$core" && echo yes || echo no)"
check "the head name reaches the push step through env, not interpolated" "yes" \
  "$(grep -Fq 'PR_HEAD: ${{ steps.find-pr.outputs.head }}' "$core" && echo yes || echo no)"
check "no step script interpolates the head or number outputs" "0" \
  "$(grep -E '^[[:space:]]+[^#[:space:]].*\$\{\{ steps\.find-pr\.outputs\.(head|number) \}\}' "$core" | grep -vE 'PR_HEAD:|PR_NUMBER:|ref:' | wc -l | tr -d ' ')"
check "main is merged into an existing head before the fields are written" "yes" \
  "$(grep -Fq 'git merge --no-edit origin/main' "$core" && echo yes || echo no)"
check "an append leaves a comment on the PR" "yes" \
  "$(grep -Fq 'gh pr comment "$PR_NUMBER"' "$core" && echo yes || echo no)"
cp "$core" "$work/core.yml"
sed -i '/--json state/d' "$work/core.yml"
if grep -Fq -- '--json state' "$work/core.yml"; then echo "FAIL planted: state check removal not caught"; fail=1
else echo "ok   planted (state re-check removed): caught"; fi

# icons kept only to feed open-pr are deleted afterwards unless upload_icons asked for them
check "icon artifacts are dropped after open-pr when upload_icons is false" "yes" \
  "$(grep -Fq "if: \${{ always() && !inputs.upload_icons && inputs.open_pr == 'true' }}" "$core" && echo yes || echo no)"
check "the drop job waits for open-pr" "yes" \
  "$(grep -Fq 'needs: [run-actions, open-pr]' "$core" && echo yes || echo no)"
cp "$core" "$work/core.yml"
sed -i "s/&& !inputs.upload_icons &&/\&\&/" "$work/core.yml"
if grep -Fq '!inputs.upload_icons' "$work/core.yml"; then echo "FAIL planted: dropped guard not caught"; fail=1
else echo "ok   planted (upload_icons guard removed): caught"; fi

# The history depth for an appended PR is a string: `cond && 0 || 1` yields 1 (0 is falsy), which
# made the checkout shallow and the merge of main fail with "unrelated histories".
check "fetch-depth for an existing head is the string '0'" "yes" \
  "$(grep -Fq "fetch-depth: \${{ steps.find-pr.outputs.mode == 'existing' && '0' || '1' }}" "$core" && echo yes || echo no)"
check "no fetch-depth expression uses a bare number as the && value" "0" \
  "$(grep -E "fetch-depth: .*&& [0-9]+ \|\|" "$core" | wc -l | tr -d ' ')"
check "the merge step unshallows a shallow clone" "yes" \
  "$(grep -Fq 'git fetch --unshallow origin' "$core" && echo yes || echo no)"
cp "$core" "$work/core.yml"
sed -i "s/&& '0' ||/\&\& 0 ||/" "$work/core.yml"
if [ "$(grep -E "fetch-depth: .*&& [0-9]+ \|\|" "$work/core.yml" | wc -l | tr -d ' ')" = 0 ]; then echo "FAIL planted: bare 0 not caught"; fail=1
else echo "ok   planted (bare 0 in fetch-depth): caught"; fi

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
