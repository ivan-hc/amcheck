#!/usr/bin/env bash
# Tests for write-app-fields.sh. Pure file logic, no docker.
# Exit 0 only when every case matches.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
writer="$here/write-app-fields.sh"
work=$(mktemp -d "${TMPDIR:-/tmp}/write-fields-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }

base='# name
===
desc
===
# SCREENSHOTS: /x.webp
# SITES: https://example.org'

# 1. empty REQUIRES on an app with no REQUIRES line: no line is written
printf '%s\n' "$base" > "$work/a"
bash "$writer" "$work/a" --size 123 --requires ""
check "empty requires writes no REQUIRES line" "0" "$(grep -c '^# REQUIRES: ' "$work/a")"
check "size still written" "1" "$(grep -c '^# SIZE: 123$' "$work/a")"

# 2. empty REQUIRES replaces a stale REQUIRES line (no leftover)
printf '%s\n# REQUIRES: OpenGL old\n' "$base" > "$work/b"
bash "$writer" "$work/b" --requires ""
check "empty requires removes a stale line" "0" "$(grep -c '^# REQUIRES: ' "$work/b")"

# 3. non-empty REQUIRES: line written after SIZE, after the last header
printf '%s\n' "$base" > "$work/c"
bash "$writer" "$work/c" --size "5 6" --requires "OpenGL FUSE2 asound2 Host_Libraries"
check "order: SIZE then REQUIRES after the last header" \
  "# SITES: https://example.org
# SIZE: 5 6
# REQUIRES: OpenGL FUSE2 asound2 Host_Libraries" \
  "$(grep -E '^# (SITES|SIZE|REQUIRES):' "$work/c")"

# 4. absent flag leaves the field as it is
bash "$writer" "$work/c" --requires "OpenGL"
check "absent --size keeps SIZE" "1" "$(grep -c '^# SIZE: 5 6$' "$work/c")"
check "--requires replaces, one line only" "1" "$(grep -c '^# REQUIRES: ' "$work/c")"

# 4b. SIZE added to a file that already has a REQUIRES line goes before it (the site order)
printf '%s\n# REQUIRES: Hand set\n' "$base" > "$work/f"
bash "$writer" "$work/f" --size 9
check "SIZE inserted before an existing REQUIRES line" \
  "# SITES: https://example.org
# SIZE: 9
# REQUIRES: Hand set" \
  "$(grep -E '^# (SITES|SIZE|REQUIRES):' "$work/f")"

# 4c. KIND: written before SIZE, with spaces kept; an old KIND line is replaced
printf '%s\n' "$base" > "$work/k"
bash "$writer" "$work/k" --kind "Static Binary" --size 9 --requires "OpenGL"
check "KIND before SIZE and REQUIRES, spaces kept" \
  "# SITES: https://example.org
# KIND: Static Binary
# SIZE: 9
# REQUIRES: OpenGL" \
  "$(grep -E '^# (SITES|KIND|SIZE|REQUIRES):' "$work/k")"
bash "$writer" "$work/k" --kind "AppImage"
check "a second KIND replaces the first, no duplicate" "1 AppImage" "$(grep -c '^# KIND: ' "$work/k") $(grep '^# KIND: ' "$work/k" | sed 's/# KIND: //')"
bash "$writer" "$work/k" --kind ""
check "empty KIND removes the line" "0" "$(grep -c '^# KIND: ' "$work/k")"

# 5. no header line: refuse with exit 3, file untouched
printf 'plain text\n' > "$work/d"
bash "$writer" "$work/d" --size 1 >/dev/null 2>&1
rc=$?
check "no header line exits 3" "3" "$rc"
check "no header line leaves file untouched" "plain text" "$(cat "$work/d")"

exit $fail
