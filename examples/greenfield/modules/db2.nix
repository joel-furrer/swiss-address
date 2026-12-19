{ inputs, ... }:
{
  imports = [ inputs.swiss-address.nixosModules.db2 ];
  services.swiss-address-db2 = {
    enable = true;
    credentials = {
      environmentFile = "/var/lib/postdata-private/db2.env";
      readerPasswordFile = "/var/lib/postdata-private/reader";
    };
  };
}
