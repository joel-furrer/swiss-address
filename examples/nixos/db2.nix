{ inputs, lib, ... }:
{
  imports = [ inputs.swiss-address.nixosModules.db2 ];
  services.swiss-address-db2 = {
    enable = true;
    # The host must set acceptLicense after review. Community is non-production.
    profile = "community-12.1.5";
    imagePolicy = "preloaded";
    listenAddress = "127.0.0.1";
    credentials = {
      environmentFile = lib.mkDefault "/run/secrets/db2-bootstrap";
      readerPasswordFile = lib.mkDefault "/run/secrets/db2-reader";
    };
    # Declare the actual mount if this tree lives on a dedicated volume.
    storage.databaseDirectory = "/srv/postdata/database";
    health.intervalSec = 30;
    startupTimeoutSec = 600;
  };
}
