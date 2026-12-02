#!/usr/bin/env bash
# Builds the pacman repository into <out>/arch: one solidping-bin package per
# architecture, each in <out>/arch/<arch>/ with its signed solidping.db.
# Called by build.sh in an archlinux:base-devel container, after the other
# repositories (scripts/build-packages.sh empties <out>).
#
#   scripts/build-arch.sh <out>
#
# The version is versions.env's: pkgver is SOLIDPING_VERSION, pkgrel is
# PACKAGE_RELEASE. ARCH_GPG_PRIVATE_KEY (armored) signs the packages and the
# databases: the key of the former arch.solidping.io repository, so users who
# trust it keep working. Without it the repository is unsigned, which
# pacman's default SigLevel refuses.
set -euo pipefail

cd "$(dirname "$0")/.."
out="$(realpath -m "$1")/arch"
# shellcheck source=../versions.env
. ./versions.env
arches=(x86_64 aarch64 riscv64)
# Release asset of each architecture, as fclairamb/solidping publishes them.
declare -A asset=(
  [x86_64]=solidping-linux-amd64.gz
  [aarch64]=solidping-linux-arm64.gz
  [riscv64]=solidping-linux-riscv64.gz
)

if ! [[ "${SOLIDPING_VERSION:-}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "build-arch.sh: SOLIDPING_VERSION must be X.Y.Z (got '${SOLIDPING_VERSION:-}')" >&2
  exit 1
fi
if ! [[ "${PACKAGE_RELEASE:-}" =~ ^[0-9]+$ ]]; then
  echo "build-arch.sh: PACKAGE_RELEASE must be a number (got '${PACKAGE_RELEASE:-}')" >&2
  exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export GNUPGHOME="$work/gnupg"
mkdir -m 700 "$GNUPGHOME"

mkdir "$work/pkg"
cp arch/PKGBUILD arch/solidping-bin.install pkg/solidping.service pkg/solidping.sysusers "$work/pkg/"
sed -i -e "s/@PKGVER@/$SOLIDPING_VERSION/" -e "s/@PKGREL@/$PACKAGE_RELEASE/" "$work/pkg/PKGBUILD"

# Fill the checksums: the binaries' from the release, the local files' here.
curl -fsSL -o "$work/checksums.txt" \
  "https://github.com/fclairamb/solidping/releases/download/v${SOLIDPING_VERSION}/solidping-checksums.txt"
for arch in "${arches[@]}"; do
  sum="$(awk -v f="${asset[$arch]}" '$2 == f || $2 == "*" f { print $1 }' "$work/checksums.txt")"
  if ! [[ "$sum" =~ ^[0-9a-f]{64}$ ]]; then
    echo "build-arch.sh: no sha256 for ${asset[$arch]} in v$SOLIDPING_VERSION's solidping-checksums.txt" >&2
    exit 1
  fi
  sed -i "s/@SHA256_${arch^^}@/$sum/" "$work/pkg/PKGBUILD"
done
sed -i "s/@SHA256_SERVICE@/$(sha256sum pkg/solidping.service | cut -d' ' -f1)/" "$work/pkg/PKGBUILD"
sed -i "s/@SHA256_SYSUSERS@/$(sha256sum pkg/solidping.sysusers | cut -d' ' -f1)/" "$work/pkg/PKGBUILD"
if grep -n '^[^#]*@[A-Z0-9_]*@' "$work/pkg/PKGBUILD"; then
  echo "build-arch.sh: unfilled placeholder in PKGBUILD" >&2
  exit 1
fi

key=
if [[ -n "${ARCH_GPG_PRIVATE_KEY:-}" ]]; then
  gpg --batch --quiet --import <<<"$ARCH_GPG_PRIVATE_KEY"
  key="$(gpg --list-secret-keys --with-colons | awk -F: '$1 == "fpr" { print $10; exit }')"
else
  echo "build-arch.sh: ARCH_GPG_PRIVATE_KEY is not set, building an unsigned repository" >&2
fi

# makepkg refuses to run as root.
id builder >/dev/null 2>&1 || useradd -m builder
mkdir -p "$work/dist"
chmod 755 "$work"
chown -R builder: "$work/pkg" "$work/dist"

rm -rf "$out"
for arch in "${arches[@]}"; do
  # The package only installs a prebuilt binary: building it for another
  # architecture is a matter of telling makepkg which one (CARCH).
  sed -e "s/^CARCH=.*/CARCH=\"$arch\"/" -e "s/^CHOST=.*/CHOST=\"$arch-pc-linux-gnu\"/" \
    /etc/makepkg.conf >"$work/makepkg-$arch.conf"
  chmod 644 "$work/makepkg-$arch.conf"
  su builder -c "cd '$work/pkg' && PKGDEST='$work/dist' makepkg --config '$work/makepkg-$arch.conf' --cleanbuild --noconfirm"

  pkgfile="$work/dist/solidping-bin-$SOLIDPING_VERSION-$PACKAGE_RELEASE-$arch.pkg.tar.zst"
  name="$(basename "$pkgfile")"
  mkdir -p "$out/$arch"
  cp "$pkgfile" "$out/$arch/"
  if [[ -n "$key" ]]; then
    gpg --batch --yes --detach-sign --no-armor -u "$key" "$out/$arch/$name"
    repo-add --sign --key "$key" "$out/$arch/solidping.db.tar.gz" "$out/$arch/$name"
  else
    repo-add "$out/$arch/solidping.db.tar.gz" "$out/$arch/$name"
  fi
done

# repo-add makes solidping.db (and .files, .sig) symlinks: GitHub Pages
# serves files, so replace each with what it points to. repo-add also keeps
# the previous database as .old: not published.
find "$out" -type l | while read -r link; do
  cp --remove-destination "$(readlink -f "$link")" "$link"
done
find "$out" -name '*.old*' -delete
# The files are created as root in a bind mount: hand them back.
chown -R "$(stat -c '%u:%g' .)" "$out"

echo "build-arch.sh: solidping-bin $SOLIDPING_VERSION-$PACKAGE_RELEASE in $out (${arches[*]}), signed: ${key:-no}"
ls -lR "$out"
