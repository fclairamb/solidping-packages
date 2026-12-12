#!/bin/sh
# The part containers can't test: install.sh starting the service for real,
# on a machine booted with systemd (the GitHub runner itself, or a container
# running systemd as PID 1 for Arch). Runs install.sh as a user does, piped
# into sh, then checks the service is active, /api/mgmt/version answers and
# the first login was printed, and that --uninstall --purge removes it all.
#
#   scripts/test-install-script-systemd.sh package <repo-url> <version>
#   scripts/test-install-script-systemd.sh binary  <repo-url>
#
# "binary" downloads the latest real release from GitHub and runs it with
# --port 4100. Not root: privileged steps go through sudo, as install.sh does.
set -eu

method="$1"
repo="$2"
version="${3:-}"

fail() {
  echo "test-install-script-systemd.sh: $*" >&2
  exit 1
}

root() {
  if [ "$(id -u)" -eq 0 ]; then "$@"; else sudo "$@"; fi
}

run() {
  echo "+ install.sh $*"
  curl -fsSL "$repo/install.sh" | SOLIDPING_REPO_URL="$repo" sh -s -- "$@"
}

[ -d /run/systemd/system ] || fail "systemd is not running here"

if [ "$method" = package ]; then
  port=4000
  run 2>&1 | tee /tmp/install.out
  unit=/usr/lib/systemd/system/solidping.service
else
  port=4100
  run --method binary --port "$port" 2>&1 | tee /tmp/install.out
  unit=/etc/systemd/system/solidping.service
fi

root systemctl is-active --quiet solidping || fail "the service is not active"
[ -f "$unit" ] || fail "no unit at $unit"
answer="$(curl -fsS "http://127.0.0.1:$port/api/mgmt/version")" || fail "nothing answers on port $port"
echo "version endpoint: $answer"
if [ -n "$version" ]; then
  case "$answer" in
    *"$version"*) ;;
    *) fail "the running server is not $version: $answer" ;;
  esac
fi
grep -q "SolidPing is running: http://localhost:$port" /tmp/install.out || fail "no address printed"
# The generated password line, not the reminder later starts log.
grep -q 'First login: generated admin password.*password=' /tmp/install.out || fail "no generated first login printed"

# A second run restarts nothing it shouldn't and keeps the service up.
if [ "$method" = package ]; then
  run
else
  run --method binary
fi
root systemctl is-active --quiet solidping || fail "the service is down after a second run"

run --uninstall --purge
root systemctl is-active --quiet solidping && fail "the service still runs after --purge"
[ -e "$unit" ] && fail "--purge left $unit"
[ -e /var/lib/solidping ] && fail "--purge left /var/lib/solidping"
getent passwd solidping >/dev/null && fail "--purge left the solidping account"
[ -e /usr/bin/solidping ] && fail "--purge left /usr/bin/solidping"
[ -e /usr/local/bin/solidping ] && fail "--purge left /usr/local/bin/solidping"

echo "test-install-script-systemd.sh: $method install started, answered on $port, printed the first login, and was purged"
