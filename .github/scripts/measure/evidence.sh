#!/usr/bin/env bash
# Static evidence for one app: what its main executable says it links and names.
# Usage: evidence.sh <root> <app>      (root: an extracted tree, or an archive install dir)
# Prints one line:
#   <app> MAIN=<path> NEEDED=<a,b|-> DLOPEN=<names in strings, not NEEDED|-> BUNDLED=<bundled libs named by NEEDED or DLOPEN|->
# NEEDED: the DT_NEEDED entries of the main executable (readelf -d).
# DLOPEN: shared-object names that appear as strings in the main executable and are
#   not NEEDED. These are what dlopen or a renderer loader would open at run time.
# BUNDLED: a library in the tree is listed only when its file name appears in NEEDED or
#   DLOPEN. Bundled libraries that the main executable does not name are left out.
# Needs readelf and strings (binutils). The main executable is the file named after the app,
# else the largest ELF executable in shared/bin (then bin).
set -uo pipefail
if [ "$#" -ne 2 ]; then
  echo "usage: evidence.sh <root> <app>" >&2
  exit 2
fi
root=${1%/}; app=$2
[ -d "$root" ] || { echo "evidence: no tree $root" >&2; exit 1; }

is_elf() { [ "$(head -c 4 "$1" 2>/dev/null | od -An -tx1 | tr -d ' \n')" = 7f454c46 ]; }

main=""
for c in "shared/bin/$app" "bin/$app" "$app"; do
  if [ -f "$root/$c" ] && is_elf "$root/$c"; then main="$root/$c"; break; fi
done
if [ -z "$main" ]; then
  # no file named after the app: the largest ELF executable in shared/bin, else bin
  # (the app's binary is usually the largest; launchers such as gio-launch-desktop are small)
  for d in "$root/shared/bin" "$root/bin"; do
    best=""; bestsz=0
    while IFS= read -r f; do
      is_elf "$f" || continue
      sz=$(stat -L -c %s "$f")
      if [ "$sz" -gt "$bestsz" ]; then best=$f; bestsz=$sz; fi
    done < <(find -L "$d" -maxdepth 1 -type f -perm -u+x 2>/dev/null | sort)
    if [ -n "$best" ]; then main=$best; break; fi
  done
fi
if [ -z "$main" ]; then
  echo "$app MAIN=- NEEDED=- DLOPEN=- BUNDLED=-"
  exit 0
fi

needed=$(readelf -d "$main" 2>/dev/null | sed -n 's/.*Shared library: \[\(.*\)\].*/\1/p' | sort -u)
names=$(strings -n 5 "$main" | grep -oE '[A-Za-z0-9_+-][A-Za-z0-9_+.-]*\.so(\.[0-9A-Za-z_-]+)*' | sort -u)
dlopen=""
while IFS= read -r n; do
  [ -n "$n" ] || continue
  printf '%s\n' "$needed" | grep -qxF "$n" && continue
  dlopen="$dlopen $n"
done <<< "$names"
dlopen=$(printf '%s\n' $dlopen | sed '/^$/d' | sort -u)

# bundled: basenames of .so files in the tree (symlink names included), kept only when named
named=$(printf '%s\n%s\n' "$needed" "$dlopen" | sed '/^$/d' | sort -u)
bundled=$(find -L "$root" -name '*.so*' 2>/dev/null | sed 's|.*/||' | sort -u \
  | while IFS= read -r b; do printf '%s\n' "$named" | grep -qxF "$b" && echo "$b"; done)

join() { if [ -z "$1" ]; then echo -; else printf '%s\n' "$1" | paste -sd, -; fi; }
rel=${main#"$root"/}
echo "$app MAIN=$rel NEEDED=$(join "$needed") DLOPEN=$(join "$dlopen") BUNDLED=$(join "$bundled")"
