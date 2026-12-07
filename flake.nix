{
  description = "SwissAddress postal directory for IBM Db2";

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
      product = import ./nix/product.nix { inherit pkgs application service; };
      contract = import ./nix/api-contract.nix { inherit pkgs; };
      rustTools = with pkgs; [
        rustc
        cargo
        clippy
        rustfmt
      ];
    in
    {
      nixosModules.default = self.nixosModules.swiss-address;
      nixosModules.swiss-address = import ./nix/module.nix { inherit self; };
      overlays.default = final: _: {
        swiss-address = import ./nix/product.nix {
          pkgs = final;
          application = import ./nix/application.nix { pkgs = final; };
          service = import ./nix/service.nix { pkgs = final; };
        };
      };
      devShells.${system}.default = pkgs.mkShell {
        packages = rustTools ++ [
          pkgs.just
          pkgs.unixodbc
          quality.gate
        ];
      };

      packages.${system} = {
        default = product;
        swiss-address = product;
        swiss-address-headless = import ./nix/product.nix {
          inherit pkgs application;
          service = import ./nix/service.nix {
            inherit pkgs;
            withDemo = false;
          };
        };
        module-test = import ./nix/module-test.nix {
          inherit pkgs;
          module = self.nixosModules.default;
        };
        rocky-service = import ./nix/rocky-service.nix { inherit pkgs service; };
        rocky-inspector = import ./nix/rocky-inspector.nix { inherit pkgs application; };
        repository-hooks = quality.install;
        repository-check = quality.gate;
      };
      apps.${system} = {
        default = {
          type = "app";
          meta.description = "Import and query Swiss postal addresses";
          program = "${product}/bin/swiss-address";
        };
        verify-api = {
          type = "app";
          program = "${contract}/bin/verify-api";
          meta.description = "Verify SwissAddress HTTP responses against OpenAPI";
        };
      };
      formatter.${system} = formatting.wrapper;
      checks.${system} = {
        inherit application service;
        headless = pkgs.runCommand "swiss-address-headless-tests" { } ''
          ${pkgs.python3}/bin/python3 ${./acceptance/package.py} ${
            self.packages.${system}.swiss-address-headless
          }/bin/swiss-address ${./docs/openapi.json} ${./examples/config.toml} headless
          touch "$out"
        '';
        distribution = pkgs.runCommand "swiss-address-distribution-tests" { } ''
          ${pkgs.python3}/bin/python3 ${./acceptance/package.py} ${product}/bin/swiss-address ${./docs/openapi.json} ${./examples/config.toml}
          ${pkgs.python3}/bin/python3 ${./acceptance/client_examples.py} ${product}/bin/swiss-address ${./examples/validate.py} ${./examples/cascade.mjs} ${pkgs.nodejs}/bin/node
          touch "$out"
        '';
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
