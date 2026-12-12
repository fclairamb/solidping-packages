#!/usr/bin/env bash
# Starts the service for real with install.sh (scripts/test-install-script-systemd.sh),
# which containers without an init can't do:
#   ./test-systemd.sh host [out]   on this machine, booted with systemd (the
#                                  GitHub runner): the package, then the
#                                  release binary. Changes the machine.
#   ./test-systemd.sh arch [out]   in an archlinux container running systemd
#                                  as PID 1 (needs Docker, privileged).
# Serves <out> (default public, built by build.sh) on localhost:8080.
set -euo pipefail

cd "$(dirname "$0")"
# shellcheck source=versions.env
. ./versions.env
mode="${1:?host or arch}"
out="$(cd "${2:-public}" && pwd)"

python3 -m http.server -d "$out" 8080 >/dev/null 2>&1 &
srv=$!
cleanup() {
  kill "$srv" 2>/dev/null || true
  docker rm -f solidping-systemd-test >/dev/null 2>&1 || true
}
trap cleanup EXIT
for _ in $(seq 30); do
  curl -fsS -o /dev/null http://127.0.0.1:8080/install.sh && break
  sleep 1
done

case "$mode" in
  host)
    scripts/test-install-script-systemd.sh package http://127.0.0.1:8080 "$SOLIDPING_VERSION"
    scripts/test-install-script-systemd.sh binary http://127.0.0.1:8080
    ;;
  arch)
    docker run -d --name solidping-systemd-test --privileged --cgroupns=host --network host \
      -v /sys/fs/cgroup:/sys/fs/cgroup:rw --tmpfs /run --tmpfs /tmp \
      -v "$PWD/scripts:/scripts:ro" archlinux:latest /usr/lib/systemd/systemd >/dev/null
    # Wait for the boot; "degraded" (a unit a container can't run) is fine.
    for _ in $(seq 60); do
      state="$(docker exec solidping-systemd-test systemctl is-system-running 2>/dev/null || true)"
      case "$state" in running | degraded) break ;; esac
      sleep 1
    done
    echo "systemd in the Arch container: ${state:-not booted}"
    case "$state" in
      running | degraded) ;;
      *)
        docker logs solidping-systemd-test 2>&1 | tail -n 30
        exit 1
        ;;
    esac
    # pacman's download sandbox needs kernel features a container may lack.
    docker exec solidping-systemd-test sed -i '/^\[options\]/a DisableSandbox' /etc/pacman.conf
    docker exec solidping-systemd-test \
      sh /scripts/test-install-script-systemd.sh package http://127.0.0.1:8080 "$SOLIDPING_VERSION"
    ;;
  *)
    echo "test-systemd.sh: host or arch, not $mode" >&2
    exit 2
    ;;
esac
