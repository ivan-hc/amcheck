#!/bin/sh
# Pin apt to one Ubuntu snapshot, and record what was installed.
#   apt-snapshot.sh pin     point noble, noble-updates and noble-security at SNAPSHOT
#   apt-snapshot.sh record  write the installed packages and versions to /etc/amcheck-packages.txt
# Packages are then the versions in the snapshot, not whatever the mirror holds today.
# Release files in a snapshot are older than their Valid-Until, so that check is off.
# Ubuntu drops old package versions from the live archive; a snapshot keeps them.
set -eu
SNAPSHOT=20261201T000000Z
case "${1:-}" in
  pin)
    src=/etc/apt/sources.list.d/ubuntu.sources
    # the snapshot server answers over https, and the base image has no CA bundle yet:
    # take ca-certificates from the normal archive first, then switch
    if ! dpkg -s ca-certificates >/dev/null 2>&1; then
      apt-get update && apt-get install -y --no-install-recommends ca-certificates
    fi
    sed -i -e "s|http://archive.ubuntu.com/ubuntu|https://snapshot.ubuntu.com/ubuntu/$SNAPSHOT|g" \
           -e "s|https://archive.ubuntu.com/ubuntu|https://snapshot.ubuntu.com/ubuntu/$SNAPSHOT|g" \
           -e "s|http://security.ubuntu.com/ubuntu|https://snapshot.ubuntu.com/ubuntu/$SNAPSHOT|g" \
           -e "s|https://security.ubuntu.com/ubuntu|https://snapshot.ubuntu.com/ubuntu/$SNAPSHOT|g" "$src"
    printf 'Acquire::Check-Valid-Until "false";\n' > /etc/apt/apt.conf.d/99amcheck-snapshot
    grep -q "snapshot.ubuntu.com/ubuntu/$SNAPSHOT" "$src" || { echo "apt-snapshot: sources not switched" >&2; exit 1; }
    ;;
  record)
    dpkg-query -W -f='${Package}=${Version}\n' | sort > /etc/amcheck-packages.txt
    echo "apt-snapshot: snapshot $SNAPSHOT, $(wc -l < /etc/amcheck-packages.txt) packages recorded"
    ;;
  *) echo "usage: apt-snapshot.sh pin|record" >&2; exit 2 ;;
esac
