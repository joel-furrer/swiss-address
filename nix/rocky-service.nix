{ pkgs, service }:
pkgs.runCommand "swiss-address-rocky-service"
  {
    nativeBuildInputs = [ pkgs.patchelf ];
    allowedReferences = [ ];
  }
  ''
    set -eu
    for name in swiss-address-service import-control; do
      binary="$out/bin/$name"
      install -Dm755 "${service}/bin/$name" "$binary"
      patchelf --set-rpath "" "$binary"
      patchelf --remove-rpath --set-interpreter /lib64/ld-linux-x86-64.so.2 "$binary"
      patchelf --print-needed "$binary" | while read -r lib; do
        case "$lib" in
          libodbc.so.2|libc.so.6|libgcc_s.so.1|libm.so.6|ld-linux-x86-64.so.2) ;;
          *) echo "Unexpected shared library: $lib" >&2; exit 1 ;;
        esac
      done
    done
  ''
