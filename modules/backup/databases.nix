{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.fleet.backup.databases;

  backupSqliteCalls = concatStringsSep "\n" (
    mapAttrsToList (name: path: "backup_sqlite ${escapeShellArg name} ${escapeShellArg path}") cfg.sqlite
  );

  backupPostgresCalls = concatStringsSep "\n" (
    mapAttrsToList (
      name: db:
      "backup_postgres ${
        concatMapStringsSep " " escapeShellArg [
          name
          db.container
          db.user
          db.database
        ]
      }"
    ) cfg.postgres
  );

  # Nightly snapshot of every registered database. Each run is a UTC-stamped
  # directory under cfg.directory with gzipped sqlite copies, pg_dump custom
  # dumps, SHA256SUMS, and a FAILED file listing any database that failed.
  backupScript = pkgs.writeShellApplication {
    name = "homelab-backup";
    runtimeInputs = with pkgs; [
      coreutils
      findutils
      gzip
      openssh
      rsync
      sqlite
      util-linux
      config.virtualisation.docker.package
    ];
    text = ''
      shopt -s nullglob
      umask 077

      dest_root=${escapeShellArg cfg.directory}
      stamp=$(date -u +%Y%m%dT%H%M%SZ)
      run_dir=$dest_root/$stamp
      staging=$(mktemp -d /var/tmp/homelab-backup.XXXXXX)
      chmod 0711 "$staging"
      trap 'rm -rf "$staging"' EXIT
      failures=()

      # Run sqlite3 as the database's owner. Opening a WAL database as root can
      # leave root-owned -wal/-shm files beside it, which the app then cannot
      # open. CAP_DAC_READ_SEARCH lets the owner through parents it cannot enter
      # (e.g. /var/lib/private for DynamicUser), since sqlite opens full paths.
      backup_sqlite() {
        local name=$1 src=$2 owner work
        if [[ ! -f $src ]]; then
          echo "MISSING $name: $src" >&2; failures+=("$name"); return
        fi
        owner=$(stat -c %u "$src")
        work=$staging/$name
        install -d -m 0700 -o "$owner" "$work"
        if setpriv --reuid="$owner" --regid="$(stat -c %g "$src")" --clear-groups \
             --inh-caps=+dac_read_search --ambient-caps=+dac_read_search \
             sqlite3 "$src" ".backup '$work/$name.sqlite3'" \
           && [[ $(sqlite3 "$work/$name.sqlite3" 'PRAGMA integrity_check;') == ok ]]; then
          gzip -6 "$work/$name.sqlite3"
          mv "$work/$name.sqlite3.gz" "$staging/"
          echo "OK $name"
        else
          echo "FAILED $name" >&2; failures+=("$name")
        fi
        rm -rf "$work"
      }

      # docker exec rather than docker compose exec: the compose form parses
      # compose.yaml, which needs the app's sops env file.
      backup_postgres() {
        local name=$1 container=$2 user=$3 db=$4
        if docker exec "$container" pg_dump -U "$user" -d "$db" -Fc > "$staging/$name.dump" \
           && [[ -s $staging/$name.dump ]]; then
          echo "OK $name"
        else
          echo "FAILED $name" >&2; failures+=("$name"); rm -f "$staging/$name.dump"
        fi
      }

      ${backupSqliteCalls}
      ${backupPostgresCalls}

      (cd "$staging" && files=(*.gz *.dump) && ((''${#files[@]})) && sha256sum -- "''${files[@]}" > SHA256SUMS) || true
      if ((''${#failures[@]})); then
        printf '%s\n' "''${failures[@]}" > "$staging/FAILED"
      fi
      mkdir -p "$dest_root"
      chmod 0700 "$dest_root"
      mv "$staging" "$run_dir"
      chmod 0700 "$run_dir"
      trap - EXIT
      echo "Backup written: $run_dir"

      # Retention: by age, but never the newest complete run.
      newest_ok=$(find "$dest_root" -mindepth 1 -maxdepth 1 -type d -name '20*' \
        ! -exec test -e '{}/FAILED' ';' -printf '%f\n' | sort | tail -1)
      find "$dest_root" -mindepth 1 -maxdepth 1 -type d -name '20*' -mtime +${toString cfg.retentionDays} \
        ! -name "$newest_ok" -exec rm -rf {} +
      ${optionalString (cfg.rsyncTarget != null) ''

        rsync -a --delete "$dest_root/" ${escapeShellArg "${cfg.rsyncTarget}/"}
        echo ${escapeShellArg "Copied to ${cfg.rsyncTarget}"}
      ''}
      if ((''${#failures[@]})); then
        echo "Failed: ''${failures[*]}" >&2
        exit 1
      fi
    '';
  };
in
{
  # ============================================================================
  # MODULE OPTIONS
  # ============================================================================

  options.fleet.backup.databases = {
    enable = mkEnableOption "nightly snapshots of the host's sqlite and Postgres databases";

    directory = mkOption {
      type = types.str;
      default = "/var/backups/homelab";
      description = ''
        Root of the backups: one UTC-stamped directory per run, root 0700.
        On a single-disk host this protects against bad writes, not disk loss.
      '';
    };

    retentionDays = mkOption {
      type = types.ints.positive;
      default = 14;
      description = "Runs older than this are deleted, except the newest one without a FAILED marker.";
    };

    onCalendar = mkOption {
      type = types.str;
      default = "*-*-* 03:30:00";
      description = "When the backup runs (systemd OnCalendar), with up to 10 minutes of random delay.";
    };

    sqlite = mkOption {
      type = types.attrsOf types.str;
      default = { };
      example = literalExpression ''
        { fic-archive = "''${config.fleet.apps.fic.dataDir}/archive.sqlite3"; }
      '';
      description = ''
        sqlite databases to snapshot, by name. Each is copied with sqlite3
        .backup (consistent even for a WAL database in use) as the file's
        owner, checked with PRAGMA integrity_check, and saved as
        <name>.sqlite3.gz.
      '';
    };

    postgres = mkOption {
      type = types.attrsOf (
        types.submodule {
          options = {
            container = mkOption {
              type = types.str;
              description = "The running Postgres container, as `docker exec` names it.";
            };
            user = mkOption {
              type = types.str;
              description = "Role pg_dump connects as.";
            };
            database = mkOption {
              type = types.str;
              description = "Database to dump.";
            };
          };
        }
      );
      default = { };
      example = literalExpression ''
        {
          watchdawg = {
            container = "watchdawg-postgres-1";
            user = "watchdawg";
            database = "watchdawg";
          };
        }
      '';
      description = ''
        Postgres databases to dump, by name, with
        `docker exec <container> pg_dump -Fc` into <name>.dump.
      '';
    };

    rsyncTarget = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "backup@homelab-pro:/srv/backups/homelab";
      description = ''
        Optional off-host copy: after each run the backup directory is
        mirrored here with `rsync -a --delete`, using root's SSH key (not
        managed by this module).
      '';
    };
  };

  # ============================================================================
  # MODULE IMPLEMENTATION
  # ============================================================================

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.postgres == { } || config.fleet.virtualisation.docker.enable;
        message = "fleet.backup.databases.postgres dumps through docker: set fleet.virtualisation.docker.enable.";
      }
      {
        assertion = all (name: builtins.match "[A-Za-z0-9._-]+" name != null) (
          attrNames cfg.sqlite ++ attrNames cfg.postgres
        );
        message = "fleet.backup.databases: names must match [A-Za-z0-9._-]+, since they become file names.";
      }
    ];

    systemd.tmpfiles.rules = [ "d ${cfg.directory} 0700 root root -" ];

    # --------------------------------------------------------------------------
    # SERVICE
    # Runs as root: it reads every app's files and runs docker exec. The exit
    # code is non-zero if any database failed, while the rest are still saved.
    # --------------------------------------------------------------------------

    systemd.services.homelab-backup = {
      description = "Snapshot every database on this host";
      after = [ "docker.service" ];
      wants = [ "docker.service" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = getExe backupScript;
        TimeoutStartSec = "1h";
        Nice = 10;
        IOSchedulingClass = "idle";
      };
    };

    systemd.timers.homelab-backup = {
      description = "Nightly database snapshots";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = cfg.onCalendar;
        RandomizedDelaySec = "10min";
        Persistent = true;
      };
    };
  };
}
