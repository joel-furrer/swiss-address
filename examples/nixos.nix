# Import this module in a host flake with inputs.swiss-address defined.
{
  inputs,
  lib,
  pkgs,
  ...
}:
let
  # Operator-installed full IBM client and client instance.
  client = "/opt/ibm/db2/V12.1";
in
{
  imports = [ inputs.swiss-address.nixosModules.default ];
  services.swiss-address = {
    enable = true;
    settings = {
      database = "POSTDATA";
      dsn = "SwissPost";
      listen = "127.0.0.1:8786";
    };
    passwordFile = "/run/secrets/swiss-address-reader";
    odbcDirectory = "/etc/swiss-address";
  };

  systemd.services.swiss-address.environment = {
    DB2INSTANCE = "db2client";
    DB2CLIINIPATH = "/etc/swiss-address";
    DB2DSDRIVER_CFG_PATH = "/etc/swiss-address/db2dsdriver.cfg";
    LD_LIBRARY_PATH =
      "${client}/lib64:${client}/lib64/gskit:"
      + lib.makeLibraryPath [
        pkgs.libxcrypt-legacy
        pkgs.linux-pam
        pkgs.libxml2_13
        pkgs.stdenv.cc.cc.lib
      ];
  };

  # Provision these IBM instance directories for the service account.
  systemd.services.swiss-address.serviceConfig.ReadWritePaths = [
    "/var/lib/db2client/sqllib/cfgcache"
    "/var/lib/db2client/sqllib/db2dump"
  ];
}
