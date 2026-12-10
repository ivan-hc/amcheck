#!/usr/bin/env bash
# Shared helpers for the requirement checks. Sourced, not run.

# is_appimage <file>: ELF magic at 0 and "AI\x02" at 8
is_appimage() {
  local elf ai
  elf=$(head -c 4 "$1" 2>/dev/null | od -An -tx1 | tr -d ' \n')
  ai=$(dd if="$1" bs=1 skip=8 count=3 2>/dev/null | od -An -tx1 | tr -d ' \n')
  [ "$elf" = 7f454c46 ] && [ "$ai" = 414902 ]
}

# find_main <tree> <app>: print the main executable of an installed app.
# An AppImage (possibly wrapped by an AM launcher) wins; else <tree>/<app>.
find_main() {
  local tree=$1 app=$2 f
  while IFS= read -r f; do
    if is_appimage "$f"; then
      printf '%s\n' "$f"
      return 0
    fi
  done < <(find "$tree" -mindepth 1 -maxdepth 1 -type f | sort)
  if [ -f "$tree/$app" ]; then
    printf '%s\n' "$tree/$app"
    return 0
  fi
  return 1
}

# is_elf <file>
is_elf() {
  [ "$(head -c 4 "$1" 2>/dev/null | od -An -tx1 | tr -d ' \n')" = 7f454c46 ]
}
