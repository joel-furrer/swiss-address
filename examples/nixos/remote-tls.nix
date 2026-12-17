{ lib, ... }:
{
  imports = [ ./remote.nix ];
  services.swiss-address.database = {
    port = lib.mkDefault 50001;
    tls = {
      enable = true;
      caFile = lib.mkDefault "/etc/ssl/swiss-address/db2-ca.pem";
    };
  };
}
