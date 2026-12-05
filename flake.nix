{
  description = "SwissAddress development environment";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/c5c4a43b0e8056328ec4529f735cabdb8f1942bb";
    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      treefmt-nix,
    }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      formatting = (treefmt-nix.lib.evalModule pkgs ./nix/treefmt.nix).config.build;
      rustTools = with pkgs; [
        rustc
        cargo
        clippy
        rustfmt
      ];
    in
    {
      devShells.${system}.default = pkgs.mkShell {
        packages = rustTools ++ [ pkgs.just ];
      };

      formatter.${system} = formatting.wrapper;
      checks.${system} = {
        formatting = formatting.check self;
        toolchain = import ./nix/toolchain-check.nix { inherit pkgs rustTools; };
      };
    };
}
