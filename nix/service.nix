{ pkgs }:
pkgs.rustPlatform.buildRustPackage {
  pname = "swiss-address-service";
  version = "0.1.0";
  src = ../service;
  cargoLock.lockFile = ../service/Cargo.lock;
  buildInputs = [ pkgs.unixodbc ];
  nativeCheckInputs = [
    pkgs.rustfmt
    pkgs.clippy
  ];
  preCheck = ''
    cargo fmt --all -- --check
    cargo clippy --offline --locked --all-targets -- -D warnings
  '';
}
