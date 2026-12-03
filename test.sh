#!/usr/bin/env bash
# Serves a repository built by build.sh over HTTP on a Docker network and
# installs solidping-client and solidping from it in a container of each
# supported distribution (scripts/test-install.sh).
#
#   ./test.sh [out] [image...]     (out defaults to public, images to all)
#
# Needs Docker. Tests the amd64 packages.
set -euo pipefail

cd "$(dirname "$0")"
out="$(cd "${1:-public}" && pwd)"
shift || true

declare -A family=(
  [debian:stable]=apt
  [ubuntu:latest]=apt
  [fedora:latest]=dnf
  [almalinux:9]=dnf
  [opensuse/tumbleweed:latest]=zypper
  [alpine:latest]=apk
  [archlinux:latest]=pacman
)
images=("$@")
[[ ${#images[@]} -gt 0 ]] || images=(debian:stable ubuntu:latest fedora:latest almalinux:9 opensuse/tumbleweed:latest alpine:latest archlinux:latest)

net="solidping-pkg-test-$$"
docker network create "$net" >/dev/null
cleanup() {
  docker rm -f "$net-srv" >/dev/null 2>&1 || true
  docker network rm "$net" >/dev/null 2>&1 || true
}
trap cleanup EXIT
docker run -d --rm --platform linux/amd64 --name "$net-srv" --network "$net" --network-alias pkgsrv \
  -v "$out:/srv:ro" python:3-alpine python -m http.server -d /srv 8080 >/dev/null
# Wait for the server: the first distribution would otherwise race it.
for _ in $(seq 30); do
  docker exec "$net-srv" wget -q -O /dev/null http://127.0.0.1:8080/index.html 2>/dev/null && break
  sleep 1
done

failed=()
for image in "${images[@]}"; do
  echo "::group::$image (${family[$image]})"
  if docker run --rm --platform linux/amd64 --network "$net" -v "$PWD/scripts:/scripts:ro" \
    "$image" sh /scripts/test-install.sh "${family[$image]}" http://pkgsrv:8080; then
    echo "::endgroup::"
    echo "test.sh: $image OK"
  else
    echo "::endgroup::"
    echo "test.sh: $image FAILED"
    failed+=("$image")
  fi
done

if [[ ${#failed[@]} -gt 0 ]]; then
  echo "test.sh: failed on ${failed[*]}" >&2
  exit 1
fi
echo "test.sh: solidping-client and solidping install on ${images[*]}"
