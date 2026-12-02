#!/bin/sh
# Installs solidping from a repository built by build.sh, with the steps of
# the README (the URL aside), inside a throwaway container of the
# distribution, then checks the binary, the account, the data folder and the
# service files, and removes the package. Signatures are enforced: no
# trusted=yes, gpgcheck off or --allow-untrusted anywhere.
#
#   scripts/test-install.sh <apt|dnf|zypper|apk> <repo-url>
#
# Called by test.sh.
set -eu

family="$1"
repo="$2"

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
    apt-get install -y solidping
    dpkg -s solidping | grep -E '^(Version|Architecture):'
    ;;
  dnf)
    curl -fsSL "$repo/solidping.repo" | sed "s|https://pkg.solidping.io|$repo|" \
      >/etc/yum.repos.d/solidping.repo
    dnf install -y solidping
    rpm -q --qf 'Version: %{VERSION}-%{RELEASE}\nArchitecture: %{ARCH}\nSignature: %{RSAHEADER:pgpsig}\n' solidping
    ;;
  zypper)
    rpm --import "$repo/solidping.asc"
    curl -fsSL "$repo/solidping.repo" | sed "s|https://pkg.solidping.io|$repo|" \
      >/tmp/solidping.repo
    zypper --non-interactive addrepo /tmp/solidping.repo
    zypper --non-interactive install solidping
    rpm -q --qf 'Version: %{VERSION}-%{RELEASE}\nArchitecture: %{ARCH}\nSignature: %{RSAHEADER:pgpsig}\n' solidping
    ;;
  apk)
    wget -q -O /etc/apk/keys/solidping-packages.rsa.pub "$repo/solidping-packages.rsa.pub"
    echo "$repo/apk" >>/etc/apk/repositories
    apk update
    apk add solidping
    apk info -v solidping
    ;;
  *)
    echo "test-install.sh: unknown family $family" >&2
    exit 2
    ;;
esac

solidping --version
getent passwd solidping
test "$(stat -c '%U %a' /var/lib/solidping)" = "solidping 700"
if [ "$family" = apk ]; then
  test -x /etc/init.d/solidping
else
  test -f /usr/lib/systemd/system/solidping.service
  test -f /usr/lib/sysusers.d/solidping.conf
fi

case "$family" in
  apt) apt-get remove -y -qq solidping >/dev/null ;;
  dnf) dnf remove -y -q solidping ;;
  zypper) zypper --non-interactive remove solidping >/dev/null ;;
  apk) apk del -q solidping ;;
esac
! command -v solidping >/dev/null
echo "test-install.sh: solidping installs from the $family repository and removes cleanly"
