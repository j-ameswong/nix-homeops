{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.fleet.apps.anArchive;

  tailnetAddress = config.fleet.networking.tailscale.address;
  tailscale = "${config.services.tailscale.package}/bin/tailscale";
  user = config.users.users.${cfg.user};
in
{
  # ============================================================================
  # MODULE OPTIONS
  # ============================================================================

  options.fleet.apps.anArchive = {
    enable = mkEnableOption "an-archive-of-your-own: the AO3 reading archive web app, on the tailnet";

    directory = mkOption {
      type = types.str;
      default = "/srv/src/an-archive-of-your-own";
      description = ''
        Checkout the app runs from. It has no npm dependencies and no build
        step, so the checkout is the deploy artifact: update it with git pull,
        then restart the unit. The data lives inside it, in db/ao3.sqlite3,
        and the access log in logs/.
      '';
    };

    port = mkOption {
      type = types.port;
      default = 6767;
      description = "Port the app listens on, on the tailnet address.";
    };

    user = mkOption {
      type = types.str;
      default = "contessa";
      description = "User that owns the checkout and runs the app.";
    };

    package = mkOption {
      type = types.package;
      default = pkgs.nodejs_26;
      defaultText = literalExpression "pkgs.nodejs_26";
      description = "Node.js to run the app with. It needs the built-in node:sqlite.";
    };
  };

  # ============================================================================
  # MODULE IMPLEMENTATION
  # ============================================================================

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = tailnetAddress != null;
        message = "fleet.apps.anArchive binds the tailnet: set fleet.networking.tailscale.address.";
      }
    ];

    # --------------------------------------------------------------------------
    # CHECKOUT
    # --------------------------------------------------------------------------

    fleet.apps.checkouts.an-archive-of-your-own = {
      url = "https://github.com/j-ameswong/an-archive-of-your-own.git";
      inherit (cfg) directory user;
    };

    systemd.tmpfiles.settings."10-an-archive".${dirOf cfg.directory}.d = {
      inherit (cfg) user;
      group = user.group;
      mode = "0755";
    };

    # --------------------------------------------------------------------------
    # SECRETS
    # AO3_SESSION is a live AO3 login cookie; ARCHIVE_CONTACT goes into the
    # User-Agent. The checkout's own .env is not read.
    # --------------------------------------------------------------------------

    sops.secrets."an_archive/ao3_session" = { };
    sops.secrets."an_archive/archive_contact" = { };

    sops.templates."an-archive.env" = {
      content = ''
        AO3_SESSION=${config.sops.placeholder."an_archive/ao3_session"}
        ARCHIVE_CONTACT=${config.sops.placeholder."an_archive/archive_contact"}
        AO3_MIN_INTERVAL_MS=500
        HOST=${tailnetAddress}
        PORT=${toString cfg.port}
      '';
      restartUnits = [ "an-archive-of-your-own.service" ];
    };

    # --------------------------------------------------------------------------
    # SERVICE
    # Binds the tailnet address, so it needs tailscaled up and the address
    # assigned before it starts. Only db/ and logs/ are writable.
    # --------------------------------------------------------------------------

    # logs/ is gitignored, so a fresh clone lacks it. The app's sandbox needs
    # the path to exist before any of the app unit's commands can run.
    systemd.services.an-archive-logs = {
      description = "Create the log directory of an-archive-of-your-own";
      after = [ "checkout-an-archive-of-your-own.service" ];
      requires = [ "checkout-an-archive-of-your-own.service" ];
      serviceConfig = {
        Type = "oneshot";
        User = cfg.user;
        Group = user.group;
        ExecStart = "${pkgs.coreutils}/bin/install -d ${cfg.directory}/logs";
      };
    };

    systemd.services.an-archive-of-your-own = {
      description = "an-archive-of-your-own: the archive web app, over Tailscale";
      documentation = [ "https://github.com/j-ameswong/an-archive-of-your-own" ];
      after = [
        "tailscaled.service"
        "network-online.target"
        "checkout-an-archive-of-your-own.service"
        "an-archive-logs.service"
      ];
      wants = [ "network-online.target" ];
      requires = [
        "tailscaled.service"
        "checkout-an-archive-of-your-own.service"
        "an-archive-logs.service"
      ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "simple";
        User = cfg.user;
        Group = user.group;
        WorkingDirectory = cfg.directory;
        EnvironmentFile = config.sops.templates."an-archive.env".path;
        ExecStartPre = "${pkgs.coreutils}/bin/timeout 60 ${tailscale} wait";
        ExecStart = "${cfg.package}/bin/node server/server.js";
        Restart = "on-failure";
        RestartSec = 5;

        # Hardening. No MemoryDenyWriteExecute: V8's JIT needs W+X memory.
        ProtectSystem = "strict";
        ProtectHome = true;
        ReadWritePaths = [
          "${cfg.directory}/db"
          "${cfg.directory}/logs"
        ];
        UMask = "0027";
        NoNewPrivileges = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        ProtectControlGroups = true;
        ProtectClock = true;
        ProtectHostname = true;
        ProtectProc = "invisible";
        # AF_UNIX: `tailscale wait` talks to tailscaled's socket, and DNS goes
        # through nscd. AF_NETLINK: getaddrinfo's AI_ADDRCONFIG check.
        RestrictAddressFamilies = [
          "AF_UNIX"
          "AF_INET"
          "AF_INET6"
          "AF_NETLINK"
        ];
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        CapabilityBoundingSet = "";
        AmbientCapabilities = "";
        SystemCallArchitectures = "native";
        SystemCallFilter = [
          "@system-service"
          "~@privileged"
        ];
        SystemCallErrorNumber = "EPERM";
      };
    };

    # --------------------------------------------------------------------------
    # FIREWALL CONFIGURATION
    # --------------------------------------------------------------------------

    networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
      cfg.port
    ];
  };
}
