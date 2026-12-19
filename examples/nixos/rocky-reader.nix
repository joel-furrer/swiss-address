{
  inputs,
  lib,
  pkgs,
  ...
}:
{
  imports = [ inputs.swiss-address.nixosModules.default ];
  services.swiss-address = {
    enable = true;
    settings.demo = true;
    listen = {
      address = "127.0.0.1";
      port = 8786;
    };
    database = {
      host = "db2.internal.example.ch";
      port = 50001;
      name = "CHADDRT";
      user = "CHADDRR";
      passwordFile = "/run/secrets/swiss-address-db";
      tls = {
        enable = true;
        caFile = "/etc/ssl/swiss-address/db2-ca.pem";
      };
    };
    odbc.driverLibrary = "/opt/ibm/db2/V12.1/lib64/libdb2o.so";
  };
  users.groups.db2cli = { };
  users.users.db2cli = {
    isSystemUser = true;
    group = "db2cli";
    home = "/var/lib/db2cli";
    createHome = true;
    homeMode = "0710";
    shell = pkgs.bashInteractive;
  };
  systemd.tmpfiles.rules = [
    "a /var/lib/db2cli - - - - u::rwx,u:swiss-address:--x,g::---,m::--x,o::---"
  ];
  systemd.services.swiss-address.serviceConfig = {
    RuntimeDirectory = [ "swiss-address-db2dump" ];
    BindPaths = [ "/run/swiss-address-db2dump:/var/lib/db2cli/sqllib/db2dump" ];
    ReadWritePaths = [ "/var/lib/db2cli/sqllib/cfgcache/conlic.bin" ];
  };
  systemd.services.swiss-address.environment = {
    DB2INSTANCE = "db2cli";
    LD_LIBRARY_PATH =
      "/opt/ibm/db2/V12.1/lib64:/opt/ibm/db2/V12.1/lib64/icc:"
      + lib.makeLibraryPath [
        pkgs.libxcrypt-legacy
        pkgs.linux-pam
        pkgs.libxml2_13
        pkgs.stdenv.cc.cc.lib
        pkgs.libaio
        pkgs.krb5
        pkgs.numactl
      ];
  };
}
