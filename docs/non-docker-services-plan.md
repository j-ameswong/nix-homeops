# Porting the non-Docker homelab services

## Context

The homelab MVP (SPEC.md) needs every app and job on the Arch host ported. The compose apps
(fic, watchdawg, assessment demo) came first (`386c51b`). This plan covers the six non-Docker
services (inventory sections 2, 3, 6–9). For each one it picks a runtime, names the module it
becomes, and lists its secrets, exposure, data paths and risks. Five are implemented as
recommended; assignme-db-ping is dropped.

Each approved recommendation is implemented in its own worktree and lands on `main` as one
commit, after review.

**User decisions (2026-12-20):**
- Implement §1 an-archive, §2 SnakeUp, §4 profile-update, §5 backup and §6 health as recommended.
- §3 assignme-db-ping: **drop it.** Don't port it; leave it out of the health checks. The
  `assignme/*` sops keys **stay** in `secrets/homelab.yaml` for now (user's choice); no module
  declares them.
- §4: use a **deploy key in sops** (`profile_update/deploy_key`) instead of the personal key.
  Done: the key is on GitHub with write access, and `profile_update/deploy_key` is in
  `secrets/homelab.yaml` (commit `ea15026`).
- **Source pinning:** `flake.nix` passes no inputs to modules, so
  SnakeUp and profile-update pin their source with `pkgs.fetchFromGitHub { owner; repo; rev; hash; }`
  in `pkgs/<name>.nix`, not with new flake inputs. To update, bump `rev` and `hash`.
  This also keeps `flake.nix`/`flake.lock` out of the parallel work.
- §5: no off-host target yet. Keep the optional `rsyncTarget` hook, unset.

Facts behind the recommendations (checked in the repos and on `ssh homelab`):
- nixpkgs 26.11 has `nodejs_24` 24.22.3 and `nodejs_26` 26.15.1. The host runs nvm 24.21.0 and
  26.9.0, so the major versions match.
- an-archive has **no npm dependencies**. Its `package.json` has no `dependencies`, and it uses
  the built-in `node:sqlite`. It honours `DB_PATH`, `HOST` and `PORT`, but hardcodes
  `<root>/logs/access.log`.
- SnakeUp's only native module is better-sqlite3. `db.js` opens `snekup.db` in
  `SNAKEUP_DATA_DIR`, default `__dirname/data` (uxhack `561d83b`, see §2).
  On the host, the uncommitted `package.json` change only adds
  `"allowScripts": {"better-sqlite3@12.6.2": true}`, plus the matching lockfile churn.
- uxhack, an-archive-of-your-own and j-ameswong are all **public** repos.
- profile-update's `homelab-stats.sh` calls `docker ps`, `tailscale status --json`,
  `uptime -p` and `jq`. `update_profile.py` uses only the Python standard library.
- The watchdawg database is named `watchdawg`, user `watchdawg`, in container
  `watchdawg-postgres-1`.

**Overall verdict: nothing here goes into a container.** None of the six needs a runtime that
nixpkgs lacks. The one native module (better-sqlite3) builds more reproducibly with
`buildNpmPackage` than inside a Docker build. The jobs need host access (docker socket,
tailscale, systemctl, the DB files), which containers would only get back by punching holes.

---

## 1. an-archive-of-your-own → native unit, run from the checkout

**Recommendation:** a hardened systemd unit that runs `${pkgs.nodejs_26}/bin/node server/server.js`
from the existing checkout. There is no build step (no dependencies), so the checkout is
already the deploy artifact. Updating stays `git pull && systemctl restart`, the same as the
fic checkouts. `buildNpmPackage` would buy nothing, and it would break the hardcoded `logs/`
path inside a read-only store path. A container would add an image build and gain nothing.

- **Module:** `modules/apps/an-archive.nix`, `fleet.apps.anArchive = { enable; directory ? "/srv/src/an-archive-of-your-own"; port ? 6767; user ? "contessa"; package ? pkgs.nodejs_26; }`.
  It registers `fleet.apps.checkouts.an-archive-of-your-own` (HTTPS URL, since the repo is public).
- **Unit:** `After/Requires=tailscaled.service` plus the checkout unit, and
  `ExecStartPre=timeout 60 tailscale wait` (it binds the tailnet IP). `Restart=on-failure`.
  Hardening: `ProtectSystem=strict`, `ProtectHome=true`, `ReadWritePaths=<dir>/db <dir>/logs`,
  `NoNewPrivileges`, `PrivateTmp`, `PrivateDevices`,
  `RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6 AF_NETLINK`, etc. No `MemoryDenyWriteExecute`, because V8's JIT needs W+X memory.
- **Secrets:** `sops.templates."an-archive.env"` holds `AO3_SESSION` and `ARCHIVE_CONTACT`
  (from `an_archive/ao3_session` and `an_archive/archive_contact`), plus `HOST`, `PORT` and
  `AO3_MIN_INTERVAL_MS=500`. Loaded through `EnvironmentFile=` with
  `restartUnits = [ "an-archive-of-your-own.service" ]`. The unit runs `node server/server.js`
  directly, without the `--env-file-if-exists=.env` flag of the npm `start` script, so the
  checkout's `.env` is never read and can be deleted at cutover.
- **Exposure:** 6767 on the tailscale interface only.
- **Data to carry over:** `db/ao3.sqlite3` (2.6 MB, irreplaceable) and optionally `logs/access.log`.
  The stray `db/*.bak*` files can go.
- **Risks:** Node 26.9 → 26.15 is a minor bump, and `node:sqlite` is still flagged experimental,
  so run `npm test` against nixpkgs node once. The access log is unrotated; add a
  `logrotate` entry or leave it as is (open question, low priority).

## 2. SnakeUp API → native, `buildNpmPackage` pinned with fetchFromGitHub

**Recommendation:** build the server with `buildNpmPackage` (with `nodejs_24`) from
`j-ameswong/uxhack`, pinned with `fetchFromGitHub`. Run it under `DynamicUser` with
`StateDirectory=snakeup`. This is the one place where Nix clearly beats today's setup: the
native module is compiled in the sandbox against the exact Node it runs on. That replaces the
nvm + `npm ci` + dirty-lockfile arrangement. Updating becomes: bump
`rev`/`hash` and `npmDepsHash`, then `colmena apply`.

- **Upstream change, done:** uxhack `561d83b` reads `SNAKEUP_DATA_DIR` (default
  `server/data`). Pin at least that commit. The committed lockfile builds better-sqlite3 without
  the host's uncommitted `allowScripts` change (tested with `npm ci` on Node 24.21), so that
  change isn't needed.
- **Module:** `modules/apps/snakeup.nix`, `fleet.apps.snakeup = { enable; port ? 3001; clientUrl ? "https://uxhack-snakeup.vercel.app"; funnelPort ? 443 (nullOr); package; }`,
  with the package in `pkgs/snakeup.nix` (`sourceRoot` set to `server/`, `npmDepsHash`,
  `python3` in `nativeBuildInputs` for node-gyp, and `env.npm_config_build_from_source` so
  better-sqlite3 builds from source rather than downloading a prebuilt binary).
- **Unit:** `DynamicUser`, `StateDirectory=snakeup`, `HOST=127.0.0.1`, `PORT`, `CLIENT_URL`,
  `NODE_ENV=production`, data dir `/var/lib/snakeup`, full hardening (no MDWE).
- **Secrets:** none.
- **Exposure:** loopback only, plus
  `fleet.networking.tailscale.funnel.routes.snakeup = { httpsPort = 443; target = "http://127.0.0.1:3001"; }`,
  which the module sets whenever `funnelPort` is not null.
- **Data to carry over:** `/opt/snakeup/server/data/snekup.db` → `/var/lib/snakeup/snekup.db`.
  Because of DynamicUser it ends up under `/var/lib/private/snakeup`. Copy it in before first
  start, or start the unit, stop it, and replace the file.
- **Risks:** getting `npmDepsHash` and the better-sqlite3 build right takes some iteration (the
  biggest effort item here). Express 5 and better-sqlite3 12 are fine on Node 24.22.

## 3. assignme-db-ping → don't port now; decide the Supabase project's fate first

The ping only keeps a free-tier Supabase project from pausing. Since 2026-12-03 the project
host doesn't resolve, which means it is paused or deleted. **Porting the timer as is would
deploy a unit that fails every day.**

**Recommendation:** leave it out of the MVP and keep its two sops keys. The user checks the
Supabase dashboard:
- **Project restorable and still used by the Vercel deployment:** restore it and port the ping
  as `modules/jobs/assignme-db-ping.nix` (`fleet.jobs.assignmeDbPing.enable`). It's a near-copy
  of the upstream unit: `DynamicUser`, curl from `pkgs.curl`, `EnvironmentFile` from
  `sops.templates."assignme-db-ping.env"` (`assignme/ping_url`,
  `assignme/supabase_publishable_key`), the existing hardening, and a daily 08:00 UTC timer
  with `Persistent`. About 30 minutes of work.
- **Project gone:** drop it, and delete the sops keys once the decision is final. Self-hosting
  (SPEC stretch goal) is a separate project. assign-me talks to Supabase through its client
  with a publishable key, so a self-hosted replacement means Postgres plus PostgREST (and auth,
  if the app uses it), not just a database. Plan that on its own after the MVP.

## 4. profile-update → plain systemd unit, scripts packaged from a pinned source

**Recommendation:** the public `j-ameswong/j-ameswong` repo, pinned with `fetchFromGitHub`. A small derivation copies
`scripts/homelab-update.sh` and `homelab-stats.sh` into one directory (the update script calls
the stats script as `$(dirname "$0")/homelab-stats.sh`). It rewrites their
`#!/usr/bin/env bash` shebangs to nixpkgs bash and `wrapProgram`s both with a PATH of git, openssh, jq, python3, docker (client), tailscale,
procps, coreutils, gnused, gawk. The unit is the upstream one with `/opt/profile` replaced by
the store path. A container would need the docker socket and the tailscale socket anyway.

- **Module:** `modules/jobs/profile-update.nix`, `fleet.jobs.profileUpdate = { enable; package; user ? "contessa"; onCalendar ? "*-*-* 00/6:17:00 UTC"; }`,
  with the package in `pkgs/profile-update.nix`.
- **Unit:** `User=contessa` (must be in the `docker` group, which it already is via
  `fleet.virtualisation.docker.users`), `StateDirectory=profile-update`,
  `Environment=PYTHONDONTWRITEBYTECODE=1`, and hardening based on upstream's, with
  `ProtectHome=true` (see the push key below). Timer at 00/06/12/18:17 UTC, `Persistent`,
  `RandomizedDelaySec=2min`.
- **Secrets:** `sops.templates."profile-update.env"` with `GITHUB_TOKEN` from
  `profile_update/github_token`. The push uses the deploy key below.
- **Exposure:** none, outbound only. The module pins GitHub's host key, the same value as
  `checkouts.nix`.
- **Data to carry over:** none. `/var/lib/profile-update/repo` re-clones itself (the script
  hard-resets to `origin/main` every run).
- **Push key (decided): deploy key.** `sops.secrets."profile_update/deploy_key"` (root 0400),
  passed to the unit with `LoadCredential=deploy_key:<path>` and
  `GIT_SSH_COMMAND="ssh -i $CREDENTIALS_DIRECTORY/deploy_key -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes"`. That lets
  the unit use `ProtectHome=true` instead of `read-only`. It still runs as `contessa`, which
  `docker ps` needs.

## 5. homelab-backup → plain systemd unit, script ported into this repo

**Recommendation:** port `homelab-backup.sh.j2` into a `writeShellApplication`. Keep the logic:
sqlite `.backup` run as the file owner via `setpriv`, `integrity_check`, gzip, `SHA256SUMS`, a
`FAILED` marker, and retention that never deletes the newest good run. `runtimeInputs`:
sqlite, gzip, util-linux, coreutils, findutils, docker, rsync, openssh. The script stays
because the dumps need app-aware consistency. Nix's `services.restic`/`borgbackup` solve the
off-host copy, not the dump.

- **Module:** `modules/backup/databases.nix`, `fleet.backup.databases = { enable; directory ? "/var/backups/homelab"; retentionDays ? 14; onCalendar ? "*-*-* 03:30:00"; sqlite = attrsOf str; postgres = attrsOf { container; user; database; }; rsyncTarget = nullOr str; }`.
  The host config registers the DBs from the modules' own options
  (`config.fleet.apps.fic.dataDir`, `anArchive.directory`, `/var/lib/private/snakeup`), so the
  compose modules don't need edits.
- **One change from today:** pg_dump goes through `docker exec watchdawg-postgres-1 pg_dump -U watchdawg -d watchdawg -Fc`
  instead of `docker compose exec`. The compose form has to parse compose.yaml, which needs the
  sops env file. Unit: `After/Wants=docker.service`, `Nice=10`, `IOSchedulingClass=idle`,
  `TimeoutStartSec=1h`, timer 03:30 + 10 min, `Persistent`.
- **Secrets:** none today. If an off-host target is chosen, add root's SSH key or restic
  credentials to sops.
- **Exposure:** none.
- **Data to carry over:** optionally the newest run from `/var/backups/homelab/` (4.2 GB in
  total). That's a safety net for the cutover, not needed long term.
- **Open question:** off-host target. Options are keeping the `rsyncTarget` hook, adding
  `services.restic.backups` that sends the backup directory to a remote (e.g. homelab-pro or a
  B2/S3 bucket), or pulling from the admin machine. The single disk is the biggest real risk
  on this host.

## 6. homelab-health → plain systemd unit, script ported, checks generated from config

**Recommendation:** port `homelab-health.sh.j2` into a `writeShellApplication` (curl, jq,
docker, tailscale, systemd, coreutils, gnugrep, gnused, findutils). It keeps transition-only
alerts, the `--notify` mode and `StateDirectory=homelab-health`. The host config lists the
units, containers and HTTP probes in Nix, next to the modules it enables. The probes for
an-archive, SnakeUp and the assessment demo take their ports from those modules' options.

- **Module:** `modules/monitoring/homelab-health.nix`, `fleet.monitoring.homelabHealth = { enable; package (read-only); interval ? "5min"; ntfyUrl ? "http://127.0.0.1:8080"; tailnetFqdn; units; warnOnlyUnits ? [ "fic-watch.service" ]; containers; httpChecks = listOf { name; url; }; diskPaths ? [ "/" "/boot" ]; diskMaxPercent ? 85; maxSystemAgeDays ? 30; checkBackups ? false; backupDirectory ? "/var/backups/homelab"; backupMaxAgeHours ? 36; }`.
  The host config fills in the lists. Unit names change from Arch: `watchdawg.service`,
  `assessment-demo.service` and the `tailscale-funnel-*` units are added.
- **NixOS changes:** replace the pacman upgrade check with a "system generation older than N
  days" warning based on the `/nix/var/nix/profiles/system` mtime. Drop
  `assignme-db-ping.timer` unless §3 ports it.
- **Secrets:** `sops.templates."homelab-health.env"` with `NTFY_TOPIC` from
  `monitoring/ntfy_topic`. That fixes inventory issue 2 (alerts going nowhere).
- **Exposure:** none, outbound to loopback ntfy and the Funnel URLs.
- **Data to carry over:** none. The state file resets, and the first run alerts once if
  anything is failing.
- **Risks / open questions:** alerts depend on the fic stack's ntfy container, so if
  `fic-ntfy` is down an alert is held (not lost) until it returns. A dead host can't alert at
  all. An external dead-man's switch would cover that; it's optional. **Prometheus:** SPEC
  wants Prometheus + Grafana later. Recommend keeping this script for MVP parity and replacing
  it afterwards with Prometheus rules + Alertmanager → ntfy (node-exporter is already on
  every host). Pointing the script at Prometheus now would add a dependency without adding
  coverage.

---

## Order of work

All steps are done; each module landed as its own commit on `main`.

1. ~~Write `docs/non-docker-services-plan.md`~~: done.
2. an-archive (smallest; proves the sops env + tailnet-bind pattern for Node).
3. profile-update, then health, then backup. These register the DB paths and probe lists of
   everything above.
4. SnakeUp (the package and the Funnel route; the upstream `db.js` change is done).
5. ~~assignme-db-ping~~: dropped by the user.

Each module gets imported in `hosts/homelab/configuration.nix` and is one Conventional Commit,
e.g. `feat(homelab): add an-archive-of-your-own service`. `docker.nix`, `tailscale.nix`,
`checkouts.nix` and the compose modules are used as they are and not rewritten.

## Verification

- `direnv exec . colmena eval -E '{ nodes, ... }: nodes.homelab.config.system.build.toplevel.drvPath'` after each module.
- `direnv exec . colmena build --on homelab` builds the SnakeUp and profile packages. Run
  `nix build` on the SnakeUp package and `node -e "require('better-sqlite3')(':memory:')"`
  with the built output to prove the native module loads.
- Inspect the generated units (`systemd-analyze security <unit>` once NixOS is installed) and
  check that the sops templates render with the right owners.
- After install: run `homelab-health` without `--notify` and expect all OK. Run
  `systemctl start homelab-backup` and check the `SHA256SUMS` and integrity of all five dumps.
  Run `systemctl start profile-update` and expect "No changes." or a push. Curl the SnakeUp
  Funnel URL `/api/health`.
- Nothing is changed on the live Arch host. Reads over `ssh homelab` only.
