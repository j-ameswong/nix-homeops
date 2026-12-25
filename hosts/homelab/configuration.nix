{ config, ... }:

{
  # ============================================================================
  # IMPORTS
  # ============================================================================

  imports = [
    ../common.nix
    ./hardware-configuration.nix
    ../../modules/virtualisation/docker.nix
    ../../modules/apps/checkouts.nix
    ../../modules/apps/fic.nix
    ../../modules/apps/watchdawg.nix
    ../../modules/apps/assessment-demo.nix
    ../../modules/apps/an-archive.nix
    ../../modules/apps/snakeup.nix
    ../../modules/jobs/profile-update.nix
    ../../modules/backup/databases.nix
    ../../modules/monitoring/homelab-health.nix
  ];

  # ============================================================================
  # HOST IDENTIFICATION
  # Dell OptiPlex 9020M: personal apps, public demos via Tailscale Funnel, and
  # scheduled jobs. Ported from github.com/j-ameswong/homelab-optiplex.
  # ============================================================================

  networking.hostName = "homelab";

  # ============================================================================
  # BOOTLOADER
  # ============================================================================

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # ============================================================================
  # SECRETS
  # The host decrypts secrets/homelab.yaml with its age key at
  # /var/lib/sops-nix/key.txt (root, 0600). The key is not managed by Nix:
  # install it from the admin machine's backup at
  # ~/.config/sops/age/hosts/homelab.txt, e.g. with nixos-anywhere --extra-files.
  # ============================================================================

  sops.defaultSopsFile = ../../secrets/homelab.yaml;
  sops.age.keyFile = "/var/lib/sops-nix/key.txt";
  # Decrypt only with the key file, not the SSH host keys sops-nix uses by default.
  sops.age.sshKeyPaths = [ ];
  sops.gnupg.sshKeyPaths = [ ];

  # ============================================================================
  # NETWORKING
  # Tailnet-only services publish on this address. It is kept as long as
  # /var/lib/tailscale/tailscaled.state is carried over from the Arch install;
  # re-enrolling the node assigns a new one.
  # ============================================================================

  fleet.networking.tailscale.address = "100.86.149.18";

  # ============================================================================
  # CONTAINERS
  # Each compose app is wrapped in oneshot systemd units that run
  # `docker compose up` from the app's directory under /srv/src. Docker waits
  # for tailscaled at boot, and both restart whenever they exit.
  # ============================================================================

  fleet.virtualisation.docker = {
    enable = true;
    users = [ "contessa" ];
  };

  fleet.apps.fic.enable = true;
  fleet.apps.watchdawg = {
    enable = true;
    databaseOnTailnet = true;
  };
  fleet.apps.assessmentDemo.enable = true;

  # ============================================================================
  # AN-ARCHIVE-OF-YOUR-OWN
  # Node app run straight from its checkout, on <tailnet-ip>:6767.
  # ============================================================================

  fleet.apps.anArchive.enable = true;

  # ============================================================================
  # SNAKEUP
  # The leaderboard API for the uxhack game, built from a pinned commit
  # (pkgs/snakeup.nix). Loopback-only, public through Funnel on :443. Its
  # database is /var/lib/private/snakeup/snekup.db (DynamicUser).
  # ============================================================================

  fleet.apps.snakeup.enable = true;

  # ============================================================================
  # PROFILE UPDATE
  # Every 6 hours, refreshes the github.com/j-ameswong profile README with
  # homelab stats and pushes it with the deploy key in sops.
  # ============================================================================

  fleet.jobs.profileUpdate.enable = true;

  # ============================================================================
  # BACKUPS
  # Nightly at 03:30, ahead of fic-refresh, into /var/backups/homelab with
  # 14 days kept. No off-host copy yet (rsyncTarget is unset).
  # ============================================================================

  fleet.backup.databases = {
    enable = true;
    sqlite = {
      # The system of record for reading state; nothing can rebuild it.
      fic-archive = "${config.fleet.apps.fic.dataDir}/archive.sqlite3";
      # Rebuildable from the Markdown corpus, but only with hours of AO3 re-fetching.
      fic-ficdb = "${config.fleet.apps.fic.dataDir}/ficdb.sqlite3";
      an-archive-ao3 = "${config.fleet.apps.anArchive.directory}/db/ao3.sqlite3";
      # DynamicUser state: /var/lib/snakeup is a symlink into /var/lib/private.
      snakeup = "/var/lib/private/snakeup/snekup.db";
    };
    postgres.watchdawg = {
      container = "watchdawg-postgres-1";
      user = "watchdawg";
      database = "watchdawg";
    };
  };

  # ============================================================================
  # HEALTH CHECK
  # homelab-health runs every 5 minutes and posts to the fic stack's ntfy when
  # the set of failing checks changes. Add each app's units, containers and
  # probes here when its module is enabled.
  # ============================================================================

  fleet.monitoring.homelabHealth =
    let
      tailnet = config.fleet.networking.tailscale.address;
      health = config.fleet.monitoring.homelabHealth;
      assessmentDemo = config.fleet.apps.assessmentDemo;
      anArchive = config.fleet.apps.anArchive;
      snakeup = config.fleet.apps.snakeup;
    in
    {
      enable = true;
      tailnetFqdn = "homelab.tailf13813.ts.net";
      checkBackups = true;
      backupDirectory = config.fleet.backup.databases.directory;

      units = [
        "docker.service"
        "tailscaled.service"
        "sshd.service"
        "systemd-timesyncd.service"
        "fic-archive.service"
        "fic-rules.service"
        "fic-ntfy.service"
        "fic-refresh.timer"
        "fic-watch.timer"
        "watchdawg.service"
        "assessment-demo.service"
        "tailscale-funnel-assessment-demo.service"
        "an-archive-of-your-own.service"
        "snakeup.service"
        "tailscale-funnel-snakeup.service"
        "profile-update.timer"
        "homelab-backup.timer"
      ];

      containers = [
        "fic-archive"
        "fic-rules"
        "fic-ntfy"
        "watchdawg-market-1"
        "watchdawg-postgres-1"
        "assessment-manager-demo-backend-1"
      ];

      httpChecks = [
        {
          name = "ficarchive";
          url = "http://${tailnet}:8000/api/stats";
        }
        {
          name = "fic-rules";
          url = "http://${tailnet}:8765/";
        }
        {
          name = "ntfy";
          url = "${health.ntfyUrl}/v1/health";
        }
        {
          name = "watchdawg";
          url = "http://127.0.0.1:8081/actuator/health";
        }
        {
          name = "assessment-demo";
          url = "http://127.0.0.1:${toString assessmentDemo.port}/api/health";
        }
        {
          name = "an-archive-of-your-own";
          url = "http://${tailnet}:${toString anArchive.port}/";
        }
        {
          name = "snakeup";
          url = "http://127.0.0.1:${toString snakeup.port}/api/health";
        }
        # Through tailscaled's Serve proxy, i.e. what Funnel forwards to.
        {
          name = "funnel-assessment-demo";
          url = "https://${health.tailnetFqdn}:${toString assessmentDemo.funnelPort}/api/health";
        }
        {
          name = "funnel-snakeup";
          url = "https://${health.tailnetFqdn}:${toString snakeup.funnelPort}/api/health";
        }
      ];
    };

  # ============================================================================
  # LOGGING
  # ============================================================================

  services.journald.settings.Journal.SystemMaxUse = "500M";

  # ============================================================================
  # SYSTEM
  # ============================================================================

  system.stateVersion = "26.11";
}
