{
  description = "SwissAddress on an existing NixOS host";
  inputs.swiss-address.url = "github:joel-furrer/swiss-address/v0.2.1";
  inputs.nixpkgs.follows = "swiss-address/nixpkgs";

  outputs =
    inputs@{ nixpkgs, ... }:
    {
      nixosConfigurations.address = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = { inherit inputs; };
        modules = [
          ./configuration.nix
          ./cli.nix
        ];
      };
    };
}
