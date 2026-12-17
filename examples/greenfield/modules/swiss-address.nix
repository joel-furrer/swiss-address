{ config, inputs, ... }:
{
  imports = [ inputs.swiss-address.nixosModules.default ];
  environment.systemPackages = [ config.services.swiss-address.package ];
  services.swiss-address = {
    enable = true;
    admin.execution = "docker-exec";
    provisioning.enable = true;
    provisioning.dataDirectory = "/database/data";
    migration.enable = true;
    passwordFile = "/var/lib/postdata-private/reader";
    settings = {
      demo = true;
      database = "POSTDATA";
      dsn = "POSTDATA";
    };
  };
}
