# nix-homeops

NixOS configuration for my homelabs and workstations, deployed with Colmena over Tailscale.
[SPEC.md](SPEC.md) has the plan. [AGENTS.md](AGENTS.md) describes the layout, rules and commands.

Started from Logan Donley's [fleet](https://github.com/logandonley/fleet) template.

```sh
direnv allow                      # dev shell from devenv.nix: colmena, sops, age
colmena apply --on homelab        # deploy
```
