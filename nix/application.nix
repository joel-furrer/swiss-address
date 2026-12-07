{ pkgs }:
pkgs.rustPlatform.buildRustPackage {
  pname = "swiss-address";
  version = (builtins.fromTOML (builtins.readFile ../Cargo.toml)).package.version;
  src = pkgs.lib.fileset.toSource {
    root = ../.;
    fileset = pkgs.lib.fileset.unions [
      ../research/discovery/dictionary.tsv
      ../research/discovery/fixtures/sorting.utf8
      ../Cargo.toml
      ../Cargo.lock
      ../src
      ../tests
    ];
  };
  cargoLock.lockFile = ../Cargo.lock;
  nativeCheckInputs = [
    pkgs.rustfmt
    pkgs.clippy
  ];
  preCheck = ''
    cargo fmt --all -- --check
    cargo clippy --offline --locked --all-targets -- -D warnings
  '';
}
