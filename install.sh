#!/bin/sh
# SolidPing installer: https://pkg.solidping.io/install.sh
# (https://solidping.io/install.sh redirects here).
#
#   curl -fsSL https://solidping.io/install.sh | sh
#   curl -fsSL https://solidping.io/install.sh | sh -s -- --client
#   wget -qO- https://solidping.io/install.sh | sh     (no curl: Alpine)
#
# Read it before you run it:
#
#   curl -fsSL https://solidping.io/install.sh -o install.sh
#   less install.sh
#   sh install.sh --help
#
# What it does: on Debian, Ubuntu, Fedora, RHEL, openSUSE, Alpine and Arch
# Linux (and their derivatives), it adds the signed SolidPing repository of
# the distribution, exactly as https://pkg.solidping.io describes, and
# installs the package with the package manager, which checks its signature.
# Upgrades and removal then go through the package manager too. On another
# Linux with systemd it installs the release binary instead, checked against
# the release's SHA-256 checksums, and registers it with
# `solidping service install`. Then it starts the service and prints the
# address and the first login.
#
# Source and tests: https://github.com/fclairamb/solidping-packages
#
# Two variables exist for the tests of that repository only:
#   SOLIDPING_REPO_URL     default https://pkg.solidping.io
#   SOLIDPING_RELEASE_URL  default https://github.com/fclairamb/solidping/releases
#
# Everything below is a function. The last line calls main with a trailing
# marker that main checks: a download cut short anywhere executes nothing.

set -eu

DOCS_URL=https://solidping.io/docs/installation/linux
DATA_DIR=/var/lib/solidping
BIN_PATH=/usr/local/bin
# Pinned fingerprint of the Arch repository key (the README's lsign step).
ARCH_KEY_FPR=57503231B9BC8463C99BC31087F4C87E46723C31
# Short id of the APT/RPM key (9426 5728 ... E8CD FEA4), for rpm -e.
RPM_KEY_ID=e8cdfea4
END_MARKER=__solidping_install_end__

say() {
  printf '%s\n' "$*"
}

warn() {
  printf 'solidping-install: %s\n' "$*" >&2
}

die() {
  printf 'solidping-install: %s\n' "$*" >&2
  exit 1
}

usage() {
  cat <<'EOF'
Install SolidPing on Linux.

Usage: install.sh [options]
       curl -fsSL https://solidping.io/install.sh | sh -s -- [options]
       wget -qO- https://solidping.io/install.sh | sh -s -- [options]

  --client                 install the CLI (sp) instead of the server
  --no-start               install, but do not enable or start the service
  --port N                 listen port, written to config.env (default 4000)
  --admin-email EMAIL      email of the admin created at first start
  --admin-password PASS    its password (for automation: visible in ps);
                           by default the server generates one and logs it
  --method package|binary  force a method (default: package when the
                           distribution has a SolidPing repository)
  --version X.Y.Z          release to install (binary method only)
  --uninstall              remove SolidPing; keeps /var/lib/solidping
  --purge                  with --uninstall: also delete the data and account
  -h, --help               this help

--port, --admin-email and --admin-password only fill keys that
/var/lib/solidping/config.env does not hold yet.
EOF
}

# ---------------------------------------------------------------------------
# Privileges, downloads, small helpers

as_root() {
  if [ "$UID_NOW" -eq 0 ]; then
    "$@"
  else
    sudo "$@"
  fi
}

check_privileges() {
  UID_NOW="$(id -u)"
  if [ "$UID_NOW" -ne 0 ] && ! command -v sudo >/dev/null 2>&1; then
    die "run this as root, or install sudo: it needs to install a package and a service"
  fi
}

has() {
  command -v "$1" >/dev/null 2>&1
}

# fetch URL DEST: download to a file the current user owns.
fetch() {
  if has curl; then
    curl -fsSL --retry 3 -o "$2" "$1"
  elif has wget; then
    wget -q -O "$2" "$1"
  else
    return 127
  fi
}

# probe URL: the health check, quiet and short.
probe() {
  if has curl; then
    curl -fsS --max-time 3 -o /dev/null "$1" 2>/dev/null
  else
    wget -q -T 3 -O /dev/null "$1" 2>/dev/null
  fi
}

# put_file SRC DEST MODE: install a file the current user downloaded or wrote.
put_file() {
  as_root install -m "$3" "$1" "$2"
}

sha256_of() {
  if has sha256sum; then
    sha256sum "$1" | awk '{ print $1 }'
  elif has shasum; then
    shasum -a 256 "$1" | awk '{ print $1 }'
  else
    die "neither sha256sum nor shasum is installed: cannot verify the download"
  fi
}

systemd_running() {
  [ -d /run/systemd/system ]
}

openrc_running() {
  has rc-service && [ -e /run/openrc/softlevel ]
}

# ---------------------------------------------------------------------------
# Arguments

parse_args() {
  CLIENT=
  NO_START=
  PORT=
  ADMIN_EMAIL=
  ADMIN_PASSWORD=
  METHOD=
  VERSION=
  UNINSTALL=
  PURGE=
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --client) CLIENT=1 ;;
      --no-start) NO_START=1 ;;
      --port) [ "$#" -ge 2 ] || die "--port needs a value"; PORT="$2"; shift ;;
      --port=*) PORT="${1#*=}" ;;
      --admin-email) [ "$#" -ge 2 ] || die "--admin-email needs a value"; ADMIN_EMAIL="$2"; shift ;;
      --admin-email=*) ADMIN_EMAIL="${1#*=}" ;;
      --admin-password) [ "$#" -ge 2 ] || die "--admin-password needs a value"; ADMIN_PASSWORD="$2"; shift ;;
      --admin-password=*) ADMIN_PASSWORD="${1#*=}" ;;
      --method) [ "$#" -ge 2 ] || die "--method needs a value"; METHOD="$2"; shift ;;
      --method=*) METHOD="${1#*=}" ;;
      --version) [ "$#" -ge 2 ] || die "--version needs a value"; VERSION="$2"; shift ;;
      --version=*) VERSION="${1#*=}" ;;
      --uninstall) UNINSTALL=1 ;;
      --purge) PURGE=1 ;;
      -h | --help) usage; exit 0 ;;
      *) die "unknown option: $1 (see --help)" ;;
    esac
    shift
  done

  case "$METHOD" in
    '' | package | binary) ;;
    *) die "--method is package or binary, not $METHOD" ;;
  esac
  VERSION="${VERSION#v}"
  case "$VERSION" in
    '') ;;
    *[!0-9.]* | .* | *.) die "--version is a release number such as 0.68.0, not $VERSION" ;;
  esac
  if [ -n "$PORT" ]; then
    case "$PORT" in
      *[!0-9]* | 0*) die "--port is a number from 1 to 65535, not $PORT" ;;
    esac
    [ "$PORT" -le 65535 ] || die "--port is a number from 1 to 65535, not $PORT"
  fi
  # config.env is read by systemd and sourced by OpenRC: keep the values
  # plain enough to be safe in both, single-quoted.
  case "$ADMIN_EMAIL" in
    *[!A-Za-z0-9.@_+-]*) die "--admin-email holds a character it should not: $ADMIN_EMAIL" ;;
  esac
  sq="'"
  bs="\\"
  nl='
'
  case "$ADMIN_PASSWORD" in
    *"$sq"* | *"$bs"* | *"$nl"*) die "--admin-password cannot hold a single quote, a backslash or a newline" ;;
  esac
  if [ -n "$PURGE" ] && [ -z "$UNINSTALL" ]; then
    die "--purge goes with --uninstall"
  fi
  if [ -n "$CLIENT" ] && { [ -n "$PORT" ] || [ -n "$ADMIN_EMAIL" ] || [ -n "$ADMIN_PASSWORD" ]; }; then
    die "--port, --admin-email and --admin-password are server settings, not for --client"
  fi

  if [ -n "$CLIENT" ]; then
    BIN=sp
  else
    BIN=solidping
  fi
}

# ---------------------------------------------------------------------------
# What system is this

detect_system() {
  [ "$(uname -s)" = Linux ] || {
    if [ "$(uname -s)" = Darwin ]; then
      die "on macOS, use Homebrew: brew install fclairamb/tap/solidping (https://solidping.io/docs/installation/macos)"
    fi
    die "this installer is for Linux. Other systems: https://solidping.io/docs/installation/docker"
  }

  case "$(uname -m)" in
    x86_64 | amd64) ARCH=amd64 ;;
    aarch64 | arm64) ARCH=arm64 ;;
    riscv64) ARCH=riscv64 ;;
    *) die "no SolidPing build for the $(uname -m) architecture (amd64, arm64 and riscv64 exist). Docker: https://solidping.io/docs/installation/docker" ;;
  esac

  OS_ID=
  OS_LIKE=
  if [ -r /etc/os-release ]; then
    # Read the two fields without sourcing the file.
    OS_ID="$(sed -n 's/^ID=//p' /etc/os-release | tr -d '"' | head -n 1)"
    OS_LIKE="$(sed -n 's/^ID_LIKE=//p' /etc/os-release | tr -d '"' | head -n 1)"
  fi

  # NixOS: /etc/systemd/system and /usr are read-only and built from the
  # system configuration, so neither method can work. The flake can.
  if [ "$OS_ID" = nixos ]; then
    die "on NixOS, use the flake of https://github.com/fclairamb/solidping-packages: services.solidping.enable = true; in your configuration, or nix run github:fclairamb/solidping-packages"
  fi

  FAMILY=
  for id in $OS_ID $OS_LIKE; do
    case "$id" in
      debian | ubuntu) FAMILY=apt ;;
      fedora | rhel | centos | rocky | almalinux | ol) FAMILY=dnf ;;
      opensuse | opensuse-* | suse | sles) FAMILY=zypper ;;
      alpine) FAMILY=apk ;;
      arch | archarm) FAMILY=pacman ;;
    esac
    if [ -n "$FAMILY" ]; then
      break
    fi
  done

  # The package manager must be there too.
  case "$FAMILY" in
    apt) has apt-get || FAMILY= ;;
    dnf)
      if has dnf; then
        DNF=dnf
      elif has yum; then
        DNF=yum
      else
        FAMILY=
      fi
      ;;
    zypper) has zypper || FAMILY= ;;
    apk) has apk || FAMILY= ;;
    pacman) has pacman || FAMILY= ;;
  esac

  if [ -z "$METHOD" ]; then
    if [ -n "$FAMILY" ]; then
      METHOD=package
    else
      METHOD=binary
    fi
  fi

  if [ "$METHOD" = package ] && [ -z "$FAMILY" ]; then
    die "no SolidPing repository for this distribution (${OS_ID:-unknown}). Use --method binary, or see $DOCS_URL"
  fi
  if [ "$METHOD" = package ] && [ -n "$VERSION" ]; then
    die "--version works with --method binary only: the repositories hold the current release"
  fi

  # Package names: Arch names prebuilt binaries with -bin.
  if [ -n "$CLIENT" ]; then
    PKG=solidping-client
  else
    PKG=solidping
  fi
  if [ "$FAMILY" = pacman ]; then
    PKG="$PKG-bin"
  fi
}

# ---------------------------------------------------------------------------
# Package method: one function per family and per step

pkg_installed() { # name
  case "$FAMILY" in
    apt) dpkg-query -W -f='${Status}' "$1" 2>/dev/null | grep -q 'install ok installed' ;;
    dnf | zypper) rpm -q "$1" >/dev/null 2>&1 ;;
    apk) apk info -e "$1" >/dev/null 2>&1 ;;
    pacman) pacman -Q "$1" >/dev/null 2>&1 ;;
    *) return 1 ;;
  esac
}

# Whether a SolidPing package other than $1 is still installed, in which case
# the repository and the key stay.
other_pkg_installed() {
  for p in solidping solidping-client solidping-bin solidping-client-bin; do
    if [ "$p" != "$1" ] && pkg_installed "$p"; then
      return 0
    fi
  done
  return 1
}

need_downloader() {
  if has curl || has wget; then
    return 0
  fi
  if [ "$FAMILY" = apt ]; then
    say "Installing curl (needed to download the key)..."
    as_root env DEBIAN_FRONTEND=noninteractive apt-get update -qq
    as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends curl ca-certificates >/dev/null
    return 0
  fi
  die "neither curl nor wget is installed"
}

# The README's steps, with the repository URL as the only variable.
add_repo() {
  case "$FAMILY" in
    apt)
      if ! pkg_installed ca-certificates; then
        as_root env DEBIAN_FRONTEND=noninteractive apt-get update -qq
        as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends ca-certificates >/dev/null
      fi
      fetch "$REPO_URL/solidping.gpg" "$TMP/solidping.gpg"
      as_root install -d -m 0755 /etc/apt/keyrings
      put_file "$TMP/solidping.gpg" /etc/apt/keyrings/solidping.gpg 0644
      printf 'deb [signed-by=/etc/apt/keyrings/solidping.gpg] %s/deb stable main\n' "$REPO_URL" >"$TMP/solidping.list"
      put_file "$TMP/solidping.list" /etc/apt/sources.list.d/solidping.list 0644
      as_root env DEBIAN_FRONTEND=noninteractive apt-get update -qq
      ;;
    dnf)
      fetch "$REPO_URL/solidping.repo" "$TMP/solidping.repo"
      sed "s|https://pkg.solidping.io|$REPO_URL|" "$TMP/solidping.repo" >"$TMP/solidping.repo.new"
      put_file "$TMP/solidping.repo.new" /etc/yum.repos.d/solidping.repo 0644
      fetch "$REPO_URL/solidping.asc" "$TMP/solidping.asc"
      as_root rpm --import "$TMP/solidping.asc"
      ;;
    zypper)
      fetch "$REPO_URL/solidping.asc" "$TMP/solidping.asc"
      as_root rpm --import "$TMP/solidping.asc"
      fetch "$REPO_URL/solidping.repo" "$TMP/solidping.repo"
      sed "s|https://pkg.solidping.io|$REPO_URL|" "$TMP/solidping.repo" >"$TMP/solidping.repo.new"
      put_file "$TMP/solidping.repo.new" /etc/zypp/repos.d/solidping.repo 0644
      as_root zypper --non-interactive --quiet refresh solidping
      ;;
    apk)
      fetch "$REPO_URL/solidping-packages.rsa.pub" "$TMP/solidping-packages.rsa.pub"
      # The file name is part of every signature: keep it exactly.
      put_file "$TMP/solidping-packages.rsa.pub" /etc/apk/keys/solidping-packages.rsa.pub 0644
      if ! grep -qxF "$REPO_URL/apk" /etc/apk/repositories; then
        printf '%s/apk\n' "$REPO_URL" | as_root tee -a /etc/apk/repositories >/dev/null
      fi
      as_root apk update --quiet
      ;;
    pacman)
      # Creates the local master key the lsign needs; a no-op when it exists.
      as_root pacman-key --init >/dev/null 2>&1
      fetch "$REPO_URL/solidping-arch.gpg" "$TMP/solidping-arch.gpg"
      as_root pacman-key --add "$TMP/solidping-arch.gpg" >/dev/null
      as_root pacman-key --lsign-key "$ARCH_KEY_FPR" >/dev/null
      if ! grep -q '^\[solidping\]' /etc/pacman.conf; then
        # shellcheck disable=SC2016 # $arch is for pacman to expand
        printf '\n[solidping]\nServer = %s/arch/$arch\n' "$REPO_URL" | as_root tee -a /etc/pacman.conf >/dev/null
      fi
      ;;
  esac
}

install_pkg() {
  case "$FAMILY" in
    apt) as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$PKG" ;;
    dnf)
      if pkg_installed "$PKG"; then
        as_root "$DNF" upgrade -y -q "$PKG"
      else
        as_root "$DNF" install -y -q "$PKG"
      fi
      ;;
    zypper) as_root zypper --non-interactive --quiet install "$PKG" ;;
    apk) as_root apk add --quiet --upgrade "$PKG" ;;
    pacman) as_root pacman -Sy --needed --noconfirm "$PKG" ;;
  esac
}

remove_pkg() {
  case "$FAMILY" in
    apt) as_root env DEBIAN_FRONTEND=noninteractive apt-get remove -y -qq "$PKG" ;;
    dnf) as_root "$DNF" remove -y -q "$PKG" ;;
    zypper) as_root zypper --non-interactive --quiet remove "$PKG" ;;
    apk) as_root apk del --quiet "$PKG" ;;
    pacman) as_root pacman -R --noconfirm "$PKG" ;;
  esac
}

remove_repo() {
  case "$FAMILY" in
    apt)
      as_root rm -f /etc/apt/sources.list.d/solidping.list /etc/apt/keyrings/solidping.gpg
      ;;
    dnf | zypper)
      as_root rm -f /etc/yum.repos.d/solidping.repo /etc/zypp/repos.d/solidping.repo
      if rpm -q "gpg-pubkey-$RPM_KEY_ID" >/dev/null 2>&1; then
        as_root rpm -e --allmatches "gpg-pubkey-$RPM_KEY_ID"
      fi
      ;;
    apk)
      grep -vxF "$REPO_URL/apk" /etc/apk/repositories >"$TMP/repositories" || true
      # shellcheck disable=SC2016 # expanded by the inner sh, from its arguments
      as_root sh -c 'cat "$1" >/etc/apk/repositories' sh "$TMP/repositories"
      as_root rm -f /etc/apk/keys/solidping-packages.rsa.pub
      ;;
    pacman)
      # Drop the [solidping] section, up to the next section or the end.
      awk '/^\[/ { skip = ($0 == "[solidping]") } !skip' /etc/pacman.conf >"$TMP/pacman.conf"
      # shellcheck disable=SC2016 # expanded by the inner sh, from its arguments
      as_root sh -c 'cat "$1" >/etc/pacman.conf' sh "$TMP/pacman.conf"
      as_root pacman-key --delete "$ARCH_KEY_FPR" >/dev/null 2>&1 || true
      ;;
  esac
  say "Removed the SolidPing repository and its key."
}

# ---------------------------------------------------------------------------
# Binary method

binary_url() { # asset
  if [ -n "$VERSION" ]; then
    printf '%s/download/v%s/%s' "$RELEASE_URL" "$VERSION" "$1"
  else
    printf '%s/latest/download/%s' "$RELEASE_URL" "$1"
  fi
}

install_binary() {
  asset="$BIN-linux-$ARCH.gz"
  sums="$BIN-checksums.txt"
  has gunzip || die "gunzip is not installed"
  if [ -z "$CLIENT" ] && [ -e /usr/bin/solidping ]; then
    die "SolidPing is already installed from a package (/usr/bin/solidping). Remove it first, or use the package method."
  fi
  say "Downloading $asset${VERSION:+ $VERSION}..."
  fetch "$(binary_url "$asset")" "$TMP/$asset" || die "could not download $(binary_url "$asset")"
  fetch "$(binary_url "$sums")" "$TMP/$sums" || die "could not download $(binary_url "$sums")"
  want="$(awk -v f="$asset" '$2 == f || $2 == "*" f { print $1 }' "$TMP/$sums")"
  case "$want" in
    *[!0-9a-f]* | '') die "no SHA-256 for $asset in $sums: nothing installed" ;;
  esac
  [ "${#want}" -eq 64 ] || die "no SHA-256 for $asset in $sums: nothing installed"
  got="$(sha256_of "$TMP/$asset")"
  [ "$got" = "$want" ] || die "checksum mismatch for $asset (expected $want, got $got): nothing installed"
  say "Checksum verified."
  gunzip -c "$TMP/$asset" >"$TMP/$BIN"
  as_root install -d -m 0755 "$BIN_PATH"
  as_root install -o root -g root -m 0755 "$TMP/$BIN" "$BIN_PATH/$BIN"
  "$BIN_PATH/$BIN" --version
}

binary_service_install() {
  if ! systemd_running; then
    say "No running systemd here: the binary is installed, without a service."
    say "Run it with: $BIN_PATH/solidping serve"
    NO_SERVICE=1
    return 0
  fi
  if [ -e /etc/systemd/system/solidping.service ]; then
    return 0
  fi
  as_root "$BIN_PATH/solidping" service install
}

# ---------------------------------------------------------------------------
# Server configuration, start and first login

server_user() {
  getent passwd solidping >/dev/null 2>&1
}

# Writes the --port / --admin-* keys config.env does not hold yet.
write_config_env() {
  [ -n "$PORT$ADMIN_EMAIL$ADMIN_PASSWORD" ] || return 0
  env_file="$DATA_DIR/config.env"
  if ! as_root test -d "$DATA_DIR"; then
    as_root install -d -m 0700 "$DATA_DIR"
    if server_user; then
      as_root chown solidping:solidping "$DATA_DIR"
    fi
  fi
  if ! as_root test -e "$env_file"; then
    # shellcheck disable=SC2016 # expanded by the inner sh, from its arguments
    as_root sh -c 'umask 077 && : >"$1"' sh "$env_file"
    if server_user; then
      as_root chown solidping:solidping "$env_file"
    fi
  fi
  as_root cat "$env_file" >"$TMP/config.env"
  : >"$TMP/config.env.add"
  set_env_key PORT "$PORT"
  set_env_key SP_ADMIN_EMAIL "$ADMIN_EMAIL"
  set_env_key SP_ADMIN_PASSWORD "$ADMIN_PASSWORD"
  if [ -s "$TMP/config.env.add" ]; then
    # shellcheck disable=SC2016 # expanded by the inner sh, from its arguments
    as_root sh -c 'cat "$1" >>"$2"' sh "$TMP/config.env.add" "$env_file"
    CONFIG_CHANGED=1
  fi
}

set_env_key() { # key value
  [ -n "$2" ] || return 0
  if grep -q "^$1=" "$TMP/config.env"; then
    warn "$1 is already set in $DATA_DIR/config.env: left as it is"
    return 0
  fi
  if [ "$1" = PORT ]; then
    printf '%s=%s\n' "$1" "$2" >>"$TMP/config.env.add"
  else
    printf "%s='%s'\n" "$1" "$2" >>"$TMP/config.env.add"
  fi
  say "Set $1 in $DATA_DIR/config.env."
}

configured_port() {
  port="$(as_root sed -n "s/^PORT=['\"]*\([0-9]*\).*/\1/p" "$DATA_DIR/config.env" 2>/dev/null | tail -n 1)" || true
  printf '%s' "${port:-4000}"
}

server_logs() { # lines
  if systemd_running; then
    as_root journalctl -u solidping --no-pager -o cat -n "$1" 2>/dev/null || true
  elif as_root test -f /var/log/solidping.log; then
    as_root tail -n "$1" /var/log/solidping.log || true
  fi
}

# The line the server logs once, when it creates the database, with the
# generated admin password ("First login: generated admin password ...").
# Later starts log another "First login ..." line that only points back to
# it, hence the exact prefix. Colour codes are stripped.
first_login_line() {
  esc="$(printf '\033')"
  if systemd_running; then
    as_root journalctl -u solidping --no-pager -o cat 2>/dev/null |
      sed "s/$esc\[[0-9;]*m//g" | grep 'First login: generated' | tail -n 1 || true
  elif as_root test -f /var/log/solidping.log; then
    as_root cat /var/log/solidping.log 2>/dev/null |
      sed "s/$esc\[[0-9;]*m//g" | grep 'First login: generated' | tail -n 1 || true
  fi
}

# How to run the server without a service manager, as the service would: as
# solidping, in its data folder, with config.env. Containers lack one tool or
# another: Alpine has su but no sudo, Fedora sudo but no su, both have chroot
# (only coreutils' takes --userspec).
foreground_command() {
  inner="cd $DATA_DIR; export HOME=$DATA_DIR; set -a; [ -f config.env ] && . ./config.env; exec solidping serve"
  if [ "$UID_NOW" -eq 0 ] && has su; then
    printf "su -s /bin/sh -c '%s' solidping" "$inner"
  elif has sudo; then
    printf "sudo -u solidping sh -c '%s'" "$inner"
  else
    printf "chroot --userspec=solidping:solidping / sh -c '%s'" "$inner"
  fi
}

start_server() {
  if [ -n "$NO_START" ]; then
    say "Not started (--no-start)."
    return 0
  fi
  [ -z "${NO_SERVICE:-}" ] || return 0
  if systemd_running; then
    if as_root systemctl is-active --quiet solidping; then
      if [ -n "${UPGRADED:-}" ] || [ -n "${CONFIG_CHANGED:-}" ]; then
        as_root systemctl restart solidping
      fi
    fi
    as_root systemctl enable --now --quiet solidping
  elif openrc_running && [ -e /etc/init.d/solidping ]; then
    as_root rc-update add solidping default >/dev/null
    if as_root rc-service solidping status >/dev/null 2>&1; then
      if [ -n "${UPGRADED:-}" ] || [ -n "${CONFIG_CHANGED:-}" ]; then
        as_root rc-service solidping restart
      fi
    else
      as_root rc-service solidping start
    fi
  else
    say "No running service manager here (a container?): not started."
    say "Run it in the foreground with:"
    say "  $(foreground_command)"
    return 0
  fi

  port="$(configured_port)"
  say "Waiting for SolidPing on port $port..."
  i=0
  while ! probe "http://127.0.0.1:$port/api/mgmt/version"; do
    i=$((i + 1))
    if [ "$i" -ge 60 ]; then
      warn "SolidPing did not answer on port $port within 60 seconds. Last log lines:"
      server_logs 20 >&2
      exit 1
    fi
    sleep 1
  done

  say ""
  say "SolidPing is running: http://localhost:$port"
  line="$(first_login_line)"
  if [ -n "$line" ]; then
    say "First login (shown once, you will be asked to change the password):"
    say "  $line"
  elif [ -n "$ADMIN_PASSWORD" ]; then
    say "Sign in with ${ADMIN_EMAIL:-admin@solidping.io} and the password you passed."
  else
    say "Sign in with your admin account (the database already existed)."
  fi
  say "Configuration: $DATA_DIR/config.yml and config.env. Docs: https://solidping.io/docs/"
}

# ---------------------------------------------------------------------------
# Install and uninstall

do_install() {
  if [ "$METHOD" = package ]; then
    need_downloader
    say "Adding the SolidPing repository for $FAMILY..."
    add_repo
    if pkg_installed "$PKG"; then
      UPGRADED=1
    fi
    say "Installing $PKG..."
    install_pkg
  else
    has curl || has wget || die "neither curl nor wget is installed"
    if [ -e "$BIN_PATH/$BIN" ]; then
      UPGRADED=1
    fi
    install_binary
    [ -n "$CLIENT" ] || binary_service_install
  fi

  if [ -n "$CLIENT" ]; then
    say "sp is installed: $(command -v sp || printf '%s' "$BIN_PATH/sp"). Try: sp --help"
    return 0
  fi
  write_config_env
  start_server
}

do_uninstall() {
  removed=
  if [ -n "$FAMILY" ] && pkg_installed "$PKG"; then
    if [ -z "$CLIENT" ]; then
      stop_server
    fi
    say "Removing $PKG..."
    remove_pkg
    removed=1
  fi
  if [ -n "$FAMILY" ] && ! other_pkg_installed "$PKG"; then
    if repo_present; then
      remove_repo
    fi
  fi
  if [ -e "$BIN_PATH/$BIN" ]; then
    if [ -z "$CLIENT" ] && [ -e /etc/systemd/system/solidping.service ] && systemd_running; then
      as_root "$BIN_PATH/solidping" service uninstall
    fi
    as_root rm -f "$BIN_PATH/$BIN"
    say "Removed $BIN_PATH/$BIN."
    removed=1
  fi
  [ -n "$removed" ] || say "$BIN is not installed."

  [ -z "$CLIENT" ] || return 0
  if [ -n "$PURGE" ]; then
    as_root rm -rf "$DATA_DIR" /var/log/solidping.log
    if server_user; then
      if has userdel; then
        as_root userdel solidping
      else
        as_root deluser solidping
      fi
    fi
    if getent group solidping >/dev/null 2>&1; then
      if has groupdel; then
        as_root groupdel solidping
      else
        as_root delgroup solidping
      fi
    fi
    say "Deleted $DATA_DIR and the solidping account."
  elif as_root test -d "$DATA_DIR"; then
    say "Kept $DATA_DIR (configuration and data). Delete it with --uninstall --purge."
  fi
}

repo_present() {
  case "$FAMILY" in
    apt) [ -e /etc/apt/sources.list.d/solidping.list ] || [ -e /etc/apt/keyrings/solidping.gpg ] ;;
    dnf | zypper) [ -e /etc/yum.repos.d/solidping.repo ] || [ -e /etc/zypp/repos.d/solidping.repo ] || rpm -q "gpg-pubkey-$RPM_KEY_ID" >/dev/null 2>&1 ;;
    apk) grep -qxF "$REPO_URL/apk" /etc/apk/repositories || [ -e /etc/apk/keys/solidping-packages.rsa.pub ] ;;
    pacman) grep -q '^\[solidping\]' /etc/pacman.conf ;;
    *) return 1 ;;
  esac
}

stop_server() {
  if systemd_running; then
    as_root systemctl disable --now --quiet solidping >/dev/null 2>&1 || true
  elif openrc_running; then
    as_root rc-service solidping stop >/dev/null 2>&1 || true
    as_root rc-update del solidping >/dev/null 2>&1 || true
  fi
}

main() {
  # The last argument is the marker of the script's last line: without it,
  # the download was cut short.
  last=
  for a in "$@"; do
    last="$a"
  done
  if [ "$last" != "$END_MARKER" ]; then
    die "the script looks truncated (incomplete download): nothing done"
  fi
  # Drop the marker: rebuild "$@" without its last element.
  n=$#
  i=0
  for a in "$@"; do
    i=$((i + 1))
    shift
    if [ "$i" -lt "$n" ]; then
      set -- "$@" "$a"
    fi
  done

  REPO_URL="${SOLIDPING_REPO_URL:-https://pkg.solidping.io}"
  REPO_URL="${REPO_URL%/}"
  RELEASE_URL="${SOLIDPING_RELEASE_URL:-https://github.com/fclairamb/solidping/releases}"
  RELEASE_URL="${RELEASE_URL%/}"
  case "$REPO_URL$RELEASE_URL" in
    *http://*) warn "a test URL over plain HTTP is in use: $REPO_URL $RELEASE_URL" ;;
  esac

  parse_args "$@"
  detect_system
  check_privileges

  TMP="$(mktemp -d)"
  trap 'rm -rf "$TMP"' EXIT
  trap 'exit 130' INT TERM

  if [ -n "$UNINSTALL" ]; then
    do_uninstall
  else
    do_install
  fi
}

main "$@" __solidping_install_end__
