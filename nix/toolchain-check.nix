{ pkgs, rustTools }:
pkgs.runCommandCC "swiss-address-toolchain-check" { nativeBuildInputs = rustTools; } ''
  export CARGO_HOME="$TMPDIR/cargo"
  export CARGO_NET_OFFLINE=true

  # Exercise Cargo's subcommand discovery, compiler, linker and test harness together.
  # The dependency-free library exists only in the build sandbox.
  cargo new --quiet --lib --vcs none toolchain_probe
  cd toolchain_probe
  cargo generate-lockfile --offline
  cargo fmt --all -- --check
  cargo clippy --offline --locked --all-targets -- -D warnings
  cargo test --offline --locked
  touch "$out"
''
