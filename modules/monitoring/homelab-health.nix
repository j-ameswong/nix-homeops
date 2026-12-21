{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.fleet.monitoring.homelabHealth;

  bashArray = name: values: "${name}=(${concatMapStringsSep " " escapeShellArg values})";

  # The check lists, prepended to the script as shell variables.
  settings = concatStringsSep "\n" [
    (bashArray "units" cfg.units)
    (bashArray "warn_only" cfg.warnOnlyUnits)
    (bashArray "containers" cfg.containers)
    (bashArray "http_names" (map (check: check.name) cfg.httpChecks))
    (bashArray "http_urls" (map (check: check.url) cfg.httpChecks))
    (bashArray "disk_paths" cfg.diskPaths)
    "disk_max_percent=${toString cfg.diskMaxPercent}"
    "max_system_age_days=${toString cfg.maxSystemAgeDays}"
    "check_backups=${boolToString cfg.checkBackups}"
    "backup_dir=${escapeShellArg cfg.backupDirectory}"
    "backup_max_age_hours=${toString cfg.backupMaxAgeHours}"
    "ntfy_url=${escapeShellArg cfg.ntfyUrl}"
  ];

  homelabHealth = pkgs.writeShellApplication {
    name = "homelab-health";
    runtimeInputs = [
      config.systemd.package
      config.virtualisation.docker.package
      config.services.tailscale.package
      pkgs.coreutils
      pkgs.curl
      pkgs.findutils
      pkgs.gnugrep
      pkgs.gnused
      pkgs.jq
    ];
    inheritPath = false;
    # Without errexit: one failing check must not stop the others.
    bashOptions = [
      "nounset"
      "pipefail"
    ];
    text = settings + "\n\n" + builtins.readFile ./homelab-health.sh;
  };
in
{
  # ============================================================================
  # MODULE OPTIONS
  # ============================================================================

  options.fleet.monitoring.homelabHealth = {
    enable = mkEnableOption "the homelab health check: units, containers, HTTP probes, disk and backups, with ntfy alerts";

    package = mkOption {
      type = types.package;
      default = homelabHealth;
      defaultText = literalMD "a `writeShellApplication` built from the check lists";
      readOnly = true;
      description = "The generated `homelab-health` script, also on the system PATH.";
    };

    interval = mkOption {
      type = types.str;
      default = "5min";
      description = "How often the timer runs the check, after the first run 3 minutes after boot.";
    };

    ntfyUrl = mkOption {
      type = types.str;
      default = "http://127.0.0.1:8080";
      description = ''
        ntfy server for alerts; by default the fic stack's. The topic comes
        from the `monitoring/ntfy_topic` secret.
      '';
    };

    tailnetFqdn = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "homelab.example.ts.net";
      description = ''
        The host's MagicDNS name, for HTTP probes of Funnel routes
        (`https://<fqdn>:<port>/...`). Not used by the module itself.
      '';
    };

    units = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [
        "docker.service"
        "fic-watch.timer"
      ];
      description = "Units that must be active. Any other failed unit also fails the check, unless it is in `warnOnlyUnits`.";
    };

    warnOnlyUnits = mkOption {
      type = types.listOf types.str;
      default = [ "fic-watch.service" ];
      description = ''
        Units whose failure is a warning and never alerts. fic-watch polls AO3
        hourly and fails whenever AO3 is down; the next good poll clears it.
      '';
    };

    containers = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Docker containers that must be running, and healthy if they have a health check.";
    };

    httpChecks = mkOption {
      type = types.listOf (
        types.submodule {
          options = {
            name = mkOption {
              type = types.str;
              description = "Name used in the report and alerts.";
            };

            url = mkOption {
              type = types.str;
              description = "URL that must answer HTTP 200 within 10 seconds.";
            };
          };
        }
      );
      default = [ ];
      description = "HTTP probes.";
    };

    diskPaths = mkOption {
      type = types.listOf types.str;
      default = [
        "/"
        "/boot"
      ];
      description = "Mount points whose usage is checked.";
    };

    diskMaxPercent = mkOption {
      type = types.ints.between 1 100;
      default = 85;
      description = "Disk usage, in percent, at which a path fails.";
    };

    maxSystemAgeDays = mkOption {
      type = types.ints.positive;
      default = 30;
      description = ''
        Warn when the newest system generation is older than this: long gaps
        between deploys make the eventual nixpkgs update riskier.
      '';
    };

    checkBackups = mkOption {
      type = types.bool;
      default = false;
      description = "Whether to fail when the newest complete backup in `backupDirectory` is too old.";
    };

    backupDirectory = mkOption {
      type = types.str;
      default = "/var/backups/homelab";
      description = "Holds one `20*` directory per backup run; runs with a `FAILED` marker are ignored.";
    };

    backupMaxAgeHours = mkOption {
      type = types.ints.positive;
      default = 36;
      description = "Age, in hours, at which the newest complete backup fails the check.";
    };
  };

  # ============================================================================
  # MODULE IMPLEMENTATION
  # ============================================================================

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.containers == [ ] || config.virtualisation.docker.enable;
        message = "fleet.monitoring.homelabHealth.containers needs Docker.";
      }
    ];

    environment.systemPackages = [ cfg.package ];

    # --------------------------------------------------------------------------
    # SECRETS
    # --------------------------------------------------------------------------

    sops.secrets."monitoring/ntfy_topic" = { };

    sops.templates."homelab-health.env".content = ''
      NTFY_TOPIC=${config.sops.placeholder."monitoring/ntfy_topic"}
    '';

    # --------------------------------------------------------------------------
    # SERVICE AND TIMER
    # Runs as root: it reads every unit, the Docker socket and the backups.
    # Alert state is /var/lib/homelab-health/failing.
    # --------------------------------------------------------------------------

    systemd.services.homelab-health = {
      description = "Check every service on this host and alert on changes";
      serviceConfig = {
        Type = "oneshot";
        EnvironmentFile = config.sops.templates."homelab-health.env".path;
        StateDirectory = "homelab-health";
        ExecStart = "${cfg.package}/bin/homelab-health --notify";
        TimeoutStartSec = "5min";
        PrivateTmp = true;
        ProtectHome = true;
        NoNewPrivileges = true;
      };
    };

    systemd.timers.homelab-health = {
      description = "Run the homelab health check every ${cfg.interval}";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "3min";
        OnUnitActiveSec = cfg.interval;
        AccuracySec = "30s";
      };
    };
  };
}
