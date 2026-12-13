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

# The commands below are printed with sudo where it is installed: Alpine has
# none by default, and there the user is root or uses doas.
sudo=
command -v sudo >/dev/null 2>&1 && sudo='sudo '
# Without a service manager (a container), the server runs in the foreground,
# as the service would: as solidping, in its data folder, with config.env.
# Alpine has su but no sudo, Fedora sudo but no su; coreutils' chroot is the
# last resort.
inner='cd /var/lib/solidping; export HOME=/var/lib/solidping; set -a; [ -f config.env ] && . ./config.env; exec solidping serve'
if [ -n "$sudo" ]; then
  foreground="sudo -u solidping sh -c '$inner'"
elif command -v su >/dev/null 2>&1; then
  foreground="su -s /bin/sh -c '$inner' solidping"
else
  foreground="chroot --userspec=solidping:solidping / sh -c '$inner'"
fi

if [ -d /run/systemd/system ] || { [ ! -e /etc/init.d/solidping ] && command -v systemctl >/dev/null 2>&1; }; then
  start="${sudo}systemctl enable --now solidping"
  restart="${sudo}systemctl restart solidping"
  logs="${sudo}journalctl -u solidping"
elif [ -e /etc/init.d/solidping ] && command -v rc-service >/dev/null 2>&1; then
  start="${sudo}rc-update add solidping && ${sudo}rc-service solidping start"
  restart="${sudo}rc-service solidping restart"
  logs='/var/log/solidping.log'
else
  # The alpine image has no OpenRC (/etc/init.d/solidping can't run without
  # /sbin/openrc-run), and the debian or fedora images no systemd.
  start=
fi

if [ -n "$upgrade" ]; then
  if [ -n "$start" ]; then
    echo "SolidPing upgraded. If it is running, restart it to use the new version: $restart"
  else
    echo "SolidPing upgraded. If it is running, restart it to use the new version."
  fi
elif [ -n "$start" ]; then
  cat <<MSG
SolidPing is installed but not started. Start it, and at every boot, with:
  $start
It listens on http://localhost:4000. Its data (config.yml, config.env, the
SQLite database) lives in /var/lib/solidping. The first login is printed in:
  $logs
Don't run \`solidping service install\`: the package already ships the service.
MSG
else
  cat <<MSG
SolidPing is installed but not started, and no service manager runs here (a
container?). Run it in the foreground with:
  $foreground
It listens on http://localhost:4000 and prints the first login. Its data
(config.yml, config.env, the SQLite database) lives in /var/lib/solidping.
MSG
fi
