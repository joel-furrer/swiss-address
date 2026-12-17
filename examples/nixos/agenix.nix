{ config, ... }:
{
  imports = [ ./remote-tls.nix ];
  # Declare age.secrets.swiss-address-db.file in the host's agenix configuration.
  age.secrets.swiss-address-db.mode = "0400";
  services.swiss-address.database.passwordFile = config.age.secrets.swiss-address-db.path;
}
