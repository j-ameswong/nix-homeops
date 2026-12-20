{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.fleet.jobs.profileUpdate;

  stateDirectory = "/var/lib/profile-update";
in
{
  # ============================================================================
  # MODULE OPTIONS
  # ============================================================================

  options.fleet.jobs.profileUpdate = {
    enable = mkEnableOption "the GitHub profile README refresh, pushed with a deploy key";

    package = mkOption {
      type = types.package;
      default = pkgs.callPackage ../../pkgs/profile-update.nix {
        docker-client = config.virtualisation.docker.package;
        tailscale = config.services.tailscale.package;
      };
      defaultText = literalExpression "pkgs.callPackage ../../pkgs/profile-update.nix { ... }";
      description = "The packaged homelab-update.sh and homelab-stats.sh.";
    };

    user = mkOption {
      type = types.str;
      default = "contessa";
      description = ''
        User the job runs as. It must be in the docker group: the stats script
        counts containers with `docker ps`.
      '';
    };

    onCalendar = mkOption {
      type = types.str;
      default = "*-*-* 00/6:17:00 UTC";
      description = "When the job runs (systemd.time OnCalendar).";
    };
  };

  # ============================================================================
  # MODULE IMPLEMENTATION
  # ============================================================================

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion =
          config.fleet.virtualisation.docker.enable
          && elem cfg.user config.fleet.virtualisation.docker.users;
        message = "fleet.jobs.profileUpdate runs `docker ps`: add ${cfg.user} to fleet.virtualisation.docker.users.";
      }
    ];

    # --------------------------------------------------------------------------
    # SECRETS
    # The deploy key (write access to j-ameswong/j-ameswong only) stays
    # root-owned and reaches the unit through LoadCredential. GITHUB_TOKEN only
    # raises the GitHub API rate limit.
    # --------------------------------------------------------------------------

    sops.secrets."profile_update/deploy_key" = { };
    sops.secrets."profile_update/github_token" = { };

    sops.templates."profile-update.env".content = ''
      GITHUB_TOKEN=${config.sops.placeholder."profile_update/github_token"}
    '';

    # The push goes over SSH; pin GitHub's host key (same value as checkouts.nix).
    programs.ssh.knownHosts."github.com".publicKey =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";

    # --------------------------------------------------------------------------
    # SERVICE
    # Works in its own clone at /var/lib/profile-update/repo, hard-reset to
    # origin/main on every run, and pushes as homelab[bot].
    # --------------------------------------------------------------------------

    systemd.services.profile-update = {
      description = "Refresh the GitHub profile README and push it";
      after = [
        "network-online.target"
        "docker.service"
        "tailscaled.service"
      ];
      wants = [ "network-online.target" ];
      environment = {
        PYTHONDONTWRITEBYTECODE = "1";
        # /home is hidden (ProtectHome), so git and ssh get the state dir as home.
        HOME = stateDirectory;
        # git runs this through sh, which expands $CREDENTIALS_DIRECTORY.
        GIT_SSH_COMMAND = concatStringsSep " " [
          "ssh -i \"$CREDENTIALS_DIRECTORY/deploy_key\""
          "-o IdentitiesOnly=yes"
          "-o StrictHostKeyChecking=yes"
        ];
      };
      serviceConfig = {
        Type = "oneshot";
        User = cfg.user;
        EnvironmentFile = config.sops.templates."profile-update.env".path;
        LoadCredential = "deploy_key:${config.sops.secrets."profile_update/deploy_key".path}";
        StateDirectory = "profile-update";
        ExecStart = getExe cfg.package;
        TimeoutStartSec = "10min";

        # Hardening: outbound HTTPS/SSH, the docker and tailscale sockets, and
        # write access only to the state directory.
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectControlGroups = true;
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
        RestrictRealtime = true;
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        SystemCallArchitectures = "native";
      };
    };

    systemd.timers.profile-update = {
      description = "Refresh the GitHub profile README every 6 hours";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = cfg.onCalendar;
        # Run a missed slot at boot if the host was off.
        Persistent = true;
        RandomizedDelaySec = "2min";
      };
    };
  };
}
