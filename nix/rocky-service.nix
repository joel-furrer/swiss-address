{ pkgs, product }:
# Build for the Rocky 9 glibc ABI. Changing the ELF interpreter of a native
# NixOS build cannot lower the symbol versions used by Rust std or C libraries.
product.overrideAttrs (old: {
  pname = "swiss-address-rocky9";
  nativeBuildInputs = old.nativeBuildInputs ++ [
    pkgs.cargo-zigbuild
    pkgs.patchelf
  ];
  postConfigure = "";
  buildPhase = ''
    runHook preBuild
    export ZIG_GLOBAL_CACHE_DIR="$TMPDIR/zig-cache"
    export CARGO_ZIGBUILD_CACHE_DIR="$TMPDIR/cargo-zigbuild"
    # Provide the public driver-manager ABI at link time. The deployment uses
    # Rocky unixODBC and the separately licensed, operator-installed IBM driver.
    export RUSTFLAGS="-L native=${pkgs.unixodbc}/lib"
    cargo zigbuild --frozen --release --package swiss-address --no-default-features --features demo \
      --target x86_64-unknown-linux-gnu.2.34 -j "$NIX_BUILD_CORES"
    runHook postBuild
  '';
  checkPhase = ''
    binary=target/x86_64-unknown-linux-gnu/release/swiss-address
    readelf --version-info "$binary" | awk '/Name: GLIBC_/ {print $3}' | sort -Vu > required-versions
    test -s required-versions
    if grep -E 'GLIBC_2\.(3[5-9]|[4-9][0-9])' required-versions; then
      echo 'Binary requires symbols newer than Rocky 9 glibc' >&2
      exit 1
    fi
    patchelf --print-needed "$binary" | while read -r lib; do
      case "$lib" in
        libodbc.so.2|libc.so.6|libgcc_s.so.1|libm.so.6|libpthread.so.0|libdl.so.2|ld-linux-x86-64.so.2) ;;
        *) echo "Unexpected shared library: $lib" >&2; exit 1 ;;
      esac
    done
  '';
  installPhase = ''
    install -Dm644 LICENSE "$out/share/doc/swiss-address/LICENSE"
    install -Dm644 ${
      import ./notices.nix { inherit pkgs; }
    } "$out/share/doc/swiss-address/third-party-notices.tar.gz"
    install -Dm755 target/x86_64-unknown-linux-gnu/release/swiss-address "$out/bin/swiss-address"
  '';
  allowedReferences = [ ];
  dontPatchELF = true;
})
