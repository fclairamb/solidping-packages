#!/bin/sh
# Writes nix/sources.json, the release the flake packages: SOLIDPING_VERSION
# of versions.env and the SHA-256 of each binary, from the release's own
# solidping-checksums.txt and sp-checksums.txt. Run it after a change of
# SOLIDPING_VERSION; CI does it on Renovate's PRs and fails on any other PR
# where the file is stale.
#
#   scripts/update-nix-sources.sh [--check]
#
# Needs curl, awk and base64. --check changes nothing and exits 1 when the
# committed file differs from what it would write.
set -eu

main() {
  cd "$(dirname "$0")/.."
  check=
  [ "${1:-}" = --check ] && check=1

  version="$(sed -n 's/^SOLIDPING_VERSION=//p' versions.env)"
  [ -n "$version" ] || die "no SOLIDPING_VERSION in versions.env"
  rel="${SOLIDPING_RELEASE_URL:-https://github.com/fclairamb/solidping/releases}/download/v$version"

  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  {
    printf '{\n  "version": "%s"' "$version"
    for bin in solidping sp; do
      curl -fsSL -o "$tmp/$bin-checksums.txt" "$rel/$bin-checksums.txt" ||
        die "could not download $rel/$bin-checksums.txt"
      printf ',\n  "%s": {' "$bin"
      sep=
      for target in linux-amd64 linux-arm64 linux-riscv64 darwin-amd64 darwin-arm64; do
        asset="$bin-$target.gz"
        hex="$(awk -v f="$asset" '$2 == f || $2 == "*" f { print $1 }' "$tmp/$bin-checksums.txt")"
        case "$hex" in
          *[!0-9a-f]* | '') die "no SHA-256 for $asset in v$version's $bin-checksums.txt" ;;
        esac
        [ "${#hex}" -eq 64 ] || die "no SHA-256 for $asset in v$version's $bin-checksums.txt"
        # Nix wants the SRI form: sha256- and the base64 of the raw digest.
        sri="sha256-$(hex_to_base64 "$hex")"
        printf '%s\n    "%s": "%s"' "$sep" "$target" "$sri"
        sep=,
      done
      printf '\n  }'
    done
    printf '\n}\n'
  } >"$tmp/sources.json"

  if [ -n "$check" ]; then
    if ! cmp -s "$tmp/sources.json" nix/sources.json; then
      echo "nix/sources.json is not up to date with versions.env (v$version): run scripts/update-nix-sources.sh" >&2
      exit 1
    fi
    echo "nix/sources.json matches v$version"
    return
  fi
  cp "$tmp/sources.json" nix/sources.json
  echo "nix/sources.json: v$version"
}

# The base64 of the bytes a hex string spells, with POSIX tools only: each
# pair becomes an octal escape that printf %b turns into the byte.
hex_to_base64() { # hex
  printf '%b' "$(printf '%s' "$1" | awk '{
    for (i = 1; i <= length($0); i += 2) {
      n = index("0123456789abcdef", substr($0, i, 1)) * 16 + index("0123456789abcdef", substr($0, i + 1, 1)) - 17
      printf "\\0%o", n
    }
  }')" | base64 | tr -d '\n'
}

die() {
  echo "update-nix-sources.sh: $*" >&2
  exit 1
}

main "$@"
