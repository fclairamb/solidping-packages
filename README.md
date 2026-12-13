# solidping-packages

Signed APT, RPM, APK and pacman repositories for [SolidPing](https://github.com/fclairamb/solidping): `apt install solidping` on Debian and Ubuntu, `dnf install solidping` on Fedora and RHEL (Rocky Linux, AlmaLinux), `zypper install solidping` on openSUSE, `apk add solidping` on Alpine, `pacman -S solidping-bin` on Arch Linux and its derivatives, and a Nix flake with a NixOS module. The package holds the release binary in `/usr/bin/solidping`, a service (the systemd unit, or an OpenRC script on Alpine) and creates a `solidping` system account. It does not start the service. Architectures: `amd64`/`x86_64`, `arm64`/`aarch64`, `riscv64`.

The same repositories ship `solidping-client` (`solidping-client-bin` on Arch): the SolidPing CLI, `sp`, alone in `/usr/bin/sp`, to manage and monitor SolidPing instances from any machine. No service, no account, and neither package depends on the other: install one, the other or both.

Served at https://pkg.solidping.io. The Arch repository moved here from [fclairamb/solidping-arch](https://github.com/fclairamb/solidping-arch) (`arch.solidping.io`), which keeps working for existing users.

## Install

### One command

```bash
curl -fsSL https://solidping.io/install.sh | sh
```

Without curl (the `alpine` image has only BusyBox `wget`):

```sh
wget -qO- https://solidping.io/install.sh | sh
```

`install.sh` (served at https://pkg.solidping.io/install.sh, which `solidping.io/install.sh` redirects to) runs the steps below for your distribution: it adds the signed repository, installs `solidping` with the package manager, starts the service, waits for it to answer and prints the address and the first login. Not root: it uses `sudo`. To read it first:

```bash
curl -fsSL https://solidping.io/install.sh -o install.sh
less install.sh
sh install.sh --help
```

| Option | Effect |
|---|---|
| `--client` | install `solidping-client` (`sp`) instead: no service, no account |
| `--no-start` | install only, as the packages do |
| `--port N`, `--admin-email E`, `--admin-password P` | written to `/var/lib/solidping/config.env` (`PORT`, `SP_ADMIN_EMAIL`, `SP_ADMIN_PASSWORD`) before the first start, only for keys that file does not hold yet. Without a password the server generates one and logs it once |
| `--method binary` | the release binary in `/usr/local/bin` instead of the package, checked against `solidping-checksums.txt`, registered with `solidping service install`. The default on a Linux with systemd that none of these repositories covers |
| `--version X.Y.Z` | that release (binary method only: the repositories hold the current one) |
| `--uninstall` | stop and remove SolidPing, its repository and its key; keep `/var/lib/solidping` |
| `--uninstall --purge` | also delete `/var/lib/solidping` and the `solidping` account |

Options after `sh -s --` when piped: `curl -fsSL https://solidping.io/install.sh | sh -s -- --client` (or `wget -qO- ... | sh -s -- --client`). Running it again upgrades in place; so does the usual system upgrade.

Trust: the script comes from the same site and repository as the signing keys, so it adds no new party to trust. Packages are verified by the package manager. The binary method verifies a checksum, which proves the download is intact, not who built it. The whole script is functions called from its last line, which carries a marker: a download cut short runs nothing.

### By hand

APT and RPM metadata and packages are signed with the key `9426 5728 EAFC A6B5 DF73  EC44 4C41 56A6 E8CD FEA4` (`SolidPing packages <florent@solidping.io>`). Alpine packages and indexes are signed with the RSA key `solidping-packages.rsa.pub`. Arch packages and databases are signed with the key of the former Arch repository, `5750 3231 B9BC 8463 C99B  C310 87F4 C87E 4672 3C31` (`solidping-arch.gpg`).

#### Debian, Ubuntu

```bash
sudo install -d -m 0755 /etc/apt/keyrings
sudo curl -fsSL -o /etc/apt/keyrings/solidping.gpg https://pkg.solidping.io/solidping.gpg
echo "deb [signed-by=/etc/apt/keyrings/solidping.gpg] https://pkg.solidping.io/deb stable main" | sudo tee /etc/apt/sources.list.d/solidping.list
sudo apt update
sudo apt install solidping
sudo systemctl enable --now solidping
```

The CLI alone: `sudo apt install solidping-client`.

#### Fedora, RHEL, Rocky Linux, AlmaLinux

```bash
sudo curl -fsSL -o /etc/yum.repos.d/solidping.repo https://pkg.solidping.io/solidping.repo
sudo dnf install solidping
sudo systemctl enable --now solidping
```

The CLI alone: `sudo dnf install solidping-client`. dnf asks to import the key on the first install: check the fingerprint above.

#### openSUSE

```bash
sudo rpm --import https://pkg.solidping.io/solidping.asc
sudo zypper addrepo https://pkg.solidping.io/solidping.repo
sudo zypper install solidping
sudo systemctl enable --now solidping
```

The CLI alone: `sudo zypper install solidping-client`.

#### Alpine Linux

```sh
sudo wget -O /etc/apk/keys/solidping-packages.rsa.pub https://pkg.solidping.io/solidping-packages.rsa.pub
echo "https://pkg.solidping.io/apk" | sudo tee -a /etc/apk/repositories
sudo apk update
sudo apk add solidping
sudo rc-update add solidping
sudo rc-service solidping start
```

The CLI alone: `sudo apk add solidping-client`. Alpine installs no `sudo` by default: run these as root (or with `doas`). The service is an OpenRC script, `/etc/init.d/solidping`; the `alpine` container image has no OpenRC, so there it can't run (the shell reports the script itself as `not found`, for want of `/sbin/openrc-run`): run the server in the foreground instead, as below.

#### Arch Linux, CachyOS, EndeavourOS, Manjaro

Trust the signing key:

```bash
curl -fsSL https://pkg.solidping.io/solidping-arch.gpg | sudo pacman-key --add -
sudo pacman-key --lsign-key 57503231B9BC8463C99BC31087F4C87E46723C31
```

Add the repository to `/etc/pacman.conf`:

```ini
[solidping]
Server = https://pkg.solidping.io/arch/$arch
```

Install and start it:

```bash
sudo pacman -Sy solidping-bin
sudo systemctl enable --now solidping
```

The CLI alone: `sudo pacman -Sy solidping-client-bin`.

Already using `Server = https://arch.solidping.io/$arch`? It keeps working, with the same key and the same `solidping-bin` package: to switch, replace that `Server` line with the one above and run `sudo pacman -Sy`.

#### Nix and NixOS

`install.sh` stops on NixOS: neither the packages nor `solidping service install` can write to `/usr` or `/etc/systemd/system` there. Use the flake of this repository instead. It installs the same release binaries, checked against the release's hashes, for Linux (amd64, arm64, riscv64) and macOS.

```bash
nix run github:fclairamb/solidping-packages            # the server
nix run github:fclairamb/solidping-packages#sp         # the CLI
nix profile add github:fclairamb/solidping-packages#sp
```

On NixOS, add the flake to your inputs and enable the service:

```nix
{
  inputs.solidping.url = "github:fclairamb/solidping-packages";

  outputs = { nixpkgs, solidping, ... }: {
    nixosConfigurations.myhost = nixpkgs.lib.nixosSystem {
      modules = [
        solidping.nixosModules.default
        {
          services.solidping = {
            enable = true;
            port = 4000;                          # the default
            openFirewall = true;
            settings.SP_ADMIN_EMAIL = "admin@acme.com";
            environmentFile = "/run/secrets/solidping.env";  # SP_ADMIN_PASSWORD=..., kept out of the store
          };
        }
      ];
    };
  };
}
```

The service is the one the other packages ship: the `solidping` account, data in `/var/lib/solidping` (its `config.env` is read too), the first login in `journalctl -u solidping`. `settings` takes any `SP_*` variable. Those values end up in the Nix store, so put secrets in `environmentFile`. `nix flake update solidping` moves it to the latest release. `overlays.default` adds `solidping` and `solidping-client` to `pkgs`.

#### Then

SolidPing listens on http://localhost:4000. Its data (`config.yml`, `config.env`, the SQLite database) lives in `/var/lib/solidping`, and the first login is printed in `sudo journalctl -u solidping` (`/var/log/solidping.log` on Alpine). The usual system upgrade (`apt upgrade`, `dnf upgrade`, `zypper up`, `apk upgrade`, `pacman -Syu`) moves it (and `sp`) to new releases; restart the service afterwards. Don't run `solidping service install`: the package already ships the service. Removing the package stops the service and keeps the data and the account.

In a container, with no systemd or OpenRC running, the service can't start: run the server in the foreground, as the service would (as `solidping`, in its data folder, with `config.env`):

```sh
su -s /bin/sh -c 'cd /var/lib/solidping; export HOME=/var/lib/solidping; set -a; [ -f config.env ] && . ./config.env; exec solidping serve' solidping
```

Without `su` (the `fedora` image), `sudo -u solidping sh -c '...'` with the same quoted command. The package and `install.sh` print the variant that works on the system.

## How it works

- `versions.env` holds the packaged SolidPing release, the package release and the nfpm version. Renovate bumps the first and the last, and automerges the PR once its build passes. `SOLIDPING_VERSION` and `PACKAGE_RELEASE` are the version of every package, `solidping` and `solidping-client` alike.
- `nfpm.yaml` describes the package; `pkg/` holds what goes in it: `solidping.service` (the unit of the `solidping-bin` AUR package in `deploy/aur/` of the main repository, hardening unchanged), `solidping.sysusers`, `solidping.openrc` (Alpine) and the maintainer scripts. `postinstall.sh` creates the account (`systemd-sysusers`, else `useradd`, else BusyBox `adduser`) and `/var/lib/solidping`, and prints how to start the service. `nfpm-client.yaml` describes `solidping-client`: the release's `sp` binary and nothing else.
- `build.sh` runs `scripts/build-packages.sh` in `debian:stable` (downloads the release binaries and checks them against `solidping-checksums.txt` and `sp-checksums.txt`, builds 18 packages with nfpm: `solidping` and `solidping-client` in 3 formats for 3 architectures, signs the RPMs, generates and signs the APT repository with `apt-ftparchive` and the RPM repository with `createrepo_c`), then `scripts/index-apk.sh` in `alpine:latest` (`apk index` + `abuild-sign`), then `scripts/build-arch.sh` in `archlinux:base-devel` (fills the `arch/solidping-bin/PKGBUILD` and `arch/solidping-client-bin/PKGBUILD` templates with the version, the release and the checksums, builds both packages for each architecture with `makepkg`, signs them and their database with `repo-add --sign`). `solidping-bin` ships the same `pkg/solidping.service` and `pkg/solidping.sysusers` as the others, plus `arch/solidping-bin/solidping-bin.install` (the post-install message). The names follow the Arch convention for prebuilt binaries (`-bin`); `solidping-client-bin` provides `solidping-client`.
- `install.sh` is the one-command installer, published at the root of the site. Its tests: `test.sh` runs it piped into `sh` in each distribution container (`scripts/test-install-script.sh`: version, signature checks still on, `config.env`, a second run that changes nothing, `--uninstall`, `--purge`, `--client`) and its failure paths on Debian (`scripts/test-install-script-negative.sh`: truncated downloads, unsupported distribution, NixOS, no root and no `sudo`, wrong or missing checksum). Containers have no init, so `test-systemd.sh` starts the service for real: on the runner itself, amd64 and arm64, with the package then the release binary, and in an Arch container running systemd. A real start on Fedora, openSUSE (systemd) and Alpine (OpenRC) is not tested. `.github/workflows/smoke.yml` runs the public one-liner every day and opens an issue when it fails.
- `test.sh` serves the result over HTTP on a Docker network and runs `scripts/test-install.sh` in `debian:stable`, `ubuntu:latest`, `fedora:latest`, `almalinux:9`, `opensuse/tumbleweed`, `alpine:latest` and `archlinux:latest`: the README steps with signature checks on, then `solidping-client` alone (`sp --version`, `sp --help`, no server files, removal), then `solidping` (`solidping --version`, no `sp`, the account, the data folder (not on Arch, where `StateDirectory=` creates it), the service files, and removal). amd64 only. The workflow prints the size of the published site: GitHub Pages caps it at about 1 GB, and one version of all four repositories takes about 0.7 GB.
- The Nix flake (`flake.nix`, `nix/`) packages the release binaries straight from GitHub: nothing of it is published on the site. `nix/sources.json` holds the version and the SRI hash of each binary, written by `scripts/update-nix-sources.sh` from `versions.env` and the release's checksum files. The `nix` job of the build checks that it matches `versions.env`, builds both packages and runs the NixOS VM test (`nix/test.nix`: the module starts the service, which answers on its port). On a Renovate PR that bumps `SOLIDPING_VERSION`, that job writes the new `sources.json` and pushes it to the PR with the `CI_PAT` secret, so the PR still automerges. Any other PR with a stale file fails: run `scripts/update-nix-sources.sh`. Renovate refreshes `flake.lock` (nixpkgs) every Monday. Locally: `nix flake check -L`.
- Each push to `main` builds, tests and publishes to GitHub Pages. Pull requests build and test only. Only the current version is kept.
- Layout of the site: `deb/` (`dists/stable/{InRelease,Release,Release.gpg}`, `pool/main/s/{solidping,solidping-client}/`), `rpm/` (`repodata/` with `repomd.xml.asc`, one directory per architecture), `apk/<arch>/APKINDEX.tar.gz`, `arch/<arch>/` (`solidping.db` and its `.sig`, the packages and their `.sig`), and at the root `solidping.gpg` (binary key, for `signed-by`), `solidping.asc` (armored), `solidping-packages.rsa.pub`, `solidping-arch.gpg` (armored, for `pacman-key --add`), `solidping.repo`.
- The site is served at `pkg.solidping.io`: a CNAME to `fclairamb.github.io.` in the OVH zone of `solidping.io`, and the custom domain of this repository's Pages (`CNAME` file). Keep both while the repository is live, and delete the DNS record if Pages is ever turned off: a CNAME to GitHub Pages that no site claims can be taken over.
- To republish the same version with a packaging fix, bump `PACKAGE_RELEASE`: it is the release of every package (`-N` of the deb and rpm, `-rN` of the apk, `pkgrel` of the Arch package). Reset it to 1 when `SOLIDPING_VERSION` moves (Renovate does not).

Build and test locally (needs Docker):

```bash
export GPG_PRIVATE_KEY="$(gopass show solidping/packages/gpg-private-key)"
export APK_RSA_PRIVATE_KEY="$(gopass show solidping/packages/apk-rsa-private-key)"
export ARCH_GPG_PRIVATE_KEY="$(gopass show solidping/arch/gpg-private-key)"
./build.sh public && ./test.sh public
./test.sh public alpine:latest    # one distribution
./test-systemd.sh arch public     # install.sh starting the service in an Arch container
```

## Secrets

`gopass show` without `-o`: the keys span several lines, and `-o` keeps only the first.

- `GPG_PRIVATE_KEY` (repository secret): armored RSA 4096 signing key for APT and RPM, no passphrase, no expiry. gopass `solidping/packages/gpg-private-key`; public half in `keys/solidping.asc` and gopass `solidping/packages/gpg-public-key`; fingerprint in gopass `solidping/packages/gpg-fingerprint`.
- `APK_RSA_PRIVATE_KEY` (repository secret): PEM RSA 4096 key for the Alpine packages and indexes. gopass `solidping/packages/apk-rsa-private-key`; public half in `keys/solidping-packages.rsa.pub` and gopass `solidping/packages/apk-rsa-public-key`. Its file name is part of every signature: users install it under that exact name in `/etc/apk/keys/`.
- `ARCH_GPG_PRIVATE_KEY` (repository secret): armored signing key of the Arch repository, the same key `fclairamb/solidping-arch` signs `arch.solidping.io` with, so users who trust it need nothing new. gopass `solidping/arch/gpg-private-key`; public half in `keys/solidping-arch.gpg` and gopass `solidping/arch/gpg-public-key`; fingerprint in gopass `solidping/arch/gpg-fingerprint`.
