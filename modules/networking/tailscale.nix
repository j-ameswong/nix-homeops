{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.fleet.networking.tailscale;
  tailscale = "${config.services.tailscale.package}/bin/tailscale";

  # Funnel routes are added one at a time with `--bg`, never with
  # `tailscale funnel reset`, so a route set by hand on the host survives.
  mkFunnelUnit = name: route: {
    name = "tailscale-funnel-${name}";
    value = {
      description = "Tailscale Funnel :${toString route.httpsPort} -> ${route.target}";
      after = [ "tailscaled.service" ];
      requires = [ "tailscaled.service" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStartPre = "${pkgs.coreutils}/bin/timeout 120 ${tailscale} wait";
        ExecStart = "${tailscale} funnel --bg --https=${toString route.httpsPort} ${route.target}";
        ExecStop = "${tailscale} funnel --https=${toString route.httpsPort} off";
        Restart = "on-failure";
        RestartSec = 30;
      };
    };
  };
in
{
  # ============================================================================
  # MODULE OPTIONS
  # ============================================================================

  options.fleet.networking.tailscale = {
    enable = mkEnableOption "Tailscale, restarted whenever it exits";

    address = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "100.64.0.1";
      description = ''
        The host's Tailscale IPv4 address. Services that bind the tailnet only
        publish their ports on it. It stays the same as long as
        /var/lib/tailscale is kept; re-enrolling the node assigns a new one.
      '';
    };

    funnel.routes = mkOption {
      type = types.attrsOf (
        types.submodule {
          options = {
            httpsPort = mkOption {
              type = types.enum [
                443
                8443
                10000
              ];
              description = "Public HTTPS port. Funnel allows only 443, 8443 and 10000.";
            };

            target = mkOption {
              type = types.str;
              example = "http://127.0.0.1:3001";
              description = "Local URL the route proxies to.";
            };
          };
        }
      );
      default = { };
      description = "Public routes through Tailscale Funnel, one systemd unit each.";
    };
  };

  # ============================================================================
  # MODULE IMPLEMENTATION
  # ============================================================================

  config = mkIf cfg.enable {
    services.tailscale.enable = true;

    # --------------------------------------------------------------------------
    # TAILSCALED AND FUNNEL UNITS
    # Every tailnet-bound service depends on tailscaled, so restart it on any
    # exit and never give up after repeated failures. Each Funnel route is its
    # own oneshot unit (mkFunnelUnit).
    # --------------------------------------------------------------------------

    systemd.services = {
      tailscaled = {
        unitConfig.StartLimitIntervalSec = 0;
        serviceConfig = {
          Restart = mkForce "always";
          RestartSec = 5;
        };
      };
    }
    // mapAttrs' mkFunnelUnit cfg.funnel.routes;
  };
}
