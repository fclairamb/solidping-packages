#!/bin/sh
# Installs the packages of a repository built by build.sh, with the steps of
# the README (the URL aside), inside a throwaway container of the
# distribution. First solidping-client alone: sp runs, and nothing of the
# server comes with it; then solidping: the binary, the account, the data
# folder and the service files, and no sp. Each is removed afterwards.
# Signatures are enforced: no trusted=yes, gpgcheck off or --allow-untrusted
# anywhere.
#
#   scripts/test-install.sh <apt|dnf|zypper|apk|pacman> <repo-url>
#
# Called by test.sh.
set -eu

family="$1"
repo="$2"

# Trust the key and add the repository, as the README does.
case "$family" in
  apt)
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y -qq --no-install-recommends curl ca-certificates >/dev/null
    install -d -m 0755 /etc/apt/keyrings
    curl -fsSL "$repo/solidping.gpg" -o /etc/apt/keyrings/solidping.gpg
    echo "deb [signed-by=/etc/apt/keyrings/solidping.gpg] $repo/deb stable main" \
      >/etc/apt/sources.list.d/solidping.list
    apt-get update -qq
    ;;
  dnf)
    curl -fsSL "$repo/solidping.repo" | sed "s|https://pkg.solidping.io|$repo|" \
      >/etc/yum.repos.d/solidping.repo
    ;;
  zypper)
    rpm --import "$repo/solidping.asc"
    curl -fsSL "$repo/solidping.repo" | sed "s|https://pkg.solidping.io|$repo|" \
      >/tmp/solidping.repo
    zypper --non-interactive addrepo /tmp/solidping.repo
    ;;
  apk)
    wget -q -O /etc/apk/keys/solidping-packages.rsa.pub "$repo/solidping-packages.rsa.pub"
    echo "$repo/apk" >>/etc/apk/repositories
    apk update
    ;;
  pacman)
    # The steps of the README: trust the key of the repository, add it to
    # pacman.conf. The sandbox needs kernel features a container may lack.
    pacman-key --init >/dev/null 2>&1
    curl -fsSL "$repo/solidping-arch.gpg" -o /tmp/solidping-arch.gpg
    pacman-key --add /tmp/solidping-arch.gpg
    pacman-key --lsign-key 57503231B9BC8463C99BC31087F4C87E46723C31
    # shellcheck disable=SC2016 # $arch is for pacman to expand
    printf '\n[solidping]\nServer = %s/arch/$arch\n' "$repo" >>/etc/pacman.conf
    pacman --disable-sandbox -Sy
    ;;
  *)
    echo "test-install.sh: unknown family $family" >&2
    exit 2
    ;;
esac

# The package names are the same everywhere but on Arch, where prebuilt
# binaries take the -bin suffix.
server=solidping
client=solidping-client
if [ "$family" = pacman ]; then
  server=solidping-bin
  client=solidping-client-bin
fi

install_pkg() {
  case "$family" in
    apt) apt-get install -y "$1" && dpkg -s "$1" | grep -E '^(Version|Architecture):' ;;
    dnf) dnf install -y "$1" && rpm -q --qf 'Version: %{VERSION}-%{RELEASE}\nArchitecture: %{ARCH}\nSignature: %{RSAHEADER:pgpsig}\n' "$1" ;;
    zypper) zypper --non-interactive install "$1" && rpm -q --qf 'Version: %{VERSION}-%{RELEASE}\nArchitecture: %{ARCH}\nSignature: %{RSAHEADER:pgpsig}\n' "$1" ;;
    apk) apk add "$1" && apk info -v "$1" ;;
    pacman) pacman --disable-sandbox -S --noconfirm "$1" && pacman -Qi "$1" | grep -E '^(Version|Architecture)' ;;
  esac
}

remove_pkg() {
  case "$family" in
    apt) apt-get remove -y -qq "$1" >/dev/null ;;
    dnf) dnf remove -y -q "$1" ;;
    zypper) zypper --non-interactive remove "$1" >/dev/null ;;
    apk) apk del -q "$1" ;;
    pacman) pacman --disable-sandbox -R --noconfirm "$1" >/dev/null ;;
  esac
}

# solidping-client: sp alone.
install_pkg "$client"
# Captured rather than piped into grep -q, which can kill sp with SIGPIPE.
version="$(sp --version)"
echo "$version"
help="$(sp --help)"
case "$version" in
  "sp version "[0-9]*) ;;
  *) echo "test-install.sh: unexpected sp --version: $version" >&2; exit 1 ;;
esac
case "$help" in
  *"sp - solidping CLI"*) ;;
  *) echo "test-install.sh: sp --help does not describe the solidping CLI" >&2; exit 1 ;;
esac
if [ -e /usr/bin/solidping ] || getent passwd solidping >/dev/null; then
  echo "test-install.sh: $client brought the server along" >&2
  exit 1
fi
remove_pkg "$client"
if [ -e /usr/bin/sp ]; then
  echo "test-install.sh: sp is still installed after removal" >&2
  exit 1
fi

# solidping: the server, its account and its service.
install_pkg "$server"
solidping --version
getent passwd solidping
if [ -e /usr/bin/sp ]; then
  echo "test-install.sh: $server brought sp along" >&2
  exit 1
fi
# On Arch the folder comes from StateDirectory= when the service starts.
if [ "$family" != pacman ]; then
  test "$(stat -c '%U %a' /var/lib/solidping)" = "solidping 700"
fi
if [ "$family" = apk ]; then
  test -x /etc/init.d/solidping
else
  test -f /usr/lib/systemd/system/solidping.service
  test -f /usr/lib/sysusers.d/solidping.conf
fi

remove_pkg "$server"
if [ -e /usr/bin/solidping ]; then
  echo "test-install.sh: solidping is still installed after removal" >&2
  exit 1
fi
echo "test-install.sh: $client and $server install from the $family repository, apart, and remove cleanly"
