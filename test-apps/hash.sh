#!/usr/bin/env bash
# Print the content hash of the test-apps sources: the tag of the published image.
# A change to a fixture, to build.sh or to the required list gives another tag, so a gate run
# never pulls binaries that do not match the sources it is testing.
# Usage: bash test-apps/hash.sh
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
{
  cd "$here" || exit 1
  for f in build.sh required.txt Dockerfile src/*; do
    printf '%s\n' "$f"
    cat "$f"
  done
} | sha256sum | cut -c1-12
