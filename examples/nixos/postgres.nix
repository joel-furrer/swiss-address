# Fresh local PostgreSQL using peer authentication. Reserve the two role names
# and the database for this deployment before applying this example.
# Make the archive readable by swiss-address-owner. Start swiss-address-migrate
# and then swiss-address-import explicitly with systemctl.
{ inputs, config, ... }:
{
  imports = [ inputs.swiss-address.nixosModules.default ];
  services.postgresql = {
    enable = true;
    initdbArgs = [
      "--encoding=UTF8"
      "--locale=C.UTF-8"
    ];
    ensureDatabases = [ "swiss-address-owner" ];
    ensureUsers = [
      { name = "swiss-address"; }
      {
        name = "swiss-address-owner";
        ensureDBOwnership = true;
      }
    ];
  };
  services.swiss-address = {
    enable = true;
    backend = "postgres";
    postgres.port = config.services.postgresql.settings.port;
    migration.enable = true;
    importer = {
      enable = true;
      archive = "/srv/swiss-address/delivery.zip";
    };
  };

  # Reapply reader grants after each explicit migration. The application service
  # never receives PostgreSQL owner authority or a password.
  systemd.services.swiss-address-migrate.postStart = ''
    ${config.services.postgresql.finalPackage}/bin/psql -X --no-password \
      -h /run/postgresql -p ${toString config.services.postgresql.settings.port} \
      -d swiss-address-owner -v ON_ERROR_STOP=1 --single-transaction -f - <<'SQL'
    REVOKE ALL ON DATABASE "swiss-address-owner" FROM PUBLIC;
    GRANT CONNECT ON DATABASE "swiss-address-owner" TO "swiss-address";
    REVOKE ALL ON SCHEMA swiss_address FROM PUBLIC;
    GRANT USAGE ON SCHEMA swiss_address TO "swiss-address";
    GRANT SELECT ON swiss_address.directory_migrations, swiss_address.selections,
      swiss_address.directory_index, swiss_address.r01, swiss_address.r02,
      swiss_address.r04, swiss_address.r05, swiss_address.r06 TO "swiss-address";
    SQL
  '';
}
