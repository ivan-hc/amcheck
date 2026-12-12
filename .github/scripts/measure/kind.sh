#!/usr/bin/env bash
# Kind of one installed app, for the site's KIND field. Sourced, not run.
#
#   app_kind <tree> <app>
#     Prints one of:
#       RunImage       ELF, bytes 8-9 are "RI"
#       AppImage       ELF, bytes 8-9 are "AI"
#       AppBundle      ELF, bytes 8-9 are "AB"
#       Script         the main file starts with "#!"
#       Library        no main file, and the AM remove file names usr/local/lib
#       Static Binary  ELF with no dynamic section (readelf -d). An ELF readelf cannot parse is unknown.
#       Portable Bundle dynamic ELF, and the tree ships at least one ELF shared library
#       Binary         dynamic ELF, and the tree ships none (needs the host)
#       other          none of the above
#     The order follows AM (APP-MANAGER get_app_type_f2) for the first four kinds, then splits ELF
#     Needs readelf for the ELF split; without it the ELF split prints unknown.
#
#   app_main <tree> <app>   the main file (lib-main.sh find_main), empty when none.

app_main() {  # app_main <tree> <app>
  local tree f link
  tree=$(cd "$1" && pwd -P) || return 1
  app=$2
  # 1. an AppImage in the tree (AM may wrap it in a launcher script under the app's name)
  while IFS= read -r f; do
    if [ "$(head -c 4 "$f" 2>/dev/null | od -An -tx1 | tr -d ' \n')" = 7f454c46 ] \
       && [ "$(dd if="$f" bs=1 skip=8 count=2 2>/dev/null | od -An -tx1 | tr -d ' \n')" = 4149 ]; then
      printf '%s\n' "$f"; return 0
    fi
  done < <(find "$tree" -mindepth 1 -maxdepth 1 -type f 2>/dev/null | sort)
  # 2. the launcher AM links into the path (/usr/local/bin/<app>); its target in the tree is the main
  #    file. 7-Zip: the link points at 7zz, the dynamic binary, not at a file named 7zip.
  link=$(readlink -f "${AM_BIN_DIR:-/usr/local/bin}/$app" 2>/dev/null || true)
  case "$link" in "$tree"/*) if [ -f "$link" ]; then printf '%s\n' "$link"; return 0; fi ;; esac
  # 3. a file named after the app
  if [ -f "$tree/$app" ]; then printf '%s\n' "$tree/$app"; return 0; fi
  return 1
}

app_kind() {  # app_kind <tree> <app>
  local tree=$1 app=$2 main head2 needed shipped name
  main=$(app_main "$tree" "$app") || main=""
  if [ -z "$main" ]; then
    if [ -f "$tree/remove" ] && grep -q 'usr/local/lib' "$tree/remove" 2>/dev/null; then
      echo "Library"; return 0
    fi
    echo "other"; return 0
  fi
  if [ "$(head -c 4 "$main" 2>/dev/null | od -An -tx1 | tr -d ' \n')" = 7f454c46 ]; then
    # bytes 8-9 are padding (zero) in an ordinary ELF: compare hex, not text
    head2=$(dd if="$main" bs=1 skip=8 count=2 2>/dev/null | od -An -tx1 | tr -d ' \n')
    case "$head2" in
      5249) echo "RunImage"; return 0 ;;
      4149) echo "AppImage"; return 0 ;;
      4142) echo "AppBundle"; return 0 ;;
    esac
    if ! command -v readelf >/dev/null 2>&1; then echo "unknown"; return 0; fi
    # readelf fails on an ELF it cannot parse: that is unknown, not static. A static binary has
    # no dynamic section, and readelf says so.
    # a runnable ELF is EXEC or DYN. A zeroed or damaged header reads as NONE: unknown, not static.
    etype=$(readelf -h "$main" 2>/dev/null | sed -n 's/^ *Type: *\([A-Z]*\).*/\1/p')
    case "$etype" in EXEC|DYN) ;; *) echo "unknown"; return 0 ;; esac
    dyn=$(readelf -d "$main" 2>&1) || { echo "unknown"; return 0; }
    if printf '%s\n' "$dyn" | grep -q 'There is no dynamic section'; then echo "Static Binary"; return 0; fi
    # Portable Bundle: a dynamic binary that ships shared libraries of its own (firefox, thunderbird).
    # A dynamic binary with no shipped library needs the host ("Binary").
    shipped=$(find "$tree" -type f -name '*.so*' 2>/dev/null | while IFS= read -r f; do
      [ "$f" = "$main" ] && continue
      [ "$(head -c 4 "$f" 2>/dev/null | od -An -tx1 | tr -d ' \n')" = 7f454c46 ] && { echo yes; break; }
    done)
    if [ -n "$shipped" ]; then echo "Portable Bundle"; else echo "Binary"; fi
    return 0
  fi
  if [ "$(head -c 2 "$main" 2>/dev/null)" = "#!" ]; then echo "Script"; return 0; fi
  echo "other"
}
