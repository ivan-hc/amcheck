#!/usr/bin/env bash
# Tests for wm-class.sh. Pure text fixtures: no app is installed or run.
# Exit 0 only when all checks pass.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/wm-class-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1"; echo "     want: [$2]"; echo "     got:  [$3]"; fail=1; fi; }

mk() {  # mk <dir> <file> ; content on stdin
  mkdir -p "$1"
  cat > "$1/$2"
}
run() {  # run <app> <fallback> <desktops-dir> [am-desktops-dir]
  local args=(--app "$1" --exec-fallback "$2" --desktops "$3")
  [ -n "${4:-}" ] && args+=(--am-desktops "$4")
  bash "$here/wm-class.sh" "${args[@]}" 2>/dev/null
}
d="$work/d"
mkdir -p "$d/empty"
# a desktop file whose Exec has quotes and a trailing field code
mk "$d/quoted" "q.desktop" <<'EOF'
[Desktop Entry]
Exec="/opt/Quoted App/bin/quoted" --x
EOF
check "quoted Exec path: the binary name, quotes trimmed" \
  "app source=binary desktop=q.desktop class=quoted" "$(run app quoted "$d/quoted")"

mk "$d/rd" "org.gnome.Nautilus.desktop" <<'EOF'
[Desktop Entry]
Exec=nautilus %U
EOF
check "reverse-DNS file name is the class" \
  "app source=reverse-dns desktop=org.gnome.Nautilus.desktop class=org.gnome.Nautilus" \
  "$(run app nautilus "$d/rd")"

mk "$d/def" "thunderbird.desktop" <<'EOF'
[Desktop Entry]
StartupWMClass=thunderbird
EOF
check "a defined class is reported, not derived" \
  "app defined=thunderbird desktop=thunderbird.desktop" "$(run app thunderbird "$d/def")"

mk "$d/plain" "foo.desktop" <<'EOF'
[Desktop Entry]
Exec=/usr/bin/foo --flag %U
EOF
check "a plain file name falls back to the Exec binary" \
  "app source=binary desktop=foo.desktop class=foo" "$(run app foo-app "$d/plain")"

mk "$d/env" "bar.desktop" <<'EOF'
[Desktop Entry]
Exec=env BAMF_DESKTOP_FILE_HINT=/x/y /opt/bar/bin/bar --x
EOF
check "env and VAR=value prefixes are skipped" \
  "app source=binary desktop=bar.desktop class=bar" "$(run app bar "$d/env")"

check "no desktop file: the fallback binary is the class" \
  "app source=binary desktop=- class=myapp" "$(run app myapp "$d/empty")"

check "no desktop file and no fallback: nothing is printed" "" "$(run app "" "$d/empty")"

mk "$d/two" "foo.bar.desktop" <<'EOF'
[Desktop Entry]
Exec=foobar
EOF
check "a two-label name is not reverse-DNS" \
  "app source=binary desktop=foo.bar.desktop class=foobar" "$(run app foobar "$d/two")"

mk "$d/bad" "org..gnome.App.desktop" <<'EOF'
[Desktop Entry]
Exec=badapp
EOF
check "an empty label is not reverse-DNS" \
  "app source=binary desktop=org..gnome.App.desktop class=badapp" "$(run app badapp "$d/bad")"

mk "$d/pref" "a.desktop" <<'EOF'
[Desktop Entry]
Exec=other
EOF
mk "$d/pref" "z.desktop" <<'EOF'
[Desktop Entry]
Exec=myapp %U
EOF
check "the desktop file whose Exec names the app is preferred" \
  "app source=binary desktop=z.desktop class=myapp" "$(run app myapp "$d/pref")"

mk "$d/appname" "a.desktop" <<'EOF'
[Desktop Entry]
Exec=other
EOF
mk "$d/appname" "b.desktop" <<'EOF'
[Desktop Entry]
Exec=app %U
EOF
check "the Exec matching the app name is preferred over the first file" \
  "app source=binary desktop=b.desktop class=app" "$(run app "" "$d/appname")"

mk "$d/both" "org.gnome.X.desktop" <<'EOF'
[Desktop Entry]
Exec=x
EOF
mk "$d/both" "z.desktop" <<'EOF'
[Desktop Entry]
StartupWMClass=ZClass
EOF
check "defined wins over a reverse-DNS name" \
  "app defined=ZClass desktop=z.desktop" "$(run app x "$d/both")"

mk "$d/action" "act.desktop" <<'EOF'
[Desktop Entry]
Exec=main-bin %U
[Desktop Action New]
Exec=new-bin
EOF
check "the main group's Exec wins over an action group's" \
  "app source=binary desktop=act.desktop class=main-bin" "$(run app main-bin "$d/action")"

mk "$d/amdesk" "Foo-AM.desktop" <<'EOF'
[Desktop Entry]
StartupWMClass=Foo
EOF
check "an AM launcher defining the class is used" \
  "app defined=Foo desktop=Foo-AM.desktop" "$(run app foo "$d/empty" "$d/amdesk")"

mk "$d/am2" "Foo-AM.desktop" <<'EOF'
[Desktop Entry]
Exec=foo %U
EOF
check "an AM launcher contributes the Exec binary" \
  "app source=binary desktop=Foo-AM.desktop class=foo" "$(run app foo-app "$d/empty" "$d/am2")"

[ "$fail" -eq 0 ] && echo "all wm-class tests passed"
exit "$fail"
