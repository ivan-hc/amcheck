#!/usr/bin/env bash
# Requirements skip list (.github/amcheck-requirements-skip.txt). Sourced, not run.
#
#   skip_list_check <list-file>
#     Exit 0 when every entry is an anchored name, one per line: ^name$.
#     Exit 1 and print the bad line otherwise. A missing file is an empty list.
#     Blank lines and lines starting with # are ignored.
#
#   requirements_skipped <app> <list-file>
#     Exit 0 when <app> is listed. Matching is anchored, so ^wine$ does not match prime-wine.
#     Apps listed here keep their SIZE; their REQUIRES line is not measured or written.

skip_list_check() {  # skip_list_check <list-file>
  local file=$1 line
  [ -f "$file" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|'#'*) continue ;; esac
    if ! printf '%s\n' "$line" | grep -Eq '^\^[^^$]+\$$'; then
      echo "skip list: '$line' is not an anchored name (use ^name\$)" >&2
      return 1
    fi
  done < "$file"
  return 0
}

requirements_skipped() {  # requirements_skipped <app> <list-file>
  local app=$1 file=$2
  [ -f "$file" ] || return 1
  grep -v -e '^#' -e '^$' "$file" | grep -Eqf - <(printf '%s\n' "$app")
}
