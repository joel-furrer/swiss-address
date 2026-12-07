# Import this module in a host flake with inputs.swiss-address defined.
{ inputs, ... }:
{
  imports = [ inputs.swiss-address.nixosModules.default ];
  services.swiss-address = {
    enable = true;
    settings = {
      database = "POSTDATA";
      dsn = "SwissPost";
      listen = "127.0.0.1:8786";
    };
    passwordFile = "/run/secrets/swiss-address-reader";
    odbcDirectory = "/etc/swiss-address";
  };
}
