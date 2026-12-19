{ lib, pkgs, ... }:
{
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
