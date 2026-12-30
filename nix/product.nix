{
  pkgs,
  withDemo ? true,
  backend ? null,
}:
let
  manifest = builtins.fromTOML (builtins.readFile ../Cargo.toml);
  inherit (manifest.workspace.package) version;
  root = ../.;
  members = [ "." ] ++ manifest.workspace.members;
  # Narrow distributions compile one open-source adapter alongside unixODBC.
  # The full product exercises the entire workspace.
  targets =
    if backend == null then
      [ "--workspace" ]
    else
      [
        "--package"
        "swiss-address"
      ];
  features =
    (
      if backend == null then
        [
          "sqlite"
          "postgres"
        ]
      else
        [ backend ]
    )
    ++ pkgs.lib.optional withDemo "demo";
  common = {
    inherit version;
    cargoBuildFlags = targets;
    cargoTestFlags = targets;
    cargoLock.lockFile = ../Cargo.lock;
    buildInputs = [
      pkgs.unixodbc
      pkgs.openssl
    ];
    nativeBuildInputs = [
      pkgs.pkg-config
      pkgs.cmake
      pkgs.perl
    ];
    dontUseCmakeConfigure = true;
    nativeCheckInputs = [
      pkgs.clippy
      pkgs.rustfmt
    ];
    preBuild = ''
      find "$NIX_BUILD_TOP/cargo-vendor-dir" -type f -exec touch -d @1 {} +
    '';
  };
  # Seed only third-party compiler outputs in the offline, software-emulated CI guest.
  deps = pkgs.rustPlatform.buildRustPackage (
    common
    // {
      pname = "swiss-address-workspace-dependencies";
      src = pkgs.runCommand "workspace-manifests" { } (
        "mkdir -p $out\ncp ${../Cargo.lock} $out/Cargo.lock\n"
        + pkgs.lib.concatMapStrings (member: ''
          mkdir -p "$out/${member}/src"
          cp ${root + "/${member}/Cargo.toml"} "$out/${member}/Cargo.toml"
          touch "$out/${member}/src/lib.rs"
        '') members
        + ''
          for member in crates/cli; do
            echo 'fn main() {}' > "$out/$member/src/main.rs"
          done
        ''
      );
      preCheck = ''
        cargo clippy --workspace --offline --locked --all-targets -- -D warnings
      '';
      installPhase = ''
        mkdir -p "$out"
        tar --sort=name --mtime=@2 --owner=0 --group=0 --numeric-owner \
          --exclude=incremental --exclude=.rustc_info.json --exclude='*swiss?address*' \
          -C target -cf - . | ${pkgs.zstd}/bin/zstd -q -3 -o "$out/dependencies.tar.zst"
      '';
      dontFixup = true;
    }
  );
in
pkgs.rustPlatform.buildRustPackage (
  common
  // {
    pname =
      "swiss-address"
      + pkgs.lib.optionalString (backend != null) "-${backend}"
      + pkgs.lib.optionalString (!withDemo) "-headless";
    src = pkgs.lib.fileset.toSource {
      inherit root;
      fileset = pkgs.lib.fileset.unions (
        [
          ../Cargo.toml
          ../Cargo.lock
          ../LICENSE
          ../src
          ../tests
          ../crates
          ../service/Cargo.toml
          ../service/src
          ../db/migrations
          ../db/authorize.sh
          ../research/discovery/dictionary.tsv
          ../research/discovery/fixtures/sorting.utf8
        ]
        ++ pkgs.lib.optional withDemo ../service/web
      );
    };
    buildNoDefaultFeatures = true;
    buildFeatures = features;
    postConfigure = ''
      mkdir -p target
      ${pkgs.zstd}/bin/zstd -qdc ${deps}/dependencies.tar.zst | tar -xf - -C target
    '';
    preCheck = ''
      cargo fmt --all -- --check
      cargo clippy ${pkgs.lib.escapeShellArgs targets} --no-default-features --features ${pkgs.lib.concatStringsSep "," features} --offline --locked --all-targets -- -D warnings
    '';
    postInstall = ''
      test -x "$out/bin/swiss-address"
      install -Dm644 ${
        import ./notices.nix { inherit pkgs; }
      } "$out/share/doc/swiss-address/third-party-notices.tar.gz"
      install -Dm644 LICENSE "$out/share/doc/swiss-address/LICENSE"
      install -Dm644 db/authorize.sh "$out/share/swiss-address/db/authorize.sh"
    '';
    meta = {
      description = "Self-hosted Swiss postal address search, validation and archive importer";
      license = pkgs.lib.licenses.mit;
      mainProgram = "swiss-address";
      platforms = [ "x86_64-linux" ];
    };
  }
)
