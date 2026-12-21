#!/usr/bin/env bash
# Derive the StartupWMClass of one app when its desktop files do not define it.
# Usage: wm-class.sh --app <app> --exec-fallback <name>
#                     [--desktops <dir>] [--am-desktops <dir>]
#   --app            the app name the sweep uses (first field of the record)
#   --exec-fallback  binary name to use when no desktop file names one
#                    (AM's command for the app)
#   --desktops       the app's own .desktop files (their original file names
#                    matter: a reverse-DNS name is the class)
#   --am-desktops    launchers AM wrote (also checked for StartupWMClass/Exec)
#
# Prints one record line:
#   <app> defined=<value> desktop=<file>    a desktop file already sets it
#   <app> source=<reverse-dns|binary> desktop=<file|-> class=<value>
# and nothing when no class can be derived (the reason goes to stderr).
# The class is the last field, so a value with spaces stays readable.
#
# Rule (no StartupWMClass anywhere):
#   - desktop file name (minus .desktop) that is reverse-DNS, e.g.
#     org.gnome.Nautilus -> that name is the class
#   - otherwise the binary name of the desktop Exec line (env/VAR= prefixes
#     skipped), else --exec-fallback
# Reverse-DNS means at least three dot-separated labels, each starting with a
# letter or digit and made of [A-Za-z0-9_-]: org.gnome.Nautilus, io.github.x.y.
# A two-label name (foo.bar) is treated as a plain name, not reverse-DNS.
set -uo pipefail

usage() {
  echo "usage: wm-class.sh --app <app> --exec-fallback <name> [--desktops <dir>] [--am-desktops <dir>]" >&2
}

app= fallback= desktops= am_desktops=
while [ "$#" -gt 0 ]; do
  case "$1" in
    --app) app=${2-}; shift; [ "$#" -gt 0 ] && shift ;;
    --exec-fallback) fallback=${2-}; shift; [ "$#" -gt 0 ] && shift ;;
    --desktops) desktops=${2-}; shift; [ "$#" -gt 0 ] && shift ;;
    --am-desktops) am_desktops=${2-}; shift; [ "$#" -gt 0 ] && shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "wm-class: unknown argument $1" >&2; usage; exit 2 ;;
  esac
done
[ -n "$app" ] || { echo "wm-class: --app is required" >&2; usage; exit 2; }

# First value of a key in a desktop file, "" when absent. First, not last: the
# [Desktop Entry] group comes before [Desktop Action ...] groups, whose Exec
# lines would otherwise win. A trailing CR is dropped.
desktop_value() {  # desktop_value <file> <key>
  awk -v k="$2" '
    index($0, k "=") == 1 && !seen { v = substr($0, length(k) + 2); seen = 1 }
    END { if (seen) { sub(/\r$/, "", v); print v } }' "$1"
}

# Binary name of an Exec line: first word that is not env or a VAR=value.
# A quoted word is gathered across spaces before the quotes are trimmed, so
# Exec="/opt/Some App/x" yields x, not Some.
exec_binary() {  # exec_binary <exec-line>
  local rest=$1 t q n
  while [ -n "$rest" ]; do
    t=${rest%% *}
    rest=${rest#"$t"}; rest=${rest# }
    [ -n "$t" ] || continue
    case "$t" in
      env|*/env) continue ;;
      [A-Za-z_]*=*) continue ;;
    esac
    case "$t" in
      \"*|\'*)
        q=${t:0:1}
        while [ "${t: -1}" != "$q" ] && [ -n "$rest" ]; do
          n=${rest%% *}
          rest=${rest#"$n"}; rest=${rest# }
          t="$t $n"
        done
        t=${t#\"}; t=${t%\"}; t=${t#\'}; t=${t%\'}
        ;;
    esac
    printf '%s\n' "${t##*/}"
    return 0
  done
  return 0
}

# Reverse-DNS: at least three labels, each starting alnum and made of [A-Za-z0-9_-].
is_reverse_dns() {  # is_reverse_dns <name>
  local n=$1
  case "$n" in *.*.*) ;; *) return 1 ;; esac
  case "$n" in .*|*.|*..*|*[!A-Za-z0-9._-]*) return 1 ;; esac
  printf '%s\n' "$n" | awk -F. '{ for (i = 1; i <= NF; i++) if ($i !~ /^[A-Za-z0-9][A-Za-z0-9_-]*$/) exit 1 }'
}

files=()
add_desktops() {  # add_desktops <dir>
  local d=$1 f
  [ -n "$d" ] && [ -d "$d" ] || return 0
  while IFS= read -r f; do files+=("$f"); done < <(find "$d" -maxdepth 1 -type f -name '*.desktop' | sort)
}
add_desktops "$desktops"
add_desktops "$am_desktops"

# A desktop file that already sets the class ends the derivation: nothing to add.
if [ "${#files[@]}" -gt 0 ]; then
  for f in "${files[@]}"; do
    v=$(desktop_value "$f" StartupWMClass)
    if [ -n "$v" ]; then
      printf '%s defined=%s desktop=%s\n' "$app" "$v" "$(basename "$f")"
      exit 0
    fi
  done
fi

# Which desktop file describes the app: the one whose Exec names the fallback
# binary or the app itself, else the first (the app's own files come before
# AM's launchers).
chosen=-
exec_bin=
if [ "${#files[@]}" -gt 0 ]; then
  chosen=${files[0]}
  for f in "${files[@]}"; do
    b=$(exec_binary "$(desktop_value "$f" Exec)")
    if [ -n "$b" ] && { { [ -n "$fallback" ] && [ "$b" = "$fallback" ]; } || [ "$b" = "$app" ]; }; then chosen=$f; break; fi
  done
  exec_bin=$(exec_binary "$(desktop_value "$chosen" Exec)")
fi
[ -n "$exec_bin" ] || exec_bin=$fallback

desktop_base=-
if [ "$chosen" != - ]; then
  desktop_base=$(basename "$chosen")
  desktop_base=${desktop_base%.desktop}
fi

if [ "$desktop_base" != - ] && is_reverse_dns "$desktop_base"; then
  printf '%s source=reverse-dns desktop=%s class=%s\n' "$app" "$(basename "$chosen")" "$desktop_base"
elif [ -n "$exec_bin" ]; then
  printf '%s source=binary desktop=%s class=%s\n' "$app" "$(basename "$chosen")" "$exec_bin"
else
  echo "wm-class: no desktop file and no binary name for $app" >&2
fi
