# solidping-packages

Signed APT, RPM and APK repositories for [SolidPing](https://github.com/fclairamb/solidping): `apt install solidping` on Debian and Ubuntu, `dnf install solidping` on Fedora and RHEL (Rocky Linux, AlmaLinux), `zypper install solidping` on openSUSE, `apk add solidping` on Alpine. The package holds the release binary in `/usr/bin/solidping`, a service (the systemd unit, or an OpenRC script on Alpine) and creates a `solidping` system account. It does not start the service. Architectures: `amd64`/`x86_64`, `arm64`/`aarch64`, `riscv64`.

Served at https://pkg.solidping.io. Arch Linux has its own repository: [fclairamb/solidping-arch](https://github.com/fclairamb/solidping-arch).

## Install

APT and RPM metadata and packages are signed with the key `9426 5728 EAFC A6B5 DF73  EC44 4C41 56A6 E8CD FEA4` (`SolidPing packages <florent@solidping.io>`). Alpine packages and indexes are signed with the RSA key `solidping-packages.rsa.pub`.

### Debian, Ubuntu

```bash
sudo install -d -m 0755 /etc/apt/keyrings
sudo curl -fsSL -o /etc/apt/keyrings/solidping.gpg https://pkg.solidping.io/solidping.gpg
echo "deb [signed-by=/etc/apt/keyrings/solidping.gpg] https://pkg.solidping.io/deb stable main" | sudo tee /etc/apt/sources.list.d/solidping.list
sudo apt update
sudo apt install solidping
sudo systemctl enable --now solidping
```

### Fedora, RHEL, Rocky Linux, AlmaLinux

```bash
sudo curl -fsSL -o /etc/yum.repos.d/solidping.repo https://pkg.solidping.io/solidping.repo
sudo dnf install solidping
sudo systemctl enable --now solidping
```

dnf asks to import the key on the first install: check the fingerprint above.

### openSUSE

```bash
sudo rpm --import https://pkg.solidping.io/solidping.asc
sudo zypper addrepo https://pkg.solidping.io/solidping.repo
sudo zypper install solidping
sudo systemctl enable --now solidping
```

### Alpine Linux

```sh
sudo wget -O /etc/apk/keys/solidping-packages.rsa.pub https://pkg.solidping.io/solidping-packages.rsa.pub
echo "https://pkg.solidping.io/apk" | sudo tee -a /etc/apk/repositories
sudo apk update
sudo apk add solidping
sudo rc-update add solidping
sudo rc-service solidping start
```

### Then

SolidPing listens on http://localhost:4000. Its data (`config.yml`, `config.env`, the SQLite database) lives in `/var/lib/solidping`, and the first login is printed in `sudo journalctl -u solidping` (`/var/log/solidping.log` on Alpine). The usual system upgrade (`apt upgrade`, `dnf upgrade`, `zypper up`, `apk upgrade`) moves it to new releases; restart the service afterwards. Don't run `solidping service install`: the package already ships the service. Removing the package stops the service and keeps the data and the account.

## How it works

- `versions.env` holds the packaged SolidPing release, the package release and the nfpm version. Renovate bumps the first and the last, and automerges the PR once its build passes.
- `nfpm.yaml` describes the package; `pkg/` holds what goes in it: `solidping.service` (the unit of the `solidping-bin` AUR package in `deploy/aur/` of the main repository, hardening unchanged), `solidping.sysusers`, `solidping.openrc` (Alpine) and the maintainer scripts. `postinstall.sh` creates the account (`systemd-sysusers`, else `useradd`, else BusyBox `adduser`) and `/var/lib/solidping`, and prints how to start the service.
- `build.sh` runs `scripts/build-packages.sh` in `debian:stable` (downloads the release binaries and checks them against `solidping-checksums.txt`, builds 9 packages with nfpm, signs the RPMs, generates and signs the APT repository with `apt-ftparchive` and the RPM repository with `createrepo_c`), then `scripts/index-apk.sh` in `alpine:latest` (`apk index` + `abuild-sign`).
- `test.sh` serves the result over HTTP on a Docker network and runs `scripts/test-install.sh` in `debian:stable`, `ubuntu:latest`, `fedora:latest`, `almalinux:9`, `opensuse/tumbleweed` and `alpine:latest`: the README steps with signature checks on, then `solidping --version`, the account, the data folder, the service files, and removal. amd64 only.
- Each push to `main` builds, tests and publishes to GitHub Pages. Pull requests build and test only. Only the current version is kept.
- Layout of the site: `deb/` (`dists/stable/{InRelease,Release,Release.gpg}`, `pool/`), `rpm/` (`repodata/` with `repomd.xml.asc`, one directory per architecture), `apk/<arch>/APKINDEX.tar.gz`, and at the root `solidping.gpg` (binary key, for `signed-by`), `solidping.asc` (armored), `solidping-packages.rsa.pub`, `solidping.repo`.
- The site is served at `pkg.solidping.io`: a CNAME to `fclairamb.github.io.` in the OVH zone of `solidping.io`, and the custom domain of this repository's Pages (`CNAME` file). Keep both while the repository is live, and delete the DNS record if Pages is ever turned off: a CNAME to GitHub Pages that no site claims can be taken over.
- To republish the same version with a packaging fix, bump `PACKAGE_RELEASE`. Reset it to 1 when `SOLIDPING_VERSION` moves (Renovate does not).

Build and test locally (needs Docker):

```bash
export GPG_PRIVATE_KEY="$(gopass show solidping/packages/gpg-private-key)"
export APK_RSA_PRIVATE_KEY="$(gopass show solidping/packages/apk-rsa-private-key)"
./build.sh public && ./test.sh public
./test.sh public alpine:latest    # one distribution
```

## Secrets

Dedicated keys, separate from the Arch repository's:

- `GPG_PRIVATE_KEY` (repository secret): armored RSA 4096 signing key for APT and RPM, no passphrase, no expiry. gopass `solidping/packages/gpg-private-key`; public half in `keys/solidping.asc` and gopass `solidping/packages/gpg-public-key`; fingerprint in gopass `solidping/packages/gpg-fingerprint`.
- `APK_RSA_PRIVATE_KEY` (repository secret): PEM RSA 4096 key for the Alpine packages and indexes. gopass `solidping/packages/apk-rsa-private-key`; public half in `keys/solidping-packages.rsa.pub` and gopass `solidping/packages/apk-rsa-public-key`. Its file name is part of every signature: users install it under that exact name in `/etc/apk/keys/`.
