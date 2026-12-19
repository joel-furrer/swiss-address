{
  inputs,
  ...
}:
{
  imports = [
    inputs.swiss-address.nixosModules.default
    ./ibm-client-runtime.nix
  ];
  services.swiss-address = {
    enable = true;
    settings.demo = true;
    listen = {
      address = "127.0.0.1";
      port = 8786;
    };
    database = {
      host = "db2.internal.example.ch";
      port = 50001;
      name = "CHADDRT";
      user = "CHADDRR";
      passwordFile = "/run/secrets/swiss-address-db";
      tls = {
        enable = true;
        caFile = "/etc/ssl/swiss-address/db2-ca.pem";
      };
    };
    odbc.driverLibrary = "/opt/ibm/db2/V12.1/lib64/libdb2o.so";
  };
}
