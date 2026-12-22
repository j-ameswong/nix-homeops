{ pkgsUnstable, ... }:

{
  # ============================================================================
  # IMPORTS
  # ============================================================================

  imports = [
    ../common.nix
    ./hardware-configuration.nix
    ../../modules/apps/checkouts.nix
    ../../modules/desktop/hyprland.nix
    ../../modules/editors/neovim.nix
  ];

  # ============================================================================
  # HOST IDENTIFICATION
  # ThinkPad T480 (second laptop): a practice host for the NixOS fleet.
  # ============================================================================

  networking.hostName = "t480-nixos";

  # ============================================================================
  # BOOTLOADER
  # ============================================================================

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # ============================================================================
  # DESKTOP AND EDITOR
  # Configs come from the archdots and nvim-dotfiles checkouts on the host.
  # ============================================================================

  fleet.desktop.hyprland.enable = true;

  fleet.editors.neovim = {
    enable = true;
    # The config targets Neovim 0.13 (lua/config/compat.lua); 26.11 has 0.12.
    package = pkgsUnstable.neovim;
  };

  home-manager.users.contessa.home.stateVersion = "26.11";

  # ============================================================================
  # SYSTEM
  # ============================================================================

  system.stateVersion = "26.11";
}
