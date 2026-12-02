#!/usr/bin/env bash
# Builds the three package repositories (APT, RPM, APK) into <out>, each in
# the container of the distribution whose tools it needs:
#   - debian:stable: the packages (nfpm), the APT and RPM repositories;
#   - alpine:latest: the APK index;
#   - archlinux:base-devel: the pacman repository (makepkg, repo-add).
#
#   ./build.sh [out]        (out defaults to public)
#
# Needs Docker. Signing keys come from the environment (locally from gopass,
# see the README); without them the build is unsigned.
set -euo pipefail

cd "$(dirname "$0")"
out="${1:-public}"
case "$out" in
  /* | ..*) echo "build.sh: <out> must be a path inside the repository" >&2; exit 1 ;;
esac

docker run --rm --platform linux/amd64 -e GPG_PRIVATE_KEY -e APK_RSA_PRIVATE_KEY \
  -v "$PWD:/src" -w /src debian:stable scripts/build-packages.sh "$out"
docker run --rm --platform linux/amd64 -e APK_RSA_PRIVATE_KEY \
  -v "$PWD:/src" -w /src alpine:latest scripts/index-apk.sh "$out"
docker run --rm --platform linux/amd64 -e ARCH_GPG_PRIVATE_KEY \
  -v "$PWD:/src" -w /src archlinux:base-devel scripts/build-arch.sh "$out"
