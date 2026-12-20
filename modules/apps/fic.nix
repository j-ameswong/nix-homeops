{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.fleet.apps.fic;

  tailnetAddress = config.fleet.networking.tailscale.address;
  user = config.users.users.${cfg.user};
  group = config.users.groups.${user.group};

  # Not secret: paths, ids and the tailnet address. The compose file refuses
  # to start without them. Passing --env-file stops compose from reading the
  # deploy/.env left in the checkout.
  envFile = pkgs.writeText "fic.env" ''
    FIC_DATA=${cfg.dataDir}
    WATCHER_SRC=${cfg.watcherDir}
    TAILNET_IP=${tailnetAddress}
    FIC_UID=${toString user.uid}
    FIC_GID=${toString group.gid}
    TZ=${config.time.timeZone}
  '';

  compose = concatStringsSep " " [
    "${config.virtualisation.docker.package}/bin/docker compose"
    "--project-name fic"
    "--project-directory ${cfg.archiveDir}/deploy"
    "--file ${cfg.archiveDir}/deploy/docker-compose.yml"
    "--env-file ${envFile}"
  ];

  checkoutUnits = [
    "checkout-archive-of-your-own.service"
    "checkout-ao3-watcher.service"
  ];

  # A long-running compose service. Wants (not Requires) docker and
  # tailscaled, so a restart of either does not run `compose down`: the
  # containers' own restart policy and Docker's live-restore keep them up.
  mkServiceUnit = service: description: {
    inherit description;
    after = [
      "docker.service"
      "tailscaled.service"
      "network-online.target"
    ]
    ++ checkoutUnits;
    wants = [
      "docker.service"
      "tailscaled.service"
      "network-online.target"
    ];
    requires = checkoutUnits;
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${compose} up -d --build ${service}";
      ExecStop = "${compose} down ${service}";
      TimeoutStartSec = "10min";
    };
  };

  # A `compose run --rm` job, started by its timer. Polite to AO3: low
  # priority, idle I/O, and the timers below jitter away from the hour.
  mkJobUnit = description: commands: timeout: {
    inherit description;
    after = [ "docker.service" ] ++ checkoutUnits;
    requires = [ "docker.service" ] ++ checkoutUnits;
    serviceConfig = {
      Type = "oneshot";
      ExecStart = map (job: "${compose} run --rm ${job}") commands;
      TimeoutStartSec = timeout;
      Nice = 10;
      IOSchedulingClass = "idle";
    };
  };
in
{
  # ============================================================================
  # MODULE OPTIONS
  # ============================================================================

  options.fleet.apps.fic = {
    enable = mkEnableOption "the fic stack: ficarchive, the ficdb rules UI, ntfy and the AO3 jobs";

    archiveDir = mkOption {
      type = types.str;
      default = "/srv/src/archive-of-your-own";
      description = "Checkout of archive-of-your-own (private). Holds deploy/docker-compose.yml.";
    };

    watcherDir = mkOption {
      type = types.str;
      default = "/srv/src/ao3-watcher";
      description = "Checkout of ao3-watcher (private), mounted read-only into the containers.";
    };

    dataDir = mkOption {
      type = types.str;
      default = "/srv/fic";
      description = ''
        Bind-mounted at /data. archive.sqlite3 here is irreplaceable reading
        state; ficdb.sqlite3 holds the watcher's ntfy topic in its settings.
      '';
    };

    user = mkOption {
      type = types.str;
      default = "contessa";
      description = "Owns the checkouts and the data directory; the containers run as its uid and gid.";
    };
  };

  # ============================================================================
  # MODULE IMPLEMENTATION
  # ============================================================================

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = config.fleet.virtualisation.docker.enable;
        message = "fleet.apps.fic needs fleet.virtualisation.docker.enable.";
      }
      {
        assertion = tailnetAddress != null;
        message = "fleet.apps.fic publishes on the tailnet: set fleet.networking.tailscale.address.";
      }
    ];

    # --------------------------------------------------------------------------
    # CHECKOUTS AND DATA
    # --------------------------------------------------------------------------

    fleet.apps.checkouts = {
      archive-of-your-own = {
        url = "git@github.com:j-ameswong/archive-of-your-own.git";
        directory = cfg.archiveDir;
        inherit (cfg) user;
      };
      ao3-watcher = {
        url = "git@github.com:j-ameswong/ao3-watcher.git";
        directory = cfg.watcherDir;
        inherit (cfg) user;
      };
    };

    systemd.tmpfiles.settings."10-fic" = {
      ${dirOf cfg.archiveDir}.d = {
        inherit (cfg) user;
        group = user.group;
        mode = "0755";
      };
      ${cfg.dataDir}.d = {
        inherit (cfg) user;
        group = user.group;
        mode = "0755";
      };
    };

    # --------------------------------------------------------------------------
    # SERVICES
    # archive: the reading archive, <tailnet>:8000
    # rules:   the ficdb rules UI, host network, binds <tailnet>:8765 itself
    # ntfy:    where fic-watch delivers, <tailnet>:8080 and 127.0.0.1:8080
    # --------------------------------------------------------------------------

    systemd.services = {
      fic-archive = mkServiceUnit "archive" "ficarchive: the reading archive, over Tailscale";
      fic-rules = mkServiceUnit "rules" "ficdb: the rules UI, over Tailscale";
      fic-ntfy = mkServiceUnit "ntfy" "ntfy: where the feed watcher delivers its matches";

      # --------------------------------------------------------------------------
      # JOBS
      # refresh: adopt what the phone added, enrich it, fold it into the archive
      # watch:   poll AO3 tag feeds and deliver matches to ntfy
      # --------------------------------------------------------------------------

      fic-refresh = mkJobUnit "ficarchive: adopt, enrich and rebuild the archive" [
        "adopt"
        "fold"
      ] "2h";
      fic-watch = mkJobUnit "ao3-watcher: poll AO3 tag feeds, score, deliver matches" [ "watch" ] "15min";
    };

    systemd.timers = {
      fic-refresh = {
        description = "Nightly ficarchive refresh";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "*-*-* 04:00:00";
          RandomizedDelaySec = "30min";
          AccuracySec = "1min";
          Persistent = true;
        };
      };
      fic-watch = {
        description = "Hourly ao3-watcher feed poll";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "hourly";
          RandomizedDelaySec = "10min";
          AccuracySec = "1min";
          Persistent = true;
        };
      };
    };

    # --------------------------------------------------------------------------
    # FIREWALL CONFIGURATION
    # --------------------------------------------------------------------------

    # Tailnet only: none of these has auth, the tailnet is the boundary.
    networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
      8000
      8080
      8765
    ];
  };
}
