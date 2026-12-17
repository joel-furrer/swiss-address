{ self, pkgs }:
let
  inherit (pkgs) lib;
  evaluate =
    settings:
    (pkgs.nixos {
      imports = [
        self.nixosModules.default
        self.nixosModules.db2
      ];
      services.swiss-address = settings;
      system.stateVersion = "26.05";
    }).config;
  native = {
    admin.instance = "db2inst1";
    database.name = "CHADDRT";
  };
  writer = evaluate (
    native
    // {
      importer = {
        enable = true;
        archive = "/srv/controlled/source.zip";
        clpDirectory = "/opt/ibm/bin";
        statisticsHelper = "/etc/project/owner-gateway";
      };
    }
  );
  maintenance = evaluate (native // { migration.enable = true; });
  local =
    (pkgs.nixos {
      imports = [
        self.nixosModules.default
        self.nixosModules.db2
      ];
      system.stateVersion = "26.05";
      services.swiss-address-db2 = {
        enable = true;
        acceptLicense = true;
        credentials.environmentFile = "/run/fixture/env";
        credentials.readerPasswordFile = "/run/fixture/reader";
      };
      services.swiss-address = {
        database.name = "POSTDATA";
        admin.execution = "docker-exec";
        provisioning = {
          enable = true;
          dataDirectory = "/database/data";
        };
        migration.enable = true;
        statistics.enable = true;
        importer = {
          enable = true;
          archive = "/incoming/staged.zip";
          expectedSha256 = lib.concatStrings (lib.replicate 64 "a");
          calendar = "weekly";
        };
        backup = {
          enable = true;
          calendar = "Sun 03:00";
        };
        recovery = {
          enable = true;
          backupSet = "set.abcdefgh";
          timestamp = "20401102113000";
        };
      };
    }).config;
  units = map (s: "swiss-address-" + s) [
    "provision"
    "migrate"
    "import"
    "statistics"
    "backup"
    "restore-database"
  ];
  noAdmin = c: lib.all (n: !(builtins.hasAttr n c.systemd.services)) units;
  rejected =
    opts:
    lib.any (a: !a.assertion && lib.hasInfix "scheduled importer" a.message) (evaluate opts).assertions;
in
assert
  noAdmin (evaluate { })
  && noAdmin (evaluate {
    enable = true;
  });
assert rejected { importer.calendar = "daily"; };
assert !(writer.virtualisation.docker.enable || writer.systemd.services ? swiss-address);
assert !(writer.systemd.timers ? swiss-address-import);
assert writer.systemd.services.swiss-address-import.serviceConfig.User == "chaddrw";
assert maintenance.systemd.services.swiss-address-migrate.serviceConfig.User == "chaddrm";
assert !(maintenance.systemd.services ? swiss-address-import);
assert !(local.systemd.services ? swiss-address);
assert lib.all (
  n:
  let
    u = local.systemd.services.${n};
  in
  u.wantedBy == [ ]
  && u.serviceConfig.Type == "oneshot"
  && u.requisite == [ "docker-postdata.service" ]
  && !(u.serviceConfig ? LoadCredential)
  && !(u.environment ? SWISS_ADDRESS_PASSWORD_FILE)
) units;
assert
  !(
    local.systemd.timers.swiss-address-backup.timerConfig.Persistent
    || local.systemd.timers.swiss-address-import.timerConfig.Persistent
  );
assert lib.all (
  n:
  local.systemd.services.${n}.serviceConfig.LimitCORE == 0
  && local.systemd.services.${n}.serviceConfig.NoNewPrivileges
  && local.systemd.services.${n}.serviceConfig.RestrictAddressFamilies == [ "AF_UNIX" ]
) units;
assert
  local.systemd.services.swiss-address-import.serviceConfig.ReadWritePaths
  == [ "/srv/postdata/work" ];
assert local.systemd.services.swiss-address-migrate.serviceConfig.ReadWritePaths == [ ];
assert maintenance.systemd.services.swiss-address-migrate.serviceConfig.NoNewPrivileges;
assert !writer.systemd.services.swiss-address-import.serviceConfig.NoNewPrivileges;
assert lib.hasInfix "expected-sha256" local.systemd.services.swiss-address-import.script;
assert local.systemd.services.swiss-address-backup.serviceConfig ? ExecStopPost;
assert !(local.systemd.timers ? swiss-address-restore-database);
assert local.systemd.services.swiss-address-restore-database.restartIfChanged == false;
assert lib.hasInfix "CHADDRT" maintenance.systemd.services.swiss-address-migrate.script;
pkgs.runCommand "swiss-address-administration-checks" { } ''
  ${lib.concatMapStringsSep "\n" (
    n: "bash -n ${pkgs.writeText n local.systemd.services.${n}.script}"
  ) units}
  export PATH=${
    lib.makeBinPath [
      pkgs.util-linux
      pkgs.bash
    ]
  }:$PATH
  ${pkgs.python3}/bin/python3 ${./admin-workflows.py} ${../admin} ${
    self.packages.${pkgs.stdenv.hostPlatform.system}.default
  }/bin/swiss-address ${../../research/discovery/fixtures/sorting.utf8} ${../../db/migrations} ${../../db/provision.sh} ${../db2/instance.sh}
  touch "$out"
''
