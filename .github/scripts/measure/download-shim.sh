#!/usr/bin/env bash
# Pass-through wrapper for wget and curl. The sweep installs it over
# /usr/bin/wget and /usr/bin/curl on the disposable runner, and keeps the
# real binaries in /var/lib/am-measure/bin. It has to sit in /usr/bin: AM runs
# install scripts with `sudo ./script`, and sudo resets PATH to secure_path,
# so a PATH entry would be dropped. sudo also clears most environment
# variables, so the log path is a fixed file, not an environment variable.
#
# After each call it records every regular file the call created under the
# working directory (any depth) or named on its command line, as
#   <bytes><TAB><path><TAB><tool>
# appended to the log. Files written elsewhere (-O into another directory)
# are not recorded; AM install scripts write into their tmp dir.
#
# MEASURE_REAL and MEASURE_DLOG override the fixed paths. They are for the
# tests only; sudo removes them in real runs.
set -uo pipefail

tool=$(basename "$0")
real="${MEASURE_REAL:-/var/lib/am-measure/bin/$tool}"
log="${MEASURE_DLOG:-/var/lib/am-measure/dlog}"
if [ ! -x "$real" ]; then
  echo "download-shim: $real not found" >&2
  exit 127
fi

marker=$(mktemp "${RUNNER_TEMP:-/tmp}/dl-marker.XXXXXX") || exit 1
touch "$marker"
"$real" "$@"
rc=$?

# Files this call created: anywhere under the working directory (a download can
# go into a subdirectory: wget -P, curl -o sub/file, or cd sub first), plus the
# file or directory named on the command line. wget -o is a log file, not an
# output, so it is skipped; curl -o is the output.
# What each option means, per tool:
#   wget -O FILE / --output-document=FILE   the output file
#   wget -P DIR  / --directory-prefix=DIR   the directory it saves into
#   wget -o FILE / -a FILE / --output-file / --append-output   its log: excluded
#   curl -o FILE / --output FILE            the output file
outfiles=()
outdirs=()
logfiles=()
prev=""
for a in "$@"; do
  if [ -n "$prev" ]; then
    case "$tool:$prev" in
      wget:-O | wget:--output-document) outfiles+=("$a") ;;
      wget:-P | wget:--directory-prefix) outdirs+=("$a") ;;
      wget:-o | wget:-a | wget:--output-file | wget:--append-output) logfiles+=("$a") ;;
      curl:-o | curl:--output) outfiles+=("$a") ;;
    esac
    prev=""
    continue
  fi
  case "$a" in
    -O | -P | -o | -a | --output-document | --directory-prefix | --output-file | --append-output | --output) prev=$a ;;
    --output-document=*) [ "$tool" = wget ] && outfiles+=("${a#*=}") ;;
    --directory-prefix=*) [ "$tool" = wget ] && outdirs+=("${a#*=}") ;;
    --output-file=* | --append-output=*) [ "$tool" = wget ] && logfiles+=("${a#*=}") ;;
    --output=*) [ "$tool" = curl ] && outfiles+=("${a#*=}") ;;
  esac
done

if [ -n "$log" ]; then
  here_phys=$(pwd -P)
  {
    # AM also calls wget and curl from / and from its own cache (seen in runs), so
    # the search is bounded: depth 4, one filesystem, and the system trees pruned.
    find . -xdev -maxdepth 4 \
      \( -path ./proc -o -path ./sys -o -path ./dev -o -path ./usr -o -path ./etc \
         -o -path ./var -o -path ./run -o -path ./boot -o -path ./snap \) -prune \
      -o -type f -cnewer "$marker" -print
    for d in ${outdirs[@]+"${outdirs[@]}"}; do
      [ -d "$d" ] && find "$d" -maxdepth 6 -type f -cnewer "$marker" -print
    done
    for f in ${outfiles[@]+"${outfiles[@]}"}; do
      [ -f "$f" ] && find "$f" -maxdepth 0 -cnewer "$marker" -print
    done
  } | while IFS= read -r f; do
    # one record per file: the same file can be found by two of the searches
    # above, under two spellings (./sub/x and sub/x). Key on the resolved path.
    canon=$(readlink -f -- "$f")
    case "$canon" in
      "$here_phys"/*) disp="./${canon#"$here_phys"/}" ;;
      *) disp="$canon" ;;
    esac
    printf '%s\t%s\n' "$canon" "$disp"
  done | while IFS="$(printf '\t')" read -r canon disp; do
    skip=no
    for l in ${logfiles[@]+"${logfiles[@]}"}; do
      [ "$canon" = "$(readlink -f -- "$l" 2>/dev/null)" ] && skip=yes
    done
    [ "$skip" = no ] && printf '%s\t%s\n' "$canon" "$disp"
  done | sort -t "$(printf '\t')" -k1,1 -u | while IFS="$(printf '\t')" read -r canon disp; do
    printf '%s\t%s\t%s\n' "$(stat -c %s -- "$canon")" "$disp" "$tool" >> "$log"
  done
fi
rm -f "$marker"
exit "$rc"
