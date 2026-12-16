#!/usr/bin/env bash
# Shared helpers for the requirement checks. Sourced, not run.

# run_user_flags: the docker flags that start an app launch as an ordinary user (uid 1000) with a
# writable HOME, as on a desktop. The measurement containers default to root, and some apps refuse
# to run as root (Bottles: JuNest exits "You cannot access with root privileges"), which read as
# "needs nothing". Static checks and AppImage extraction stay root (they need the tree's owner).
# AppImage mount mode keeps root: FUSE mounting in the container needs SYS_ADMIN.
run_user_flags() {
  [ "${REQ_APPIMAGE_MODE:-single}" = mount ] && return 0
  printf '%s\n' "--user 1000:1000 -e HOME=/tmp"
}

# Per-app launch arguments live in .github/<app>.args, one argument per line.
# Blank lines and lines starting with "#" are ignored; no quoting, no word splitting.
# They are appended to every launch of the app's main files (single launch, runtime
# check, probe), for apps that refuse to start as root or need a flag to run headless.
# app_args_text <app>: the arguments, one per line, empty when the app has no file.
# The host resolves them and hands them to the container as REQ_APP_ARGS.
app_args_text() {
  local app=$1 file
  case "$app" in '' | .* | *[!A-Za-z0-9._+-]*) return 0 ;; esac
  file="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/$app.args"
  [ -f "$file" ] || return 0
  tr -d '\r' < "$file" | sed '/^[[:space:]]*$/d; /^[[:space:]]*#/d'
}

# app_args_load: fill the array APP_ARGS from REQ_APP_ARGS (newline-separated).
app_args_load() {
  APP_ARGS=()
  local a
  while IFS= read -r a; do
    [ -n "$a" ] && APP_ARGS+=("$a")
  done <<< "${REQ_APP_ARGS:-}"
  return 0
}

# The is_* helpers read a file's first bytes, and every one of them refuses a path that is not a
# regular file: reading /dev/stdout, a FIFO or a terminal blocks until the job is cancelled
# (trans, a shell script with awk code that prints to "/dev/stdout", hung a chunk for 15 minutes).
# is_script <file>: a regular file starting with "#!". Compared as hex: a file that starts with
# NUL bytes (a damaged download) gives a shell warning when its first bytes are read as text.
is_script() {
  [ -f "$1" ] || return 1
  [ "$(head -c 2 "$1" 2>/dev/null | od -An -tx1 | tr -d ' \n')" = 2321 ]
}

# is_appimage <file>: ELF magic at 0 and "AI\x02" (type 2) at 8
is_appimage() {
  [ -f "$1" ] || return 1
  local elf ai
  elf=$(head -c 4 "$1" 2>/dev/null | od -An -tx1 | tr -d ' \n')
  ai=$(dd if="$1" bs=1 skip=8 count=3 2>/dev/null | od -An -tx1 | tr -d ' \n')
  [ "$elf" = 7f454c46 ] && [ "$ai" = 414902 ]
}

# is_ai_marker <file>: ELF magic at 0 and "AI" at bytes 8-9 (type 1 and type 2).
# KIND follows AM's rule: any AppImage type counts. is_appimage stays the
# type-2-only rule the extraction paths use.
is_ai_marker() {
  [ -f "$1" ] || return 1
  local elf ai
  elf=$(head -c 4 "$1" 2>/dev/null | od -An -tx1 | tr -d ' \n')
  ai=$(dd if="$1" bs=1 skip=8 count=2 2>/dev/null | od -An -tx1 | tr -d ' \n')
  [ "$elf" = 7f454c46 ] && [ "$ai" = 4149 ]
}

# _tree_root <tree>: the tree with symlinks resolved. Empty when the tree cannot be entered.
_tree_root() {
  (cd "$1" 2>/dev/null && pwd -P) || printf ''
}

# _inside_tree <root> <path>: true when <path> is <root> itself or under it.
_inside_tree() {
  case "$2" in "$1" | "$1"/*) return 0 ;; *) return 1 ;; esac
}

# _add_main <root> <seen> <path>: prints 1 when <path> is a new main file in <root>.
_add_main() {
  local root=$1 seen=$2 p=$3
  [ -n "$p" ] && [ -f "$p" ] || return 1
  _inside_tree "$root" "$p" || return 1
  printf '%s\n' "$seen" | grep -qxF "$p" && return 1
  printf '1\n'
}

# _wrapper_candidates <root> <app> <script> [abs]: paths a wrapper script names that
# may be mains in the tree, one per line. The script's own directory is written
# as $(dirname "$0"), $(dirname "$(readlink -f "$0")"), ${0%/*}, $HERE or ${HERE};
# the tree root as $APP, ${APP}, $APPDIR, ${APPDIR} or /opt/<app>. A literal
# APP=<name> line in the script (AM's launchers in /usr/local/bin) makes
# $APP that name instead, so /opt/$APP/$APP.x86_64 is /opt/<name>/<name>.x86_64.
# Quotes are ignored. Absolute paths stay as written and bare words become
# tree-relative. With "abs" (a script that lives outside the tree) only
# absolute paths are produced: its directory and bare words say nothing about the tree.
# Anything outside the tree is dropped by the caller.
_wrapper_candidates() {
  local root=$1 app=$2 target=$3 mode=${4:-} tdir c name
  tdir=$(dirname "$target")
  name=$(sed -nE 's/^[[:space:]]*APP=["'"'"']?([A-Za-z0-9._+-]+)["'"'"']?[[:space:]]*$/\1/p' "$target" 2>/dev/null | head -n 1)
  tr -d '\r' < "$target" 2>/dev/null | sed -E \
    -e 's/\$\(dirname[[:space:]]+"?\$\((readlink|realpath)[^)]*\)"?\)/@D@/g' \
    -e 's/\$\(dirname[[:space:]]+"?\$0"?\)/@D@/g' \
    -e 's/\$\{0%\/\*\}/@D@/g' \
    -e 's/\$\{?(HERE)\}?/@D@/g' \
    -e 's/\$\{?APPDIR\}?/@R@/g' \
    -e "s/\\\$\\{?APP\\}?/${name:-@R@}/g" \
    -e "s/[\"']//g" \
    | grep -aoE '[^[:space:]()|;&=]+' | while IFS= read -r c; do
    case "$c" in
      @D@*) [ "$mode" = abs ] || printf '%s\n' "$tdir${c#@D@}" ;;
      @R@*) printf '%s\n' "$root${c#@R@}" ;;
      "/opt/$app" | "/opt/$app/"*) printf '%s\n' "$root${c#"/opt/$app"}" ;;
      /*) printf '%s\n' "$c" ;;
      *) [ "$mode" = abs ] || printf '%s\n' "$root/$c" ;;
    esac
  done
}

# find_mains <tree> <app>: print every main executable of an installed app, one per line.
# A main is a file in the tree that AM linked into ${AM_BIN_DIR:-/usr/local/bin}
# (link names need not match the binary: ArchiSteamFarm, rg, bin/<app>, ...) and
# that is an ELF, an AppImage, or a script. When the linked file is a script
# (wrapper), the in-tree paths _wrapper_candidates expands from it (dirname-
# relative, $APP-relative, /opt/<app>/, absolute in-tree) are mains too, ELF
# only. Falls back to the legacy single rule when no link resolves into the
# tree and is executable-shaped: a top-level AppImage (any type), else
# <tree>/<app> when it is ELF/script/AppImage. Empty output when nothing fits.
# REQ_MAINS_REL (newline-separated paths relative to the tree) overrides the
# scan: the caller on the host resolved the mains, the container just uses them.
find_mains() {
  local tree=$1 app=$2 bindir=${AM_BIN_DIR:-/usr/local/bin}
  local root seen="" link target f rel c p wrap
  root=$(_tree_root "$tree")
  [ -n "$root" ] || return 1
  if [ -n "${REQ_MAINS_REL:-}" ]; then
    while IFS= read -r rel; do
      [ -n "$rel" ] || continue
      p="$root/$rel"
      { [ -f "$p" ] && { is_elf "$p" || is_appimage "$p" || is_ai_marker "$p" || is_script "$p"; }; } || continue
      if _add_main "$root" "$seen" "$p" >/dev/null; then
        seen="${seen:+$seen$'\n'}$p"
        printf '%s\n' "$p"
      fi
    done <<< "$REQ_MAINS_REL"
    [ -n "$seen" ] && return 0
  fi
  if [ -d "$bindir" ]; then
    for link in "$bindir"/*; do
      [ -L "$link" ] || [ -f "$link" ] || continue
      target=$(readlink -f "$link" 2>/dev/null || true)
      [ -n "$target" ] && [ -f "$target" ] || continue
      wrap=""
      if _inside_tree "$root" "$target"; then
        { is_elf "$target" || is_appimage "$target" || is_ai_marker "$target" || is_script "$target"; } || continue
        if _add_main "$root" "$seen" "$target" >/dev/null; then
          seen="${seen:+$seen$'\n'}$target"
          printf '%s\n' "$target"
        fi
        wrap=all
      else
        # a launcher script outside the tree (AM writes one into the bin dir for some apps):
        # only the absolute in-tree paths it names are mains
        is_elf "$target" && continue
        is_script "$target" || continue
        wrap=abs
      fi
      # wrapper scan only for scripts; an ELF target needs none
      if ! is_elf "$target"; then
        while IFS= read -r c; do
          [ -n "$c" ] || continue
          case "$c" in
            "$root"/*) ;;
            *) continue ;;
          esac
          [ -f "$c" ] || continue
          { is_elf "$c" || is_appimage "$c" || is_ai_marker "$c"; } || continue
          if _add_main "$root" "$seen" "$c" >/dev/null; then
            seen="${seen:+$seen$'\n'}$c"
            printf '%s\n' "$c"
          fi
        done < <(_wrapper_candidates "$root" "$app" "$target" "${wrap/all/}")
      fi
    done
  fi
  [ -n "$seen" ] && return 0
  while IFS= read -r f; do
    if is_ai_marker "$f"; then
      printf '%s\n' "$f"
      return 0
    fi
  done < <(find "$root" -mindepth 1 -maxdepth 1 -type f 2>/dev/null | sort)
  if [ -f "$root/$app" ] && { is_elf "$root/$app" || is_ai_marker "$root/$app" || is_script "$root/$app"; }; then
    printf '%s\n' "$root/$app"
    return 0
  fi
  return 1
}

# find_appimage <tree> <app>: the first type-2 AppImage main (is_appimage),
# empty when none. One decision for single-run/probe-run/requires-static so
# they cannot disagree on which mains are AppImages.
find_appimage() {
  local mains m
  mains=$(find_mains "$1" "$2") || mains=""
  while IFS= read -r m; do
    [ -n "$m" ] || continue
    if is_appimage "$m"; then printf '%s\n' "$m"; return 0; fi
  done <<< "$mains"
  return 1
}

# find_main <tree> <app>: the primary main executable. An AppImage main (any
# AppImage type, AI at bytes 8-9) wins over the other mains, as the legacy
# find_main did; otherwise the first of find_mains. Empty/fails when none.
find_main() {
  local mains m first=""
  mains=$(find_mains "$1" "$2") || mains=""
  [ -n "$mains" ] || return 1
  while IFS= read -r m; do
    [ -n "$m" ] || continue
    [ -z "$first" ] && first=$m
    if is_ai_marker "$m"; then printf '%s\n' "$m"; return 0; fi
  done <<< "$mains"
  printf '%s\n' "$first"
}

# is_elf <file>
is_elf() {
  [ -f "$1" ] || return 1
  [ "$(head -c 4 "$1" 2>/dev/null | od -An -tx1 | tr -d ' \n')" = 7f454c46 ]
}
