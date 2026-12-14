{
  description = "Independent SwissAddress qualification guest";
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/f68407657ad294471eb4b2e65d193df26edf729f";
  inputs.swiss-address.url = "github:joel-furrer/swiss-address";

  outputs =
    inputs@{ nixpkgs, ... }:
    let
      system = "x86_64-linux";
      guest =
        modules:
        nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = { inherit inputs; };
          modules = [
            ./configuration.nix
            ./modules/foundation.nix
            ./modules/admin.nix
          ]
          ++ modules;
        };
    in
    {
      nixosConfigurations.postdata-bootstrap = guest [
        { environment.systemPackages = [ inputs.swiss-address.packages.${system}.default ]; }
      ];
      nixosConfigurations.postdata = guest [
        ./modules/db2.nix
        ./modules/ibm-client.nix
        ./modules/swiss-address.nix
      ];
    };
}
