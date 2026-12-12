# AGENTS.md

Agent instructions for every coding agent. `CLAUDE.md` is a one-line `@AGENTS.md` stub: edit this file.

Signed APT, RPM, APK and pacman repositories of SolidPing (`../solidping`), served at
https://pkg.solidping.io, plus the one-command installer `install.sh`. How it works: `README.md`.

## Rules

- `install.sh` automates the README's install steps: change both together, and keep signature
  checks on in both (no `trusted=yes`, `--allow-untrusted`, `gpgcheck=0`, `SigLevel = Never`).
- `install.sh` is POSIX `sh` (dash, BusyBox ash), every statement inside a function, called from
  the last line with its end marker. No interactive prompt, no default password, no telemetry.
- Every change to `install.sh`, the packaging or the README steps runs, before the push:
  `./build.sh public && ./test.sh public` (needs Docker), and `shellcheck install.sh scripts/test-install*.sh scripts/update-nix-sources.sh`.
- The Nix flake follows `versions.env` through `nix/sources.json`: after a change of
  `SOLIDPING_VERSION`, run `scripts/update-nix-sources.sh`. A change to `flake.nix` or `nix/`
  runs `nix flake check -L` (the NixOS VM test) before the push.
- Never name a real company: use `acme`. PR titles are conventional commits.

## Specs

- Active: `specs/todos/`. Done: `specs/done/YYYY/MM/`. Filename `YYYY-MM-DD-NN-title.md`, `NN`
  unique per day. Never delete `specs/todos/` itself.
