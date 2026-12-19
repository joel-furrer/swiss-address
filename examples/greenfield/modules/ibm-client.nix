{ inputs, ... }:
{
  imports = [ inputs.swiss-address.nixosModules.postdata-client ];
}
