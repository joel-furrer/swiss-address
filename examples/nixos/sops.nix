{ config, ... }:
{
  imports = [ ./remote-tls.nix ];
  # The host owns the sops-nix input, encrypted file and decryption identity.
  sops.secrets.swiss-address-db.mode = "0400";
  services.swiss-address.database.passwordFile = config.sops.secrets.swiss-address-db.path;
}
