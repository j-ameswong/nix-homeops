{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.fleet.apps.watchdawg;

  tailnetAddress = config.fleet.networking.tailscale.address;
  envFile = config.sops.templates."watchdawg.env".path;

  databasePort = 55432;

  # Compose appends these ports to the ones in compose.yaml.
  tailnetDatabaseFile = pkgs.writeText "watchdawg-tailnet-database.yaml" ''
    services:
      postgres:
        ports:
          - ${tailnetAddress}:${toString databasePort}:5432
  '';

  compose = concatStringsSep " " [
    "${config.virtualisation.docker.package}/bin/docker compose"
    "--project-name watchdawg"
    "--project-directory ${cfg.directory}"
    "--env-file ${envFile}"
    "--file ${cfg.directory}/compose.yaml"
  ]
  + optionalString cfg.databaseOnTailnet " --file ${tailnetDatabaseFile}";

  # Runs on every start of the stack, so it also covers a new or restored
  # database. The password reaches psql through the environment, not argv.
  readonlyRoleSql = pkgs.writeText "watchdawg-readonly-role.sql" ''
    \getenv password READONLY_PASSWORD
    SELECT 'CREATE ROLE watchdawg_readonly'
      WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'watchdawg_readonly')
    \gexec
    ALTER ROLE watchdawg_readonly WITH LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE
      NOREPLICATION NOBYPASSRLS PASSWORD :'password';
    GRANT USAGE ON SCHEMA public TO watchdawg_readonly;
    GRANT SELECT ON ALL TABLES IN SCHEMA public TO watchdawg_readonly;
    ALTER DEFAULT PRIVILEGES FOR ROLE watchdawg IN SCHEMA public
      GRANT SELECT ON TABLES TO watchdawg_readonly;
  '';
in
{
  # ============================================================================
  # MODULE OPTIONS
  # ============================================================================

  options.fleet.apps.watchdawg = {
    enable = mkEnableOption "wf-market-watchdawg: the market watcher and its TimescaleDB";

    directory = mkOption {
      type = types.str;
      default = "/srv/src/wf-market-watchdawg/deploy";
      description = ''
        The deploy directory: compose.yaml, Dockerfile, market.jar and
        watches.yaml. Not a git checkout: market.jar is built off-host
        (wf-market-watchdawg docs) and copied here with the rest of deploy/.
      '';
    };

    databaseOnTailnet = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Publish Postgres on the tailnet address as well as loopback, and
        create the `watchdawg_readonly` account for clients. Its password is
        the `watchdawg/readonly_password` secret.
      '';
    };

    ntfyUrl = mkOption {
      type = types.str;
      default = "http://${tailnetAddress}:8080";
      defaultText = literalExpression ''"http://''${config.fleet.networking.tailscale.address}:8080"'';
      description = "ntfy server for alerts; by default the fic stack's.";
    };
  };

  # ============================================================================
  # MODULE IMPLEMENTATION
  # ============================================================================

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = config.fleet.virtualisation.docker.enable;
        message = "fleet.apps.watchdawg needs fleet.virtualisation.docker.enable.";
      }
      {
        assertion = tailnetAddress != null;
        message = "fleet.apps.watchdawg publishes on the tailnet: set fleet.networking.tailscale.address.";
      }
    ];

    # --------------------------------------------------------------------------
    # SECRETS
    # The database password is also baked into the watchdawg_database volume:
    # changing it here alone breaks the connection. Change it in Postgres
    # first (ALTER ROLE watchdawg PASSWORD ...), then here.
    # --------------------------------------------------------------------------

    sops.secrets."watchdawg/database_password" = { };
    sops.secrets."watchdawg/ntfy_topic" = { };

    sops.templates."watchdawg.env" = {
      content = ''
        DATABASE_PASSWORD=${config.sops.placeholder."watchdawg/database_password"}
        NTFY_TOPIC=${config.sops.placeholder."watchdawg/ntfy_topic"}
        NTFY_URL=${cfg.ntfyUrl}
        TAILNET_IP=${tailnetAddress}
      '';
      restartUnits = [ "watchdawg.service" ];
    };

    # --------------------------------------------------------------------------
    # SERVICE
    # market:   <tailnet>:8081 and 127.0.0.1:8081
    # postgres: 127.0.0.1:55432, plus <tailnet>:55432 with databaseOnTailnet;
    #           data in the watchdawg_database volume
    # Never `down -v`: that volume is the whole warehouse.
    # --------------------------------------------------------------------------

    systemd.services.watchdawg = {
      description = "wf-market-watchdawg: market watcher and TimescaleDB";
      after = [
        "docker.service"
        "tailscaled.service"
        "network-online.target"
      ];
      wants = [
        "docker.service"
        "tailscaled.service"
        "network-online.target"
      ];
      wantedBy = [ "multi-user.target" ];
      unitConfig.ConditionPathExists = "${cfg.directory}/market.jar";
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${compose} up -d --build --wait";
        ExecStop = "${compose} down";
        TimeoutStartSec = "10min";
      };
    };

    # --------------------------------------------------------------------------
    # READ-ONLY ACCOUNT
    # watchdawg_readonly can SELECT from every table in the public schema,
    # including ones later migrations add.
    # --------------------------------------------------------------------------

    sops.secrets."watchdawg/readonly_password" = mkIf cfg.databaseOnTailnet { };

    sops.templates."watchdawg-readonly.env" = mkIf cfg.databaseOnTailnet {
      content = ''
        READONLY_PASSWORD=${config.sops.placeholder."watchdawg/readonly_password"}
      '';
      restartUnits = [ "watchdawg-readonly-role.service" ];
    };

    systemd.services.watchdawg-readonly-role = mkIf cfg.databaseOnTailnet {
      description = "Create the read-only account in watchdawg's database";
      after = [ "watchdawg.service" ];
      requires = [ "watchdawg.service" ];
      wantedBy = [ "watchdawg.service" ];
      unitConfig.ConditionPathExists = "${cfg.directory}/market.jar";
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        EnvironmentFile = config.sops.templates."watchdawg-readonly.env".path;
        StandardInput = "file:${readonlyRoleSql}";
        ExecStart = concatStringsSep " " [
          "${config.virtualisation.docker.package}/bin/docker exec -i -e READONLY_PASSWORD"
          "watchdawg-postgres-1"
          "psql -v ON_ERROR_STOP=1 -U watchdawg -d watchdawg"
        ];
      };
    };

    # --------------------------------------------------------------------------
    # FIREWALL CONFIGURATION
    # --------------------------------------------------------------------------

    networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
      8081
    ]
    ++ optional cfg.databaseOnTailnet databasePort;
  };
}
