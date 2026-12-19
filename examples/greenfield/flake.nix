{
  description = "Independent SwissAddress qualification guest";
  inputs.nixpkgs.follows = "swiss-address/nixpkgs";
  inputs.swiss-address.url = "path:../..";

  outputs =
    inputs@{ nixpkgs, ... }:
    let
      system = "x86_64-linux";
      example = name: inputs.swiss-address + "/examples/greenfield/modules/${name}.nix";
      guest =
        modules:
        nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = { inherit inputs; };
          modules = [
            ./configuration.nix
            ./modules/foundation.nix
            (example "admin")
          ]
          ++ modules;
        };
    in
    {
      nixosConfigurations.postdata-bootstrap = guest [
        { environment.systemPackages = [ inputs.swiss-address.packages.${system}.default ]; }
      ];
      nixosConfigurations.postdata = guest [
        (example "db2")
        inputs.swiss-address.nixosModules.postdata-client
        (example "swiss-address")
      ];
    };
}
