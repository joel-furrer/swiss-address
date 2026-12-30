{ settings }:
{
  config,
  lib,
  options,
  utils,
  ...
}:
let
  cfg = config.services.swiss-address;
  inherit (cfg)
    importer
    migration
    postgres
    database
    ;
  inherit (lib) types mkIf mkOption;
  pg = cfg.backend == "postgres";
  local = pg && lib.hasPrefix "/" postgres.host;
  admin = migration.enable || importer.enable;
  owner = if pg then "swiss-address-owner" else "swiss-address";
  identifier = types.strMatching "[a-zA-Z_][a-zA-Z0-9_-]{0,62}";
  runtimePath =
    path:
    !builtins.hasContext path
    && builtins.match "/([^/[:cntrl:]%]+/)*[^/[:cntrl:]%]+" path != null
    && !lib.hasPrefix "/nix/store/" path
    && path != "/nix/store"
    && !lib.any (part: part == "." || part == "..") (lib.splitString "/" path);
  declared = opt: opt.highestPrio < (lib.mkOptionDefault null).priority;
  opts = options.services.swiss-address;
  # Do not accept a misspelled PostgreSQL connection through an ignored Db2 setting.
  db2Only = [
    opts.database.host
    opts.database.port
    opts.database.name
    opts.database.user
    opts.database.dsn
    opts.database.tls.caFile
    opts.database.tls.enable
  ]
  ++ builtins.attrValues opts.odbc;
  credentials =
    path:
    lib.optionalAttrs (path != null) {
      LoadCredential = "db-password:${path}";
      Environment = "SWISS_ADDRESS_PASSWORD_FILE=%d/db-password";
    };
  dependencies =
    if local && (config.services.postgresql.enable or false) then
      [ "postgresql-setup.service" ]
    else
      [ ];
  operation = command: args: {
    description = "SwissAddress ${cfg.backend} ${command}";
    restartIfChanged = false;
    after = dependencies;
    requires = dependencies;
    serviceConfig = {
      Type = "oneshot";
      ExecStart = utils.escapeSystemdExecArgs (
        [
          "${cfg.package}/bin/swiss-address"
          command
          "--config"
          (settings postgres.owner)
        ]
        ++ args
      );
      User = owner;
      Group = owner;
      TimeoutStartSec = "4h";
      TimeoutStopSec = "60s";
      UMask = "0077";
      LimitCORE = 0;
      CapabilityBoundingSet = "";
      NoNewPrivileges = true;
      PrivateDevices = true;
      PrivateTmp = true;
      ProtectHome = true;
      ProtectSystem = "strict";
      ProtectKernelLogs = true;
      ProtectKernelModules = true;
      ProtectKernelTunables = true;
      ProtectControlGroups = true;
      RestrictSUIDSGID = true;
      RestrictAddressFamilies = [
        "AF_UNIX"
      ]
      ++ lib.optionals (pg && !local) [
        "AF_INET"
        "AF_INET6"
      ];
    }
    // (
      if pg then
        credentials postgres.ownerPasswordFile
      else
        {
          StateDirectory = "swiss-address";
          StateDirectoryMode = "0700";
        }
    );
  };
in
{
  options.services.swiss-address = {
    backend = mkOption {
      type = types.enum [
        "db2"
        "sqlite"
        "postgres"
      ];
      default = "db2";
      description = "Persistence backend for the service, migration and import commands.";
    };
    sqlite.path = mkOption {
      type = types.strMatching "/var/lib/swiss-address/[a-zA-Z0-9_-][a-zA-Z0-9_.-]*";
      default = "/var/lib/swiss-address/directory.db";
      description = "SQLite file directly inside the private service state directory.";
    };
    postgres = {
      host = mkOption {
        type = types.addCheck types.str (
          s: runtimePath s || builtins.match "[a-zA-Z0-9][a-zA-Z0-9.-]*" s != null
        );
        default = "/run/postgresql";
        description = "PostgreSQL socket directory or certificate-matching DNS hostname.";
      };
      port = mkOption {
        type = types.ints.between 1 65535;
        default = 5432;
        description = "PostgreSQL socket or TCP port.";
      };
      database = mkOption {
        type = identifier;
        default = "swiss-address-owner";
        description = "Name of the dedicated PostgreSQL database.";
      };
      reader = mkOption {
        type = identifier;
        default = "swiss-address";
        description = "Read-only PostgreSQL login. For TCP supply database.passwordFile.";
      };
      owner = mkOption {
        type = identifier;
        default = "swiss-address-owner";
        description = "PostgreSQL schema owner used only for manual maintenance.";
      };
      ownerPasswordFile = mkOption {
        type = types.nullOr (types.addCheck types.str runtimePath);
        default = null;
        description = "Absolute runtime path to the PostgreSQL maintenance password.";
      };
    };
  };
  config = lib.mkIf (cfg.backend != "db2") {
    assertions = [
      {
        assertion =
          !lib.any declared db2Only
          && !cfg.provisioning.enable
          && !cfg.statistics.enable
          && !cfg.backup.enable
          && !cfg.recovery.enable
          && cfg.admin.execution == "host"
          && cfg.admin.instance == null
          && cfg.admin.clpDirectory == null
          && cfg.admin.odbcDirectory == null
          && importer.clpDirectory == null
          && importer.instance == null
          && importer.statisticsHelper == null
          && importer.workDirectory == null
          && importer.calendar == null;
        message = "Remove Db2 options and schedules when using the manual SQLite or PostgreSQL units.";
      }
      {
        assertion =
          if pg then
            !declared opts.sqlite.path
          else
            !lib.any declared (builtins.attrValues opts.postgres)
            && database.passwordFile == null
            && !database.useSystemdCredential;
        message = "Select only settings and credentials for the chosen SwissAddress backend.";
      }
      {
        assertion = !importer.enable || (importer.archive != null && runtimePath importer.archive);
        message = "Set importer.archive to an absolute runtime path outside the Nix store.";
      }
      {
        assertion =
          !pg
          || (
            postgres.reader != postgres.owner
            && !(database.passwordFile != null && database.useSystemdCredential)
            && (postgres.ownerPasswordFile == null || postgres.ownerPasswordFile != database.passwordFile)
            && (
              local
              || (
                (!cfg.enable || database.passwordFile != null || database.useSystemdCredential)
                && (!admin || postgres.ownerPasswordFile != null)
              )
            )
          );
        message = "Use distinct PostgreSQL reader and owner roles, and provide separate runtime credentials for TCP connections.";
      }
    ];
    users.groups.${owner} = mkIf admin { };
    users.users.${owner} = mkIf admin {
      isSystemUser = true;
      group = owner;
    };
    systemd.services = {
      swiss-address = mkIf (cfg.enable && pg) {
        after = dependencies;
        # Stay live across server restarts. Readiness follows database health.
        wants = dependencies;
        serviceConfig =
          credentials database.passwordFile
          // lib.optionalAttrs database.useSystemdCredential {
            Environment = "SWISS_ADDRESS_PASSWORD_FILE=%d/db-password";
          };
      };
      swiss-address-migrate = mkIf migration.enable (operation "migrate" [ ]);
      swiss-address-import = mkIf importer.enable (
        operation "import" (
          [
            "--archive"
            (lib.defaultTo "" importer.archive)
          ]
          ++ lib.optionals (importer.expectedSha256 != null) [
            "--expected-sha256"
            importer.expectedSha256
          ]
        )
      );
    };
  };
}
