{ inputs, pkgs, ... }:
{
  environment.systemPackages = [
    inputs.swiss-address.packages.${pkgs.stdenv.hostPlatform.system}.default
  ];
}
