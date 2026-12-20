{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.fleet.apps.checkouts;

  # Clones the repo once, if the directory is missing. Never pulls: updating a
  # checkout is a deliberate step (git pull, then restart the app's unit).
  mkCheckoutUnit = name: checkout: {
    name = "checkout-${name}";
    value = {
      description = "Clone ${checkout.url} into ${checkout.directory}";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      unitConfig.ConditionPathExists = "!${checkout.directory}";
      path = [
        pkgs.git
        pkgs.openssh
      ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        User = checkout.user;
        ExecStart = "${pkgs.git}/bin/git clone --branch ${checkout.ref} ${checkout.url} ${checkout.directory}";
      };
    };
  };
in
{
  # ============================================================================
  # MODULE OPTIONS
  # ============================================================================

  options.fleet.apps.checkouts = mkOption {
    type = types.attrsOf (
      types.submodule {
        options = {
          url = mkOption {
            type = types.str;
            example = "git@github.com:owner/repo.git";
            description = "Clone URL. SSH URLs use the user's own SSH key.";
          };

          directory = mkOption {
            type = types.str;
            description = "Where the checkout lives. Its parent must exist and be writable by `user`.";
          };

          ref = mkOption {
            type = types.str;
            default = "main";
            description = "Branch or tag to clone.";
          };

          user = mkOption {
            type = types.str;
            default = "contessa";
            description = "User that owns the checkout.";
          };
        };
      }
    );
    default = { };
    description = ''
      Source checkouts apps build or run from. Each gets a
      checkout-<name>.service that clones it on a fresh host; app units order
      themselves after it.
    '';
  };

  # ============================================================================
  # MODULE IMPLEMENTATION
  # ============================================================================

  config = mkIf (cfg != { }) {
    systemd.services = mapAttrs' mkCheckoutUnit cfg;

    # Private clones go over SSH; pin GitHub's host key instead of trusting on
    # first use.
    programs.ssh.knownHosts."github.com".publicKey =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";
  };
}
