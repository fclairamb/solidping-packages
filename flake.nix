# SolidPing for Nix and NixOS: the release binaries (the same ones the APT,
# RPM, APK and pacman repositories hold) and a NixOS module.
#
#   nix run github:fclairamb/solidping-packages            # the server
#   nix run github:fclairamb/solidping-packages#sp         # the CLI
#   services.solidping.enable = true;                      # NixOS
#
# The version and the hashes are in nix/sources.json, written by
# scripts/update-nix-sources.sh from versions.env. See the README.
{
  description = "SolidPing, the uptime monitor: release binaries and a NixOS module";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

  outputs =
    { self, nixpkgs }:
    let
      sources = builtins.fromJSON (builtins.readFile ./nix/sources.json);
      # Nix system -> release asset suffix.
      targets = {
        x86_64-linux = "linux-amd64";
        aarch64-linux = "linux-arm64";
        riscv64-linux = "linux-riscv64";
        x86_64-darwin = "darwin-amd64";
        aarch64-darwin = "darwin-arm64";
      };
      forAllSystems = f: nixpkgs.lib.genAttrs (builtins.attrNames targets) (system: f system);
      mkPackages =
        pkgs:
        let
          mk =
            binary: pname: description:
            pkgs.callPackage ./nix/package.nix {
              inherit
                sources
                binary
                pname
                description
                ;
              target = targets.${pkgs.stdenv.hostPlatform.system};
            };
        in
        rec {
          solidping =
            mk "solidping" "solidping"
              "SolidPing server: uptime and synthetic monitoring, status pages, alerting";
          sp = mk "sp" "solidping-client" "SolidPing CLI (sp): manage and monitor SolidPing instances";
          solidping-client = sp;
          default = solidping;
        };
    in
    {
      packages = forAllSystems (system: mkPackages nixpkgs.legacyPackages.${system});

      overlays.default = final: _prev: {
        inherit (mkPackages final) solidping solidping-client;
      };

      nixosModules = rec {
        solidping = import ./nix/module.nix self;
        default = solidping;
      };

      # The NixOS VM test: the module starts the service and it answers.
      checks = nixpkgs.lib.genAttrs [ "x86_64-linux" "aarch64-linux" ] (system: {
        nixos = import ./nix/test.nix {
          pkgs = nixpkgs.legacyPackages.${system};
          module = self.nixosModules.solidping;
        };
      });

      formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.nixfmt);
    };
}
