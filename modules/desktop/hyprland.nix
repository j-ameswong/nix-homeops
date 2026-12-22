{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.fleet.desktop.hyprland;

  home = config.users.users.${cfg.user}.home;
in
{
  # ============================================================================
  # MODULE OPTIONS
  # ============================================================================

  options.fleet.desktop.hyprland = {
    enable = mkEnableOption "a Hyprland desktop configured from the archdots repo";

    user = mkOption {
      type = types.str;
      default = "contessa";
      description = "User the desktop and its dotfiles are set up for.";
    };

    dotfiles = {
      url = mkOption {
        type = types.str;
        default = "https://github.com/j-ameswong/archdots.git";
        description = "archdots repo. Its config directories are linked into ~/.config.";
      };

      ref = mkOption {
        type = types.str;
        default = "master";
        description = "Branch to clone.";
      };

      directory = mkOption {
        type = types.str;
        default = "${home}/Documents/Archdots/archdots";
        defaultText = literalExpression ''"''${home}/Documents/Archdots/archdots"'';
        description = ''
          Where the archdots checkout lives. The ~/.config links point into it,
          so edits there apply at once and can be committed from the host.
        '';
      };

      configDirs = mkOption {
        type = types.listOf types.str;
        default = [
          "hypr"
          "fuzzel"
          "kitty"
          "mako"
          "waybar"
          "wlogout"
          "yazi"
        ];
        description = "Directories of the checkout linked to ~/.config/<name>.";
      };
    };
  };

  # ============================================================================
  # MODULE IMPLEMENTATION
  # ============================================================================

  config = mkIf cfg.enable {
    # --------------------------------------------------------------------------
    # DOTFILES
    # Cloned once and never pulled; update with git pull in the checkout.
    # --------------------------------------------------------------------------

    fleet.apps.checkouts.archdots = {
      inherit (cfg.dotfiles) url ref directory;
      inherit (cfg) user;
    };

    systemd.services.checkout-archdots.wantedBy = [ "multi-user.target" ];

    home-manager.users.${cfg.user} =
      { config, ... }:
      {
        xdg.configFile = genAttrs cfg.dotfiles.configDirs (name: {
          source = config.lib.file.mkOutOfStoreSymlink "${cfg.dotfiles.directory}/${name}";
        });

        # Programs hyprland.lua, waybar and the hypr/ scripts call.
        home.packages = with pkgs; [
          kitty
          fuzzel
          mako
          waybar
          wlogout
          yazi
          awww
          cliphist
          wl-clipboard
          udiskie
          tailscale-systray
          hyprpolkitagent
          grim
          slurp
          brightnessctl
          playerctl
          libnotify
          jq
          socat
          fzf
          fd
          zoxide
          tmux
          chafa
          python3
        ];
      };

    # --------------------------------------------------------------------------
    # COMPOSITOR AND SESSION
    # --------------------------------------------------------------------------

    programs.hyprland.enable = true;
    # hyprlock needs its PAM service to unlock.
    programs.hyprlock.enable = true;

    services.displayManager.ly.enable = true;

    # hyprland.lua starts it with `systemctl --user start hyprpolkitagent`.
    systemd.packages = [ pkgs.hyprpolkitagent ];

    # --------------------------------------------------------------------------
    # HARDWARE AND DESKTOP SERVICES
    # --------------------------------------------------------------------------

    services.pipewire = {
      enable = true;
      alsa.enable = true;
      pulse.enable = true;
      wireplumber.enable = true;
    };
    security.rtkit.enable = true;

    hardware.bluetooth.enable = true;
    services.udisks2.enable = true;

    # --------------------------------------------------------------------------
    # FONTS
    # --------------------------------------------------------------------------

    fonts.packages = with pkgs; [
      nerd-fonts.commit-mono
      cantarell-fonts
      noto-fonts
      noto-fonts-color-emoji
    ];
    fonts.fontconfig.defaultFonts.monospace = [ "CommitMono Nerd Font" ];
  };
}
