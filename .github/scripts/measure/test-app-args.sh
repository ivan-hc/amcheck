#!/usr/bin/env bash
# Tests for per-app launch arguments (.github/<app>.args): reading, and that every launcher
# in the container passes them. Host only: the launchers read /proc, no docker needed.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/app-args-test.XXXXXX") || exit 1
trap 'pkill -f -- "$work" 2>/dev/null; rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }

# a copy of the scripts next to a .github dir that holds the args files
mkdir -p "$work/.github/scripts/measure"
cp "$here"/*.sh "$work/.github/scripts/measure/"
m=$work/.github/scripts/measure
. "$m/lib-main.sh"

printf '# why\r\n--groot\n\n   \n--name=two words\n  # indented comment\n' > "$work/.github/fx.args"
check "args: comments, blanks and CRs dropped, one argument per line" "--groot|--name=two words" "$(app_args_text fx | paste -sd'|' -)"
check "args: an app without a file has none" "" "$(app_args_text nothing)"
printf -- '--evil\n' > "$work/evil.args"
check "args: a name with a slash does not leave .github" "" "$(app_args_text ../evil)"
check "args: a dotted name is refused" "" "$(app_args_text .hidden)"
REQ_APP_ARGS=$'--a\n--b c' app_args_load
check "args: load keeps an argument with a space whole" "2|--b c" "${#APP_ARGS[@]}|${APP_ARGS[1]}"
REQ_APP_ARGS='' app_args_load
check "args: empty REQ_APP_ARGS gives an empty array" "0" "${#APP_ARGS[@]}"

# a fixture app that stays alive only when started with --ok (as bottles needs --groot)
printf '#include <string.h>\n#include <unistd.h>\nint main(int c,char**v){if(c>1&&!strcmp(v[1],"--ok"))sleep(60);return 1;}\n' > "$work/a.c"
gcc -o "$work/needs" "$work/a.c" || { echo "FAIL fixture: gcc"; exit 1; }
mkdir -p "$work/tree" "$work/bin"; cp "$work/needs" "$work/tree/needs"; ln -sf "$work/tree/needs" "$work/bin/needs"
printf '#!/bin/sh\nexec "$(dirname "$0")/needs" "$@"\n' > "$work/tree/AppRun"; chmod +x "$work/tree/AppRun"

probe() { AM_BIN_DIR=$work/bin REQ_APP_ARGS=$1 timeout 60 bash "${2:-$m/probe-inside.sh}" "$work/tree" needs 2 opengl 2>/dev/null | head -n 1; }
case "$(probe '')" in "launched=no "*) check "probe-inside: without the argument the app exits" ok ok ;; *) check "probe-inside: without the argument the app exits" ok "$(probe '')" ;; esac
case "$(probe --ok)" in "launched=yes "*) check "probe-inside: with the argument the app stays up" ok ok ;; *) check "probe-inside: with the argument the app stays up" ok "$(probe --ok)" ;; esac

lo() { REQ_APP_ARGS=$1 timeout 60 bash "$m/launch-once.sh" "$work/tree" 2 2>/dev/null | head -n 1; }
case "$(lo --ok)" in "launched=yes "*) check "launch-once: with the argument the app stays up" ok ok ;; *) check "launch-once: with the argument the app stays up" ok "$(lo --ok)" ;; esac
case "$(lo '')" in "launched=no "*) check "launch-once: without the argument the app exits" ok ok ;; *) check "launch-once: without the argument the app exits" ok "$(lo '')" ;; esac

# requires-runtime: the exit code line shows the app ran with the argument (it sleeps past the limit: 124)
rt() { AM_BIN_DIR=$work/bin REQ_APP_ARGS=$1 timeout 60 bash "$m/requires-runtime.sh" "$work/tree" needs 2 2>&1 >/dev/null | grep -o 'exit [0-9]*'; }
check "requires-runtime: with the argument the app runs to the time limit" "exit 124" "$(rt --ok)"
check "requires-runtime: without the argument the app exits 1" "exit 1" "$(rt '')"

# planted: a probe that drops the arguments must fail the with-argument check
sed 's/ \${APP_ARGS\[@\]+"\${APP_ARGS\[@\]}"}//g' "$here/probe-inside.sh" > "$m/probe-planted.sh"
if cmp -s "$here/probe-inside.sh" "$m/probe-planted.sh"; then echo "FAIL planted: sed did not change probe-inside.sh"; fail=1
else
  case "$(probe --ok "$m/probe-planted.sh")" in "launched=yes "*) echo "FAIL planted: a probe without the arguments still passes"; fail=1 ;; *) echo "ok   planted: a probe that drops the arguments is caught" ;; esac
fi

[ "$fail" -eq 0 ] && echo "all app-args tests passed"
exit "$fail"
