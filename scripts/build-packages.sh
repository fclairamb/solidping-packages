#!/usr/bin/env bash
# Builds the solidping and solidping-client packages and the APT and RPM
# repositories into <out>. Called by build.sh in a debian:stable container (it
# installs its tools with apt-get); the APK index is made afterwards by
# scripts/index-apk.sh in Alpine.
#
#   scripts/build-packages.sh <out>
#
# GPG_PRIVATE_KEY (armored) signs the APT Release, the RPM packages and the
# RPM repomd.xml; APK_RSA_PRIVATE_KEY (PEM) signs the .apk packages. Without
# them the build is unsigned: fine to look at, refused by the test.
set -euo pipefail

cd "$(dirname "$0")/.."
out="$(realpath -m "$1")"
# shellcheck source=../versions.env
. ./versions.env
arches=(amd64 arm64 riscv64)

for v in SOLIDPING_VERSION PACKAGE_RELEASE NFPM_VERSION; do
  if [[ -z "${!v:-}" ]]; then
    echo "build-packages.sh: $v is not set in versions.env" >&2
    exit 1
  fi
done

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends \
  ca-certificates curl gnupg apt-utils createrepo-c rpm-common >/dev/null

work="$(mktemp -d)"
trap 'rm -rf "$work" .build' EXIT
export GNUPGHOME="$work/gnupg"
mkdir -m 700 "$GNUPGHOME"

# nfpm, checked against its release's checksums.
nfpm_tar="nfpm_${NFPM_VERSION}_Linux_x86_64.tar.gz"
nfpm_url="https://github.com/goreleaser/nfpm/releases/download/v${NFPM_VERSION}"
curl -fsSL -o "$work/$nfpm_tar" "$nfpm_url/$nfpm_tar"
curl -fsSL -o "$work/nfpm-checksums.txt" "$nfpm_url/checksums.txt"
(cd "$work" && grep " ${nfpm_tar}\$" nfpm-checksums.txt | sha256sum -c --quiet -)
tar -xzf "$work/$nfpm_tar" -C "$work" nfpm
nfpm="$work/nfpm"

# The release binaries, checked against their checksums file: solidping
# (solidping-checksums.txt) and the CLI, sp (sp-checksums.txt).
rel_url="https://github.com/fclairamb/solidping/releases/download/v${SOLIDPING_VERSION}"
for bin in solidping sp; do
  curl -fsSL -o "$work/$bin-checksums.txt" "$rel_url/$bin-checksums.txt"
  for arch in "${arches[@]}"; do
    asset="$bin-linux-$arch.gz"
    curl -fsSL -o "$work/$asset" "$rel_url/$asset"
    sum="$(awk -v f="$asset" '$2 == f || $2 == "*" f { print $1 }' "$work/$bin-checksums.txt")"
    if ! [[ "$sum" =~ ^[0-9a-f]{64}$ ]]; then
      echo "build-packages.sh: no sha256 for $asset in v$SOLIDPING_VERSION's $bin-checksums.txt" >&2
      exit 1
    fi
    echo "$sum  $work/$asset" | sha256sum -c --quiet -
    mkdir -p "$work/bin/$arch"
    gunzip -c "$work/$asset" >"$work/bin/$arch/$bin"
    rm "$work/$asset"
  done
done

# Signing keys, in files only the build reads.
key=
export RPM_KEY_FILE= APK_KEY_FILE=
if [[ -n "${GPG_PRIVATE_KEY:-}" ]]; then
  gpg --batch --quiet --import <<<"$GPG_PRIVATE_KEY"
  key="$(gpg --list-secret-keys --with-colons | awk -F: '$1 == "fpr" { print $10; exit }')"
  (umask 077 && printf '%s\n' "$GPG_PRIVATE_KEY" >"$work/rpm.key")
  RPM_KEY_FILE="$work/rpm.key"
else
  echo "build-packages.sh: GPG_PRIVATE_KEY is not set, APT and RPM are unsigned" >&2
fi
if [[ -n "${APK_RSA_PRIVATE_KEY:-}" ]]; then
  (umask 077 && printf '%s\n' "$APK_RSA_PRIVATE_KEY" >"$work/apk.rsa")
  APK_KEY_FILE="$work/apk.rsa"
else
  echo "build-packages.sh: APK_RSA_PRIVATE_KEY is not set, the .apk packages are unsigned" >&2
fi

# The packages: one per package, format and architecture. solidping
# (nfpm.yaml) is the server, solidping-client (nfpm-client.yaml) the CLI.
declare -A config=([solidping]=nfpm.yaml [solidping-client]=nfpm-client.yaml)
packages=(solidping solidping-client)
export SOLIDPING_VERSION PACKAGE_RELEASE
mkdir -p "$work/dist" .build
for arch in "${arches[@]}"; do
  # The binary paths in the nfpm configurations are fixed (nfpm does not
  # expand variables there).
  cp "$work/bin/$arch/solidping" .build/solidping
  cp "$work/bin/$arch/sp" .build/sp
  for pkg in "${packages[@]}"; do
    for fmt in deb rpm apk; do
      dist="$work/dist/$fmt"
      [[ $fmt == apk ]] && dist="$dist/$arch/$pkg"
      mkdir -p "$dist"
      ARCH="$arch" "$nfpm" package --config "${config[$pkg]}" --packager "$fmt" --target "$dist/"
    done
  done
done

rm -rf "$out"
mkdir -p "$out"

# APT: deb https://<host>/deb stable main
deb="$out/deb"
for pkg in "${packages[@]}"; do
  mkdir -p "$deb/pool/main/s/$pkg"
  cp "$work/dist/deb/${pkg}_"*.deb "$deb/pool/main/s/$pkg/"
done
for arch in "${arches[@]}"; do
  dir="$deb/dists/stable/main/binary-$arch"
  mkdir -p "$dir"
  (cd "$deb" && apt-ftparchive --arch "$arch" packages pool/main) >"$dir/Packages"
  gzip -9kn "$dir/Packages"
done
apt-ftparchive \
  -o APT::FTPArchive::Release::Origin=SolidPing \
  -o APT::FTPArchive::Release::Label=SolidPing \
  -o APT::FTPArchive::Release::Suite=stable \
  -o APT::FTPArchive::Release::Codename=stable \
  -o "APT::FTPArchive::Release::Architectures=${arches[*]}" \
  -o APT::FTPArchive::Release::Components=main \
  -o "APT::FTPArchive::Release::Description=SolidPing packages" \
  release "$deb/dists/stable" >"$work/Release"
mv "$work/Release" "$deb/dists/stable/Release"
if [[ -n "$key" ]]; then
  gpg --batch --yes -u "$key" --clearsign -o "$deb/dists/stable/InRelease" "$deb/dists/stable/Release"
  gpg --batch --yes -u "$key" -abs -o "$deb/dists/stable/Release.gpg" "$deb/dists/stable/Release"
fi

# RPM: one repository for every architecture, dnf and zypper pick theirs.
rpm="$out/rpm"
for f in "$work"/dist/rpm/*.rpm; do
  a="$(basename "$f" .rpm)"
  a="${a##*.}"
  mkdir -p "$rpm/$a"
  cp "$f" "$rpm/$a/"
done
createrepo_c --quiet --general-compress-type=gz "$rpm"
if [[ -n "$key" ]]; then
  gpg --batch --yes -u "$key" --armor --detach-sign -o "$rpm/repodata/repomd.xml.asc" "$rpm/repodata/repomd.xml"
  gpg --batch --armor --export "$key" >"$rpm/repodata/repomd.xml.key"
fi

# APK: <host>/apk/<arch>/, indexed by scripts/index-apk.sh.
declare -A apk_arch=([amd64]=x86_64 [arm64]=aarch64 [riscv64]=riscv64)
for arch in "${arches[@]}"; do
  mkdir -p "$out/apk/${apk_arch[$arch]}"
  for pkg in "${packages[@]}"; do
    cp "$work/dist/apk/$arch/$pkg/"*.apk "$out/apk/${apk_arch[$arch]}/$pkg-${SOLIDPING_VERSION}-r${PACKAGE_RELEASE}.apk"
  done
done

# Keys, repository file, installer and landing page at the root.
cp keys/solidping.asc keys/solidping-packages.rsa.pub keys/solidping-arch.gpg "$out/"
gpg --batch --yes --dearmor -o "$out/solidping.gpg" keys/solidping.asc
cp solidping.repo index.html install.sh "$out/"
chmod 0644 "$out/install.sh"
[[ -f CNAME ]] && cp CNAME "$out/"

echo "build-packages.sh: ${packages[*]} $SOLIDPING_VERSION-$PACKAGE_RELEASE in $out (${arches[*]}), signed: ${key:-no}"
find "$out" -type f \( -name '*.deb' -o -name '*.rpm' -o -name '*.apk' \) -exec ls -l {} +
