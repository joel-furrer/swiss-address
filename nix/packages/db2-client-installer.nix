# Only public prerequisites. The vendor archive is a runtime input.
{ pkgs }:
let
  inherit (pkgs.callPackage ../rocky-image.nix { }) image layer;
  rpm =
    path: sha256:
    pkgs.fetchurl {
      url = "https://dl.rockylinux.org/pub/rocky/9/${path}";
      inherit sha256;
    };
  tools = pkgs.buildEnv {
    name = "db2-client-installer-tools";
    paths = with pkgs; [
      bashInteractive
      coreutils
      gawk
      gnused
      findutils
      gnugrep
      file
      binutils
      glibc.bin
      gnutar
      gzip
      which
      util-linux
      procps
      shadow
      nettools
      hostname
      unzip
      perl
      cpio
      ksh
    ];
    pathsToLink = [ "/bin" ];
    ignoreCollisions = true;
  };
in
pkgs.writeShellApplication {
  name = "swiss-address-install-client";
  inheritPath = false;
  runtimeInputs = with pkgs; [
    coreutils
    gnugrep
    gnused
    gawk
    findutils
    diffutils
    util-linux
    gnutar
    xz
    gzip
    getent
    acl
    iproute2
  ];
  runtimeEnv = {
    ROCKY_IMAGE = image;
    ROCKY_LAYER = layer;
    ROCKY_AIO = rpm "BaseOS/x86_64/os/Packages/l/libaio-0.3.112-1.el9.x86_64.rpm" "8e6d101a43b7a299b8b1cd985e56353e5a5001fdb18a967e6da9212399177a74";
    ROCKY_XCRYPT = rpm "AppStream/x86_64/os/Packages/l/libxcrypt-compat-4.4.18-3.el9.x86_64.rpm" "b4c7367dfae8a3d43b33c8bc098d77931e15df21c4cde0f3727c4e5478c37829";
    ROCKY_NUMA = rpm "BaseOS/x86_64/os/Packages/n/numactl-libs-2.0.19-3.el9.x86_64.rpm" "16f6f607b76be518ee84d2ace27b5e6722efe7ac65a30b02a78b825a83c037c0";
    CLIENT_TOOLS = tools;
    INSTALL_ROOT = pkgs.writeShellScript "db2-client-install-root" (
      builtins.readFile ./db2-client-root.sh
    );
  };
  text = builtins.readFile ./db2-client-install.sh;
  meta.platforms = [ "x86_64-linux" ];
}
