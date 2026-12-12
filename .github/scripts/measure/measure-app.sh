#!/usr/bin/env bash
# Measure one installed app and write its size record.
# Usage: measure-app.sh <opt-root> <install-dir-name> <app> <dlog> <out-file>
#   opt-root          directory holding installed apps (/opt in CI)
#   install-dir-name  the app's directory under opt-root
#   app               the app name the sweep uses
#   dlog              download log written by download-shim.sh
#   out-file          where the record goes
# Record: "<app> dload=<bytes> install=<bytes|-> appimage=<yes|no> ai_file=<name|-> ai_bytes=<bytes|-> fuse2=<yes|no> kind=<kind>"
#   dload    largest file any logged download wrote, 0 when none was logged
#   install  apparent size of the whole app directory, GNU du -sb
#   install  is "-" for AppImages (install would equal dload)
#   ai_file  first top-level file in the app directory with an AppImage
#            signature (ELF magic, "AI\x02" at offset 8), or "-". AM may wrap
#            the AppImage: the file at the app name can be a launcher script
#            while the AppImage sits beside it as <app>.real.
#   ai_bytes byte size of ai_file
#   fuse2    yes when the AppImage needs FUSE2 (fuse-check.sh, AM's rule); no otherwise
#   kind     the app's kind (kind.sh), with spaces written as underscores: the record is
#            space-separated. write-back.sh turns the underscores back into spaces.
set -euo pipefail
# shellcheck source=kind.sh
. "$(cd "$(dirname "$0")" && pwd)/kind.sh"

if [ "$#" -ne 5 ]; then
  echo "usage: measure-app.sh <opt-root> <install-dir-name> <app> <dlog> <out-file>" >&2
  exit 2
fi
root=$1 dir=$2 app=$3 dlog=$4 out=$5
appdir="$root/$dir"
[ -d "$appdir" ] || { echo "measure-app: no directory $appdir" >&2; exit 1; }

# dload: the largest logged download, 0 if none
dload=0
if [ -s "$dlog" ]; then
  dload=$(awk -F'\t' 'BEGIN{m=0} $1+0>m {m=$1+0} END{print m}' "$dlog")
fi
if [ ! -s "$dlog" ]; then
  # no download was logged: the app fetched with a tool the shim does not see,
  # or did not download. SIZE is then omitted for it.
  echo "measure-app: no logged download for $app (SIZE omitted)" >&2
fi

# AppImage: scan top-level regular files, in name order
here_dir=$(cd "$(dirname "$0")" && pwd)
ai_file=-
ai_bytes=-
fuse2=no
appimage=no
while IFS= read -r f; do
  elf=$(head -c 4 "$f" | od -An -tx1 | tr -d ' \n')
  ai=$(dd if="$f" bs=1 skip=8 count=3 2>/dev/null | od -An -tx1 | tr -d ' \n')
  if [ "$elf" = 7f454c46 ] && [ "$ai" = 414902 ]; then
    ai_file=$(basename -- "$f")
    ai_bytes=$(stat -c %s -- "$f")
    appimage=yes
    fuse2=$(bash "$here_dir/fuse-check.sh" "$f")
    break
  fi
done < <(find "$appdir" -mindepth 1 -maxdepth 1 -type f | sort)

install=$(du -sb -- "$appdir" | cut -f1)
if [ "$appimage" = yes ]; then
  install_field=-
else
  install_field=$install
fi

kind=$(app_kind "$appdir" "$app" | tr ' ' '_')
printf '%s dload=%s install=%s appimage=%s ai_file=%s ai_bytes=%s fuse2=%s kind=%s\n' \
  "$app" "$dload" "$install_field" "$appimage" "$ai_file" "$ai_bytes" "$fuse2" "$kind" > "$out"
cat "$out"
