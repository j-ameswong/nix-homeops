# homelab inventory

What runs on `homelab` (Dell OptiPlex 9020M, Arch Linux, managed by
[homelab-optiplex](https://github.com/j-ameswong/homelab-optiplex)) and every file each service
depends on. This is the checklist for porting the host to NixOS.

Surveyed over SSH on 2026-12-20. Secret files are listed by path, owner, mode and key names
only; no values are recorded here. `<tailnet-ip>` is the host's Tailscale IPv4 address and
`<tailnet>` the MagicDNS domain.

## Open issues found during the survey

1. **`assignme-db-ping` fails daily since 2026-12-03.** curl cannot resolve the Supabase project
   host (`status=6/NOTCONFIGURED`), which usually means the project is paused or deleted.
2. **Health alerts go nowhere.** `/etc/homelab/health.env` holds only a comment; no
   `NTFY_TOPIC` is set, so the failure above went unnoticed.
3. **No off-host backups.** `/etc/homelab/backup.env` holds only a comment; no
   `BACKUP_RSYNC_TARGET`. 4.2 GB of backups sit on the single disk.
4. **`fic-watch.service` is failed** after an AO3 read timeout. Expected; the next good poll
   clears it.
5. **A secret lives in a database:** `ficdb.sqlite3` stores the `ntfy_url` setting, which
   includes the fic watcher's ntfy topic.
6. **Stale ntfy `base-url`** in `ao3-watcher/deploy/ntfy/server.yml` still names `arch-t480`.

## Host-wide

| Item | Path | Notes |
|---|---|---|
| Tailscale state (node key) | `/var/lib/tailscale/tailscaled.state` | root 0600; also `certs/` (Funnel TLS), `profile-data/`, `files/`, `dns-cache/`, all 0700 |
| Funnel routes | `tailscale serve` config | `:443 → 127.0.0.1:3001` (SnakeUp), `:8443 → 127.0.0.1:18080` (assessment demo) |
| SSH host keys | `/etc/ssh/ssh_host_{rsa,ecdsa,ed25519,mldsa44_ed25519}_key` | Keep to preserve host identity across reinstall |
| sshd config | `/etc/ssh/sshd_config.d/99-archlinux.conf`, `20-systemd-userdb.conf` (symlink) | Arch defaults; password auth not disabled |
| User SSH key | `/home/contessa/.ssh/id_ed25519` (0600), `.pub` | **Secret.** Clones private repos, pushes the profile README |
| known_hosts | `~contessa/.ssh/known_hosts`, `/root/.ssh/known_hosts` | |
| Docker daemon | `/etc/docker/daemon.json` | json-file logs, 10m × 3 |
| journald | `/etc/systemd/journald.conf.d/10-homelab.conf` | `SystemMaxUse=500M` |
| Drop-in | `/etc/systemd/system/docker.service.d/tailscale.conf` | dockerd waits for `tailscale wait` |
| Drop-in | `/etc/systemd/system/getty@tty1.service.d/autologin.conf` | tty1 auto-login as `contessa` |
| Node runtimes | `~contessa/.nvm/versions/node/v24.21.0`, `v26.9.0` | Units call them by absolute path |
| Enabled vendor units | `sshd`, `tailscaled`, `docker`, `NetworkManager` (+ `-wait-online`, `-dispatcher`), `systemd-timesyncd`, `paccache.timer`, `systemd-userdbd.socket` | |
| Absent | user units, linger, cron, `/etc/sudoers.d` entries, gh/docker/git credential files | |

### Listening ports

| Bound to | Ports |
|---|---|
| All interfaces | 22/tcp (sshd), 41641/udp (WireGuard) |
| Tailnet IP | 6767, 8000, 8080, 8081, 8765; 443 and 8443 (Funnel, tailscaled) |
| Loopback | 3001, 8080, 8081, 18080, 55432 |

### Disk

`/dev/sda3` ext4 `/`: 229 GB, 19 GB used.

## 1. Fic stack (compose project `fic`)

### Units

In `/etc/systemd/system/`, copied unmodified from `/srv/src/archive-of-your-own/deploy/systemd/`.

| Unit | Does | Schedule |
|---|---|---|
| `fic-archive.service` | oneshot, `compose up -d --build archive` | boot |
| `fic-rules.service` | oneshot, `compose up -d --build rules` | boot |
| `fic-ntfy.service` | oneshot, `compose up -d ntfy` | boot |
| `fic-refresh.service` + `.timer` | `compose run --rm adopt`, then `fold` | 04:00 + ≤30 min |
| `fic-watch.service` + `.timer` | `compose run --rm watch` | hourly + ≤10 min |

### Containers

| Container | Image | Port | Mounts |
|---|---|---|---|
| `fic-archive` | `ficarchive:local` | `<tailnet-ip>:8000` | `/srv/fic → /data` rw, `/srv/src/ao3-watcher → /opt/ao3-watcher` ro |
| `fic-rules` | `ficdb:local` | host network, `<tailnet-ip>:8765` | same two |
| `fic-ntfy` | `binwiederhier/ntfy:v2.11.0` | `<tailnet-ip>:8080`, `127.0.0.1:8080` | `server.yml` ro, volume `fic_ntfy-cache → /var/cache/ntfy` |

### Files

| Path | Owner / mode | What |
|---|---|---|
| `/srv/src/archive-of-your-own/` | contessa | Private repo (SSH clone) |
| `…/deploy/docker-compose.yml` | 0644 | Uses `FIC_DATA`, `WATCHER_SRC`, `TAILNET_IP`, `FIC_UID`/`FIC_GID`, `TZ` |
| `…/deploy/.env` | contessa 0644 | `FIC_DATA`, `WATCHER_SRC`, `TAILNET_IP`, `FIC_UID`, `FIC_GID`, `TZ`. No secrets. Untracked in git |
| `…/deploy/monitor.sh`, `README.md` | | Ops helper, upstream deploy guide |
| `/srv/src/ao3-watcher/` | contessa | Private repo; mounted ro into the containers |
| `…/deploy/ntfy/server.yml` | 0644 | `auth-default-access: read-write`, no login: **topic names are the only access control**. Stale `base-url` |
| `/srv/fic/archive.sqlite3` | contessa | **Irreplaceable** reading state |
| `/srv/fic/ficdb.sqlite3` (+ `-wal`, `-shm`) | contessa | Rebuildable with hours of AO3 fetching. Holds rules and the `ntfy_url` setting (**includes a secret topic**) |
| `/srv/fic/cache/` | contessa | Disposable fetch cache |
| `/srv/fic/inbox.jsonl.drained` | contessa | Drained adopt inbox |
| `/srv/fic/*.bak` | contessa | Manual snapshots from 2026-09-18 and 2026-11-04 (~140 MB) |
| volume `fic_ntfy-cache` | root | ntfy message cache, disposable |

**Secrets:** the watcher's ntfy topic, inside `ficdb.sqlite3`. No env-file secrets.

## 2. an-archive-of-your-own (Node, systemd)

| Path | Owner / mode | What |
|---|---|---|
| `/etc/systemd/system/an-archive-of-your-own.service` | root 0644 | `User=contessa`, `Requires=tailscaled`, `tailscale wait`, `node v26.9.0 --env-file-if-exists=.env server/server.js` |
| `/srv/src/an-archive-of-your-own/` | contessa | Public repo, clean |
| `…/.env` | contessa **0600** | **`AO3_SESSION`** (secret, AO3 `_otwarchive_session` cookie), **`ARCHIVE_CONTACT`** (personal, User-Agent), `AO3_MIN_INTERVAL_MS=500`, `HOST=<tailnet-ip>`, `PORT=6767` |
| `…/.env.example` | 0644 | Template |
| `…/db/ao3.sqlite3` | contessa | App data; also `schema.sql`, `migrate_00{1,2,3}.sql` |
| `…/logs/access.log` | contessa | ~400 KB, unrotated |

## 3. SnakeUp API (Node, systemd, public via Funnel :443)

| Path | Owner / mode | What |
|---|---|---|
| `/etc/systemd/system/snakeup.service` | root 0644 | `User=contessa`, node v24.21.0, `WorkingDirectory=/opt/snakeup/server`; inline env `PORT=3001`, `CLIENT_URL=https://uxhack-snakeup.vercel.app`, `NODE_ENV=production` |
| `/opt/snakeup/` | contessa | uxhack repo. **Dirty:** `server/package.json`, `package-lock.json` (better-sqlite3 `allowScripts`) |
| `/opt/snakeup/server/data/snekup.db` | contessa 0644 | Leaderboard, emails hashed |

**Secrets:** none.

## 4. wf-market-watchdawg (compose project `watchdawg`)

No systemd unit; relies on Docker restart policy.

| Container | Image | Port | Mounts |
|---|---|---|---|
| `watchdawg-market-1` | `watchdawg-market` (local build) | `<tailnet-ip>:8081`, `127.0.0.1:8081` | `watches.yaml → /config/watches.yaml` ro |
| `watchdawg-postgres-1` | `timescale/timescaledb:2.30.1-pg18` | `127.0.0.1:55432` | volume `watchdawg_database → /var/lib/postgresql` |

| Path | Owner / mode | What |
|---|---|---|
| `/srv/src/wf-market-watchdawg/deploy/` | contessa, dir 0700 | Copied directory, not a git checkout |
| `…/.env` | contessa **0600** | **`DATABASE_PASSWORD`** (secret), **`NTFY_TOPIC`** (secret), `NTFY_URL=http://<tailnet-ip>:8080`, `TAILNET_IP` |
| `…/compose.yaml` | 0644 | Passes `DATABASE_PASSWORD` into both containers (`POSTGRES_PASSWORD`, `SPRING_DATASOURCE_PASSWORD`, visible in `docker inspect`); also `NTFY_TOPIC`, `NTFY_URL`, `TAILNET_IP`, `OPERATOR_HOSTS`, `WATCHDAWG_DATABASE` |
| `…/market.jar`, `Dockerfile`, `.dockerignore` | | Build artifact (built off-host) |
| `…/watches.yaml` | 0644 | Seed watch config; DB config wins once the dashboard saves |
| `…/OPERATIONS.md`, `backup.sh`, `verify-restore.sh`, `check-backup.py`, `check-delivery.py` | | Upstream ops tooling |
| `…/backups/*.dump` | contessa 0600 | Three manual dumps from 2026-10-13 |
| `…/compose.yaml.pre-dashboard`, `market.jar.pre-dashboard` | | Rollback leftovers (57 MB) |
| volume `watchdawg_database` | root | TimescaleDB data. **The password is baked in**; changing `.env` alone breaks the connection |
| anonymous volume `4f5d75a5…` | root | Created 2026-10-13 with watchdawg; looks dangling |

## 5. assessment-management demo (compose project `assessment-manager-demo`, public via Funnel :8443)

No systemd unit; relies on Docker restart policy.

| Path | Owner / mode | What |
|---|---|---|
| `/srv/src/assessment-management/` | contessa | Public repo, clean |
| `…/compose.yaml` | | Uses `FRONTEND_ORIGINS`, `DEMO_PORT` |
| `…/.env` | contessa 0600 | `FRONTEND_ORIGINS=https://assessment-manager-fawn.vercel.app`, `DEMO_PORT=18080`. No secrets (demo password is public by design) |
| `…/.env.example`, `client/.env.example` | | Templates |
| container `assessment-manager-demo-backend-1` | | `127.0.0.1:18080 → 8080`; env `FRONTEND_ORIGINS`, `SPRING_PROFILES_ACTIVE`; in-memory DB, no volume |

## 6. assign-me DB ping (timer)

Failing since 2026-12-03; see open issues.

| Path | Owner / mode | What |
|---|---|---|
| `/etc/systemd/system/assignme-db-ping.service` | root 0644 | `DynamicUser`, heavily sandboxed; curl with `apikey:` header, output to `/dev/null` |
| `/etc/systemd/system/assignme-db-ping.timer` | root 0644 | Daily 08:00 UTC, `Persistent` |
| `/etc/assignme-db-ping.env` | root **0600** | **`PING_URL`** (identifies the Supabase project), **`SUPABASE_PUBLISHABLE_KEY`** (secret) |
| `/srv/src/assign-me/infra/homelab/` | contessa | Source of the unit, timer and `assignme-db-ping.env.example` |
| `/srv/src/assign-me/` | contessa | Public repo; only `infra/homelab` matters here |

## 7. profile-update (timer)

| Path | Owner / mode | What |
|---|---|---|
| `/etc/systemd/system/profile-update.service` | root 0644 | `User=contessa`, sandboxed, `StateDirectory=profile-update` |
| `/etc/systemd/system/profile-update.timer` | root 0644 | 00/06/12/18:17 UTC |
| `/etc/profile-update.env` | root **0600** | **`GITHUB_TOKEN`** (secret, PAT for API rate limits only) |
| `/opt/profile/profile-update.sh`, `homelab-stats.sh` | root 0755, dir owned by contessa | From `j-ameswong/scripts/` |
| `/var/lib/profile-update/repo/` | contessa | Bot clone; hard-reset to `origin/main` each run, pushed as `homelab[bot]` |
| `/srv/src/j-ameswong/` | contessa | Source repo (`deploy/` holds the unit and timer) |
| `~contessa/.ssh/id_ed25519` | contessa 0600 | **Secret.** Used for the push |

## 8. homelab-backup (timer)

| Path | Owner / mode | What |
|---|---|---|
| `/etc/systemd/system/homelab-backup.{service,timer}` | root 0644 | 03:30 + ≤10 min |
| `/usr/local/lib/homelab/homelab-backup` | root 0755 | sqlite `.backup` + integrity check for 4 DBs, `pg_dump -Fc` for watchdawg, 14-day retention, optional rsync |
| `/etc/homelab/backup.env` | root 0600 | Comment only; `BACKUP_RSYNC_TARGET` unset |
| `/var/backups/homelab/<UTC timestamp>/` | root 0700 | `SHA256SUMS`, `fic-archive.sqlite3.gz`, `fic-ficdb.sqlite3.gz`, `an-archive-ao3.sqlite3.gz`, `snakeup.sqlite3.gz`, `watchdawg.dump` (~297 MB). 16 days kept, 4.2 GB total |

Dumps hold app data, not credentials.

## 9. homelab-health (timer)

| Path | Owner / mode | What |
|---|---|---|
| `/etc/systemd/system/homelab-health.{service,timer}` | root 0644 | 3 min after boot, then every 5 min |
| `/usr/local/lib/homelab/homelab-health` | root 0755 | Failed units + 9 HTTP probes (all ports above and both Funnel URLs); alerts via `http://127.0.0.1:8080/$NTFY_TOPIC` |
| `/etc/homelab/health.env` | root 0600 | Comment only; `NTFY_TOPIC` unset |
| `/var/lib/homelab-health/failing` | root | Alert state, currently `unit assignme-db-ping.service failed` |

## Secrets summary

| Secret | Where it lives | Consumer | homelab-optiplex env var |
|---|---|---|---|
| `AO3_SESSION` | `/srv/src/an-archive-of-your-own/.env` | an-archive | `HOMELAB_AO3_SESSION` |
| `ARCHIVE_CONTACT` (personal) | same | an-archive | `HOMELAB_AO3_ARCHIVE_CONTACT` |
| `DATABASE_PASSWORD` | `/srv/src/wf-market-watchdawg/deploy/.env`, `watchdawg_database` volume, container env | watchdawg + postgres | `HOMELAB_WATCHDAWG_DATABASE_PASSWORD` |
| `NTFY_TOPIC` (watchdawg) | same `.env` | watchdawg alerts | `HOMELAB_WATCHDAWG_NTFY_TOPIC` |
| `PING_URL` | `/etc/assignme-db-ping.env` | assign-me ping | `HOMELAB_ASSIGNME_PING_URL` |
| `SUPABASE_PUBLISHABLE_KEY` | same | assign-me ping | `HOMELAB_ASSIGNME_SUPABASE_KEY` |
| `GITHUB_TOKEN` | `/etc/profile-update.env` | profile-update | `HOMELAB_PROFILE_GITHUB_TOKEN` |
| `NTFY_TOPIC` (health) | `/etc/homelab/health.env` (unset) | health alerts | `HOMELAB_ALERT_NTFY_TOPIC` |
| fic watcher ntfy topic | `ficdb.sqlite3`, setting `ntfy_url` | fic-watch | none, unmanaged |
| SSH user key | `~contessa/.ssh/id_ed25519` | private clones, profile push | none, managed by hand |
| Tailscale node state | `/var/lib/tailscale/tailscaled.state` | tailscaled | `HOMELAB_TAILSCALE_AUTHKEY` (rebuild only) |
| SSH host keys | `/etc/ssh/ssh_host_*_key` | sshd | none |

For the NixOS port, the eight env-file secrets map to `secrets/homelab.yaml` keys nested by app
(see AGENTS.md). The ntfy topic in `ficdb.sqlite3` moves with the database. Decide separately
whether to carry over the SSH host keys and Tailscale state or re-enrol the host.

## Cleanup candidates

- Unused images: `ficarchive:pre-feed-filter`, `maven:3.9-eclipse-temurin-17`.
- The dangling anonymous volume and the `*.pre-dashboard` watchdawg leftovers.
- `~/assessment-manager-demo`, the old partial demo copy (per homelab-optiplex docs; not checked).
- sshd still accepts passwords (homelab-optiplex `docs/findings.md`).
