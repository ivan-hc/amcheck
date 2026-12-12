#!/usr/bin/env bash
# Runs evidence.sh in amcheck-req-evidence (base plus binutils; binutils is not on the host).
# Usage: evidence-run.sh <root> <app> <out-file>
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
[ "$#" -eq 3 ] || { echo "usage: evidence-run.sh <root> <app> <out-file>" >&2; exit 2; }
root=$(cd "$1" && pwd); app=$2; out=$3
img=${REQ_EVIDENCE_IMAGE:-amcheck-req-evidence:local}
docker run --rm --network none -v "$root":/t:ro -v "$here":/scripts:ro "$img" bash /scripts/evidence.sh /t "$app" > "$out" 2> "$out.err"
rc=$?
[ "$rc" -eq 0 ] || { echo "evidence-run: failed for $app (rc $rc)" >&2; exit 1; }
