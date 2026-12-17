{ lib, ... }:
{
  imports = [ ./administration.nix ];
  services.swiss-address.importer = {
    enable = true;
    archive = lib.mkDefault "/incoming/sorting.zip";
  };
}
