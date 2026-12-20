{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.fleet.apps.assessmentDemo;

  # Not secret: the demo login is public by design.
  envFile = pkgs.writeText "assessment-demo.env" ''
    FRONTEND_ORIGINS=${cfg.frontendOrigins}
    DEMO_PORT=${toString cfg.port}
  '';

  compose = concatStringsSep " " [
    "${config.virtualisation.docker.package}/bin/docker compose"
    "--project-name assessment-manager-demo"
    "--project-directory ${cfg.directory}"
    "--env-file ${envFile}"
  ];
in
{
  # ============================================================================
  # MODULE OPTIONS
  # ============================================================================

  options.fleet.apps.assessmentDemo = {
    enable = mkEnableOption "the assessment-management demo backend, public through Tailscale Funnel";

    directory = mkOption {
      type = types.str;
      default = "/srv/src/assessment-management";
      description = "Checkout of assessment-management. Only compose.yaml and server/ are used.";
    };

    port = mkOption {
      type = types.port;
      default = 18080;
      description = "Loopback port the backend publishes; Funnel proxies to it.";
    };

    frontendOrigins = mkOption {
      type = types.str;
      default = "https://assessment-manager-fawn.vercel.app";
      description = "CORS origins allowed to call the API (the Vercel frontend).";
    };

    funnelPort = mkOption {
      type = types.nullOr (
        types.enum [
          443
          8443
          10000
        ]
      );
      default = 8443;
      description = "Public Funnel HTTPS port for the API, or null to keep it off the internet.";
    };
  };

  # ============================================================================
  # MODULE IMPLEMENTATION
  # ============================================================================

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = config.fleet.virtualisation.docker.enable;
        message = "fleet.apps.assessmentDemo needs fleet.virtualisation.docker.enable.";
      }
    ];

    # --------------------------------------------------------------------------
    # CHECKOUT
    # --------------------------------------------------------------------------

    fleet.apps.checkouts.assessment-management = {
      url = "https://github.com/j-ameswong/assessment-management.git";
      inherit (cfg) directory;
    };

    systemd.tmpfiles.settings."10-assessment-demo".${dirOf cfg.directory}.d = {
      user = "contessa";
      group = config.users.users.contessa.group;
      mode = "0755";
    };

    # --------------------------------------------------------------------------
    # SERVICE
    # In-memory database: recreating the container resets the demo, by design.
    # --------------------------------------------------------------------------

    systemd.services.assessment-demo = {
      description = "assessment-management demo backend";
      after = [
        "docker.service"
        "network-online.target"
        "checkout-assessment-management.service"
      ];
      wants = [
        "docker.service"
        "network-online.target"
      ];
      requires = [ "checkout-assessment-management.service" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${compose} up -d --build";
        ExecStop = "${compose} down";
        TimeoutStartSec = "15min";
      };
    };

    # --------------------------------------------------------------------------
    # PUBLIC ROUTE
    # Loopback only; the internet reaches it through Funnel, no open port.
    # --------------------------------------------------------------------------

    fleet.networking.tailscale.funnel.routes = mkIf (cfg.funnelPort != null) {
      assessment-demo = {
        httpsPort = cfg.funnelPort;
        target = "http://127.0.0.1:${toString cfg.port}";
      };
    };
  };
}
