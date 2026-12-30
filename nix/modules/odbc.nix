{ alias, dsn }:
{
  config,
  lib,
  options,
  pkgs,
  ...
}:
let
  cfg = config.services.swiss-address;
  inherit (cfg) database odbc;
  inherit (lib) mkOption types;
  option =
    type: default: description:
    mkOption { inherit type default description; };
  matches = pattern: value: builtins.match pattern value != null;
  labels = lib.splitString ".";
  dns =
    host:
    builtins.stringLength (lib.removeSuffix "." host) <= 253
    && !(matches "[0-9.]+" host)
    && lib.all (matches "[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?") (
      labels (lib.removeSuffix "." host)
    );
  numericIP = import ./ip-address.nix lib;
  hostType = types.addCheck types.str (host: dns host || numericIP host != null);
  singleLinePath = path: path != "" && !matches ".*[[:cntrl:]].*" path;
  absolute = path: singleLinePath path && lib.hasPrefix "/" path && !(lib.hasSuffix "/" path);
  secretPath =
    path:
    absolute path
    && !builtins.hasContext path
    && !(lib.hasPrefix (builtins.storeDir + "/") path)
    && path != builtins.storeDir
    && !(lib.any (
      part:
      builtins.elem part [
        ""
        "."
        ".."
      ]
    ) (builtins.tail (lib.splitString "/" path)))
    && !lib.hasInfix "%" path;
  prefix = [
    "services"
    "swiss-address"
  ];
  rename = from: to: lib.mkRenamedOptionModule (prefix ++ from) (prefix ++ to);
  managed = odbc.mode == "managed";
  declared = opt: opt.highestPrio < (lib.mkOptionDefault null).priority;
  opts = options.services.swiss-address;
  driver =
    if odbc.driverPackage != null then "${odbc.driverPackage}/lib/libdb2o.so" else odbc.driverLibrary;
  ini = (pkgs.formats.ini { }).generate;
  registration = "IBM Db2";
  endpoint = ''name="${database.name}" host="${database.host}" port="${toString database.port}"'';
  directory =
    if !managed then
      odbc.directory
    else
      pkgs.linkFarm "swiss-address-odbc" {
        "odbc.ini" = ini "swiss-address-odbc.ini" {
          ${dsn} = {
            Driver = registration;
            Database = database.name;
          };
        };
        "odbcinst.ini" = ini "swiss-address-odbcinst.ini" {
          ODBC.Trace = "No";
          ${registration} = {
            Driver = driver;
            FileUsage = 1;
            DontDLClose = 1;
          };
        };
        "db2dsdriver.cfg" = pkgs.writeText "swiss-address-db2dsdriver.cfg" ''
          <configuration>
            <dsncollection><dsn alias="${dsn}" ${endpoint}/></dsncollection>
            <databases><database ${endpoint}>
              ${lib.optionalString database.tls.enable ''
                <parameter name="SecurityTransportMode" value="SSL"/>
                <parameter name="SSLServerCertificate" value="${lib.escapeXML database.tls.caFile}"/>
                <parameter name="SSLClientHostnameValidation" value="Basic"/>
              ''}
            </database></databases>
          </configuration>
        '';
      };
in
{
  imports = [
    (rename [ "settings" "database" ] [ "database" "name" ])
    (rename [ "settings" "reader" ] [ "database" "user" ])
    (rename [ "settings" "dsn" ] [ "database" "dsn" ])
    (rename [ "passwordFile" ] [ "database" "passwordFile" ])
    (rename [ "odbcDirectory" ] [ "odbc" "directory" ])
  ];
  options.services.swiss-address = {
    database = {
      host =
        option (types.nullOr hostType) null
          "Db2 DNS name or IP literal. Setting this selects managed TCP by default.";
      port = option (types.addCheck types.port (
        port: port > 0
      )) 50000 "Db2 TCP listener port. Select the TLS listener for encrypted connections.";
      name = option (types.strMatching "[A-Z][A-Z0-9_]{0,7}") "CHADDR" "Expected Db2 CURRENT SERVER.";
      user =
        option (types.strMatching "[A-Z][A-Z0-9_]{0,127}") "CHADDRR"
          "Expected read-only Db2 authorization ID.";
      dsn =
        option (types.nullOr (types.strMatching "[A-Za-z0-9._-]{1,32}")) null
          "unixODBC data source name. Defaults to the database name. Managed TLS prefixes names of up to eight bytes with SwissTLS_ to avoid Db2 catalog aliases.";
      passwordFile = option (types.nullOr (
        types.addCheck types.str secretPath
      )) null "Absolute runtime filename outside the store containing the reader password.";
      useSystemdCredential =
        option types.bool false
          "Use the db-password credential supplied by the operator through the service unit.";
      tls.enable = lib.mkEnableOption "server-authenticated TLS for managed Db2 connections";
      tls.caFile = option (types.nullOr (
        types.addCheck types.str absolute
      )) null "Absolute public trust certificate filename readable by the service.";
    };
    odbc = {
      mode =
        (option
          (types.enum [
            "managed"
            "external"
          ])
          (if database.host == null then "external" else "managed")
          "Manage private DSN files or use an operator-managed ODBC directory."
        )
        // {
          defaultText = lib.literalExpression ''if database.host == null then "external" else "managed"'';
        };
      directory =
        option (types.addCheck types.str singleLinePath) "/etc/swiss-address"
          "Directory containing externally administered ODBC configuration.";
      driverPackage =
        option (types.nullOr types.package) null
          "Operator-qualified package providing lib/libdb2o.so.";
      driverLibrary = option (types.nullOr (
        types.strMatching "/[a-zA-Z0-9._+/-]+"
      )) null "Absolute unixODBC adapter library path in an operator-qualified IBM runtime.";
      acceptLicense =
        option types.bool false
          "Attest acceptance for a project-supplied IBM package. Such a package is pending private qualification.";
    };
  };
  config = lib.mkIf (cfg.backend == "db2") {
    assertions = [
      {
        assertion = !declared opts.sqlite.path && !lib.any declared (builtins.attrValues opts.postgres);
        message = "Select backend = \"sqlite\" or \"postgres\" before setting portable database options.";
      }
    ]
    ++ lib.optionals cfg.enable [
      {
        assertion = !managed || database.host != null;
        message = "Managed SwissAddress ODBC requires database.host.";
      }
      {
        assertion =
          managed
          || (
            database.host == null
            && !(declared opts.database.port)
            && !database.tls.enable
            && database.tls.caFile == null
            && driver == null
          );
        message = "External SwissAddress ODBC delegates host, port, TLS and driver configuration to odbc.directory.";
      }
      {
        assertion = !managed || !(declared opts.odbc.directory);
        message = "Choose managed SwissAddress ODBC or an explicit odbc.directory.";
      }
      {
        assertion = !managed || (odbc.driverPackage != null) != (odbc.driverLibrary != null);
        message = "Set exactly one of odbc.driverPackage and odbc.driverLibrary. No project-supplied IBM client is qualified yet.";
      }
      {
        assertion = !odbc.acceptLicense;
        message = "The project-supplied IBM package is pending qualification. Supply an independently authorized driver override.";
      }
      {
        assertion = !managed || lib.toLower alias != "odbc";
        message = "The managed DSN cannot use unixODBC's reserved ODBC section.";
      }
      {
        assertion = !managed || database.passwordFile != null || database.useSystemdCredential;
        message = "Managed SwissAddress ODBC requires database.passwordFile or database.useSystemdCredential.";
      }
      {
        assertion = database.passwordFile == null || !database.useSystemdCredential;
        message = "Select only one SwissAddress db-password credential source.";
      }
      {
        assertion =
          database.tls.enable == (database.tls.caFile != null)
          && (!database.tls.enable || (database.host != null && dns database.host));
        message = "Managed Db2 TLS requires database.tls.enable, database.tls.caFile and a certificate-matching DNS hostname.";
      }
    ];
    systemd.services.swiss-address = lib.mkIf cfg.enable {
      environment = {
        ODBCSYSINI = toString directory;
        ODBCINI = "${directory}/odbc.ini";
      }
      // lib.optionalAttrs managed {
        DB2DSDRIVER_CFG_PATH = "${directory}/db2dsdriver.cfg";
        DB2CLIINIPATH = toString directory;
        ODBCINSTINI = "odbcinst.ini";
      };
      serviceConfig =
        lib.optionalAttrs (database.passwordFile != null) {
          LoadCredential = "db-password:${database.passwordFile}";
        }
        // lib.optionalAttrs (database.passwordFile != null || database.useSystemdCredential) {
          Environment = "SWISS_ADDRESS_PASSWORD_FILE=%d/db-password";
        };
    };
  };
}
