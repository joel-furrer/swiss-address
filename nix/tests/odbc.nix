{ pkgs, self }:
let
  inherit (pkgs) lib;
  # Use the actual options and assertion definitions. Avoid bootloader and filesystem
  # assertions in the negative cases. Example and VM tests evaluate the full NixOS units.
  evaluate =
    settings:
    (lib.evalModules {
      specialArgs = { inherit pkgs; };
      modules = [
        self.nixosModules.default
        ({ lib, ... }: {
          options = {
            environment.systemPackages = lib.mkOption { type = lib.types.listOf lib.types.package; };
            networking.firewall.allowedTCPPorts = lib.mkOption { type = lib.types.listOf lib.types.port; };
            users = lib.mkOption { type = lib.types.attrs; };
            systemd.tmpfiles.rules = lib.mkOption { type = lib.types.listOf lib.types.str; };
            systemd.timers = lib.mkOption { type = lib.types.attrs; };
            systemd.services = lib.mkOption {
              type = lib.types.attrsOf (
                lib.types.submodule {
                  freeformType = lib.types.attrsOf lib.types.anything;
                }
              );
            };
            assertions = lib.mkOption { type = lib.types.listOf lib.types.unspecified; };
            warnings = lib.mkOption { type = lib.types.listOf lib.types.str; };
          };
          config.services.swiss-address = {
            enable = true;
          }
          // settings;
        })
      ];
    }).config;
  external = {
    settings = {
      database = "POSTDATA";
      dsn = "postal";
      reader = "READ01";
    };
    odbcDirectory = "/etc/postal";
    passwordFile = "/run/test-credential";
  };
  typed = {
    database = {
      name = "POSTDATA";
      dsn = "postal";
      user = "READ01";
      passwordFile = "/run/test-credential";
    };
    odbc.directory = "/etc/postal";
  };
  base = {
    database = {
      host = "db.example.test";
      name = "POSTDATA";
      dsn = "postal";
      user = "READ01";
      passwordFile = "/run/test-credential";
    };
    odbc.driverLibrary = "/opt/ibm/lib64/libdb2o.so";
  };
  update = lib.recursiveUpdate;
  valid =
    settings:
    let
      result = evaluate settings;
      # Force canonical option types as well as all owning-module assertions.
      cfg = result.services.swiss-address;
      check = builtins.deepSeq cfg.database (
        builtins.deepSeq [ cfg.odbc.directory cfg.odbc.driverLibrary cfg.sqlite cfg.postgres ] (
          lib.all (a: a.assertion) result.assertions
        )
      );
      tested = builtins.tryEval check;
    in
    tested.success && tested.value;
  api = settings: (evaluate settings).systemd.services.swiss-address;
  tls = update base {
    database.port = 50001;
    database.tls = {
      enable = true;
      caFile = "/etc/ca/a&b.pem";
    };
  };
  defaultTls = update tls { database.dsn = null; };
  longTls = update tls { database.dsn = "LongPostal"; };
  driver = pkgs.emptyDirectory;
  overridden = update base {
    odbc = {
      driverLibrary = null;
      driverPackage = driver;
    };
  };
  native = update base {
    database = {
      passwordFile = null;
      useSystemdCredential = true;
    };
  };
  invalid = [
    { sqlite.path = "/var/lib/swiss-address/other.db"; }
    { postgres.database = "mydb"; }
    { migration.enable = true; }
    {
      migration.enable = true;
      admin.execution = "docker-exec";
    }
    { backup.calendar = "daily"; }
    {
      backup.enable = true;
      admin.instance = "db2inst1";
    }
    {
      importer.enable = true;
      admin.instance = "db2inst1";
    }
    {
      provisioning.enable = true;
      admin.instance = "db2inst1";
      provisioning.dataDirectory = "/some/other/location";
    }
    {
      statistics.enable = true;
      admin.instance = "db2inst1";
    }
    {
      migration.enable = true;
      admin.instance = "db2inst1";
      importer.instance = "other";
    }
    { database.host = "db.example.test"; }
    { odbc.mode = "managed"; }
    { odbc.directory = "/etc/site\nODBCINI=elsewhere"; }
    { odbc.directory = ""; }
    { database.port = 50000; }
    { database.tls.enable = true; }
    { database.tls.caFile = "/etc/ca"; }
    { odbc.driverPackage = driver; }
    { database.name = "toolongDB1"; }
    { database.user = "reader"; }
    { database.passwordFile = "/nix/store/test"; }
    { database.passwordFile = "/run/../nix/store/test"; }
    { database.passwordFile = "/run/%n"; }
    { database.passwordFile = "./reader"; }
    { database.passwordFile = "${pkgs.hello}/secret"; }
    (update typed { settings.database = "OTHER"; })
    (update typed { odbcDirectory = "/etc/other"; })
    (update typed { passwordFile = "/run/other"; })
  ]
  ++ map (more: update base more) [
    { database.host = "-bad.example"; }
    { database.host = "bad..example"; }
    { database.host = "https://example.com"; }
    { database.host = "host:50000"; }
    { database.host = "999.2.3.4"; }
    { database.host = "abcd::ef::1"; }
    { database.host = "host\n[extra]"; }
    { database.dsn = "bad]\n[odbc"; }
    { database.dsn = "ODBC"; }
    { database.port = 65536; }
    { database.port = 0; }
    { database.tls.caFile = "/etc/ca"; }
    { database.tls.enable = true; }
    {
      database.tls = {
        enable = true;
        caFile = "relative";
      };
    }
    {
      database.tls = {
        enable = true;
        caFile = "/etc/ca\n";
      };
    }
    { database.useSystemdCredential = true; }
    { database.passwordFile = null; }
    { odbc.mode = "external"; }
    { odbc.directory = "/etc/swiss-address"; }
    { odbc.driverPackage = driver; }
    { odbc.driverLibrary = "/opt/a\nTrace=Yes"; }
  ];
  sqlite = {
    backend = "sqlite";
  };
  postgres = {
    backend = "postgres";
    postgres.host = "db.example.test";
    database.passwordFile = "/run/secrets/reader";
  };
  maintenance = {
    enable = false;
    admin.instance = "db2inst1";
    migration.enable = true;
  };
  env = settings: (api settings).environment;
  configFile = settings: lib.last (lib.splitString " " (api settings).serviceConfig.ExecStart);
in
assert lib.all valid [
  maintenance
  sqlite
  postgres
  (update postgres {
    migration.enable = true;
    postgres.ownerPasswordFile = "/run/secrets/owner";
  })
  { }
  base
  external
  typed
  (update external typed)
  tls
  overridden
  native
  (update base { database.host = "::1"; })
  (update base { database.host = "::ffff:192.0.2.1"; })
  (update base { database.host = "db.example.test."; })
  (update base { database.host = "127.0.0.1"; })
];
assert lib.all (settings: !valid settings) invalid;
assert lib.all (settings: !valid settings) [
  (update maintenance { sqlite.path = "/var/lib/swiss-address/other.db"; })
  (update maintenance { postgres.database = "mydb"; })
  (update sqlite { database.passwordFile = "/run/secrets/reader"; })
  (update sqlite { sqlite.path = "/var/lib/swiss-address/../outside"; })
  (update sqlite { odbc.directory = "/etc/odbc"; })
  (update sqlite {
    importer.enable = true;
    importer.archive = "/nix/store/source.zip";
  })
  (update sqlite { statistics.enable = true; })
  (update postgres { database.passwordFile = null; })
  (update postgres { database.host = "other.example.test"; })
  (update postgres { migration.enable = true; })
  (update postgres { postgres.ownerPasswordFile = "/run/secrets/reader"; })
  (update postgres { postgres.ownerPasswordFile = "/nix/store/owner"; })
  (update postgres { postgres.owner = "swiss-address"; })
];
assert (env { }).ODBCSYSINI == "/etc/swiss-address";
assert (env external).ODBCINI == "/etc/postal/odbc.ini" && !(env external ? DB2DSDRIVER_CFG_PATH);
assert api external == api typed;
assert (evaluate external).services.swiss-address.settings.reader == "READ01";
assert !((api native).serviceConfig ? LoadCredential);
assert (api native).serviceConfig.Environment == "SWISS_ADDRESS_PASSWORD_FILE=%d/db-password";
assert (api base).serviceConfig.LoadCredential == "db-password:/run/test-credential";
assert
  configFile base == configFile (update base { database.passwordFile = "/some/other/reader"; });
pkgs.runCommand "swiss-address-odbc-tests"
  {
    nativeBuildInputs = [
      pkgs.unixodbc
      pkgs.python3
    ];
  }
  ''
    export HOME=$TMPDIR ODBCSYSINI=${(env tls).ODBCSYSINI} ODBCINI=${(env tls).ODBCINI} ODBCINSTINI=odbcinst.ini
    grep -Fx 'Trace=No' "$ODBCSYSINI/odbcinst.ini"
    odbcinst -q -d -n 'IBM Db2' > registration
    grep -Fx 'Driver=/opt/ibm/lib64/libdb2o.so' registration
    odbcinst -q -s | grep -Fx '[SwissTLS_postal]'
    grep -Fx 'Driver=${driver}/lib/libdb2o.so' ${(env overridden).ODBCSYSINI}/odbcinst.ini
    grep -Fx '[postal]' ${(env base).ODBCINI}
    grep -Fx '[SwissTLS_POSTDATA]' ${(env defaultTls).ODBCINI}
    grep -Fx '[LongPostal]' ${(env longTls).ODBCINI}
    python - ${(env tls).DB2DSDRIVER_CFG_PATH} ${(env base).DB2DSDRIVER_CFG_PATH} ${configFile base} ${configFile tls} ${configFile defaultTls} ${configFile longTls} <<'PY'
    import configparser, os, sys, tomllib
    import xml.etree.ElementTree as ET
    ini = configparser.ConfigParser()
    ini.read(os.environ["ODBCINI"])
    assert dict(ini["SwissTLS_postal"]) == {"driver": "IBM Db2", "database": "POSTDATA"}
    endpoint = dict(name="POSTDATA", host="db.example.test", port="50001")
    root = ET.parse(sys.argv[1])
    assert root.find("./dsncollection/dsn").attrib == dict(endpoint, alias="SwissTLS_postal")
    db = root.find("./databases/database")
    assert db.attrib == endpoint
    assert {p.get("name"): p.get("value") for p in db} == {
        "SecurityTransportMode": "SSL", "SSLServerCertificate": "/etc/ca/a&b.pem",
        "SSLClientHostnameValidation": "Basic",
    }
    db = ET.parse(sys.argv[2]).find("./databases/database")
    assert db.get("port") == "50000" and len(db) == 0
    with open(sys.argv[3], "rb") as f:
        settings = tomllib.load(f)
    assert (settings["reader"], settings["database"], settings["dsn"]) == ("READ01", "POSTDATA", "postal")
    assert not any("password" in k.lower() for k in settings)
    for path, expected in zip(sys.argv[4:], ["SwissTLS_postal", "SwissTLS_POSTDATA", "LongPostal"], strict=True):
        with open(path, "rb") as f:
            assert tomllib.load(f)["dsn"] == expected
    PY
    touch "$out"
  ''
