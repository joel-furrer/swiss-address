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
    settings.demo = true;
    database = {
      passwordFile = config.services.swiss-address-db2.credentials.readerPasswordFile;
      name = "POSTDATA";
      dsn = "POSTDATA";
    };
  };
}
