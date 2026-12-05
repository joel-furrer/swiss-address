{
  description = "SwissAddress development environment";

  inputs = {
    git-hooks = {
      url = "github:cachix/git-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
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
      git-hooks,
      treefmt-nix,
    }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      quality = import ./nix/hooks.nix {
        inherit
          pkgs
          git-hooks
          system
          self
          ;
      };
      formatting = (treefmt-nix.lib.evalModule pkgs ./nix/treefmt.nix).config.build;
      application = import ./nix/application.nix { inherit pkgs; };
      rustTools = with pkgs; [
        rustc
        cargo
        clippy
        rustfmt
      ];
    in
    {
      devShells.${system}.default = pkgs.mkShell {
        packages = rustTools ++ [
          pkgs.just
          quality.gate
        ];
      };

      packages.${system}.repository-hooks = quality.install;
      apps.${system}.default = {
        type = "app";
        meta.description = "Inspect Swiss Post sorting-directory records";
        program = "${application}/bin/swiss-address";
      };
      formatter.${system} = formatting.wrapper;
      checks.${system} = {
        inherit application;
        formatting = formatting.check self;
        repository = quality.test;
        toolchain = import ./nix/toolchain-check.nix { inherit pkgs rustTools; };
      };
    };
}
