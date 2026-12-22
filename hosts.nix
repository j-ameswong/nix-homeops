# ============================================================================
# FLEET HOST DEFINITIONS
# Single source of truth for every host colmena deploys to. Each entry needs a
# matching hosts/<name>/configuration.nix.
# ============================================================================

{
  homelab = {
    # Tailscale MagicDNS name; nothing but SSH listens on the LAN.
    address = "homelab";
    user = "contessa";
    tags = [ "homelab" ];
  };

  t480-nixos = {
    address = "t480-nixos";
    user = "contessa";
    tags = [ "laptop" ];
  };
}
