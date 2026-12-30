# Import this module on a host with the swiss-address flake input.
# Install the licensed ZIP outside the store, readable by swiss-address.
# Run systemctl start swiss-address-migrate, then systemctl start swiss-address-import.
{ inputs, ... }:
{
  imports = [ inputs.swiss-address.nixosModules.default ];
  services.swiss-address = {
    enable = true;
    backend = "sqlite";
    migration.enable = true;
    importer = {
      enable = true;
      archive = "/srv/swiss-address/delivery.zip";
    };
  };
}
