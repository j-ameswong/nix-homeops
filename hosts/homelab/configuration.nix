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
  # SYSTEM
  # ============================================================================

  system.stateVersion = "26.11";
}
