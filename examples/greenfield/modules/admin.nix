{ inputs, pkgs, ... }:
{
  imports = [ inputs.swiss-address.nixosModules.db2 ];
  environment.systemPackages = [
    inputs.swiss-address.packages.${pkgs.stdenv.hostPlatform.system}.postdata-tools
  ];
  systemd.tmpfiles.rules = [ "d /var/lib/postdata-private 0700 root root -" ];
}
