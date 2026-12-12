# One-command installer: `curl -fsSL https://solidping.io/install.sh | sh`

## Problem

A user who runs the binary rather than Docker asked for a `curl <link> | sh` installer that also covers update and uninstall. Today a Linux install is five or six commands copied from the README, different for each distribution family.

The steps already exist and are tested here: trust the key, add the signed repository, install the package. The script is those steps behind one command, so it lives in this repository and is served from `https://pkg.solidping.io/install.sh`. `https://solidping.io/install.sh` redirects to it (spec `2026-12-12-05` of fclairamb/solidping).

## Decisions

- The script installs the **native package** wherever one of our repositories applies (apt, dnf, zypper, apk, pacman). The package manager then checks signatures, upgrades (`apt upgrade`...) and removes. The script holds no version number.
- On a Linux with systemd and none of those package managers, it falls back to the **release binary**: download `solidping-linux-<arch>.gz`, check it against `solidping-checksums.txt`, install it root-owned in `/usr/local/bin`, then `solidping service install`.
- No Docker Compose mode. Docker is already one command, and the request is precisely to avoid it.
- **No interactive prompt.** Under `curl | sh` stdin is the script itself. Settings come from flags.
- **No default password.** The server generates the admin password at first boot and logs it once (`First login` line). The script prints that line. `--admin-password` exists for automation only.
- macOS and Windows are out of scope: on macOS the script prints `brew install fclairamb/tap/solidping` and exits non-zero. Anything else unsupported gets a one-line error with the link to the install docs.
- POSIX `sh` only (dash, BusyBox ash). No bashism.

## Proposal

### 1. `install.sh` at the repository root

Published as `public/install.sh` by `scripts/build-packages.sh` (next to `index.html`). Add it to `index.html` and to the README as the first install method, with the two-step variant for people who read before they run:

```sh
curl -fsSL https://solidping.io/install.sh -o install.sh
less install.sh
sh install.sh
```

Interface:

| Call | Effect |
|---|---|
| `sh install.sh` | install the `solidping` package, enable and start the service, print the URL and the first login |
| `--client` | install `solidping-client` (`sp`) instead: no service, no account |
| `--no-start` | install only, as the packages do today |
| `--port N`, `--admin-email E`, `--admin-password P` | written as `PORT`, `SP_ADMIN_EMAIL`, `SP_ADMIN_PASSWORD` to `/var/lib/solidping/config.env` before the first start, only when that file does not hold the key yet |
| `--method package\|binary` | force a method (default: package when a supported package manager exists) |
| `--version X.Y.Z` | binary method only. With the package method it is an error: the repositories keep the current version only |
| `--uninstall` | stop the service, remove the package (or `solidping service uninstall` and the binary), remove the repository entry and the key the script added. Keeps `/var/lib/solidping` and says so |
| `--uninstall --purge` | the same, then deletes `/var/lib/solidping` and the `solidping` account |
| `--help` | usage |

Passed through the pipe as `curl -fsSL https://solidping.io/install.sh | sh -s -- --client`.

Behaviour:

- The whole body sits in functions and the last line of the file is `main "$@"`, so a truncated download executes nothing.
- `set -eu`. No `eval`. Temporary files in a `mktemp -d` folder removed by a trap.
- Detect the family from `ID` and `ID_LIKE` of `/etc/os-release`, then confirm the package manager binary exists. Architecture from `uname -m` (`x86_64`, `aarch64`, `riscv64`); anything else is an error before any change.
- Not root: re-run the privileged commands through `sudo`, or fail with one clear line when there is no `sudo`. Never ask for a password itself.
- Downloads with `curl`, else `wget` (Alpine has no curl). On apt, install `ca-certificates` and `curl` only when missing.
- The repository steps are exactly those of the README, signature checks on: `signed-by=` keyring on apt, `gpgcheck=1` and `repo_gpgcheck` as in `solidping.repo`, the key under its exact name in `/etc/apk/keys/`, `pacman-key --lsign-key` with the pinned fingerprint. Never `trusted=yes`, `--allow-untrusted`, `--nogpgcheck` or `SigLevel = Never`.
- Arch Linux and its derivatives (CachyOS, EndeavourOS, Manjaro: `ID=arch` or `arch` in `ID_LIKE`) are a first-class target, like the other four families: the script runs `pacman-key --init` when the keyring is not initialised, adds and locally signs our key, appends the `[solidping]` section to `/etc/pacman.conf`, then installs `solidping-bin` (`solidping-client-bin` with `--client`). `--uninstall` removes the package, the section and the key (`pacman-key --delete`).
- Idempotent: a second run upgrades the package and duplicates no repository line, key or `pacman.conf` section.
- Start: `systemctl enable --now solidping`, or `rc-update add` + `rc-service start` on Alpine. Without a running init (a container), skip the start and say how to run `solidping serve`.
- After the start, wait up to 30 s for `http://127.0.0.1:<port>/api/mgmt/version`, then print the URL and the `First login` line found in `journalctl -u solidping` (`/var/log/solidping.log` on Alpine). If the service does not answer, exit non-zero and print the last 20 log lines.
- Binary method: the checksum check is mandatory (`sha256sum`, else `shasum -a 256`); a mismatch or a missing line is an error and nothing is installed.
- Two test hooks, documented as such in the header: `SOLIDPING_REPO_URL` (default `https://pkg.solidping.io`) and `SOLIDPING_RELEASE_URL` (default `https://github.com/fclairamb/solidping/releases`). A non-HTTPS value prints a warning.
- No telemetry, no call to any host other than those two.

### 2. Tests

Four layers, all in this repository's `build` workflow, so a pull request that breaks the script cannot publish.

**a. Static.** `shellcheck -s sh install.sh scripts/*.sh`, `sh -n`, and `checkbashisms` if it is cheap to install. The script then runs under dash (Debian, Ubuntu) and BusyBox ash (Alpine) in layer b.

**b. Container matrix** (`test.sh`, new `scripts/test-install-script.sh`). For each of the seven images already listed in `test.sh`, in a fresh container on the test network, as a user would do it:

```sh
curl -fsSL http://pkgsrv:8080/install.sh | SOLIDPING_REPO_URL=http://pkgsrv:8080 sh -s -- --no-start
```

(`wget -qO-` on Alpine; on Debian and Ubuntu the stock image has neither, so the test installs `curl` first and that is the only preparation allowed.) Assertions:

- `solidping --version` is the `SOLIDPING_VERSION` of `versions.env`; the account and the service files exist, as in `test-install.sh`.
- The repository entry written by the script enforces signatures (grep the files for the forbidden options above; on dnf and zypper `rpm -q --qf '%{RSAHEADER:pgpsig}'` shows our key).
- A second run exits 0 and leaves exactly one repository entry.
- `--port 4100 --admin-email alice@acme.com` writes both keys to `config.env` (mode `0600`, owner `solidping`); a second run with other values does not change them.
- `--client` in another fresh container: `sp --version` works, no `/usr/bin/solidping`, no account.
- `--uninstall`: binary, repository entry and key are gone, `/var/lib/solidping` is still there. `--uninstall --purge`: the folder and the account are gone.
- As a non-root user without `sudo`: non-zero exit, one-line message, nothing changed.

Negative cases, on `debian:stable` only:

- **Truncation**: for each prefix length in a set of about 20 offsets spread over the file (always including "everything but the last line"), `head -c N install.sh | sh` installs nothing: no repository entry, no binary.
- **Unsupported system**: a fake `/etc/os-release` and `--method package` gives the error and the docs link.
- **Tampered binary**: `--method binary` with `SOLIDPING_RELEASE_URL` pointing to a folder of the test server that holds a real archive and a `solidping-checksums.txt` with a wrong hash, then one with the line missing. Both fail and leave no `/usr/local/bin/solidping`.
- Positive control for the last one: the same folder with the right checksums installs the binary.

**c. Real service start, on the runner itself.** Containers have no init, so layers a and b never start the service. The GitHub-hosted runner is a real Ubuntu VM with systemd. After `build.sh`, serve `public/` on `localhost:8080` and run the script on the runner, twice:

1. Package method, default flags: `systemctl is-active solidping`, `curl -fsS localhost:4000/api/mgmt/version` answers with the packaged version, the script output holds the `First login` line, then `--uninstall --purge` leaves no unit, account or folder.
2. `--method binary --port 4100` (downloads the real release from GitHub): the same checks on port 4100 with the unit written by `solidping service install`, then `--uninstall`.

Run this job on `ubuntu-latest` and `ubuntu-24.04-arm`, which also gives the first arm64 coverage of this repository.

**Arch, real service start.** The runner is Ubuntu, so Arch gets its own real start: an `archlinux:latest` container booted with systemd as PID 1 (`--privileged`, `/sbin/init`, cgroup mounted), in which `docker exec` runs the public command against the test server with the default flags. Same assertions as on the runner: `systemctl is-active solidping`, `/api/mgmt/version` answers, the `First login` line is printed, then `--uninstall --purge`. This also covers what `test-install.sh` skips on Arch today, the data folder created by `StateDirectory=`. If systemd does not boot in a container on the GitHub runner, say so in the PR and keep the layer b coverage rather than faking the start.

Not covered in CI, and written as such in the README: a real service start on Fedora, openSUSE (systemd) and Alpine (OpenRC). The package install and the service files are tested there by layer b, and the start command is one line per init system.

**d. Production smoke test.** A scheduled workflow (daily) runs the public command unchanged, `curl -fsSL https://solidping.io/install.sh | sh -s -- --no-start`, in a `debian:stable` container, and checks `solidping --version`. It catches a broken redirect, a broken Pages deploy and an expired key. A failure opens (or comments on) one issue in this repository.

### 3. Docs in this repository

- README: the script as the first install method, the flag table, the manual steps kept below as the reference it automates, and the trust model in three lines: the script is served by the same site and repository that hold the signing keys, packages are verified by the package manager, the binary fallback is verified by checksum only.
- Add an `AGENTS.md` (with the one-line `CLAUDE.md` stub, as in the other SolidPing repositories) that says: `install.sh` and the README steps must change together, and every change to either runs `./build.sh public && ./test.sh public`.

## Acceptance criteria

- [ ] `https://pkg.solidping.io/install.sh` is published by the `build` workflow and the four test layers are in place and green.
- [ ] `shellcheck` reports nothing, with no `disable` directive that is not explained on its line.
- [ ] A pull request that removes a signature option, breaks idempotence or lets a truncated script act fails CI (try each once while developing, and say so in the PR).
- [ ] The README of this repository documents the script and its flags.

## To verify

- The exact variable names: `PORT` is read in `server/internal/config/config.go` of fclairamb/solidping; confirm `SP_ADMIN_EMAIL` and `SP_ADMIN_PASSWORD` there, and that the package's units load `config.env` (`pkg/solidping.service`, `pkg/solidping.openrc` do today).
- Whether `solidping service install` already creates `config.env` before the script writes to it in the binary method (it documents that it does): write the keys after it, without overwriting.
- That `ubuntu-24.04-arm` runners are available to this repository at no cost (public repository).
- Arch: `pacman-key --init` and `--populate` state on a fresh machine, so the script does not assume an initialised keyring.

## Out of scope

- `solidping update` (in-place upgrade of a binary install) is a product feature of fclairamb/solidping. With the binary method, re-running the script upgrades.
- Signing the release binaries (GitHub artifact attestations or cosign) so the binary method proves origin and not only integrity: a separate spec in fclairamb/solidping.
- Installing a private-location agent with the same script.

## Implementation notes

Where the implementation differs from the text above:

- The health check waits up to 60 seconds, not 30: a first start runs the migrations.
- The non-root-without-sudo case runs on `debian:stable` only, with the other failure paths (`scripts/test-install-script-negative.sh`), not on all seven images.
- The checksum fixtures are a tiny gzipped script served from `file://` folders, not a real release archive: they test the verification logic without a network. The real release binary is exercised by the binary run of `test-systemd.sh` on the runner.
- The daily smoke test runs the one-liner from `https://pkg.solidping.io/install.sh`, and checks the `solidping.io/install.sh` redirect only once the repository variable `SMOKE_CHECK_REDIRECT` is `true` (set it when fclairamb/solidping spec `2026-12-12-05` is deployed).
- Truncation safety: on top of the functions-only layout, `main` refuses to run unless its last argument is the marker written on the script's last line, so a copy cut inside that line (`main` alone, for example) does nothing either.
