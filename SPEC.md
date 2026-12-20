# Overarching Plan
A centralized place to manage my homelabs and workstations.

Currently my "fleet" is connected to my personal tailnet, and consists of:
- **[homelab](https://github.com/j-ameswong/homelab-optiplex)**: Dell OptiPlex 9020M running personal apps and scheduled jobs 
- **[homelab-pro](https://github.com/j-ameswong/homelab-evo-x2)**: AI server with 128GB of unified memory
- **[arch](https://github.com/j-ameswong/archdots)**: my primary workstation
- **arch-t480**: my second laptop for on-the-go work

> Relevant config repos: [nix-config](https://github.com/j-ameswong/nix-config), [nvim-dotfiles](https://github.com/j-ameswong/nvim-dotfiles)

The plan is to migrate these over to NixOS from Ansible, and store their configurations in this repo.

Use [this template](https://github.com/logandonley/fleet) as a base.

## Implementation Details
Other than Nix/NixOS, companion tools I would need to get everything up and running include:
- Home Manager
- sops-nix for secret management
- colmena for deployment
- Prometheus and Grafana for reporting/monitoring

> MVP: Getting **homelab** up and running with my currently running apps and jobs ported over successfully

Stretch goals:
- Stop using Supabase for [assign-me](https://github.com/j-ameswong/assign-me), self-host the database
- Self-served fleet management GUI
