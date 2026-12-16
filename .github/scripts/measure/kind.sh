#!/usr/bin/env bash
# Kind of one installed app, for the site's KIND field. Sourced, not run.
#
#   app_kind <tree> <app>
#     The KIND value: one kind, or several joined with ", " when the app has
#     several main executables (lib-main.sh find_mains) of different kinds,
#     e.g. "Static Binary, Binary". One deliberate exception: an AppImage
#     main (any type) classifies the whole app alone, as in AM — a GUI
#     shipped as an AppImage plus a CLI helper is still an AppImage.
#     "unknown" never mixes: it stands alone or is dropped. Order is fixed
#     (RunImage, AppImage,
#     AppBundle, Script, Library, Static Binary, Portable Bundle, Binary,
#     unknown, other), duplicates collapse. Kinds:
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
#     measure-app.sh stores kinds space-joined with underscores ("Static_Binary"), lists with "+".
#
#   app_mains <tree> <app>   every main file (lib-main.sh find_mains), one per line, empty when none.
#   app_main <tree> <app>    the primary main file, empty when none.

# shellcheck source=lib-main.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib-main.sh"

app_mains() {  # app_mains <tree> <app>
  find_mains "$1" "$2" 2>/dev/null || true
}

app_main() {  # app_main <tree> <app>
  find_main "$1" "$2" 2>/dev/null || true
}

_kind_one() {  # _kind_one <tree> <main>: the kind of one main file
  local tree=$1 main=$2 head2 etype dyn shipped f
  if [ "$(head -c 4 "$main" 2>/dev/null | od -An -tx1 | tr -d ' \n')" = 7f454c46 ]; then
    head2=$(dd if="$main" bs=1 skip=8 count=2 2>/dev/null | od -An -tx1 | tr -d ' \n')
    case "$head2" in
      5249) echo "RunImage"; return 0 ;;
      4149) echo "AppImage"; return 0 ;;
      4142) echo "AppBundle"; return 0 ;;
    esac
    if ! command -v readelf >/dev/null 2>&1; then echo "unknown"; return 0; fi
    etype=$(readelf -h "$main" 2>/dev/null | sed -n 's/^ *Type: *\([A-Z]*\).*/\1/p')
    case "$etype" in EXEC|DYN) ;; *) echo "unknown"; return 0 ;; esac
    dyn=$(readelf -d "$main" 2>&1) || { echo "unknown"; return 0; }
    if printf '%s\n' "$dyn" | grep -q 'There is no dynamic section'; then echo "Static Binary"; return 0; fi
    shipped=$(find "$tree" -type f -name '*.so*' 2>/dev/null | while IFS= read -r f; do
      [ "$f" = "$main" ] && continue
      [ "$(head -c 4 "$f" 2>/dev/null | od -An -tx1 | tr -d ' \n')" = 7f454c46 ] && { echo yes; break; }
    done)
    if [ -n "$shipped" ]; then echo "Portable Bundle"; else echo "Binary"; fi
    return 0
  fi
  if is_script "$main"; then echo "Script"; return 0; fi
  echo "other"
}

app_kind() {  # app_kind <tree> <app>
  local tree=$1 app=$2 main k seen="" out="" mains="" cand="" troot=""
  mains=$(app_mains "$tree" "$app")
  if [ -z "$mains" ]; then
    if [ -f "$tree/remove" ] && grep -q 'usr/local/lib' "$tree/remove" 2>/dev/null; then
      echo "Library"; return 0
    fi
    echo "other"; return 0
  fi
  # an AppImage main (bare or wrapped by a launcher) classifies the whole app.
  # Marker rule: AI at bytes 8-9, any type (kind.sh's contract, as in AM).
  while IFS= read -r main; do
    [ -n "$main" ] || continue
    if is_ai_marker "$main"; then echo "AppImage"; return 0; fi
    if is_script "$main"; then
      troot=$(_tree_root "$tree")
      while IFS= read -r cand; do
        [ -n "$cand" ] || continue
        # only files of the tree: a script names /dev/stdout, /proc/..., /usr/bin/... as well
        _inside_tree "$troot" "$cand" || continue
        is_ai_marker "$cand" && { echo "AppImage"; return 0; }
      done < <(_wrapper_candidates "$troot" "$app" "$main")
    fi
  done <<< "$mains"
  while IFS= read -r main; do
    [ -n "$main" ] || continue
    k=$(_kind_one "$tree" "$main")
    printf '%s\n' "$seen" | grep -qxF "$k" && continue
    seen="${seen:+$seen$'\n'}$k"
  done <<< "$mains"
  # fixed order, deduped by the seen-set above
  for k in RunImage AppImage AppBundle Script Library "Static Binary" "Portable Bundle" "Binary" "other"; do
    printf '%s\n' "$seen" | grep -qxF "$k" && out="${out:+$out, }$k"
  done
  # unknown only stands alone: mixed with a real kind it adds no information
  if [ -z "$out" ] && printf '%s\n' "$seen" | grep -qxF "unknown"; then out="unknown"; fi
  printf '%s\n' "$out"
}
