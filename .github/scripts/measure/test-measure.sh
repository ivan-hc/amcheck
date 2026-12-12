#!/usr/bin/env bash
# Tests for measure-app.sh and download-shim.sh. Exit 0 only when all pass.
# Needs curl and python3 (for the local HTTP server).
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-$HOME}}/measure-test.XXXXXX") || exit 1
trap 'kill "${srv:-}" 2>/dev/null; rm -rf "$work"' EXIT
fail=0
check() {  # check <name> <want> <got>
  if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fail=1; fi
}

# fixture root with one AppImage-like app and one plain ELF app
root="$work/opt"
mkdir -p "$root/ai-app" "$root/elf-app"
# AppImage: ELF magic, AI\x02 at offset 8, 1000 bytes total
{ printf '\x7fELF'; printf '\x00\x00\x00\x00'; printf 'AI\x02'; head -c 989 /dev/zero; } > "$root/ai-app/ai-app"
# plain ELF: ELF magic, no AI marker, 2000 bytes total
{ printf '\x7fELF'; head -c 1996 /dev/zero; } > "$root/elf-app/elf-app"
head -c 300 /dev/zero > "$root/elf-app/data.bin"

printf '1000\tfoo.AppImage\twget\n400\tbig.tar.xz\tcurl\n' > "$work/dlog-ai"
: > "$work/dlog-empty"

bash "$here/measure-app.sh" "$root" ai-app ai-app "$work/dlog-ai" "$work/rec-ai" >/dev/null
check "appimage record" "ai-app dload=1000 install=- appimage=yes ai_file=ai-app ai_bytes=1000 fuse2=no kind=AppImage" "$(cat "$work/rec-ai")"

bash "$here/measure-app.sh" "$root" elf-app elf-app "$work/dlog-empty" "$work/rec-elf" >/dev/null
du_bytes=$(du -sb "$root/elf-app" | cut -f1)
check "elf record (no download logged)" "elf-app dload=0 install=$du_bytes appimage=no ai_file=- ai_bytes=- fuse2=no kind=unknown" "$(cat "$work/rec-elf")"

# planted defect: AI marker one byte late must not count as an AppImage
{ printf '\x7fELF'; printf '\x00\x00\x00\x00\x00AI\x02'; head -c 990 /dev/zero; } > "$root/elf-app/late"
mkdir -p "$root/late-app" && cp "$root/elf-app/late" "$root/late-app/late-app"
bash "$here/measure-app.sh" "$root" late-app late-app "$work/dlog-empty" "$work/rec-late" >/dev/null
check "AI marker at offset 9 is not an AppImage" "late-app dload=0 install=$(du -sb "$root/late-app" | cut -f1) appimage=no ai_file=- ai_bytes=- fuse2=no kind=unknown" "$(cat "$work/rec-late")"

# AM wrapper layout: the file at the app name is a launcher script, the AppImage
# sits beside it as <app>.real. The AppImage must still be found.
mkdir -p "$root/wrap-app"
printf '#!/bin/sh\nexec "$(dirname "$0")/wrap-app.real" "$@"\n' > "$root/wrap-app/wrap-app"
{ printf '\x7fELF'; printf '\x00\x00\x00\x00'; printf 'AI\x02'; head -c 989 /dev/zero; } > "$root/wrap-app/wrap-app.real"
bash "$here/measure-app.sh" "$root" wrap-app wrap-app "$work/dlog-empty" "$work/rec-wrap" >/dev/null
check "AppImage found beside an AM launcher script" "wrap-app dload=0 install=- appimage=yes ai_file=wrap-app.real ai_bytes=1000 fuse2=no kind=AppImage" "$(cat "$work/rec-wrap")"

# AppImage that needs FUSE2: the AM string inside the first 1000000 bytes
mkdir -p "$root/fuse-app"
{ printf '\x7fELF'; printf '\x00\x00\x00\x00'; printf 'AI\x02'; printf 'AppImages require FUSE to run'; head -c 2000 /dev/zero; } > "$root/fuse-app/fuse-app"
bash "$here/measure-app.sh" "$root" fuse-app fuse-app "$work/dlog-empty" "$work/rec-fuse" >/dev/null
check "AppImage with the FUSE string: fuse2=yes" "fuse-app dload=0 install=- appimage=yes ai_file=fuse-app ai_bytes=$(stat -c %s "$root/fuse-app/fuse-app") fuse2=yes kind=AppImage" "$(cat "$work/rec-fuse")"

# planted defect: missing directory must fail, not write an empty record
if bash "$here/measure-app.sh" "$root" no-such-app x "$work/dlog-empty" "$work/rec-x" >/dev/null 2>&1; then
  echo "FAIL missing directory was accepted"; fail=1
else
  echo "ok   missing directory refused"
fi

# shim: real curl through a local server, linked as "curl" on PATH
srvdir="$work/srv"; mkdir -p "$srvdir/dl"
head -c 12345 /dev/urandom > "$srvdir/dl/payload.tar.xz"
(cd "$srvdir" && python3 -m http.server 18765 --bind 127.0.0.1 >/dev/null 2>&1) &
srv=$!
sleep 1
shimdir="$work/bin"; mkdir -p "$shimdir"
ln -s "$here/download-shim.sh" "$shimdir/curl"
ln -s "$here/download-shim.sh" "$shimdir/wget"
mkdir -p "$work/tmp" && cd "$work/tmp" || exit 1
MEASURE_REAL=/usr/bin/curl MEASURE_DLOG="$work/dlog-shim" PATH="$shimdir:$PATH" curl -fsS -o payload.tar.xz http://127.0.0.1:18765/dl/payload.tar.xz
rc=$?
check "shim passes curl exit code through" "0" "$rc"
check "shim logs the downloaded size" "12345	./payload.tar.xz	curl" "$(cat "$work/dlog-shim" 2>/dev/null | head -1)"
# wget copies the server's Last-Modified onto the file. A file served with an old
# mtime must still be recorded: the shim tests change time, not modification time.
head -c 4321 /dev/urandom > "$srvdir/dl/old.bin"
touch -d '2001-01-01 00:00:00 UTC' "$srvdir/dl/old.bin"
mkdir -p "$work/tmp2" && cd "$work/tmp2" || exit 1
MEASURE_REAL=/usr/bin/wget MEASURE_DLOG="$work/dlog-old" PATH="$shimdir:$PATH" wget -q http://127.0.0.1:18765/dl/old.bin
check "shim records a file whose mtime is old (wget keeps server time)" "4321	./old.bin	wget" "$(cat "$work/dlog-old" 2>/dev/null | head -1)"
cd "$here" || exit 1

# downloads that land in subdirectories (the shim used to see only the top level)
mkdir -p "$work/sub-t1" && cd "$work/sub-t1" || exit 1
MEASURE_REAL=/usr/bin/wget MEASURE_DLOG="$work/dlog-sub1" PATH="$shimdir:$PATH" wget -q -P sub http://127.0.0.1:18765/dl/payload.tar.xz
check "wget -P sub: recorded once, under sub" "12345	./sub/payload.tar.xz	wget|1" "$(cat "$work/dlog-sub1" 2>/dev/null | paste -sd'|' -)|$(wc -l < "$work/dlog-sub1" 2>/dev/null | tr -d ' ')"
mkdir -p "$work/sub-t2/sub" && cd "$work/sub-t2/sub" || exit 1
MEASURE_REAL=/usr/bin/curl MEASURE_DLOG="$work/dlog-sub2" PATH="$shimdir:$PATH" curl -fsS -o out.bin http://127.0.0.1:18765/dl/payload.tar.xz
check "cd sub, then curl -o out.bin: recorded from inside sub" "12345	./out.bin	curl" "$(cat "$work/dlog-sub2" 2>/dev/null | head -1)"
mkdir -p "$work/sub-t3" "$work/outside" && cd "$work/sub-t3" || exit 1
MEASURE_REAL=/usr/bin/curl MEASURE_DLOG="$work/dlog-sub3" PATH="$shimdir:$PATH" curl -fsS -o "$work/outside/abs.bin" http://127.0.0.1:18765/dl/payload.tar.xz
check "curl -o to an absolute path outside cwd: recorded" "12345	$work/outside/abs.bin	curl" "$(cat "$work/dlog-sub3" 2>/dev/null | head -1)"
mkdir -p "$work/sub-t4" && cd "$work/sub-t4" || exit 1
MEASURE_REAL=/usr/bin/wget MEASURE_DLOG="$work/dlog-sub4" PATH="$shimdir:$PATH" wget -q -P a/b/c http://127.0.0.1:18765/dl/payload.tar.xz
check "wget -P a/b/c: nested directory recorded once" "12345	./a/b/c/payload.tar.xz	wget|1" "$(cat "$work/dlog-sub4" 2>/dev/null | paste -sd'|' -)|$(wc -l < "$work/dlog-sub4" 2>/dev/null | tr -d ' ')"
cd "$here" || exit 1

# wget -o is a log file, not a download: it must not be recorded as one
mkdir -p "$work/sub-t5" && cd "$work/sub-t5" || exit 1
MEASURE_REAL=/usr/bin/wget MEASURE_DLOG="$work/dlog-sub5" PATH="$shimdir:$PATH" wget -q -o wget.log -O got.bin http://127.0.0.1:18765/dl/payload.tar.xz
check "wget -o log.txt is not counted; -O got.bin is the only record" "12345	./got.bin	wget|1" "$(cat "$work/dlog-sub5" 2>/dev/null | paste -sd'|' -)|$(wc -l < "$work/dlog-sub5" 2>/dev/null | tr -d ' ')"
cd "$here" || exit 1

# measure-app warns when a measured app shows no logged download
mkdir -p "$root/nodl-app" && printf 'x\n' > "$root/nodl-app/nodl-app"
warn=$(bash "$here/measure-app.sh" "$root" nodl-app nodl-app "$work/dlog-empty" "$work/rec-nodl" 2>&1 >/dev/null)
check "no logged download: measure-app warns" "yes" "$(printf '%s' "$warn" | grep -q 'no logged download' && echo yes || echo no)"

# planted defect: a shim whose real binary is missing must fail, not pass through silently
MEASURE_REAL="$work/no-such-binary" MEASURE_DLOG="$work/dlog-x" "$here/download-shim.sh" >/dev/null 2>&1
check "shim refuses a missing real binary (exit 127)" "127" "$?"
cd "$here"

[ "$fail" -eq 0 ] && echo "all measure tests passed"
exit "$fail"
