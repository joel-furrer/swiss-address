{ pkgs, rocky }:
let
  inherit (pkgs.callPackage ./rocky-image.nix { }) image layer;
  odbc = pkgs.fetchurl {
    url = "https://dl.rockylinux.org/pub/rocky/9/AppStream/x86_64/os/Packages/u/unixODBC-2.3.12-2.el9_8.x86_64.rpm";
    hash = "sha256-IelUIAmPbtoLYjN9e46Vlkd1zW3xfUvlb7yE9wISoc0=";
  };
  ltdl = pkgs.fetchurl {
    url = "https://dl.rockylinux.org/pub/rocky/9/BaseOS/x86_64/os/Packages/l/libtool-ltdl-2.4.6-46.el9.x86_64.rpm";
    hash = "sha256-IiXxjiPTtLnohsEEjJPCPHTDJ1PLdBEoEtsfKmiO7VM=";
  };
in
pkgs.runCommand "swiss-address-rocky-loader-test"
  {
    nativeBuildInputs = [
      pkgs.libarchive
      pkgs.xz
    ];
  }
  ''
    set -euo pipefail
    tar -xOJf ${image} ${layer} | tar -xz usr/lib64
    chmod u+w usr/lib64
    bsdtar -xf ${odbc} './usr/lib64/*'
    bsdtar -xf ${ltdl} './usr/lib64/*'
    libs="$PWD/usr/lib64"
    binary="${rocky}/bin/swiss-address"
    export LD_BIND_NOW=1
    printf '00;20440229;000003\r\n06;1;2;;;J;N;\r\n' | \
      "$libs/ld-linux-x86-64.so.2" --inhibit-cache --library-path "$libs" "$binary" inspect - > report
    grep -Fx 'records=2' report
    touch "$out"
  ''
