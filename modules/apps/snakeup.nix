{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.fleet.apps.snakeup;
in
{
  # ============================================================================
  # MODULE OPTIONS
  # ============================================================================

  options.fleet.apps.snakeup = {
    enable = mkEnableOption "the SnakeUp leaderboard API, public through Tailscale Funnel";

    package = mkOption {
      type = types.package;
      default = pkgs.callPackage ../../pkgs/snakeup.nix { };
      defaultText = literalExpression "pkgs.callPackage ../../pkgs/snakeup.nix { }";
      description = "The SnakeUp server package; it runs on the Node it was built against.";
    };

    port = mkOption {
      type = types.port;
      default = 3001;
      description = "Loopback port the API listens on.";
    };

    clientUrl = mkOption {
      type = types.str;
      default = "https://uxhack-snakeup.vercel.app";
      description = "The game's frontend origin, allowed by CORS.";
    };

    funnelPort = mkOption {
      type = types.nullOr (
        types.enum [
          443
          8443
          10000
        ]
      );
      default = 443;
      description = "Public Funnel HTTPS port for the API, or null to keep it loopback-only.";
    };
  };

  # ============================================================================
  # MODULE IMPLEMENTATION
  # ============================================================================

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.funnelPort == null || config.fleet.networking.tailscale.enable;
        message = "fleet.apps.snakeup.funnelPort needs fleet.networking.tailscale.enable.";
      }
    ];

    # --------------------------------------------------------------------------
    # SERVICE
    # The leaderboard lives in /var/lib/snakeup/snekup.db. With DynamicUser the
    # real directory is /var/lib/private/snakeup. The process only listens on
    # loopback and makes no outbound connections, so IP traffic is limited to
    # localhost (tailscaled proxies Funnel requests from there).
    # --------------------------------------------------------------------------

    systemd.services.snakeup = {
      description = "SnakeUp leaderboard API";
      after = [ "network.target" ];
      wantedBy = [ "multi-user.target" ];
      environment = {
        SNAKEUP_DATA_DIR = "/var/lib/snakeup";
        HOST = "127.0.0.1";
        PORT = toString cfg.port;
        CLIENT_URL = cfg.clientUrl;
        NODE_ENV = "production";
      };
      serviceConfig = {
        ExecStart = getExe cfg.package;
        Restart = "on-failure";
        RestartSec = 5;

        DynamicUser = true;
        StateDirectory = "snakeup";
        StateDirectoryMode = "0700";
        UMask = "0077";

        # No MemoryDenyWriteExecute: V8's JIT needs W+X memory.
        CapabilityBoundingSet = "";
        AmbientCapabilities = "";
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        PrivateUsers = true;
        ProtectHostname = true;
        ProtectClock = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        ProtectControlGroups = true;
        ProtectProc = "invisible";
        ProcSubset = "pid";
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
        IPAddressAllow = "localhost";
        IPAddressDeny = "any";
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        RemoveIPC = true;
        SystemCallArchitectures = "native";
        SystemCallFilter = [
          "@system-service"
          "~@privileged"
          "~@resources"
        ];
      };
    };

    # --------------------------------------------------------------------------
    # FUNNEL
    # Public only through Funnel; no firewall port is opened.
    # --------------------------------------------------------------------------

    fleet.networking.tailscale.funnel.routes = mkIf (cfg.funnelPort != null) {
      snakeup = {
        httpsPort = cfg.funnelPort;
        target = "http://127.0.0.1:${toString cfg.port}";
      };
    };
  };
}
