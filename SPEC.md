# Overarching Plan
A centralized place to manage my homelabs and workstations.

Currently my "fleet" is connected to my personal tailnet, and consists of:
- **[homelab](https://github.com/j-ameswong/homelab-optiplex)**: Dell OptiPlex 9020M running personal apps and scheduled jobs 
- **[homelab-pro](https://github.com/j-ameswong/homelab-evo-x2)**: AI server with 128GB of unified memory
- **[arch](https://github.com/j-ameswong/archdots)**: my primary workstation
- **arch-t480**: my second laptop for on-the-go work

> Relevant config repos: [nix-config](https://github.com/j-ameswong/nix-config), [nvim-dotfiles](https://github.com/j-ameswong/nvim-dotfiles)

The plan is to migrate these over to NixOS from Ansible, and store their configurations in this repo.

The repo is based on [this template](https://github.com/logandonley/fleet).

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

## homelab pre-deploy checklist

Installing NixOS wipes the OptiPlex's only disk, and the Arch host has no off-host backups.
Work through this list before the install, in order. [docs/homelab-inventory.md](docs/homelab-inventory.md)
lists every path named here.

### 1. Everything is ported

- [x] The services that don't run in Docker are ported: an-archive-of-your-own, SnakeUp (public
      on Funnel :443), profile-update, homelab-backup and homelab-health. assignme-db-ping is
      dropped. See `docs/non-docker-services-plan.md`.
- [x] `colmena build --on homelab` succeeds (with the placeholder hardware config; rebuild after replacing it in step 5).

### 2. Data is off the host

Copy each of these to the admin machine, and check the copies open. Copies go in
`backups/homelab/<UTC timestamp>/` in this repo, which git ignores. The 2026-12-22 copy is
`backups/homelab/20261222T170650Z/`; take a fresh one right before the install.

- [x] `/srv/fic/archive.sqlite3`: **irreplaceable**. Take it with `sqlite3 .backup`, not `cp`, while
      `fic-archive` is running. Also `ficdb.sqlite3` (hours of AO3 fetching to rebuild; it also holds
      the watcher's ntfy topic).
- [x] `/srv/fic/inbox.jsonl`: what the phone added since the last `fic-refresh`. Copy it after
      stopping the fic units, or run `fic-refresh` first so it drains into the database.
- [x] `/srv/src/an-archive-of-your-own/db/ao3.sqlite3` and `/opt/snakeup/server/data/snekup.db`.
- [x] A fresh `pg_dump -Fc` of watchdawg. The `watchdawg_database` volume isn't carried over, so
      restore this dump into the new volume.
- [x] `/srv/src/wf-market-watchdawg/deploy/`: `market.jar` and `watches.yaml` aren't in git.
      `watchdawg.service` won't start without `market.jar`.
- [x] The newest `/var/backups/homelab/<timestamp>/`, as a cross-check.

### 3. Host identity and keys

- [x] `/var/lib/tailscale/` is copied (root, 0700). It keeps the node, its tailnet IP and the
      Funnel certs. If you re-enrol instead, set the new IP in `fleet.networking.tailscale.address`
      in `hosts/homelab/configuration.nix`.
- [x] `/etc/ssh/ssh_host_*_key` is copied if you want to keep the host's SSH identity. Otherwise
      clear the old entry from `known_hosts` on every client.
- [x] The host's age key, `~/.config/sops/age/hosts/homelab.txt` on the admin machine, is ready to
      install at `/var/lib/sops-nix/key.txt` (root, 0600).
- [x] contessa's `~/.ssh/id_ed25519` is copied. The private checkouts clone with it. Nix doesn't
      manage it. (profile-update pushes with its own deploy key from sops.)

### 4. Secrets

- [x] `sops secrets/homelab.yaml` holds a real value for every key the enabled modules declare.
- [x] `watchdawg/database_password` matches the password in the restored database. It's baked
      into the Postgres role.
- [x] `monitoring/ntfy_topic` is set. On the Arch host it's empty, so health alerts go nowhere.

### 5. Install

- [x] Replace `hosts/homelab/hardware-configuration.nix` with
      `nixos-generate-config --show-hardware-config` from the installer. Make sure the disk labels
      match.
- [x] Until Tailscale is up, colmena can't reach `homelab` by its MagicDNS name. Use the LAN IP
      for the install.

### 6. After the first deploy

- [x] Restore the files before the apps write to them: stop the app's unit, restore its files under
      `/srv/fic` (uid 1000) and `/srv/src`, then start the unit. Let the `checkout-*` units clone
      first: they skip a directory that already exists. an-archive won't serve pages until
      `db/ao3.sqlite3` is back in its checkout, because it doesn't create its own tables.
- [x] Restore watchdawg's database. Copy `deploy/` back first and start `watchdawg`, which creates
      the volume. A plain `pg_restore` isn't enough: TimescaleDB needs its pre/post-restore hooks
      and an empty database. The `dropdb` below is only for the fresh install, where the database
      holds nothing worth keeping. If a command fails, leave `market` stopped.

      ```sh
      docker stop watchdawg-market-1
      docker exec watchdawg-postgres-1 dropdb -U watchdawg --force watchdawg
      docker exec watchdawg-postgres-1 createdb -U watchdawg watchdawg
      docker exec watchdawg-postgres-1 psql -v ON_ERROR_STOP=1 -U watchdawg -d watchdawg \
        -c 'CREATE EXTENSION IF NOT EXISTS timescaledb; SELECT timescaledb_pre_restore();'
      docker exec -i watchdawg-postgres-1 pg_restore -U watchdawg -d watchdawg \
        --exit-on-error --no-owner < watchdawg.dump
      docker exec watchdawg-postgres-1 psql -v ON_ERROR_STOP=1 -U watchdawg -d watchdawg \
        -c 'SELECT timescaledb_post_restore(); SELECT count(*) FROM order_event;'
      docker start watchdawg-market-1
      ```
- [x] Restore SnakeUp's database: start `snakeup` once so systemd creates
      `/var/lib/private/snakeup` and its owner, stop it, copy `snekup.db` in, `chown` it to the
      directory's owner, then start it again.
- [x] `colmena exec --on homelab -- systemctl --failed` is empty, and the `checkout-*` units
      cloned their repos.
- [x] `tailscale funnel status` shows `:8443 → 127.0.0.1:18080` and `:443 → 127.0.0.1:3001`.
- [x] The tailnet endpoints answer: `:8000/api/stats`, `:8765/`, `:8080/v1/health`,
      `:8081/actuator/health`, `:6767/`. Both Funnel URLs answer from outside the tailnet.
- [x] `systemd-analyze security snakeup` looks right, and SnakeUp answers `/api/health` through
      Funnel. Its sandbox is untested on a real host, and `ProcSubset=pid` hides `/proc/meminfo`
      from Node.
- [x] `systemctl start homelab-backup` succeeds, and the new run in `/var/backups/homelab` has no
      `FAILED` file and includes `snakeup.sqlite3.gz`. That one is read as SnakeUp's dynamic user
      from under `/var/lib/private`, which hasn't been tested.
- [x] `systemctl start profile-update` pushes, or reports "No changes.". This proves GitHub accepts
      the deploy key.
- [x] `homelab-health` (without `--notify`) reports every check OK, and a test failure reaches ntfy.
- [ ] `fic-watch` delivers to ntfy. Fix the stale `base-url` (`arch-t480`) in
      `ao3-watcher/deploy/ntfy/server.yml`.
- [x] Reboot once. Tailscale, Docker and every app should come back up without manual steps.
