# services.solidping: the server as a systemd service, the same unit as the
# APT/RPM packages' (pkg/solidping.service): data in /var/lib/solidping, a
# solidping system account, SQLite unless SP_DB_* says otherwise.
#
#   services.solidping = {
#     enable = true;
#     port = 4000;
#     openFirewall = true;
#     settings.SP_ADMIN_EMAIL = "admin@acme.com";
#     environmentFile = "/run/secrets/solidping.env";  # SP_ADMIN_PASSWORD=...
#   };
self:
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.solidping;
  inherit (lib)
    mkEnableOption
    mkIf
    mkOption
    types
    ;
in
{
  options.services.solidping = {
    enable = mkEnableOption "SolidPing, the uptime monitor";

    package = mkOption {
      type = types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.solidping;
      defaultText = lib.literalExpression "solidping-packages.packages.\${system}.solidping";
      description = "The SolidPing package.";
    };

    port = mkOption {
      type = types.port;
      default = 4000;
      description = "The port the server listens on (PORT).";
    };

    openFirewall = mkOption {
      type = types.bool;
      default = false;
      description = "Open the port in the firewall.";
    };

    settings = mkOption {
      type = types.attrsOf types.str;
      default = { };
      example = {
        SP_ADMIN_EMAIL = "admin@acme.com";
        SP_DB_TYPE = "postgres";
      };
      description = ''
        Environment variables of the server: each SP_* variable overrides the
        matching config.yml key (SP_DB_URL is db.url). They end up in the Nix
        store, readable by anyone: put secrets in environmentFile.
        See https://solidping.io/docs/configuration.
      '';
    };

    environmentFile = mkOption {
      type = types.nullOr types.path;
      default = null;
      example = "/run/secrets/solidping.env";
      description = ''
        A file of KEY=value lines for secrets (SP_ADMIN_PASSWORD, SP_DB_URL),
        kept out of the Nix store. /var/lib/solidping/config.env is read too
        when it exists, as with the other packages.
      '';
    };
  };

  config = mkIf cfg.enable {
    environment.systemPackages = [ cfg.package ];

    users.users.solidping = {
      isSystemUser = true;
      group = "solidping";
      home = "/var/lib/solidping";
      description = "SolidPing";
    };
    users.groups.solidping = { };

    networking.firewall.allowedTCPPorts = mkIf cfg.openFirewall [ cfg.port ];

    systemd.services.solidping = {
      description = "SolidPing monitoring";
      documentation = [ "https://solidping.io/docs/installation/linux" ];
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [
        "network-online.target"
        "postgresql.service"
      ];
      environment = cfg.settings // {
        PORT = toString cfg.port;
        HOME = "/var/lib/solidping";
      };
      serviceConfig = {
        Type = "simple";
        ExecStart = "${lib.getExe cfg.package} serve";
        EnvironmentFile = [
          "-/var/lib/solidping/config.env"
        ]
        ++ lib.optional (cfg.environmentFile != null) cfg.environmentFile;
        WorkingDirectory = "/var/lib/solidping";
        StateDirectory = "solidping";
        StateDirectoryMode = "0700";
        Restart = "on-failure";
        RestartSec = 5;
        TimeoutStopSec = 30;
        User = "solidping";
        Group = "solidping";
        UMask = "0077";
        AmbientCapabilities = [
          "CAP_NET_RAW"
          "CAP_NET_BIND_SERVICE"
        ];
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ReadWritePaths = [ "/var/lib/solidping" ];
      };
    };
  };
}
