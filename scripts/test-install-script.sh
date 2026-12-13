#!/bin/sh
# Runs install.sh the way a user does (downloaded and piped into sh) against
# a repository built by build.sh, inside a throwaway container of the
# distribution, and checks what it leaves behind: the package and its
# version, signature checks still on, config.env, a second run that changes
# nothing, --uninstall (data kept), --uninstall --purge, then --client.
# Containers have no init: the service start is tested on the runner
# (scripts/test-install-script-systemd.sh).
#
#   scripts/test-install-script.sh <apt|dnf|zypper|apk|pacman> <repo-url> <version>
#
# Called by test.sh.
set -eu

family="$1"
repo="$2"
version="$3"

fail() {
  echo "test-install-script.sh: $*" >&2
  exit 1
}

# What a stock image lacks to run the one-liner at all. Nothing else is
# prepared: ca-certificates on Debian is the script's job.
case "$family" in
  apt)
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y -qq --no-install-recommends curl >/dev/null
    ;;
  pacman)
    # pacman's download sandbox needs kernel features a container may lack.
    sed -i '/^\[options\]/a DisableSandbox' /etc/pacman.conf
    ;;
esac

run() {
  echo "+ install.sh $*"
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL "$repo/install.sh" | SOLIDPING_REPO_URL="$repo" sh -s -- "$@"
  else
    wget -q -O- "$repo/install.sh" | SOLIDPING_REPO_URL="$repo" sh -s -- "$@"
  fi
}

server=solidping
client=solidping-client
if [ "$family" = pacman ]; then
  server=solidping-bin
  client=solidping-client-bin
fi

# How many repository entries the script left: exactly one after any number
# of runs, none after --uninstall.
repo_entries() {
  case "$family" in
    apt) cat /etc/apt/sources.list.d/*.list 2>/dev/null | grep -c "$repo/deb" || true ;;
    dnf) cat /etc/yum.repos.d/*.repo 2>/dev/null | grep -c '^\[solidping\]' || true ;;
    zypper) cat /etc/zypp/repos.d/*.repo 2>/dev/null | grep -c '^\[solidping\]' || true ;;
    apk) grep -c "^$repo/apk\$" /etc/apk/repositories || true ;;
    pacman) grep -c '^\[solidping\]' /etc/pacman.conf || true ;;
  esac
}

key_present() {
  case "$family" in
    apt) [ -e /etc/apt/keyrings/solidping.gpg ] ;;
    dnf | zypper) rpm -q gpg-pubkey-e8cdfea4 >/dev/null 2>&1 ;;
    apk) [ -e /etc/apk/keys/solidping-packages.rsa.pub ] ;;
    pacman) pacman-key --list-keys 57503231B9BC8463C99BC31087F4C87E46723C31 >/dev/null 2>&1 ;;
  esac
}

# Signature checks are on in what the script wrote, and the package came
# signed with our key.
check_signatures() {
  case "$family" in
    apt)
      grep -q 'signed-by=/etc/apt/keyrings/solidping.gpg' /etc/apt/sources.list.d/solidping.list ||
        fail "the APT entry has no signed-by"
      if grep -rqiE 'trusted=yes|allow-insecure|allow-unauthenticated' /etc/apt/sources.list.d/ /etc/apt/apt.conf.d/; then
        fail "APT signature checks are off"
      fi
      ;;
    dnf | zypper)
      f=/etc/yum.repos.d/solidping.repo
      [ "$family" = zypper ] && f=/etc/zypp/repos.d/solidping.repo
      grep -qx 'gpgcheck=1' "$f" || fail "$f lacks gpgcheck=1"
      grep -qx 'repo_gpgcheck=1' "$f" || fail "$f lacks repo_gpgcheck=1"
      sig="$(rpm -q --qf '%{RSAHEADER:pgpsig}' solidping)"
      echo "signature: $sig"
      case "$sig" in
        *[Ee]8[Cc][Dd][Ff][Ee][Aa]4*) ;;
        *) fail "solidping is not signed with the SolidPing key: $sig" ;;
      esac
      ;;
    apk)
      if grep -rq -- '--allow-untrusted' /etc/apk/ 2>/dev/null; then
        fail "apk signature checks are off"
      fi
      ;;
    pacman)
      section="$(awk '/^\[/ { on = ($0 == "[solidping]") } on' /etc/pacman.conf)"
      case "$section" in
        *SigLevel*) fail "the [solidping] section overrides SigLevel: $section" ;;
      esac
      if grep -qE '^\s*SigLevel\s*=.*(Never|Optional TrustAll)' /etc/pacman.conf; then
        fail "pacman signature checks are off"
      fi
      pacman-key --list-sigs 57503231B9BC8463C99BC31087F4C87E46723C31 >/dev/null ||
        fail "the Arch key is not in pacman's keyring"
      ;;
  esac
}

env_file=/var/lib/solidping/config.env

# 1. Install, with settings.
run --no-start --port 4100 --admin-email alice@acme.com
got="$(solidping --version)"
echo "$got"
case "$got" in
  *"$version"*) ;;
  *) fail "solidping --version is not $version: $got" ;;
esac
getent passwd solidping >/dev/null || fail "no solidping account"
[ -e /usr/bin/sp ] && fail "$server brought sp along"
[ "$(repo_entries)" = 1 ] || fail "expected 1 repository entry, found $(repo_entries)"
check_signatures
test "$(stat -c '%U %a' "$env_file")" = "solidping 600" || fail "$env_file is not solidping 600: $(stat -c '%U %a' "$env_file")"
grep -qx 'PORT=4100' "$env_file" || fail "PORT=4100 missing from $env_file"
grep -qx "SP_ADMIN_EMAIL='alice@acme.com'" "$env_file" || fail "SP_ADMIN_EMAIL missing from $env_file"

# 2. A second run upgrades in place and changes no setting.
run --no-start --port 4200 --admin-email bob@acme.com
[ "$(repo_entries)" = 1 ] || fail "a second run left $(repo_entries) repository entries"
grep -qx 'PORT=4100' "$env_file" || fail "a second run changed PORT"
grep -q 'bob@acme.com' "$env_file" && fail "a second run changed SP_ADMIN_EMAIL"
[ "$(grep -c '^PORT=' "$env_file")" = 1 ] || fail "PORT is set twice"

# 2b. No init in a container: install.sh says so and prints the foreground
# command, with no sudo where there is none; that command runs the server on
# the configured port, from config.env.
out="$(run 2>&1)" || fail "install.sh failed without --no-start: $out"
echo "$out"
cmd="$(printf '%s\n' "$out" | sed -n '/Run it in the foreground with:/{n;s/^ *//;p;}' | tail -n 1)"
[ -n "$cmd" ] || fail "install.sh printed no foreground command"
if ! command -v sudo >/dev/null 2>&1; then
  case "$cmd" in
    *sudo*) fail "install.sh printed a sudo command, and there is no sudo: $cmd" ;;
  esac
fi
sh -c "$cmd" >/tmp/serve.log 2>&1 &
serve_pid=$!
i=0
until if command -v curl >/dev/null 2>&1; then
  curl -fsS -o /dev/null http://127.0.0.1:4100/api/mgmt/version 2>/dev/null
else
  wget -q -O /dev/null http://127.0.0.1:4100/api/mgmt/version 2>/dev/null
fi; do
  i=$((i + 1))
  [ "$i" -lt 60 ] || { tail -n 20 /tmp/serve.log >&2; fail "the foreground command did not serve on port 4100: $cmd"; }
  sleep 1
done
# su may fork: stop every solidping process, found by name (no pkill in
# every image).
for comm in /proc/[0-9]*/comm; do
  [ "$(cat "$comm" 2>/dev/null)" = solidping ] || continue
  pid="${comm#/proc/}"
  kill "${pid%/comm}" 2>/dev/null || true
done
wait "$serve_pid" 2>/dev/null || true
echo "the foreground command serves on port 4100: $cmd"

# 3. --uninstall removes the package, the repository and the key, keeps the data.
run --uninstall
[ -e /usr/bin/solidping ] && fail "solidping still installed after --uninstall"
[ "$(repo_entries)" = 0 ] || fail "--uninstall left $(repo_entries) repository entries"
key_present && fail "--uninstall left the key"
[ -f "$env_file" ] || fail "--uninstall deleted the data"
getent passwd solidping >/dev/null || fail "--uninstall deleted the account"

# 4. Reinstall over the kept data, then --uninstall --purge.
run --no-start
grep -qx 'PORT=4100' "$env_file" || fail "the reinstall lost config.env"
run --uninstall --purge
[ -e /usr/bin/solidping ] && fail "solidping still installed after --purge"
[ -e /var/lib/solidping ] && fail "--purge kept /var/lib/solidping"
getent passwd solidping >/dev/null && fail "--purge kept the solidping account"
[ "$(repo_entries)" = 0 ] || fail "--purge left $(repo_entries) repository entries"

# 5. --client: sp alone.
run --client
v="$(sp --version)"
echo "$v"
case "$v" in
  "sp version "[0-9]*) ;;
  *) fail "unexpected sp --version: $v" ;;
esac
[ -e /usr/bin/solidping ] && fail "--client brought the server along"
getent passwd solidping >/dev/null && fail "--client created the solidping account"
run --client --uninstall
[ -e /usr/bin/sp ] && fail "sp still installed after --client --uninstall"
[ "$(repo_entries)" = 0 ] || fail "--client --uninstall left the repository"

echo "test-install-script.sh: install.sh installs, reruns, uninstalls and purges $server, and installs $client, on $family"
