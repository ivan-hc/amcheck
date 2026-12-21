#!/usr/bin/env bash
# Merge the StartupWMClass census into the StartupWMCrapList's single list file.
# Usage: update-wm-class-list.sh <list-file> <wm-class-file>
#   <list-file>      the census list, one "app : class" per line. Created when
#                    missing; its directory must exist (a checkout).
#   <wm-class-file>  results/wm-class, the records wm-class.sh wrote
#
# The class field carries the automation marker, like a REQUIRES word:
#   app : *class    automated (AMCHECK wrote it, may be overwritten)
#   app : class     user-authored (kept, never changed)
# Rules:
#   - app missing from the list    -> appended as "app : *class"
#   - app with a starred class    -> replaced in place with "app : *class"
#   - app with an unstarred class -> kept, never changed
#   - app with a duplicate line   -> the first line is the entry, the rest are
#                                    left as they are
# Nothing is ever deleted. The list is written sorted with LC_ALL=C (byte
# order, like the results lists), so a run that only adds apps inserts lines
# at their place instead of producing a large reordering diff later.
# Records with defined= are ignored: the desktop file already sets the class.
# Prints one line per change and a summary. Exit 0 unless the arguments are
# wrong; unreadable records are reported and skipped.
set -uo pipefail

if [ "$#" -ne 2 ]; then
  echo "usage: update-wm-class-list.sh <list-file> <wm-class-file>" >&2
  exit 2
fi
list=$1 file=$2
[ -d "$(dirname "$list")" ] || { echo "update-wm-class-list: no directory for $list" >&2; exit 1; }
[ -f "$file" ] || { echo "update-wm-class-list: no $file" >&2; exit 1; }

# Census records: "<app> source=... desktop=... class=<value>" (the class is
# the last field). defined= records and malformed lines are ignored.
declare -A want=()
order=()
ignored=0
while IFS= read -r line || [ -n "$line" ]; do
  [ -n "$line" ] || continue
  app=${line%% *}
  case "$app" in
    ''|.|..|*/*) ignored=$((ignored + 1)); continue ;;
  esac
  case "$line" in
    "$app source="*" class="*) ;;
    *) ignored=$((ignored + 1)); continue ;;
  esac
  class=${line##* class=}
  class=${class%"${class##*[![:space:]]}"}
  [ -n "$class" ] || { ignored=$((ignored + 1)); continue; }
  if [ -z "${want[$app]+x}" ]; then order+=("$app"); fi
  want[$app]=$class
done < "$file"

out=()
written=0 unchanged=0 kept=0
if [ -f "$list" ]; then
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      *" : "*) key=${line%% : *}; val=${line#* : } ;;
      *) out+=("$line"); continue ;;
    esac
    if [ -z "${want[$key]+x}" ]; then out+=("$line"); continue; fi
    if [ "${val:0:1}" != "*" ]; then
      echo "$key kept: user-authored ($val)"
      kept=$((kept + 1))
      out+=("$line")
      unset 'want[$key]'
      continue
    fi
    if [ "$val" = "*${want[$key]}" ]; then
      echo "$key unchanged: $val"
      unchanged=$((unchanged + 1))
      out+=("$line")
      unset 'want[$key]'
      continue
    fi
    out+=("$key : *${want[$key]}")
    echo "$key written: *${want[$key]}"
    written=$((written + 1))
    unset 'want[$key]'
  done < "$list"
fi
for app in "${order[@]}"; do
  [ -n "${want[$app]+x}" ] || continue
  out+=("$app : *${want[$app]}")
  echo "$app written: *${want[$app]}"
  written=$((written + 1))
done

tmp="$list.tmp.$$"
trap 'rm -f "$tmp"' EXIT
if [ "${#out[@]}" -gt 0 ]; then
  # sorted on every write: the first write normalizes the file once, after that
  # each run's diff is just its own lines. pipefail makes a sort failure fail.
  printf '%s\n' "${out[@]}" | LC_ALL=C sort > "$tmp" \
    || { echo "update-wm-class-list: cannot write $tmp" >&2; exit 1; }
  mv "$tmp" "$list" || { echo "update-wm-class-list: cannot replace $list" >&2; exit 1; }
elif [ ! -e "$list" ]; then
  : > "$list" || { echo "update-wm-class-list: cannot create $list" >&2; exit 1; }
fi
trap - EXIT

echo "wm-class-list: $written written, $unchanged unchanged, $kept kept, $ignored ignored"
exit 0
