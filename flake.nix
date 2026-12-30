{
  description = "SwissAddress postal directory for SQLite, PostgreSQL and IBM Db2";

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
      product = import ./nix/product.nix { inherit pkgs; };
      manual = import ./nix/manual.nix { inherit pkgs self product; };
      contract = import ./nix/api-contract.nix { inherit pkgs; };
      # Force drvPath independently so flake check can reclaim each large NixOS
      # evaluation and still expose the full test interface to consumers.
      vmTests =
        useKvm:
        pkgs.lib.mapAttrs (
          name: vm:
          vm
          // {
            drvPath = (vmDefinitions useKvm).${name}.drvPath;
          }
        ) (vmDefinitions useKvm);
      vmDefinitions = useKvm: {
        portable-test = import ./nix/tests/portable-vm.nix { inherit pkgs self useKvm; };
        greenfield-test = import ./nix/greenfield-test.nix { inherit pkgs self useKvm; };
        db2-lifecycle-test = import ./nix/tests/db2-lifecycle.nix { inherit self pkgs useKvm; };
        remote-transport-test = import ./nix/tests/remote-transport.nix {
          inherit pkgs useKvm;
          module = self.nixosModules.default;
        };
        module-test = import ./nix/module-test.nix {
          inherit pkgs useKvm;
          module = self.nixosModules.default;
        };
      };
      rustTools = with pkgs; [
        rustc
        cargo
        clippy
        rustfmt
      ];
    in
    {
      # A callPackage function keeps the unfree derivation out of package enumeration.
      lib.db2Client = import ./nix/packages/db2-client.nix;
      nixosModules.postdata-client.imports = [
        self.nixosModules.default
        self.nixosModules.db2
        ./nix/modules/postdata-client.nix
      ];
      nixosModules.default = self.nixosModules.swiss-address;
      nixosModules.db2 = import ./nix/modules/db2.nix { inherit self; };
      nixosModules.swiss-address = import ./nix/module.nix { inherit self; };
      overlays.default = final: _: {
        swiss-address = import ./nix/product.nix { pkgs = final; };
      };
      devShells.${system}.default = pkgs.mkShell {
        packages = rustTools ++ [
          pkgs.just
          pkgs.pkg-config
          pkgs.openssl
          pkgs.unixodbc
          quality.gate
        ];
      };

      packages.${system} =
        vmTests false
        // (pkgs.lib.mapAttrs' (name: value: pkgs.lib.nameValuePair (name + "-kvm") value) (vmTests true))
        // {
          inherit manual;
          default = product;
          swiss-address = product;
          swiss-address-headless = import ./nix/product.nix {
            inherit pkgs;
            withDemo = false;
          };
          swiss-address-sqlite = import ./nix/product.nix {
            inherit pkgs;
            backend = "sqlite";
          };
          swiss-address-sqlite-headless = import ./nix/product.nix {
            inherit pkgs;
            backend = "sqlite";
            withDemo = false;
          };
          swiss-address-postgres = import ./nix/product.nix {
            inherit pkgs;
            backend = "postgres";
          };
          swiss-address-postgres-headless = import ./nix/product.nix {
            inherit pkgs;
            backend = "postgres";
            withDemo = false;
          };
          rocky-service = import ./nix/rocky-service.nix { inherit pkgs product; };

          db2-client-installer = pkgs.callPackage ./nix/packages/db2-client-installer.nix { };
          postdata-tools = pkgs.callPackage ./nix/packages/postdata-tools.nix { };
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
        inherit manual;
        examples = import ./nix/example-check.nix { inherit pkgs self; };
        db2-module = import ./nix/tests/db2-module.nix { inherit pkgs self; };
        client-layout =
          assert !(builtins.tryEval (pkgs.callPackage self.lib.db2Client { }).drvPath).success;
          pkgs.runCommand "swiss-address-client-layout-fixture" { } ''
            ${pkgs.python3}/bin/python3 -I ${./nix/tests/client-layout.py} ${./nix/packages/db2-client-layout.py}
            installer=${self.packages.${system}.db2-client-installer}/bin/swiss-address-install-client
            if "$installer" install /missing 2>log; then exit 1; fi
            grep -F 'Usage:' log
            if "$installer" install --record-existing-acceptance "$installer" 2>log; then exit 1; fi
            grep -F 'outside the Nix store' log
            ${pkgs.shellcheck-minimal}/bin/shellcheck -s bash ${./nix/packages/db2-client-root.sh}
            touch "$out"
          '';
        admin = import ./nix/tests/admin.nix { inherit pkgs self; };
        listen = import ./nix/tests/listen.nix { inherit pkgs; };
        odbc = import ./nix/tests/odbc.nix { inherit pkgs self; };
        odbc-transport = pkgs.runCommand "swiss-address-odbc-transport" { } ''
          ${pkgs.python3}/bin/python3 ${./acceptance/odbc_transport.py} \
            ${self.packages.${system}.swiss-address-headless}/bin/swiss-address \
            ${pkgs.psqlodbc}/${pkgs.psqlodbc.driver}
          touch "$out"
        '';
        greenfield-image-list = pkgs.runCommand "swiss-address-image-list-regression" { } ''
          bash ${./nix/tests/empty-image-list.sh} true
          if bash ${./nix/tests/empty-image-list.sh} false; then exit 1; fi
          if bash ${./nix/tests/empty-image-list.sh} echo; then exit 1; fi
          touch "$out"
        '';
        workspace = product;
        portable =
          let
            packages = self.packages.${system};
            source = pkgs.lib.fileset.toSource {
              root = ./.;
              fileset = pkgs.lib.fileset.unions [
                ./acceptance/portable.py
                ./acceptance/portable_lifecycle.py
                ./acceptance/postgres_commit.py
                ./crates/directory/src/001_editions.sql
                ./crates/directory/src/schema/001_source.sql
                ./crates/directory/src/001_available.sql
                ./crates/directory/src/002_directory_index.sql
                ./research/discovery/dictionary.tsv
              ];
            };
          in
          pkgs.runCommand "swiss-address-portable-contract"
            {
              nativeBuildInputs = [
                pkgs.python3
                (pkgs.lib.getBin pkgs.postgresql)
              ];
              LC_ALL = "C.UTF-8";
            }
            ''
              for test in portable portable_lifecycle; do
                python3 -B "${source}/acceptance/$test.py" ${packages.swiss-address-sqlite-headless}/bin/swiss-address --backend sqlite
                python3 -B "${source}/acceptance/$test.py" ${packages.swiss-address-postgres-headless}/bin/swiss-address --backend postgres
              done
              python3 -B "${source}/acceptance/postgres_commit.py" ${packages.swiss-address-postgres-headless}/bin/swiss-address
              touch "$out"
            '';
        documentation = pkgs.runCommand "swiss-address-documentation" { } ''
          ${
            pkgs.python3.withPackages (p: [ p.markdown-it-py ])
          }/bin/python3 ${./scripts/check-docs.py} ${self}
          touch "$out"
        '';
        native-runtime = pkgs.runCommand "swiss-address-native-runtime" { } ''
          test "$(ls ${product}/bin)" = swiss-address
          ${pkgs.binutils}/bin/readelf -h ${product}/bin/swiss-address > elf-header
          env -i PATH= ${product}/bin/swiss-address --version
          if grep -Ei '/[^/]*-(python[0-9.]|bash-|db2(clidriver)?-)' ${
            pkgs.closureInfo { rootPaths = [ product ]; }
          }/store-paths; then
            echo 'Unexpected runtime interpreter or IBM distribution' >&2
            exit 1
          fi
          touch "$out"
        '';
        rocky-loader = import ./nix/rocky-inspector.nix {
          inherit pkgs;
          rocky = self.packages.${system}.rocky-service;
        };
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
