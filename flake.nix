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
      service = import ./nix/service.nix { inherit pkgs; };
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
          pkgs.unixodbc
          quality.gate
        ];
      };

      packages.${system} = {
        rocky-service = import ./nix/rocky-service.nix { inherit pkgs service; };
        rocky-inspector = import ./nix/rocky-inspector.nix { inherit pkgs application; };
        repository-hooks = quality.install;
        repository-check = quality.gate;
      };
      apps.${system}.default = {
        type = "app";
        meta.description = "Inspect Swiss Post sorting-directory records";
        program = "${application}/bin/swiss-address";
      };
      formatter.${system} = formatting.wrapper;
      checks.${system} = {
        inherit application service;
        ingestion = pkgs.runCommand "swiss-address-import-tests" { } ''
          ${pkgs.python3}/bin/python3 -B ${./ingest}/test_import.py
          touch "$out"
        '';
        discovery = pkgs.runCommand "swiss-address-discovery-tests" { } ''
          ${pkgs.python3}/bin/python3 -B ${./research/discovery}/test_profile.py
          touch "$out"
        '';
        formatting = formatting.check self;
        runner =
          pkgs.runCommand "swiss-address-runner-tests"
            {
              nativeBuildInputs = [ pkgs.gitMinimal ];
            }
            ''
              ${pkgs.python3}/bin/python3 -B ${./infra/runner}/test.py
              ${pkgs.forgejo-runner}/bin/forgejo-runner validate --workflow --path ${./.forgejo/workflows/quality.yaml}
              touch "$out"
            '';
        repository = quality.test;
        toolchain = import ./nix/toolchain-check.nix { inherit pkgs rustTools; };
      };
    };
}
