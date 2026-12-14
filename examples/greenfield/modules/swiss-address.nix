{ config, inputs, ... }:
{
  imports = [ inputs.swiss-address.nixosModules.default ];
  environment.systemPackages = [ config.services.swiss-address.package ];
  services.swiss-address = {
    enable = true;
    passwordFile = "/var/lib/postdata-private/reader";
    settings = {
      demo = true;
      database = "POSTDATA";
      dsn = "POSTDATA";
      listen = "127.0.0.1:8786";
    };
  };
}
