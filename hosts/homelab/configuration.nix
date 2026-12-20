{ ... }:

{
  # ============================================================================
  # IMPORTS
  # ============================================================================

  imports = [
    ../common.nix
    ./hardware-configuration.nix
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
  # SYSTEM
  # ============================================================================

  system.stateVersion = "26.11";
}
