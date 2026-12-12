#!/usr/bin/env bash
# One time budget for the whole install of one app. Sourced, not run.
#
#   install_deadline_set <seconds>
#     Starts the budget now. Every install attempt for the app shares it.
#   install_left
#     Prints the seconds left in the budget (may be zero or negative).
#
# Why: the install ran `am -i` up to twice, and each attempt had its own timeout. An app whose
# download stalled therefore held the chunk for two full timeouts (run 47837015774: 23 + 23 minutes
# on one app, the job's 75 minute limit then cancelled the chunk). A zero or negative budget must
# never reach `timeout`, where 0 means no limit: callers check install_left before each attempt.

install_deadline_set() {  # install_deadline_set <seconds>
  INSTALL_DEADLINE=$(( $(date +%s) + $1 ))
}

install_left() {
  echo $(( INSTALL_DEADLINE - $(date +%s) ))
}

# install_attempt <answer> <app> <log>
#   One `am -i` attempt, its output in a file. A pipe would wait for every process holding it: when
#   timeout stops am, a root child (started through sudo) can keep the pipe open, and the chunk then
#   waits for it (run 47866633313: 22 minutes, cancelled by hand). Returns am's status (124: timed out).
install_attempt() {
  printf '%s\n' "$1" | timeout "$(install_left)" am -i "$2" --debug > "$3" 2>&1
  local rc=$?
  grep -vE --line-buffered ' ([3-9]|[1-8][0-9]|9[0-7])%( |$)' "$3" || true
  return "$rc"
}
