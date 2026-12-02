#!/bin/sh
# Indexes the APK repository built by scripts/build-packages.sh: one signed
# APKINDEX.tar.gz per <out>/apk/<arch>/. Called by build.sh in an
# alpine:latest container.
#
#   scripts/index-apk.sh <out>
#
# APK_RSA_PRIVATE_KEY (PEM) signs the index, under the name of the public key
# users put in /etc/apk/keys: solidping-packages.rsa.pub.
set -eu

cd "$(dirname "$0")/.."
out="$1"
apk add --quiet --no-progress abuild >/dev/null

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cp keys/solidping-packages.rsa.pub /etc/apk/keys/

for dir in "$out"/apk/*/; do
  arch="$(basename "$dir")"
  (cd "$dir" && apk index --quiet --allow-untrusted --description "SolidPing" --rewrite-arch "$arch" \
    -o APKINDEX.tar.gz ./*.apk)
done

if [ -n "${APK_RSA_PRIVATE_KEY:-}" ]; then
  (umask 077 && printf '%s\n' "$APK_RSA_PRIVATE_KEY" >"$work/solidping-packages.rsa")
  for idx in "$out"/apk/*/APKINDEX.tar.gz; do
    abuild-sign -q -k "$work/solidping-packages.rsa" -p solidping-packages.rsa.pub "$idx"
  done
else
  echo "index-apk.sh: APK_RSA_PRIVATE_KEY is not set, the index is unsigned" >&2
fi
ls -l "$out"/apk/*/
