{ self }:
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.swiss-address;
  inherit (cfg)
    admin
    importer
    provisioning
    migration
    statistics
    backup
    recovery
    ;
  container = admin.execution == "docker-exec";
  server = config.services.swiss-address-db2 or { };
  selected =
    provisioning.enable
    || migration.enable
    || importer.enable
    || statistics.enable
    || backup.enable
    || recovery.enable;
  inherit (lib) mkOption types escapeShellArg;
  opt =
    type: default: description:
    mkOption { inherit type default description; };
  runtimePath = types.addCheck types.str (
    s:
    !builtins.hasContext s
    && builtins.match "/([^/[:cntrl:]]+/)*[^/[:cntrl:]]+" s != null
    && !lib.hasPrefix "/nix/store/" s
    && s != "/nix/store"
    && !lib.any (x: x == "." || x == "..") (lib.splitString "/" s)
  );
  optionalPath = opt (types.nullOr runtimePath) null;
  calendar = opt (types.nullOr (types.addCheck types.singleLineStr (s: s != ""))) null;
  db = cfg.database.name;
  product = self.packages.${pkgs.stdenv.hostPlatform.system}.default;
  inherit (import ../db2/admin-runtime.nix { inherit product pkgs; }) role withMaintenanceLock;
  clp = lib.defaultTo importer.clpDirectory admin.clpDirectory;
  instance = lib.defaultTo importer.instance admin.instance;
  odbc = lib.defaultTo cfg.odbc.directory admin.odbcDirectory;
  lock = "/run/swiss-address-maintenance";
  libs = [
    pkgs.coreutils
    pkgs.util-linux
    pkgs.gnugrep
    pkgs.systemd
  ]
  ++ lib.optional container pkgs.docker;
  resume = pkgs.writeShellApplication {
    name = "swiss-address-resume-reader";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.systemd
    ];
    text = builtins.readFile ../admin/resume.sh;
  };
  # Use the profile's admitted ID, never a name newly attached by another invocation.
  checkContainer = ''
    with_maintenance_lock=${withMaintenanceLock}
    profile_image=${escapeShellArg (server.image or "")}
    ${builtins.readFile ../admin/check-container.sh}
  '';
  operation = name: user: body: {
    description = "SwissAddress ${name} on ${db}";
    restartIfChanged = false;
    after = lib.optional container "docker-postdata.service";
    requisite = lib.optional container "docker-postdata.service";
    path = libs;
    environment =
      if container then
        { DOCKER_HOST = "unix:///run/docker.sock"; }
      else
        (
          {
            SWISS_ADDRESS_ADMIN_DATABASE = db;
            DB2CODEPAGE = "1208";
            ODBCSYSINI = odbc;
            ODBCINI = "${odbc}/odbc.ini";
          }
          // lib.optionalAttrs (instance != null) { DB2INSTANCE = instance; }
        );
    script = ''
      set -euo pipefail
      exec 9<${lock}
      ${pkgs.util-linux}/bin/flock -n 9 || { echo 'Another SwissAddress maintenance operation holds the host lock.' >&2; exit 1; }
      ${lib.optionalString container checkContainer}
      ${lib.optionalString (
        !container && user != "root" && clp != null
      ) ''export PATH=${escapeShellArg clp}:"$PATH"''}
      ${body}
    '';
    serviceConfig = {
      Type = "oneshot";
      User = if container then "root" else user;
      SupplementaryGroups = [ "swiss-address-maintenance" ];
      UMask = "0077";
      LimitCORE = 0;
      Restart = "no";
      TimeoutStartSec = "4h";
      TimeoutStopSec = "60s";
    }
    // lib.optionalAttrs (container || user != "chaddrw") {
      ProtectKernelLogs = true;
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectControlGroups = true;
      RestrictRealtime = true;
    }
    // lib.optionalAttrs container {
      UnsetEnvironment = [ "DOCKER_CONTEXT" ];
      # Filesystem controls apply to the host client, not to Docker's daemon.
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = "read-only";
      PrivateDevices = true;
      PrivateTmp = true;
      RestrictAddressFamilies = [ "AF_UNIX" ];
      ReadWritePaths = lib.optional (name == "import") (
        server.storage.workDirectory or "/srv/postdata/work"
      );
    }
    // lib.optionalAttrs (!container && user != "root") {
      ProtectSystem = "full";
      # The native writer delegates fixed-target RUNSTATS through sudo.
      NoNewPrivileges = user != "chaddrw";
    };
  };
  runAs =
    user:
    if container then
      "${role}/bin/postdata-role ${user} swiss-address"
    else
      "${cfg.package}/bin/swiss-address";
  timer = unit: schedule: {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = schedule;
      Persistent = false;
      Unit = "${unit}.service";
    };
  };
  # The admitted work mount is visible at /work to the fixed writer. A
  # unit-specific marker lets the writer observe a lost docker exec client.
  workMount = escapeShellArg (server.storage.workDirectory or "/srv/postdata/work");
  cleanupImport = pkgs.writeShellApplication {
    name = "swiss-address-finish-container-import";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      [[ $INVOCATION_ID =~ ^[0-9a-f]{32}$ ]]
      marker=${workMount}/.unit-import-"$INVOCATION_ID"
      if [[ -d $marker ]]; then rmdir -- "$marker"; fi
    '';
  };
  archive = lib.defaultTo "" importer.archive;
  work = lib.defaultTo (
    if container then "/work" else "/var/lib/swiss-address-import"
  ) importer.workDirectory;
  rootedUnder = parent: child: lib.hasPrefix (parent + "/") child;
  nativeProvision = pkgs.runCommand "swiss-address-native-provision" { } ''
    mkdir -p "$out"
    cp ${../../db/provision.sh} "$out/provision.sh"
    cp ${../../db/authorize.sh} "$out/authorize.sh"
  '';
  migrationDir = ../../db/migrations;
  hashes = map (name: builtins.hashFile "sha256" (migrationDir + "/${name}")) (
    lib.filter (name: builtins.match "[0-9]{3}_.*\\.sql" name != null) (
      builtins.attrNames (builtins.readDir migrationDir)
    )
  );
  manifestScript =
    name: script:
    pkgs.writeText "swiss-address-${name}.sh" ''
      expected=(${lib.escapeShellArgs hashes})
      ${builtins.readFile ../admin/manifest.sh}
      ${builtins.readFile script}
    '';
  classification = manifestScript "classify-existing" ../admin/classify.sh;
  physical = manifestScript "physical-maintenance" ../admin/physical.sh;
in
{
  options.services.swiss-address = {
    admin = {
      execution = opt (types.enum [
        "host"
        "docker-exec"
      ]) "host" "Run under native database-host identities or in the admitted local Community instance.";
      containerName = opt (types.enum [ "postdata" ]) "postdata" "Qualified local container identity.";
      instance = opt (types.nullOr (
        types.strMatching "[a-zA-Z][a-zA-Z0-9_]*"
      )) null "Native Db2 instance. Defaults to importer.instance for legacy writer configurations.";
      clpDirectory = optionalPath "Absolute native IBM CLP executable directory.";
      odbcDirectory = optionalPath "Native local-authentication ODBC configuration directory. Defaults to odbc.directory.";
    };
    provisioning = {
      enable = lib.mkEnableOption "the explicit, fixed-target provisioning unit";
      dataDirectory = optionalPath "Confirmed database creation path on the instance host (inside the container for docker-exec).";
    };
    migration.enable = lib.mkEnableOption "the manually invoked schema-owner migration unit";
    statistics.enable = lib.mkEnableOption "explicit owner maintenance of the fixed project statistics";
    importer = {
      workDirectory = optionalPath "Persistent writer-owned work parent. Defaults to the service state directory or /work.";
      expectedSha256 = opt (types.nullOr (
        types.strMatching "[0-9a-f]{64}"
      )) null "Required archive digest for a schedule. Verified against the bytes staged by Rust.";
      calendar = calendar "Optional systemd calendar for an operator-staged, digest-pinned archive.";
    };
    backup = {
      enable = lib.mkEnableOption "the explicit offline physical backup unit for the local Community profile";
      directory = optionalPath "Host backup mount. Must match the admitted server's backup directory.";
      calendar = calendar "Operator-approved offline maintenance window. Missed runs are skipped.";
      minimumFreeMiB =
        opt types.ints.positive 8192
          "Minimum free MiB on the backup destination. Size for this database before enabling.";
      stopUnits = opt (types.listOf (
        types.enum [ "swiss-address.service" ]
      )) [ ] "Local readers the operator authorizes backup to stop and resume.";
    };
    recovery = {
      enable = lib.mkEnableOption "explicit restore to POSTDR in an isolated, empty Community instance";
      backupSet = opt (types.nullOr (
        types.strMatching "set\\.[A-Za-z0-9]{8}"
      )) null "Verified, privately transferred backup set directory under /backup.";
      timestamp = opt (types.nullOr (
        types.strMatching "[0-9]{14}"
      )) null "Explicit Db2 backup timestamp.";
    };
  };
  config = lib.mkMerge [
    {
      assertions = [
        {
          assertion = importer.calendar == null || (importer.enable && importer.expectedSha256 != null);
          message = "A scheduled importer requires explicit enablement and expectedSha256.";
        }
        {
          assertion = backup.calendar == null || backup.enable;
          message = "Select backup.enable before scheduling an offline maintenance window.";
        }
      ];
    }
    (lib.mkIf (selected && cfg.backend == "db2") {
      assertions = [
        {
          assertion = !container || ((server.enable or false) && db == "POSTDATA");
          message = "docker-exec requires the enabled local postdata instance and database.name = POSTDATA.";
        }
        {
          assertion =
            !container
            || lib.all (x: x == null) [
              admin.instance
              admin.clpDirectory
              admin.odbcDirectory
              importer.instance
              importer.clpDirectory
              importer.statisticsHelper
            ];
          message = "docker-exec uses fixed in-container identities, CLP, ODBC and statistics helper. Remove native overrides.";
        }
        {
          assertion =
            (admin.instance == null || importer.instance == null || admin.instance == importer.instance)
            && (
              admin.clpDirectory == null
              || importer.clpDirectory == null
              || admin.clpDirectory == importer.clpDirectory
            );
          message = "Conflicting admin and importer CLP or instance settings. Select one local installation.";
        }
        {
          assertion = container || (instance != null && instance != "");
          message = "Select the database-host admin.instance (or legacy importer.instance).";
        }
        {
          assertion =
            !importer.enable
            || (
              importer.archive != null
              && runtimePath.check archive
              && (
                if container then
                  rootedUnder "/incoming" archive && (work == "/work" || rootedUnder "/work" work)
                else
                  clp != null
                  && importer.statisticsHelper != null
                  && lib.hasPrefix "/" importer.statisticsHelper
                  && lib.hasPrefix "/" clp
              )
            );
          message = "Select a staged runtime ZIP and trusted writer prerequisites. Container paths must be inside /incoming and /work.";
        }
        {
          assertion = !(backup.enable || recovery.enable) || container;
          message = "The automated physical backup and restore profile requires docker-exec. Native or remote DBAs own their physical backups.";
        }
        {
          assertion =
            backup.directory == null || backup.directory == (server.storage.backupDirectory or null);
          message = "backup.directory must identify the verified server backup mount.";
        }
        {
          assertion = backup.stopUnits == [ ] || cfg.enable;
          message = "backup.stopUnits can select only the enabled local SwissAddress API.";
        }
        {
          assertion = !recovery.enable || (recovery.backupSet != null && recovery.timestamp != null);
          message = "Select a specific backupSet and timestamp for an isolated restore.";
        }
        {
          assertion = !statistics.enable || container || clp != null;
          message = "Native statistics maintenance requires admin.clpDirectory.";
        }
        {
          assertion =
            !provisioning.enable
            || (
              if container then
                provisioning.dataDirectory == "/database/data"
              else
                provisioning.dataDirectory == "/data/dbstorage/swiss-address"
                && lib.elem db [
                  "CHADDR"
                  "CHADDRT"
                ]
                && instance == "db2inst1"
            );
          message = "Provisioning requires explicit confirmation of the profile's fixed data path, target and instance.";
        }
      ];
      users.groups.swiss-address-maintenance = { };
      systemd.tmpfiles.rules = [ "d ${lock} 0750 root swiss-address-maintenance -" ];
      environment.systemPackages = lib.optional provisioning.enable (
        pkgs.writeShellApplication {
          name = "postdata-provision";
          runtimeInputs = [ pkgs.systemd ];
          text = "exec systemctl start swiss-address-provision.service";
        }
      );
      systemd.services = {
        swiss-address-provision = lib.mkIf provisioning.enable (
          lib.recursiveUpdate
            (operation "provisioning" "root" (
              if container then
                ''
                  product=${product}
                  classification=${classification}
                  ${builtins.readFile ../admin/provision.sh}
                ''
              else
                ''
                  [[ $(id -u) == 0 && $(hostname -s) == BBW141VB01 ]] || {
                    echo 'Native provisioning requires the approved reference host and root identity.' >&2
                    exit 1
                  }
                  if [[ -e "$STATE_DIRECTORY/${db}.pending" ]]; then
                    echo 'Incomplete native provisioning. Inspect the pending receipt and durable database state.' >&2
                    exit 1
                  fi
                  if [[ -e /var/lib/swiss-address/db-setup/${db} || -e "$STATE_DIRECTORY/${db}.created" ]]; then
                    sudo -n -iu db2inst1 bash -c '. "$HOME/sqllib/db2profile"; exec bash -s -- "$1"' bash ${escapeShellArg db} < ${classification}
                    echo 'Existing compatible manifest. Provisioning replay refused.' >&2
                    exit 1
                  fi
                  printf '%s\n' ${escapeShellArg db} > "$STATE_DIRECTORY/${db}.pending"
                  sync -f "$STATE_DIRECTORY"
                  ${pkgs.bash}/bin/bash ${nativeProvision}/provision.sh ${escapeShellArg db}
                  mv -T "$STATE_DIRECTORY/${db}.pending" "$STATE_DIRECTORY/${db}.created"
                ''
            ))
            {
              path =
                libs
                ++ lib.optionals (!container) [
                  pkgs.sudo
                  pkgs.shadow
                  pkgs.acl
                  pkgs.gawk
                  pkgs.hostname
                  pkgs.glibc.getent
                  pkgs.bash
                ];
              serviceConfig.StateDirectory = "swiss-address-provision";
              serviceConfig.StateDirectoryMode = "0700";
            }
        );
        swiss-address-migrate = lib.mkIf migration.enable (
          operation "migration" "chaddrm" "exec ${runAs "chaddrm"} migrate ${escapeShellArg db}"
        );
        swiss-address-statistics = lib.mkIf statistics.enable (
          operation "statistics" "chaddrm" "exec ${runAs "chaddrm"} refresh-stats ${escapeShellArg db}"
        );
        swiss-address-import = lib.mkIf importer.enable (
          lib.recursiveUpdate
            (operation "import" "chaddrw" ''
              ${
                if container then "docker exec --user chaddrw \"$cid\" test -r" else "test -r"
              } ${escapeShellArg archive} || { echo "Staged archive is missing or unreadable." >&2; exit 1; }
              ${lib.optionalString container ''
                [[ $INVOCATION_ID =~ ^[0-9a-f]{32}$ ]]
                mkdir -m 0755 -- ${workMount}/.unit-import-"$INVOCATION_ID"
                export SWISS_ADDRESS_IMPORT_MARKER=/work/.unit-import-"$INVOCATION_ID"
              ''}
              ${lib.optionalString (
                !container && importer.statisticsHelper != null
              ) "export SWISS_ADDRESS_STATS_HELPER=${escapeShellArg importer.statisticsHelper}"}
              exec ${runAs "chaddrw"} import ${escapeShellArg db} --archive ${escapeShellArg archive} --work-parent ${escapeShellArg work} \
                ${lib.optionalString (
                  importer.expectedSha256 != null
                ) "--expected-sha256 ${lib.escapeShellArg importer.expectedSha256}"}
            '')
            (
              if container then
                {
                  serviceConfig.ExecStopPost = "${cleanupImport}/bin/swiss-address-finish-container-import";
                }
              else
                lib.optionalAttrs (importer.workDirectory == null) {
                  serviceConfig = {
                    StateDirectory = "swiss-address-import";
                    StateDirectoryMode = "0700";
                    WorkingDirectory = work;
                  };
                }
            )
        );
        swiss-address-backup = lib.mkIf backup.enable (
          lib.recursiveUpdate
            (operation "offline backup" "root" ''
              minimum_free=${toString backup.minimumFreeMiB}
              stop_reader=${if backup.stopUnits == [ ] then "no" else "yes"}
              resume_command=${resume}/bin/swiss-address-resume-reader
              physical_script=${physical}
              ${builtins.readFile ../admin/backup.sh}
            '')
            {
              serviceConfig = {
                StateDirectory = "swiss-address-backup";
                StateDirectoryMode = "0700";
                ExecStopPost = "${resume}/bin/swiss-address-resume-reader";
              };
            }
        );
        swiss-address-backup-resume = lib.mkIf backup.enable {
          wantedBy = [ "multi-user.target" ];
          unitConfig.ConditionPathExists = "/var/lib/swiss-address-backup/resume-reader";
          # Do not start this recovery helper as a side effect of a configuration switch.
          restartIfChanged = false;
          serviceConfig = {
            LimitCORE = 0;
            NoNewPrivileges = true;
            ProtectSystem = "strict";
            ReadWritePaths = [ "/var/lib/swiss-address-backup" ];
            Type = "oneshot";
            ExecStart = "${resume}/bin/swiss-address-resume-reader --boot";
            TimeoutStartSec = 120;
          };
        };
        swiss-address-restore-database = lib.mkIf recovery.enable (
          operation "isolated restore" "root" ''
            args=${escapeShellArg "${lib.defaultTo "" recovery.backupSet} ${lib.defaultTo "" recovery.timestamp}"}
            docker exec -i "$cid" "$with_maintenance_lock" su - db2inst1 -c "bash -s -- check-restore $args" < ${physical}
            docker exec "$cid" "$with_maintenance_lock" mkdir -m 0700 /database/postdr
            docker exec "$cid" "$with_maintenance_lock" chown db2inst1:chaddrm /database/postdr
            # Local clients traverse this directory to open sqldbdir. Replace
            # inherited access and default ACLs on this fresh reservation only.
            docker exec "$cid" "$with_maintenance_lock" setfacl -k --set=u::rwx,u:chaddrr:--x,g::--x,m::--x,o::--- /database/postdr
            docker exec -i "$cid" "$with_maintenance_lock" su - db2inst1 -c "bash -s -- restore $args" < ${physical}
          ''
        );
      };
      systemd.timers.swiss-address-import = lib.mkIf (importer.enable && importer.calendar != null) (
        timer "swiss-address-import" importer.calendar
      );
      systemd.timers.swiss-address-backup = lib.mkIf (backup.enable && backup.calendar != null) (
        timer "swiss-address-backup" backup.calendar
      );
    })
  ];
}
