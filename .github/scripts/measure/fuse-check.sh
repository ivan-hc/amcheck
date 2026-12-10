#!/usr/bin/env bash
# Does this AppImage need FUSE2? Same rule as AM (modules/database.am,
# _files_if_appimage, at 757efa91): the string "AppImages require FUSE to
# run" in the first 1000000 bytes of the file. The runtime prints it when
# libfuse.so.2 cannot be loaded.
# Usage: fuse-check.sh <appimage-file>   prints "yes" or "no"
# Checked on 007-nightfire-remastered: run without FUSE it exits 1 with
# "dlopen(): error loading libfuse.so.2" and the same message.
# No pipefail: grep -q exits at the first match and head then gets SIGPIPE.
# With pipefail that reads as "no" for a file that has the string.
set -u
if [ "$#" -ne 1 ] || [ ! -f "$1" ]; then
  echo "usage: fuse-check.sh <appimage-file>" >&2
  exit 2
fi
if head -c 1000000 -- "$1" | grep -qa 'AppImages require FUSE to run'; then
  echo yes
else
  echo no
fi
