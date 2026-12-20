{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.fleet.virtualisation.docker;
in
{
  # ============================================================================
  # MODULE OPTIONS
  # ============================================================================

  options.fleet.virtualisation.docker = {
    enable = mkEnableOption "Docker, started after Tailscale and restarted whenever it exits";

    users = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Users added to the docker group (root-equivalent).";
    };
  };

  # ============================================================================
  # MODULE IMPLEMENTATION
  # ============================================================================

  config = mkIf cfg.enable {
    # --------------------------------------------------------------------------
    # DAEMON
    # --------------------------------------------------------------------------

    virtualisation.docker = {
      enable = true;
      enableOnBoot = true;
      # Containers keep running while dockerd restarts or is upgraded.
      liveRestore = true;
      daemon.settings = {
        log-driver = "json-file";
        log-opts = {
          max-size = "10m";
          max-file = "3";
        };
      };
      autoPrune = {
        enable = true;
        dates = "weekly";
      };
    };

    users.groups.docker.members = cfg.users;

    # --------------------------------------------------------------------------
    # ORDERING AND RESTARTS
    # Containers publish ports on the tailnet address, which exists only once
    # tailscaled is connected. dockerd waits for it (up to 60s, then starts
    # anyway) so restart-policy containers can bind at boot. Wants, not
    # Requires: a tailscaled restart must not take Docker down with it.
    # --------------------------------------------------------------------------

    systemd.services.docker = {
      after = [ "tailscaled.service" ];
      wants = [ "tailscaled.service" ];
      unitConfig.StartLimitIntervalSec = 0;
      serviceConfig = {
        ExecStartPre = [
          "-${pkgs.coreutils}/bin/timeout 60 ${config.services.tailscale.package}/bin/tailscale wait"
        ];
        Restart = mkForce "always";
        RestartSec = 5;
      };
    };
  };
}
