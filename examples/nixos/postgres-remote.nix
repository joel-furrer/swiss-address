# Provision a UTF8 database with C.UTF-8 collation and character classification,
# the application schema and read-only login on the remote server first.
# Its TLS certificate must match the DNS name and chain to a trusted system root.
{ inputs, ... }:
{
  imports = [ inputs.swiss-address.nixosModules.default ];
  services.swiss-address = {
    enable = true;
    backend = "postgres";
    postgres = {
      host = "db.internal.example.ch";
      database = "swiss_address";
      reader = "swiss_address_reader";
    };
    database.passwordFile = "/run/secrets/swiss-address-reader";
  };
}
