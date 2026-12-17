{ inputs, ... }:
{
  imports = [
    ./db2.nix
    inputs.swiss-address.nixosModules.default
  ];
  services.swiss-address = {
    database.name = "POSTDATA";
    admin.execution = "docker-exec";
  };
}
