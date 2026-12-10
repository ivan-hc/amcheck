#!/usr/bin/env bash
# Install download-shim.sh over /usr/bin/wget and /usr/bin/curl.
# Usage: install-shim.sh <path-to-download-shim.sh>
#
# This replaces system binaries. Refuses to run unless the machine is a
# GitHub-hosted runner (RUNNER_ENVIRONMENT=github-hosted) or the operator
# sets MEASURE_DISPOSABLE=1 for a throwaway machine.
#
# Real binaries are kept in /var/lib/am-measure/bin. Re-running is safe: an
# existing copy is not overwritten, so the shim is never copied as "real".
set -euo pipefail

if [ "$#" -ne 1 ]; then
  echo "usage: install-shim.sh <path-to-download-shim.sh>" >&2
  exit 2
fi
shim=$1
if [ "${RUNNER_ENVIRONMENT:-}" != github-hosted ] && [ "${MEASURE_DISPOSABLE:-}" != 1 ]; then
  echo "install-shim: refusing to replace /usr/bin binaries outside a disposable runner" >&2
  exit 3
fi
[ -x "$shim" ] || { echo "install-shim: $shim is not executable" >&2; exit 1; }

sudo mkdir -p /var/lib/am-measure/bin
sudo chmod 755 /var/lib/am-measure /var/lib/am-measure/bin
for t in wget curl; do
  if [ ! -x "/var/lib/am-measure/bin/$t" ]; then
    [ -x "/usr/bin/$t" ] || { echo "install-shim: /usr/bin/$t missing" >&2; exit 1; }
    sudo cp -p "/usr/bin/$t" "/var/lib/am-measure/bin/$t"
  fi
  sudo install -m 755 "$shim" "/usr/bin/$t"
done
sudo touch /var/lib/am-measure/dlog
sudo chmod 666 /var/lib/am-measure/dlog
# Check the path that sudo will use: the shim answers, and the real tool runs through it.
for t in wget curl; do
  "/usr/bin/$t" --version >/dev/null
  echo "install-shim: /usr/bin/$t -> shim, real at /var/lib/am-measure/bin/$t"
done
