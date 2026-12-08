# Add to a writer host with an existing IBM installation and local database identities.
{
  inputs,
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.swiss-address;
  ibm = "/opt/ibm/db2/V12.1";
  database = lib.escapeShellArg cfg.settings.database;
  libraries = [
    pkgs.libxcrypt-legacy
    pkgs.linux-pam
    pkgs.libxml2_13
    pkgs.stdenv.cc.cc.lib
    pkgs.libaio
  ];
  driverPath = "${ibm}/lib64:${ibm}/lib64/gskit:" + lib.makeLibraryPath libraries;
  owner = pkgs.writeShellScript "swiss-address-owner-statistics" ''
    set -eu
    test "$#" = 0
    export PATH=${lib.escapeShellArg cfg.importer.clpDirectory}:/run/current-system/sw/bin
    export LD_LIBRARY_PATH=${lib.escapeShellArg driverPath} DB2CODEPAGE=1208
    export DB2INSTANCE=${lib.escapeShellArg cfg.importer.instance}
    export ODBCSYSINI=${lib.escapeShellArg cfg.odbcDirectory}
    export ODBCINI="$ODBCSYSINI/odbc.ini" SWISS_ADDRESS_ADMIN_DATABASE=${database}
    exec ${cfg.package}/bin/swiss-address refresh-stats ${database}
  '';
  helper = pkgs.writeShellScript "swiss-address-writer-statistics" ''
    test "$#" = 1 && test "$1" = ${database} || exit 2
    exec /run/wrappers/bin/sudo -n -Hu chaddrm -- ${owner}
  '';
in
{
  imports = [ inputs.swiss-address.nixosModules.default ];

  programs.nix-ld.enable = true;
  programs.nix-ld.libraries = libraries;

  services.swiss-address = {
    settings.database = "POSTDATA";
    odbcDirectory = "/etc/swiss-address";
    importer = {
      enable = true;
      archive = "/srv/swiss-address/incoming/sorting.zip";
      clpDirectory = "${ibm}/bin";
      instance = "db2inst1";
      statisticsHelper = toString helper;
    };
  };
  systemd.services.swiss-address-import.environment = {
    LD_LIBRARY_PATH = driverPath;
    DB2CODEPAGE = "1208";
  };
  security.sudo.extraRules = [
    {
      users = [ "chaddrw" ];
      runAs = "chaddrm";
      commands = [
        {
          command = ''${owner} ""'';
          options = [ "NOPASSWD" ];
        }
      ];
    }
  ];
}
