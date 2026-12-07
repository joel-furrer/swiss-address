{
  pkgs,
  withDemo ? true,
}:
let
  common = {
    version = (builtins.fromTOML (builtins.readFile ../service/Cargo.toml)).package.version;
    cargoLock.lockFile = ../service/Cargo.lock;
    buildInputs = [ pkgs.unixodbc ];
    # cargoSetupHook copies the immutable vendor sources with fresh mtimes.
    # Cargo build-script fingerprints compare those to the cached outputs.
    preBuild = ''
      find "$NIX_BUILD_TOP/cargo-vendor-dir" -type f -exec touch -d @1 {} +
    '';
    nativeCheckInputs = [
      pkgs.rustfmt
      pkgs.clippy
    ];
  };
  # The software-emulated runner can compile project code within its time
  # budget when it starts with the locked third-party release and lint builds.
  # This derivation sees only the manifest, lock and synthetic entry points.
  dependencies = pkgs.rustPlatform.buildRustPackage (
    common
    // {
      pname = "swiss-address-service-dependencies";
      src = pkgs.runCommand "service" { } ''
        mkdir -p "$out/src/bin"
        cp ${../service/Cargo.toml} "$out/Cargo.toml"
        cp ${../service/Cargo.lock} "$out/Cargo.lock"
        echo 'fn main() {}' > "$out/src/main.rs"
        cp "$out/src/main.rs" "$out/src/bin/import-control.rs"
      '';
      preCheck = ''
        cargo clippy --offline --locked --all-targets -- -D warnings
      '';
      installPhase = ''
        mkdir -p "$out"
        # Exclude both synthetic binary targets, their fingerprints and test harnesses.
        tar --sort=name --mtime=@2 --owner=0 --group=0 --numeric-owner \
          --exclude=incremental --exclude=.rustc_info.json \
          --exclude='*swiss?address?service*' --exclude='*import?control*' \
          -C target -cf - . | ${pkgs.zstd}/bin/zstd -q -3 -o "$out/dependencies.tar.zst"
      '';
      dontFixup = true;
    }
  );
in
pkgs.rustPlatform.buildRustPackage (
  common
  // {
    pname = "swiss-address-service";
    src = pkgs.lib.fileset.toSource {
      root = ../service;
      fileset = pkgs.lib.fileset.unions (
        [
          ../service/Cargo.toml
          ../service/Cargo.lock
          ../service/src
        ]
        ++ pkgs.lib.optional withDemo ../service/web
      );
    };
    buildNoDefaultFeatures = !withDemo;
    checkNoDefaultFeatures = !withDemo;
    postConfigure = ''
      mkdir -p target
      ${pkgs.zstd}/bin/zstd -qdc ${dependencies}/dependencies.tar.zst | tar -xf - -C target
    '';
    preCheck = ''
      cargo fmt --all -- --check
      cargo clippy ${
        pkgs.lib.optionalString (!withDemo) "--no-default-features"
      } --offline --locked --all-targets -- -D warnings
    '';
  }
)
