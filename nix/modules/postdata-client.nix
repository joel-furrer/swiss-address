{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.swiss-address;
  server = config.services.swiss-address-db2 or { };
  ibm = "/opt/ibm/db2/V12.1";
  instance = "/var/lib/db2cli/sqllib";
in
{
  # Retain the qualified fix-pack-specific external profile for existing guests.
  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion =
          (server.enable or false)
          && server.listenAddress == "127.0.0.1"
          && server.port == 50000
          && cfg.odbc.mode == "external"
          && cfg.odbc.directory == "/etc/swiss-address"
          && cfg.database.name == "POSTDATA"
          && builtins.elem cfg.database.dsn [
            null
            "POSTDATA"
          ]
          && cfg.database.user == "CHADDRR"
          && cfg.database.passwordFile != null;
        message = "The postdata client requires the local Community instance at 127.0.0.1:50000, external POSTDATA DSN in /etc/swiss-address and a CHADDRR password file.";
      }
    ];
    users.groups.db2cli = { };
    users.users.db2cli = {
      isSystemUser = true;
      group = "db2cli";
      home = "/var/lib/db2cli";
    };
    environment.etc."swiss-address/odbc.ini".source = import ../db2/odbc.nix pkgs;
    environment.etc."swiss-address/db2cli.ini".text = ''
      [POSTDATA]
      Database=POSTDATA
      Hostname=127.0.0.1
      Port=50000
      Protocol=TCPIP
    '';
    environment.etc."swiss-address/db2dsdriver.cfg".text = ''
      <configuration>
        <dsncollection><dsn alias="POSTDATA" name="POSTDATA" host="127.0.0.1" port="50000"/></dsncollection>
        <databases><database name="POSTDATA" host="127.0.0.1" port="50000"/></databases>
      </configuration>
    '';
    systemd.tmpfiles.rules = [
      "d ${instance}/cfgcache 0700 swiss-address swiss-address -"
      "d ${instance}/db2dump 0700 swiss-address swiss-address -"
    ];
    systemd.services.postdata-client-registry = {
      unitConfig.ConditionPathExists = "${instance}/db2systm";
      before = [ "swiss-address.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        RuntimeDirectory = "postdata-client-registry";
        RuntimeDirectoryMode = "0700";
        LimitCORE = 0;
      };
      environment.LD_LIBRARY_PATH =
        "${ibm}/lib64:${ibm}/lib64/gskit:"
        + lib.makeLibraryPath [
          pkgs.libxcrypt-legacy
          pkgs.stdenv.cc.cc.lib
          pkgs.linux-pam
          pkgs.libxml2_13
        ];
      script = ''
        set -eu
        reg() { ${pkgs.glibc}/lib/ld-linux-x86-64.so.2 ${ibm}/bin/db2greg_exe "$@"; }
        # Keep the dump private and preserve vendor registry creation modes for readers.
        (umask 077; reg -dump > "$RUNTIME_DIRECTORY/registry")
        if ! grep -Fq "S,DB2,12.1.5.0,${ibm}" "$RUNTIME_DIRECTORY/registry"; then
          reg -addservrec service=DB2,version=12.1.5.0,installpath=${ibm}
        fi
        if ! grep -Fq ",db2cli,${instance}," "$RUNTIME_DIRECTORY/registry"; then
          reg -addinstrec service=DB2,version=12.1.5.0,instancename=db2cli,instancepath=${instance},installpath=${ibm},startatboot=0
        fi
      '';
    };
    systemd.services.swiss-address = {
      unitConfig.ConditionPathExists = [
        "${instance}/db2systm"
        (lib.defaultTo "/var/lib/postdata-private/reader" cfg.database.passwordFile)
      ];
      requires = [ "postdata-client-registry.service" ];
      after = [
        "postdata-client-registry.service"
      ];
      environment = {
        DB2INSTANCE = "db2cli";
        DB2CLIINIPATH = "/etc/swiss-address";
        DB2DSDRIVER_CFG_PATH = "/etc/swiss-address/db2dsdriver.cfg";
        LD_LIBRARY_PATH =
          "${ibm}/lib64:${ibm}/lib64/gskit:"
          + lib.makeLibraryPath [
            pkgs.libxcrypt-legacy
            pkgs.linux-pam
            pkgs.libxml2_13
            pkgs.stdenv.cc.cc.lib
            pkgs.libaio
          ];
      };
      serviceConfig.ReadWritePaths = [
        "${instance}/cfgcache"
        "${instance}/db2dump"
      ];
    };
  };
}
