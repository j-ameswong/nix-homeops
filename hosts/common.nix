{
  pkgs,
  ...
}:
{
  # ============================================================================
  # IMPORTS
  # ============================================================================

  imports = [
    ../modules/monitoring/node-exporter.nix
    ../modules/networking/tailscale.nix
  ];

  # ============================================================================
  # NIX CONFIGURATION
  # ============================================================================

  nix = {
    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      auto-optimise-store = true;
      trusted-users = [ "@wheel" ];
    };
    gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 30d";
    };
  };

  nixpkgs.config.allowUnfree = true;

  # ============================================================================
  # USER MANAGEMENT
  # ============================================================================

  users.users.contessa = {
    isNormalUser = true;
    uid = 1000;
    extraGroups = [
      "networkmanager"
      "wheel"
    ];

    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDY/0Mr39GRo9Vx2xLsByL0z+wqZiP9HCsJ21zWqj40Y contessa@arch"
    ];
  };

  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
  };

  # ============================================================================
  # SECURITY
  # ============================================================================

  security.sudo.wheelNeedsPassword = false;

  # ============================================================================
  # NETWORKING
  # ============================================================================

  # Only SSH is open on every interface. Services open ports on the tailnet interface only.
  networking.networkmanager.enable = true;
  networking.firewall.enable = true;
  networking.firewall.allowedTCPPorts = [ 22 ];

  fleet.networking.tailscale.enable = true;

  # ============================================================================
  # SERVICES
  # ============================================================================

  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
    };
  };

  fleet.monitoring.nodeExporter.enable = true;

  # ============================================================================
  # PACKAGES
  # ============================================================================

  environment.systemPackages = with pkgs; [
    neovim
    vim
    git
    wget
  ];

  # ============================================================================
  # LOCALIZATION
  # ============================================================================

  time.timeZone = "Europe/London";
  i18n.defaultLocale = "en_US.UTF-8";
}
