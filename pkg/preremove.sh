#!/bin/sh
# Pre-remove script: stops and disables the service when the package is
# removed, not when it is upgraded. Data and account stay.
#   dpkg: remove | upgrade ...   rpm: 0 on erase, >= 1 on upgrade
#   apk pre-deinstall: <version> (only runs on removal)
set -e

case "${1:-}" in
  upgrade | failed-upgrade | deconfigure) exit 0 ;;
  '' | *[!0-9]*) ;;
  *) [ "$1" -ge 1 ] && exit 0 ;;
esac

if [ -d /run/systemd/system ]; then
  systemctl disable --now solidping.service >/dev/null 2>&1 || true
elif command -v rc-service >/dev/null 2>&1 && [ -e /etc/init.d/solidping ]; then
  rc-service solidping stop >/dev/null 2>&1 || true
  rc-update del solidping >/dev/null 2>&1 || true
fi
