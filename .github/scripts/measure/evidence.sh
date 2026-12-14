#!/usr/bin/env bash
# Static evidence for one app: what its main executables say they link and name.
# Usage: evidence.sh <root> <app>      (root: an extracted tree, or an archive install dir)
# Prints one line per main executable (every ELF/AppImage a /usr/local/bin
# link resolves to in the tree, REQ_MAINS_REL rel paths, else one main):
#   <app> MAIN=<path> NEEDED=<a,b|-> DLOPEN=<names in strings, not NEEDED|-> BUNDLED=<bundled libs named by NEEDED or DLOPEN|->
# NEEDED: the DT_NEEDED entries of the main executable (readelf -d).
# DLOPEN: shared-object names that appear as strings in the main executable and are
#   not NEEDED. These are what dlopen or a renderer loader would open at run time.
# BUNDLED: a library in the tree is listed only when its file name appears in NEEDED or
#   DLOPEN. Bundled libraries that the main executable does not name are left out.
# Needs readelf and strings (binutils). Without links or REQ_MAINS_REL, the main is
# the file named after the app, else the largest ELF in shared/bin (then bin).
# Consumer: results/evidence (aggregate-results.sh preserves all lines per app;
# write-back.sh unions them via assume_from_evidence).
set -uo pipefail
if [ "$#" -ne 2 ]; then
  echo "usage: evidence.sh <root> <app>" >&2
  exit 2
fi
root=${1%/}; app=$2
[ -d "$root" ] || { echo "evidence: no tree $root" >&2; exit 1; }

is_elf() { [ "$(head -c 4 "$1" 2>/dev/null | od -An -tx1 | tr -d ' \n')" = 7f454c46 ]; }

# mains: host-passed rel paths, else entries a /usr/local/bin link resolves to, else legacy single
mains=""
if [ -n "${REQ_MAINS_REL:-}" ]; then
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    p="$root/$rel"
    { [ -f "$p" ] && is_elf "$p"; } || continue
    mains="${mains:+$mains$'\n'}$p"
  done <<< "$REQ_MAINS_REL"
  mains=$(printf '%s\n' "$mains" | sed '/^$/d' | sort -u)
fi
if [ -z "$mains" ]; then
  bindir=${AM_BIN_DIR:-/usr/local/bin}
  troot=$(cd "$root" 2>/dev/null && pwd -P)
  if [ -n "$troot" ] && [ -d "$bindir" ]; then
    for link in "$bindir"/*; do
      [ -L "$link" ] || [ -f "$link" ] || continue
      target=$(readlink -f "$link" 2>/dev/null || true)
      case "$target" in "$troot"|"$troot"/*) ;; *) continue ;; esac
      [ -f "$target" ] && is_elf "$target" || continue
      mains="${mains:+$mains$'\n'}$target"
    done
    mains=$(printf '%s\n' "$mains" | sed '/^$/d' | sort -u)
  fi
fi
if [ -z "$mains" ]; then
  for c in "shared/bin/$app" "bin/$app" "$app"; do
    if [ -f "$root/$c" ] && is_elf "$root/$c"; then mains="$root/$c"; break; fi
  done
fi
if [ -z "$mains" ]; then
  for d in "$root/shared/bin" "$root/bin"; do
    best=""; bestsz=0
    while IFS= read -r f; do
      is_elf "$f" || continue
      sz=$(stat -L -c %s "$f")
      if [ "$sz" -gt "$bestsz" ]; then best=$f; bestsz=$sz; fi
    done < <(find -L "$d" -maxdepth 1 -type f -perm -u+x 2>/dev/null | sort)
    if [ -n "$best" ]; then mains=$best; break; fi
  done
fi
if [ -z "$mains" ]; then
  echo "$app MAIN=- NEEDED=- DLOPEN=- BUNDLED=-"
  exit 0
fi
# bundled: basenames of .so files in the tree (symlink names included)
bundled_all=$(find -L "$root" -name '*.so*' 2>/dev/null | sed 's|.*/||' | sort -u)
while IFS= read -r main; do
[ -n "$main" ] || continue

needed=$(readelf -d "$main" 2>/dev/null | sed -n 's/.*Shared library: \[\(.*\)\].*/\1/p' | sort -u)
names=$(strings -n 5 "$main" | grep -oE '[A-Za-z0-9_+-][A-Za-z0-9_+.-]*\.so(\.[0-9A-Za-z_-]+)*' | sort -u)
dlopen=""
while IFS= read -r n; do
  [ -n "$n" ] || continue
  printf '%s\n' "$needed" | grep -qxF "$n" && continue
  dlopen="$dlopen $n"
done <<< "$names"
dlopen=$(printf '%s\n' $dlopen | sed '/^$/d' | sort -u)
named=$(printf '%s\n%s\n' "$needed" "$dlopen" | sed '/^$/d' | sort -u)
bundled=$(printf '%s\n' "$bundled_all" | while IFS= read -r b; do printf '%s\n' "$named" | grep -qxF "$b" && echo "$b"; done)
join() { if [ -z "$1" ]; then echo -; else printf '%s\n' "$1" | paste -sd, -; fi; }
rel=${main#"$root"/}
echo "$app MAIN=$rel NEEDED=$(join "$needed") DLOPEN=$(join "$dlopen") BUNDLED=$(join "$bundled")"
done <<< "$mains"
