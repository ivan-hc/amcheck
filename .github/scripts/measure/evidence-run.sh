#!/usr/bin/env bash
# Runs evidence.sh in amcheck-req-evidence (base plus binutils; binutils is not on the host).
# Usage: evidence-run.sh <root> <app> <out-file>
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
[ "$#" -eq 3 ] || { echo "usage: evidence-run.sh <root> <app> <out-file>" >&2; exit 2; }
root=$(cd "$1" && pwd); app=$2; out=$3
img=${REQ_EVIDENCE_IMAGE:-amcheck-req-evidence:local}
# The /usr/local/bin links that name the mains live on the host: resolve them here and pass the
# paths relative to the tree (the container sees the tree as /t).
# shellcheck source=lib-main.sh
. "$here/lib-main.sh"
treeroot=$(cd "$root" && pwd -P)
mains_rel=""
while IFS= read -r m; do
  [ -n "$m" ] || continue
  mains_rel="${mains_rel:+$mains_rel$'\n'}${m#"$treeroot"/}"
done <<< "$(find_mains "$root" "$app" 2>/dev/null || true)"
docker run --rm --network none -e "REQ_MAINS_REL=$mains_rel" -v "$root":/t:ro -v "$here":/scripts:ro "$img" bash /scripts/evidence.sh /t "$app" > "$out" 2> "$out.err"
rc=$?
[ "$rc" -eq 0 ] || { echo "evidence-run: failed for $app (rc $rc)" >&2; exit 1; }
