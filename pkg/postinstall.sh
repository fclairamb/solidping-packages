#!/bin/sh
# Post-install script of the .deb, .rpm and .apk packages (also the apk
# post-upgrade). Creates the solidping account and its data folder, then
# prints how to start the service. It never starts or enables it.
#
# How each package manager says "upgrade":
#   dpkg: configure <old-version>   rpm: <count of installed versions> >= 2
#   apk post-upgrade: <new-version> <old-version>
set -e

upgrade=
case "${1:-}" in
  configure) [ -n "${2:-}" ] && upgrade=1 ;;
  '' | *[!0-9]*) [ -n "${2:-}" ] && upgrade=1 ;;
  *) [ "$1" -ge 2 ] && upgrade=1 ;;
esac

if ! getent passwd solidping >/dev/null 2>&1; then
  if command -v systemd-sysusers >/dev/null 2>&1; then
    systemd-sysusers solidping.conf
  elif command -v useradd >/dev/null 2>&1; then
    nologin=/usr/sbin/nologin
    [ -x "$nologin" ] || nologin=/sbin/nologin
    getent group solidping >/dev/null 2>&1 || groupadd --system solidping
    useradd --system --gid solidping --home-dir /var/lib/solidping --no-create-home \
      --shell "$nologin" --comment "SolidPing monitoring" solidping
  else
    # BusyBox (Alpine).
    getent group solidping >/dev/null 2>&1 || addgroup -S solidping
    adduser -S -D -H -h /var/lib/solidping -s /sbin/nologin -G solidping \
      -g "SolidPing monitoring" solidping
  fi
fi

mkdir -p /var/lib/solidping
chown solidping:solidping /var/lib/solidping
chmod 0700 /var/lib/solidping

if [ -d /run/systemd/system ]; then
  systemctl daemon-reload >/dev/null 2>&1 || true
fi

if [ -e /etc/init.d/solidping ] && [ ! -d /run/systemd/system ]; then
  start='sudo rc-update add solidping && sudo rc-service solidping start'
  restart='sudo rc-service solidping restart'
  logs='/var/log/solidping.log'
else
  start='sudo systemctl enable --now solidping'
  restart='sudo systemctl restart solidping'
  logs='sudo journalctl -u solidping'
fi

if [ -n "$upgrade" ]; then
  echo "SolidPing upgraded. If it is running, restart it to use the new version: $restart"
else
  cat <<MSG
SolidPing is installed but not started. Start it, and at every boot, with:
  $start
It listens on http://localhost:4000. Its data (config.yml, config.env, the
SQLite database) lives in /var/lib/solidping. The first login is printed in:
  $logs
Don't run \`solidping service install\`: the package already ships the service.
MSG
fi
