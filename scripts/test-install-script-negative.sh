#!/bin/sh
# The failure paths of install.sh, in a debian:stable container: a truncated
# download does nothing, an unsupported distribution, NixOS and a user without root
# or sudo get an error and no change, and the binary method refuses an
# archive whose checksum is wrong or missing (positive control: the right
# checksum installs it). The release folders are file:// fixtures, built here.
#
#   scripts/test-install-script-negative.sh <repo-url>
#
# Called by test.sh.
set -eu

repo="$1"

fail() {
  echo "test-install-script-negative.sh: $*" >&2
  exit 1
}

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends curl ca-certificates >/dev/null
curl -fsSL "$repo/install.sh" -o /tmp/install.sh

nothing_changed() {
  [ -e /etc/apt/sources.list.d/solidping.list ] && fail "$1: the repository was added"
  [ -e /etc/apt/keyrings/solidping.gpg ] && fail "$1: the key was added"
  [ -e /usr/bin/solidping ] && fail "$1: solidping was installed"
  [ -e /usr/local/bin/solidping ] && fail "$1: the binary was installed"
  return 0
}

# 1. Truncation: about 40 prefixes spread over the file, plus every length
# within the last line. None may run main.
size="$(wc -c </tmp/install.sh)"
last="$(tail -n 1 /tmp/install.sh | wc -c)"
offsets="$(seq 1 $((size / 40 + 1)) "$size") $(seq $((size - last)) $((size - 2)))"
for n in $offsets; do
  head -c "$n" /tmp/install.sh >/tmp/cut.sh
  # It may exit 0 (only definitions were read) or not (a syntax error, or
  # main refusing the missing marker); either way it must change nothing.
  SOLIDPING_REPO_URL="$repo" sh /tmp/cut.sh >/tmp/cut.out 2>&1 || true
  if grep -q 'Adding the SolidPing repository\|Downloading' /tmp/cut.out; then
    fail "a copy cut at byte $n of $size started installing: $(tail -n 3 /tmp/cut.out)"
  fi
  nothing_changed "cut at byte $n"
done
echo "truncation: $(echo "$offsets" | wc -w) cut copies, none acted"

# 2. An unsupported distribution, with --method package.
cp /etc/os-release /tmp/os-release
sed -i 's/^ID=.*/ID=acmeos/; s/^ID_LIKE=.*//' /etc/os-release
if out="$(SOLIDPING_REPO_URL="$repo" sh /tmp/install.sh --method package 2>&1)"; then
  fail "an unsupported distribution was accepted"
fi
case "$out" in
  *"no SolidPing repository for this distribution"*"solidping.io/docs"*) ;;
  *) fail "unexpected message for an unsupported distribution: $out" ;;
esac
cp /tmp/os-release /etc/os-release
nothing_changed "unsupported distribution"

# 2b. NixOS, with either method: pointed to the flake, nothing changed.
for method in package binary; do
  sed -i 's/^ID=.*/ID=nixos/; s/^ID_LIKE=.*//' /etc/os-release
  if out="$(SOLIDPING_REPO_URL="$repo" sh /tmp/install.sh --method "$method" 2>&1)"; then
    fail "NixOS was accepted with --method $method"
  fi
  case "$out" in
    *"on NixOS, use the flake"*"services.solidping.enable"*) ;;
    *) fail "unexpected message on NixOS with --method $method: $out" ;;
  esac
  cp /tmp/os-release /etc/os-release
  nothing_changed "NixOS, --method $method"
done

# 3. A user who is not root and has no sudo.
useradd -m alice
if out="$(su alice -c "SOLIDPING_REPO_URL=$repo sh /tmp/install.sh" 2>&1)"; then
  fail "a user without root or sudo got through"
fi
case "$out" in
  *"run this as root, or install sudo"*) ;;
  *) fail "unexpected message without root or sudo: $out" ;;
esac
nothing_changed "no root, no sudo"

# 4. Binary method: wrong checksum, missing checksum, then the right one.
fake_release() { # dir checksum-line-mode
  d="/tmp/$1/latest/download"
  mkdir -p "$d"
  printf '#!/bin/sh\necho "solidping version 0.0.0-fixture"\n' | gzip -c >"$d/solidping-linux-amd64.gz"
  sum="$(sha256sum "$d/solidping-linux-amd64.gz" | cut -d' ' -f1)"
  case "$2" in
    good) echo "$sum  solidping-linux-amd64.gz" >"$d/solidping-checksums.txt" ;;
    bad) echo "$(echo "$sum" | tr 0-9a-f 1-9a-f0)  solidping-linux-amd64.gz" >"$d/solidping-checksums.txt" ;;
    missing) echo "$sum  solidping-linux-arm64.gz" >"$d/solidping-checksums.txt" ;;
  esac
}
for mode in bad missing; do
  fake_release "rel-$mode" "$mode"
  if out="$(SOLIDPING_RELEASE_URL="file:///tmp/rel-$mode" sh /tmp/install.sh --method binary 2>&1)"; then
    fail "the binary method accepted a $mode checksum"
  fi
  case "$out" in
    *"nothing installed"*) ;;
    *) fail "unexpected message for a $mode checksum: $out" ;;
  esac
  nothing_changed "$mode checksum"
done
fake_release rel-good good
SOLIDPING_RELEASE_URL=file:///tmp/rel-good sh /tmp/install.sh --method binary
[ -x /usr/local/bin/solidping ] || fail "the right checksum did not install the binary"
test "$(stat -c '%U %a' /usr/local/bin/solidping)" = "root 755" || fail "the binary is not root 755"
SOLIDPING_RELEASE_URL=file:///tmp/rel-good sh /tmp/install.sh --uninstall
[ -e /usr/local/bin/solidping ] && fail "--uninstall kept the binary"

echo "test-install-script-negative.sh: truncation, unsupported system, NixOS, no root and bad checksums all refused, good checksum installed"
