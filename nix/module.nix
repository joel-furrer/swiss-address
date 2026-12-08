{ self }:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.swiss-address;
  inherit (lib) mkOption types;
  setting =
    type: default: description:
    mkOption { inherit type default description; };
  file = (pkgs.formats.toml { }).generate "swiss-address.toml" (
    lib.filterAttrs (_: v: v != null) cfg.settings
  );
in
{
  options.services.swiss-address = {
    enable = lib.mkEnableOption "the SwissAddress read-only HTTP API";
    package = mkOption {
      type = types.package;
      default =
        let
          packages = self.packages.${pkgs.stdenv.hostPlatform.system};
        in
        if cfg.settings.demo then packages.swiss-address else packages.swiss-address-headless;
      description = "SwissAddress distribution used by the service.";
    };
    settings = {
      listen =
        setting types.str "127.0.0.1:8786"
          "IP socket address. Enclose IPv6 addresses in brackets.";
      demo = setting types.bool false "Serve the same-origin demonstration client.";
      historical_reads =
        setting types.bool false
          "Allow requests explicitly pinned to a retained historical edition.";
      database =
        setting (types.strMatching "[A-Z][A-Z0-9_]{0,7}") "CHADDR"
          "Expected Db2 CURRENT SERVER.";
      dsn = setting (types.nullOr (
        types.strMatching "[A-Za-z0-9._-]{1,32}"
      )) null "unixODBC data source name. Defaults to the database name.";
      reader =
        setting (types.strMatching "[A-Z][A-Z0-9_]{0,127}") "CHADDRR"
          "Expected read-only Db2 authorization ID.";
      login_seconds = setting (types.ints.between 1 120) 5 "Db2 reader login deadline in seconds.";
      query_seconds = setting (types.ints.between 1 120) 12 "Db2 reader statement timeout in seconds.";
      workers = setting (types.ints.between 1 64) 8 "Maximum concurrent database requests.";
      connections = setting (types.ints.between 1 512) 32 "Maximum accepted HTTP connections.";
      request_seconds = setting (types.ints.between 1 120) 30 "HTTP connection lifetime in seconds.";
    };
    importer = {
      enable = lib.mkEnableOption "a manually started Db2 import oneshot on this host";
      archive =
        setting (types.nullOr types.str) null
          "Absolute runtime path to an operator-supplied complete ZIP.";
      clpDirectory =
        setting (types.nullOr types.str) null
          "Absolute directory containing the installed IBM db2 command.";
      instance = setting (types.nullOr types.str) null "Local Db2 instance selected for this writer.";
      statisticsHelper =
        setting (types.nullOr types.str) null
          "Absolute operator-managed executable for the restricted table-owner statistics refresh.";
    };
    passwordFile = mkOption {
      type = types.nullOr (types.strMatching "/.*");
      default = null;
      example = "/run/secrets/swiss-address-reader";
      description = "Absolute runtime file containing the reader password. Use a string path outside the Nix store.";
    };
    odbcDirectory =
      setting types.str "/etc/swiss-address"
        "Directory containing odbc.ini and any odbcinst.ini registrations.";
  };
  config = lib.mkIf (cfg.enable || cfg.importer.enable) {
    assertions = [
      {
        assertion =
          !cfg.importer.enable
          || (
            lib.all (p: p != null && lib.hasPrefix "/" p) [
              cfg.importer.archive
              cfg.importer.clpDirectory
              cfg.importer.statisticsHelper
            ]
            && !(lib.hasPrefix builtins.storeDir cfg.importer.archive)
            && cfg.importer.instance != null
            && cfg.importer.instance != ""
          );
        message = "SwissAddress import requires a runtime archive, CLP directory, instance and statistics helper.";
      }
      {
        assertion = cfg.passwordFile == null || !(lib.hasPrefix builtins.storeDir cfg.passwordFile);
        message = "SwissAddress passwordFile must identify a runtime file outside the Nix store.";
      }
    ];
    users.groups.swiss-address = lib.mkIf cfg.enable { };
    users.users.swiss-address = lib.mkIf cfg.enable {
      isSystemUser = true;
      group = "swiss-address";
    };
    systemd.services.swiss-address-import = lib.mkIf cfg.importer.enable {
      description = "Import the configured SwissAddress sorting archive";
      after = [ "network.target" ];
      environment = {
        SWISS_ADDRESS_ADMIN_DATABASE = cfg.settings.database;
        SWISS_ADDRESS_STATS_HELPER = cfg.importer.statisticsHelper;
        DB2INSTANCE = cfg.importer.instance;
        ODBCSYSINI = cfg.odbcDirectory;
        ODBCINI = "${cfg.odbcDirectory}/odbc.ini";
      };
      # Local authentication and the externally administered writer account are
      # prerequisites. No reader credential is copied into this separate unit.
      script = ''
        export PATH=${lib.escapeShellArg cfg.importer.clpDirectory}:"$PATH"
        exec ${cfg.package}/bin/swiss-address import ${lib.escapeShellArg cfg.settings.database} \
          --archive ${lib.escapeShellArg cfg.importer.archive} --work-parent "$STATE_DIRECTORY"
      '';
      serviceConfig = {
        Type = "oneshot";
        User = "chaddrw";
        StateDirectory = "swiss-address-import";
        StateDirectoryMode = "0700";
        WorkingDirectory = "/var/lib/swiss-address-import";
        TimeoutStartSec = "4h";
        TimeoutStopSec = "60s";
        UMask = "0077";
      };
    };
    systemd.services.swiss-address = lib.mkIf cfg.enable {
      description = "SwissAddress postal address API";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ];
      environment = {
        ODBCSYSINI = cfg.odbcDirectory;
        ODBCINI = "${cfg.odbcDirectory}/odbc.ini";
        DB2CODEPAGE = "1208";
      };
      serviceConfig = {
        ExecStart = "${cfg.package}/bin/swiss-address serve --config ${file}";
        User = "swiss-address";
        Group = "swiss-address";
        RuntimeDirectory = "swiss-address";
        StateDirectory = "swiss-address";
        WorkingDirectory = "/var/lib/swiss-address";
        Restart = "on-failure";
        RestartSec = "3s";
        TimeoutStopSec = cfg.settings.request_seconds + 10;
        UMask = "0077";
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectHome = true;
        ProtectSystem = "strict";
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectControlGroups = true;
        CapabilityBoundingSet = "";
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
      }
      // lib.optionalAttrs (cfg.passwordFile != null) {
        LoadCredential = "db-password:${cfg.passwordFile}";
        Environment = "SWISS_ADDRESS_PASSWORD_FILE=%d/db-password";
      };
    };
  };
}
