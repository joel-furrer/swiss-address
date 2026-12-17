{ config, ... }:
{
  imports = [
    ./remote.nix
    ./provision.nix
    ./migrate.nix
    ./import.nix
  ];
  services.swiss-address.database = {
    host = "127.0.0.1";
    port = config.services.swiss-address-db2.port;
    passwordFile = config.services.swiss-address-db2.credentials.readerPasswordFile;
  };
}
