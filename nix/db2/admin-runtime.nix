{ pkgs, product }:
let
  ibm = "/opt/ibm/db2/V12.1/lib64";
  libraries = [
    pkgs.libxcrypt-legacy
    pkgs.linux-pam
    pkgs.libxml2_13
    pkgs.stdenv.cc.cc.lib
    pkgs.libaio
  ];
  libraryPath = "${ibm}:${ibm}/gskit:${pkgs.lib.makeLibraryPath libraries}";
  closure = pkgs.closureInfo { rootPaths = [ product ] ++ libraries; };
in
{
  inherit libraryPath;
  # Absolute ELF interpreters, RUNPATHs and IBM dlopen dependencies retain their
  # original paths inside the container. Expose only this public closure.
  store = pkgs.runCommand "postdata-admin-store" { } ''
    mkdir -p "$out"
    while IFS= read -r path; do
      cp -a "$path" "$out/"
    done < ${closure}/store-paths
  '';
  role = pkgs.writeShellApplication {
    name = "postdata-role";
    inheritPath = false;
    runtimeInputs = [ pkgs.docker ];
    runtimeEnv = {
      POSTDATA_LOADER = pkgs.stdenv.cc.bintools.dynamicLinker;
      POSTDATA_LIBRARIES = libraryPath;
    };
    text = builtins.readFile ./role.sh;
  };
}
