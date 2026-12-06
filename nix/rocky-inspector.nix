{ pkgs, application }:
let
  image = pkgs.fetchurl {
    url = "https://dl.rockylinux.org/pub/rocky/9.9/images/x86_64/Rocky-9-Container-Minimal-9.9-20261112.0.x86_64.oci.tar.xz";
    hash = "sha256-4hLHL0R+3bWf3kHUusb+ZjwAyMEFfN/b0yPkWeBnuNs=";
  };
  layer = "blobs/sha256/04a01148be4bd0bee640cac87973c41139f3afe02d36279855989bb071e0324a";
in
pkgs.runCommand "swiss-address-rocky9-inspector"
  {
    nativeBuildInputs = [
      pkgs.patchelf
      pkgs.xz
    ];
    allowedReferences = [ ];
  }
  ''
    set -euo pipefail
    binary="$out/bin/swiss-address"
    install -Dm755 ${application}/bin/swiss-address "$binary"
    # Clearing the string first removes the old path bytes from the ELF string table.
    patchelf --set-rpath "" "$binary"
    patchelf --remove-rpath --set-interpreter /lib64/ld-linux-x86-64.so.2 "$binary"
    if grep -aFq '/nix/store/' "$binary"; then
      echo 'Unexpected Nix store path in the Rocky executable' >&2
      exit 1
    fi

    # Test every dynamic relocation with the target runtime. Missing symbols,
    # version mismatches and new dependencies must surface during packaging.
    tar -xOJf ${image} ${layer} | tar -xz \
      usr/lib64/ld-linux-x86-64.so.2 usr/lib64/libc.so.6 \
      usr/lib64/libgcc_s.so.1 usr/lib64/libgcc_s-11-20240719.so.1
    libs="$PWD/usr/lib64"
    patchelf --print-needed "$binary" | while IFS= read -r lib; do
      case "$lib" in
        libc.so.6|libgcc_s.so.1|ld-linux-x86-64.so.2) test -f "$libs/$lib";;
        *) echo "Unaudited runtime library: $lib" >&2; exit 1;;
      esac
    done
    printf '00;20440229;000003\r\n06;1;2;;;J;N;\r\n' | \
      LD_BIND_NOW=1 "$libs/ld-linux-x86-64.so.2" --inhibit-cache \
        --library-path "$libs" "$binary" inspect - > report
    grep -Fx 'records=2' report
  ''
