{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.fleet.editors.neovim;

  home = config.users.users.${cfg.user}.home;
in
{
  # ============================================================================
  # MODULE OPTIONS
  # ============================================================================

  options.fleet.editors.neovim = {
    enable = mkEnableOption "Neovim with the nvim-dotfiles config";

    user = mkOption {
      type = types.str;
      default = "contessa";
      description = "User the config is cloned for.";
    };

    package = mkOption {
      type = types.package;
      default = pkgs.neovim;
      defaultText = literalExpression "pkgs.neovim";
      description = "Neovim for the user. It comes before the system neovim on PATH.";
    };

    dotfiles = {
      url = mkOption {
        type = types.str;
        default = "https://github.com/j-ameswong/nvim-dotfiles.git";
        description = "Config repo, cloned straight into ~/.config/nvim.";
      };

      ref = mkOption {
        type = types.str;
        default = "master";
        description = "Branch to clone.";
      };
    };
  };

  # ============================================================================
  # MODULE IMPLEMENTATION
  # ============================================================================

  config = mkIf cfg.enable {
    # --------------------------------------------------------------------------
    # CONFIG
    # A plain checkout, not a store path: lazy.nvim rewrites lazy-lock.json and
    # :PluginToggle edits the plugin specs. Cloned once and never pulled.
    # --------------------------------------------------------------------------

    fleet.apps.checkouts.nvim-dotfiles = {
      inherit (cfg.dotfiles) url ref;
      inherit (cfg) user;
      directory = "${home}/.config/nvim";
    };

    systemd.services.checkout-nvim-dotfiles.wantedBy = [ "multi-user.target" ];

    # --------------------------------------------------------------------------
    # TOOLS
    # lazy.nvim, nvim-treesitter (main branch), luarocks.nvim, mason, fzf-lua
    # and image.nvim install or call these at runtime.
    # --------------------------------------------------------------------------

    home-manager.users.${cfg.user}.home = {
      packages = with pkgs; [
        cfg.package
        git
        gcc
        gnumake
        tree-sitter
        unzip
        curl
        wget
        gzip
        gnutar
        nodejs
        python3
        lua5_1
        luarocks
        ripgrep
        fd
        fzf
        imagemagick
        wl-clipboard
      ];

      sessionVariables.EDITOR = "nvim";
    };

    # Mason downloads prebuilt, dynamically linked servers (lua_ls, jdtls's
    # launcher, ...), which need a loader at the usual FHS path.
    programs.nix-ld.enable = true;
  };
}
