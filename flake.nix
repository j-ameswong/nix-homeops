{
  # ============================================================================
  # FLAKE INPUTS
  # ============================================================================

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

    # For the few packages a host needs newer than the release has.
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";

    # Keep this tag in step with the colmena CLI from devenv.nix (0.6.0).
    colmena = {
      url = "github:zhaofengli/colmena/v0.6.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    home-manager = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  # ============================================================================
  # FLAKE OUTPUTS
  # ============================================================================

  outputs =
    {
      nixpkgs,
      nixpkgs-unstable,
      colmena,
      home-manager,
      sops-nix,
      ...
    }:
    let
      hosts = import ./hosts.nix;

      mkNode = name: host: {
        deployment = {
          targetHost = host.address;
          targetUser = host.user;
          tags = host.tags;
        };

        imports = [ ./hosts/${name}/configuration.nix ];
      };
    in
    {
      colmenaHive = colmena.lib.makeHive (
        {
          meta = {
            nixpkgs = import nixpkgs { system = "x86_64-linux"; };

            # Modules take it as an argument, next to pkgs.
            specialArgs.pkgsUnstable = import nixpkgs-unstable { system = "x86_64-linux"; };
          };

          defaults = {
            imports = [
              home-manager.nixosModules.home-manager
              sops-nix.nixosModules.sops
            ];
          };
        }
        // builtins.mapAttrs mkNode hosts
      );
    };
}
