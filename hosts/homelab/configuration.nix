{ ... }:

{
  # ============================================================================
  # IMPORTS
  # ============================================================================

  imports = [
    ../common.nix
    ./hardware-configuration.nix
    ../../modules/virtualisation/docker.nix
    ../../modules/apps/checkouts.nix
    ../../modules/apps/fic.nix
    ../../modules/apps/watchdawg.nix
    ../../modules/apps/assessment-demo.nix
  ];

  # ============================================================================
  # HOST IDENTIFICATION
  # Dell OptiPlex 9020M: personal apps, public demos via Tailscale Funnel, and
  # scheduled jobs. Ported from github.com/j-ameswong/homelab-optiplex.
  # ============================================================================

  networking.hostName = "homelab";

  # ============================================================================
  # BOOTLOADER
  # ============================================================================

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # ============================================================================
  # SECRETS
  # The host decrypts secrets/homelab.yaml with its age key at
  # /var/lib/sops-nix/key.txt (root, 0600). The key is not managed by Nix:
  # install it from the admin machine's backup at
  # ~/.config/sops/age/hosts/homelab.txt, e.g. with nixos-anywhere --extra-files.
  # ============================================================================

  sops.defaultSopsFile = ../../secrets/homelab.yaml;
  sops.age.keyFile = "/var/lib/sops-nix/key.txt";
  # Decrypt only with the key file, not the SSH host keys sops-nix uses by default.
  sops.age.sshKeyPaths = [ ];
  sops.gnupg.sshKeyPaths = [ ];

  # ============================================================================
  # NETWORKING
  # Tailnet-only services publish on this address. It is kept as long as
  # /var/lib/tailscale/tailscaled.state is carried over from the Arch install;
  # re-enrolling the node assigns a new one.
  # ============================================================================

  fleet.networking.tailscale.address = "100.86.149.18";

  # ============================================================================
  # CONTAINERS
  # Each compose app is wrapped in oneshot systemd units that run
  # `docker compose up` from the app's checkout under /srv/src. Docker waits
  # for tailscaled at boot, and both restart whenever they exit.
  # ============================================================================

  fleet.virtualisation.docker = {
    enable = true;
    users = [ "contessa" ];
  };

  fleet.apps.fic.enable = true;
  fleet.apps.watchdawg.enable = true;
  fleet.apps.assessmentDemo.enable = true;

  # ============================================================================
  # LOGGING
  # ============================================================================

  services.journald.settings.Journal.SystemMaxUse = "500M";

  # ============================================================================
  # SYSTEM
  # ============================================================================

  system.stateVersion = "26.11";
}
