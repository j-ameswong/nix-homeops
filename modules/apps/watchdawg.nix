{
  config,
  lib,
  ...
}:

with lib;

let
  cfg = config.fleet.apps.watchdawg;

  tailnetAddress = config.fleet.networking.tailscale.address;
  envFile = config.sops.templates."watchdawg.env".path;

  compose = concatStringsSep " " [
    "${config.virtualisation.docker.package}/bin/docker compose"
    "--project-name watchdawg"
    "--project-directory ${cfg.directory}"
    "--env-file ${envFile}"
  ];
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
    # postgres: 127.0.0.1:55432, data in the watchdawg_database volume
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
    # FIREWALL CONFIGURATION
    # --------------------------------------------------------------------------

    networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [ 8081 ];
  };
}
