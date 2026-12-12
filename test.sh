#!/usr/bin/env bash
# Serves a repository built by build.sh over HTTP on a Docker network and
# installs solidping-client and solidping from it in a container of each
# supported distribution: first with the README steps
# (scripts/test-install.sh), then with install.sh piped into sh, as a user
# runs it (scripts/test-install-script.sh). On debian:stable it also runs the
# failure paths of install.sh (scripts/test-install-script-negative.sh).
#
#   ./test.sh [out] [image...]     (out defaults to public, images to all)
#
# Needs Docker. Tests the amd64 packages.
set -euo pipefail

cd "$(dirname "$0")"
# shellcheck source=versions.env
. ./versions.env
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
# run <label> <image> <script> <args...>: one test in a fresh container.
run() {
  local label="$1" image="$2"
  shift 2
  echo "::group::$label"
  if docker run --rm --platform linux/amd64 --network "$net" -v "$PWD/scripts:/scripts:ro" \
    "$image" sh "$@"; then
    echo "::endgroup::"
    echo "test.sh: $label OK"
  else
    echo "::endgroup::"
    echo "test.sh: $label FAILED"
    failed+=("$label")
  fi
}
for image in "${images[@]}"; do
  run "$image (${family[$image]}, README steps)" "$image" \
    /scripts/test-install.sh "${family[$image]}" http://pkgsrv:8080
  run "$image (${family[$image]}, install.sh)" "$image" \
    /scripts/test-install-script.sh "${family[$image]}" http://pkgsrv:8080 "$SOLIDPING_VERSION"
  if [[ $image == debian:stable ]]; then
    run "$image (install.sh failure paths)" "$image" \
      /scripts/test-install-script-negative.sh http://pkgsrv:8080
  fi
done

if [[ ${#failed[@]} -gt 0 ]]; then
  echo "test.sh: failed on ${failed[*]}" >&2
  exit 1
fi
echo "test.sh: solidping-client and solidping install on ${images[*]}, with the README steps and with install.sh"
