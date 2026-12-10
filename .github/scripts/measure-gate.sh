#!/usr/bin/env bash
# Decide whether this sweep run measures size and requirements.
# Usage: measure-gate.sh <measure-mode> <run-number>
# Prints "true" or "false" on stdout.
#   always -> true
#   never  -> false
#   auto or empty (cron and repository_dispatch send no input) -> true
#             when run-number is a multiple of 4, i.e. one run in four.
set -euo pipefail

mode="${1:-auto}"
run="${2:-}"

case "$mode" in
  always) echo true ;;
  never) echo false ;;
  auto | "")
    if [[ ! "$run" =~ ^[0-9]+$ ]]; then
      echo "measure-gate: run number must be digits, got '$run'" >&2
      exit 2
    fi
    if (( run % 4 == 0 )); then echo true; else echo false; fi
    ;;
  *)
    echo "measure-gate: unknown mode '$mode'" >&2
    exit 2
    ;;
esac
