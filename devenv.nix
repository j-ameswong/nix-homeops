{ pkgs, ... }:

{
  packages = with pkgs; [
    uv # runs the mcp-nixos server in .mcp.json
    colmena
    sops
    age
    ssh-to-age
  ];
}
