# AGENTS.md

NixOS configuration for a small personal fleet on one Tailscale tailnet, deployed with Colmena.
Hosts are being migrated here from per-host Ansible repos. [SPEC.md](SPEC.md) has the plan and
the list of hosts.

## Status

The MVP is **`homelab`**, a Dell OptiPlex 9020M, ported from
[homelab-optiplex](https://github.com/j-ameswong/homelab-optiplex) (Ansible on Arch). That repo
is the reference for what has to exist here: its `README.md` lists the services and timers,
`docs/host.md` the hardware and network exposure, and `roles/` the actual setup.

`homelab` runs NixOS with every service from the Arch host: the base system (user, SSH, Tailscale,
firewall, node-exporter), Docker, the compose apps (fic stack, watchdawg, assessment demo), the
Node apps (an-archive-of-your-own, SnakeUp), profile-update, backups and the health check
([docs/non-docker-services-plan.md](docs/non-docker-services-plan.md)). assignme-db-ping was
dropped. SPEC.md has the install and restore checklist, with what is still open.

`t480-nixos` is a practice host: the second laptop (SPEC.md's `arch-t480`), running NixOS with
`common.nix`, a Hyprland desktop and Neovim, both configured from their dotfile repos. The other hosts in SPEC.md (`homelab-pro`, `arch`) are not started. Don't add
them unless asked.

## Layout

| Path | What it is |
|---|---|
| `flake.nix` | Inputs (nixpkgs `nixos-26.11`, nixpkgs-unstable, colmena, home-manager, sops-nix) and the `colmenaHive` output. Builds one node per entry in `hosts.nix`. Every node gets the home-manager and sops-nix NixOS modules, and a `pkgsUnstable` module argument for packages the release has too old. |
| `hosts.nix` | Inventory: `address` (Tailscale MagicDNS name), deploy `user`, and colmena `tags`. Each key must have a `hosts/<key>/` directory. |
| `hosts/common.nix` | Imported by every host: nix settings and gc, user `contessa`, SSH, Tailscale, firewall, node-exporter, locale. |
| `hosts/<name>/` | `configuration.nix` (imports `../common.nix` and whatever modules the host runs) and `hardware-configuration.nix`. |
| `modules/<domain>/<service>.nix` | Reusable modules exposing `fleet.<domain>.<service>` options. |
| `pkgs/<name>.nix` | Packages for apps built from their repos, pinned with `fetchFromGitHub` (bump `rev` and `hash` to update). Modules `callPackage` them. |
| `devenv.nix`, `.envrc` | Dev shell: colmena, sops, age, uv. The flake has no `devShells`; devenv is the only shell. |
| `.mcp.json` | The `mcp-nixos` server, for looking up packages and options. |

### Modules

| Module | Used by | Notes |
|---|---|---|
| `monitoring/node-exporter.nix` | every host, via `common.nix` | Port 9100 on the tailnet only. |
| `networking/tailscale.nix` | every host, via `common.nix` | tailscaled restarts always. `address` is the tailnet IP apps publish on; `funnel.routes` gives one oneshot unit per public route. |
| `virtualisation/docker.nix` | homelab | dockerd waits for `tailscale wait` at boot, restarts always, live-restore, log rotation. |
| `apps/checkouts.nix` | homelab, t480-nixos | `fleet.apps.checkouts.<name>` gives `checkout-<name>.service`, which clones a repo once if its directory is missing. Never pulls. |
| `apps/fic.nix`, `apps/watchdawg.nix`, `apps/assessment-demo.nix` | homelab | Compose projects under `/srv/src` (git checkouts, except watchdawg's copied `deploy/` directory), wrapped in oneshot units (`compose up -d` / `down`). The long-running units Want docker (and tailscaled, for fic and watchdawg) instead of Requiring them, so restarting either never runs `down`. Env files come from Nix (non-secret) or `sops.templates`. watchdawg's `databaseOnTailnet` publishes Postgres on the tailnet (:55432) and creates the `watchdawg_readonly` account. |
| `apps/an-archive.nix` | homelab | an-archive-of-your-own, run with nixpkgs Node from its checkout (no build step). Binds the tailnet address :6767; secrets from a sops template. Data in the checkout's `db/`. |
| `apps/snakeup.nix` | homelab | SnakeUp API from `pkgs/snakeup.nix` (`buildNpmPackage`, better-sqlite3 built from source). DynamicUser, data in `/var/lib/private/snakeup`, loopback only, public on Funnel :443. |
| `jobs/profile-update.nix` | homelab | Timer that refreshes the GitHub profile README (`pkgs/profile-update.nix`) and pushes with the sops deploy key. |
| `backup/databases.nix` | homelab | Nightly `homelab-backup`: sqlite `.backup` and `pg_dump` into `/var/backups/homelab`, 14 days kept. The host config lists the databases. No off-host copy yet. |
| `monitoring/homelab-health.nix` | homelab | `homelab-health` every 5 min: units, containers, HTTP probes, disk, backups. Alerts to the fic stack's ntfy on change. The host config lists the checks. |
| `desktop/hyprland.nix` | t480-nixos | Hyprland, ly, PipeWire, bluetooth and fonts. Clones [archdots](https://github.com/j-ameswong/archdots) to `~/Documents/Archdots/archdots` and links its `hypr`, `waybar`, `kitty`, etc. into `~/.config` with out-of-store symlinks, so edits on the host apply at once. Installs the programs the configs call. |
| `editors/neovim.nix` | t480-nixos | Clones [nvim-dotfiles](https://github.com/j-ameswong/nvim-dotfiles) straight into `~/.config/nvim` (lazy.nvim rewrites `lazy-lock.json`, so it can't be a store path) and installs the build tools plugins need. nix-ld runs Mason's binaries. t480-nixos takes Neovim from `pkgsUnstable`, since the config needs 0.13. |
| `monitoring/prometheus.nix`, `monitoring/grafana.nix` | nothing yet | SPEC.md wants them; not part of the MVP. Grafana still has the template's `admin`/`admin` login and anonymous viewer access, so fix that before enabling it. |
| `networking/reverse-proxy.nix`, `security/self-signed-ca.{nix,md}` | nothing | Kept from the template as reference. The reverse proxy opens 80/443 on every interface, which goes against the network rule below, and the CA only issues certificates for it. Don't import them as they are. |

## Rules

- **Network exposure:** hosts join networks they don't control, so only SSH (22) is open on
  every interface. A service opens its port with
  `networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts`,
  never with `networking.firewall.allowedTCPPorts`. Anything public goes through Tailscale
  Funnel, not an open port.
- **Secrets** go through sops-nix. Never commit plaintext secrets, and never put them in the
  Nix store (no secret string literals in Nix code). Point services at the
  `config.sops.secrets.<name>.path` file instead.
- **Tools** come from `devenv.nix`. Add missing tools there; don't install them globally. Run
  them with `direnv exec . <cmd>` if your shell hasn't loaded direnv.
- **Modules** follow the existing pattern: a `cfg = config.fleet.<domain>.<service>` binding,
  then `options` (with `mkEnableOption` and `mkOption`s), then `config = mkIf cfg.enable { ... }`.
  Use two-space indentation and the `# ===` section banners the existing files use.
- **New host:** add it to `hosts.nix` and create `hosts/<name>/configuration.nix` and
  `hardware-configuration.nix`. `flake.nix` picks it up on its own.
- **Versions:** the colmena input tag in `flake.nix` must match the colmena version devenv
  provides (now 0.6.0). Bump them together. `system.stateVersion` is the release a host was
  installed with; never change it afterwards.
- **Commits** use Conventional Commits, `type(scope): summary`, for example
  `feat(homelab): add tailscale funnel routes`.

## Secrets

- **One encrypted file per host:** `secrets/<host>.yaml`, keys nested by app
  (`watchdawg/database_password`). Add `secrets/shared.yaml` only when a secret must be readable
  by more than one host.
- **`.sops.yaml`** lists the admin age key and one age key per host (YAML anchors), with a
  `creation_rules` entry per host file encrypted to admin + that host. All keys are
  post-quantum age keys (`age-keygen`).
- **Admin key**: private key at `~/.config/sops/age/keys.txt` on the admin machine, where sops
  finds it by default. It decrypts every host file.
- **Host keys**: the private key lives on the host at `/var/lib/sops-nix/key.txt` (root,
  0600), backed up on the admin machine at `~/.config/sops/age/hosts/<host>.txt`, never in the
  repo or the Nix store. Install it out of band (e.g. `nixos-anywhere --extra-files`).
- **Rotating a key:** generate a new one, update `.sops.yaml`, run `sops updatekeys` then
  `sops rotate -i` on each file it decrypts, and install the new private key.
- **Host config** (`hosts/<host>/configuration.nix`) sets `sops.defaultSopsFile`,
  `sops.age.keyFile`, and empty `sops.age.sshKeyPaths` / `sops.gnupg.sshKeyPaths`. Modules
  never set these.
- **App modules** declare their own secrets inside `mkIf cfg.enable`, as
  `sops.secrets."<app>/<key>" = { owner = ...; };`, and build env files with
  `sops.templates."<app>.env".content` using `config.sops.placeholder."<app>/<key>"`. Services
  read `config.sops.secrets."<app>/<key>".path` or `config.sops.templates."<app>.env".path`.
- Edit values with `sops secrets/<host>.yaml`. Never decrypt to a file in the repo.

## Commands

```sh
colmena eval -E '{ nodes, ... }: nodes.homelab.config.system.build.toplevel.drvPath'  # evaluate only
colmena build --on homelab            # build without deploying
colmena apply --on homelab dry-activate
colmena apply --on homelab            # deploy
colmena apply --on @homelab           # deploy by tag
colmena exec --on homelab -- systemctl --failed
nix flake lock                        # after changing inputs
```
