#!/usr/bin/env bash
# Tests for the REQUIRES words (fields.sh). Pure logic, no docker.
# Exit 0 only when every case matches.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/fields.sh"
work=$(mktemp -d "${TMPDIR:-/tmp}/fields-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi; }

printf 'libnss3.so\n' > "$work/raw"
check "needs host libs: first missing entry, then Host_Libraries" \
  "*nss3 *asound2 Host_Libraries" \
  "$(requires_words "$work/raw" 'opengl=needs_libraries_from_host vulkan=needs_libraries_from_host opengl_missing=libasound.so.2 vulkan_missing=-')"
check "needs host libs, no missing name: marker only" \
  "*nss3 Host_Libraries" \
  "$(requires_words "$work/raw" 'opengl=needs_libraries_from_host vulkan=needs_libraries_from_host opengl_missing=- vulkan_missing=-')"
check "vulkan stopped the app: its missing name is used" \
  "*nss3 *nosuchthing9 Host_Libraries" \
  "$(requires_words "$work/raw" 'opengl=no vulkan=needs_libraries_from_host opengl_missing=- vulkan_missing=libnosuchthing.so.9')"
check "OpenGL confirmed: no marker" \
  "OpenGL *nss3" \
  "$(requires_words "$work/raw" 'opengl=yes vulkan=no opengl_missing=- vulkan_missing=-')"
check "FUSE2 after the probe features, before the sonames" \
  "OpenGL FUSE2 *nss3" \
  "$(requires_words "$work/raw" 'opengl=yes vulkan=no opengl_missing=- vulkan_missing=-' yes)"
check "FUSE2 with no probe features" "FUSE2 *nss3" "$(requires_words "$work/raw" 'opengl=no vulkan=no opengl_missing=- vulkan_missing=-' yes)"
printf 'libfuse.so.2\nlibnss3.so\n' > "$work/rawfuse"
check "FUSE2 replaces a libfuse soname" "FUSE2 *nss3" "$(requires_words "$work/rawfuse" 'opengl=no vulkan=no opengl_missing=- vulkan_missing=-' yes)"
check "no FUSE2 keeps a libfuse soname" "*fuse2 *nss3" "$(requires_words "$work/rawfuse" 'opengl=no vulkan=no opengl_missing=- vulkan_missing=-' no)"
check "FUSE2 with host libraries marker" "FUSE2 *nss3 *asound2 Host_Libraries" "$(requires_words "$work/raw" 'opengl=needs_libraries_from_host vulkan=needs_libraries_from_host opengl_missing=libasound.so.2 vulkan_missing=-' yes)"

printf 'libglib-2.0.so.0\nlibnss3.so\n' > "$work/rawglib"
check "marker entry already listed: marker only, no duplicate" \
  "*glib-2.0 *nss3 Host_Libraries" \
  "$(requires_words "$work/rawglib" 'opengl=needs_libraries_from_host vulkan=needs_libraries_from_host opengl_missing=libglib-2.0.so.0 vulkan_missing=libglib-2.0.so.0')"
check "marker entry not listed: entry and marker" \
  "*nss3 *glib-2.0 Host_Libraries" \
  "$(requires_words "$work/raw" 'opengl=needs_libraries_from_host vulkan=needs_libraries_from_host opengl_missing=libglib-2.0.so.0 vulkan_missing=libglib-2.0.so.0')"

check "ldd found missing libraries, no probe: entries and marker" \
  "*nss3 Host_Libraries" \
  "$(requires_words "$work/raw" '' no yes)"
check "runtime-only missing library (no ldd miss): no marker" \
  "OpenGL *nss3" \
  "$(requires_words "$work/raw" 'opengl=yes vulkan=no opengl_missing=- vulkan_missing=-' no no)"
: > "$work/rawnone"
check "nothing missing, no probe: no marker" "" "$(requires_words "$work/rawnone" '' no no)"

# static evidence rule (assume_from_evidence)
ev_named='xenia-canary MAIN=bin/x NEEDED=libc.so.6 DLOPEN=libvulkan.so.1 BUNDLED=libvulkan.so.1'
check "named and shipped: vulkan no becomes yes, with the reason" \
  "opengl=no vulkan=yes opengl_missing=- vulkan_missing=-
assumed vulkan=yes: libvulkan.so.1 is named by the static evidence and shipped" \
  "$(assume_from_evidence 'opengl=no vulkan=no opengl_missing=- vulkan_missing=-' "$ev_named")"
check "named but not shipped: no stays no" \
  "opengl=no vulkan=no opengl_missing=- vulkan_missing=-" \
  "$(assume_from_evidence 'opengl=no vulkan=no opengl_missing=- vulkan_missing=-' 'x MAIN=bin/x NEEDED=libc.so.6 DLOPEN=libvulkan.so.1 BUNDLED=-')"
check "shipped but not named: no stays no" \
  "opengl=no vulkan=no opengl_missing=- vulkan_missing=-" \
  "$(assume_from_evidence 'opengl=no vulkan=no opengl_missing=- vulkan_missing=-' 'x MAIN=bin/x NEEDED=libc.so.6 DLOPEN=- BUNDLED=-')"
check "wrong family: a shipped libvulkan does not set opengl" \
  "opengl=no vulkan=yes opengl_missing=- vulkan_missing=-
assumed vulkan=yes: libvulkan.so.1 is named by the static evidence and shipped" \
  "$(assume_from_evidence 'opengl=no vulkan=no opengl_missing=- vulkan_missing=-' "$ev_named")"
ev_two='x MAIN=bin/a NEEDED=libc.so.6 DLOPEN=- BUNDLED=-
x MAIN=bin/b NEEDED=libc.so.6 DLOPEN=libvulkan.so.1 BUNDLED=libvulkan.so.1'
check "several evidence lines: BUNDLED is their union, a dash line adds nothing" \
  "opengl=no vulkan=yes opengl_missing=- vulkan_missing=-
assumed vulkan=yes: libvulkan.so.1 is named by the static evidence and shipped" \
  "$(assume_from_evidence 'opengl=no vulkan=no opengl_missing=- vulkan_missing=-' "$ev_two")"
check "several evidence lines, all dashes: unchanged" \
  "opengl=no vulkan=no opengl_missing=- vulkan_missing=-" \
  "$(assume_from_evidence 'opengl=no vulkan=no opengl_missing=- vulkan_missing=-' 'x MAIN=bin/a NEEDED=- DLOPEN=- BUNDLED=-
x MAIN=bin/b NEEDED=- DLOPEN=- BUNDLED=-')"
check "probe already yes: unchanged, no reason" \
  "opengl=yes vulkan=yes opengl_missing=- vulkan_missing=-" \
  "$(assume_from_evidence 'opengl=yes vulkan=yes opengl_missing=- vulkan_missing=-' "$ev_named")"
check "unknown (runs disagree) becomes yes when named and shipped" \
  "opengl=no vulkan=yes opengl_missing=- vulkan_missing=-
assumed vulkan=yes: libvulkan.so.1 is named by the static evidence and shipped" \
  "$(assume_from_evidence 'opengl=no vulkan=unknown opengl_missing=- vulkan_missing=-' "$ev_named")"
check "needs_libraries_from_host is not overridden" \
  "opengl=no vulkan=needs_libraries_from_host opengl_missing=- vulkan_missing=libx.so" \
  "$(assume_from_evidence 'opengl=no vulkan=needs_libraries_from_host opengl_missing=- vulkan_missing=libx.so' "$ev_named")"
check "no probe line (probe did not run): nothing added" "" \
  "$(assume_from_evidence '' "$ev_named")"
ev_both='mpv MAIN=bin/mpv NEEDED=libEGL.so.1 DLOPEN=libvulkan.so.1 BUNDLED=libEGL.so.1,libvulkan.so.1'
check "both APIs named and shipped: both set, one reason each" \
  "opengl=yes vulkan=yes opengl_missing=- vulkan_missing=-
assumed opengl=yes: libEGL.so.1 is named by the static evidence and shipped
assumed vulkan=yes: libvulkan.so.1 is named by the static evidence and shipped" \
  "$(assume_from_evidence 'opengl=no vulkan=no opengl_missing=- vulkan_missing=-' "$ev_both")"
check "requires_words after the assumption: Vulkan word from the assumption" \
  "Vulkan *nss3" \
  "$(requires_words "$work/raw" "$(assume_from_evidence 'opengl=no vulkan=no opengl_missing=- vulkan_missing=-' "$ev_named" | head -n 1)")"

# versioned features already on the site line (user-authored): no plain OpenGL or Vulkan beside them
check "OpenGL_* on the site line: plain OpenGL is not added, the versioned word is kept" \
  "OpenGL_4.5 *nss3" \
  "$(requires_words "$work/raw" 'opengl=yes vulkan=no opengl_missing=- vulkan_missing=-' no no 'OpenGL_4.5')"
check "Vulkan_* on the site line: plain Vulkan is not added" \
  "Vulkan_1.3 *nss3" \
  "$(requires_words "$work/raw" 'opengl=no vulkan=yes opengl_missing=- vulkan_missing=-' no no 'Vulkan_1.3')"
check "OpenGL_* kept even when the probe does not confirm OpenGL" \
  "OpenGL_4.5 *nss3" \
  "$(requires_words "$work/raw" 'opengl=no vulkan=no opengl_missing=- vulkan_missing=-' no no 'OpenGL_4.5')"
check "a plain OpenGL on the site line is not a versioned word: probe adds OpenGL as before" \
  "OpenGL *nss3" \
  "$(requires_words "$work/raw" 'opengl=yes vulkan=no opengl_missing=- vulkan_missing=-' no no 'OpenGL')"
check "no existing line: unchanged behaviour" "OpenGL *nss3" \
  "$(requires_words "$work/raw" 'opengl=yes vulkan=no opengl_missing=- vulkan_missing=-' no no '')"
# user-authored words on the site line are preserved; a feature, the marker, a starred word and
# the plain name of a library measured now are not copies of user words
check "user-authored word is preserved beside the measured libraries" \
  "OpenGL Custom_Thing *nss3" \
  "$(requires_words "$work/raw" 'opengl=yes vulkan=no opengl_missing=- vulkan_missing=-' no no 'OpenGL nss3 Custom_Thing')"
check "an older unstarred copy of a measured library is not kept as a user word" \
  "*nss3" \
  "$(requires_words "$work/raw" 'opengl=no vulkan=no opengl_missing=- vulkan_missing=-' no no 'nss3')"
check "an old Host_Libraries marker on the site line is not duplicated" \
  "*nss3 Host_Libraries" \
  "$(requires_words "$work/raw" 'opengl=no vulkan=no opengl_missing=- vulkan_missing=-' no yes 'Host_Libraries')"
check "a starred word already on the site line is not kept as a user word" \
  "OpenGL *nss3" \
  "$(requires_words "$work/raw" 'opengl=yes vulkan=no opengl_missing=- vulkan_missing=-' no no '*nss3')"
check "all unstarred user words are kept in order" \
  "Alpha Beta Gamma *nss3" \
  "$(requires_words "$work/raw" 'opengl=no vulkan=no opengl_missing=- vulkan_missing=-' no no 'Alpha Beta Gamma')"

[ "$fail" -eq 0 ] && echo "all field tests passed"
exit "$fail"
