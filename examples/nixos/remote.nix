{ inputs, lib, ... }:
{
  imports = [ inputs.swiss-address.nixosModules.default ];
  services.swiss-address = {
    enable = true;
    database = {
      host = lib.mkDefault "db2.internal.example.ch";
      # The module defaults to TCP port 50000.
      name = lib.mkDefault "POSTDATA";
      user = lib.mkDefault "CHADDRR";
      passwordFile = lib.mkDefault "/run/secrets/swiss-address-db";
    };
    # The operator supplies the entitled client, profile and loader dependencies.
    odbc.driverLibrary = lib.mkDefault "/opt/ibm/db2/V12.1/lib64/libdb2o.so";
  };
}
