{
  imports = [ ./administration.nix ];
  services.swiss-address.provisioning = {
    enable = true;
    dataDirectory = "/database/data";
  };
}
