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
  withMaintenanceLock = pkgs.writeShellScript "postdata-with-maintenance-lock" ''
    lock=/run/postdata-maintenance
    if [[ ! -d $lock || -L $lock || $(${pkgs.coreutils}/bin/stat -c '%u:%g:%a' "$lock") != 24001:24002:550 ]]; then
      echo "Missing or incorrect maintenance directory. Verify the admitted container's identity hook in a maintenance window." >&2
      exit 1
    fi
    exec ${pkgs.lib.getBin pkgs.util-linux}/bin/flock -n -E 75 -o "$lock/" "$@"
  '';
  closure = pkgs.closureInfo {
    rootPaths = [
      product
      withMaintenanceLock
    ]
    ++ libraries;
  };
in
{
  inherit libraryPath withMaintenanceLock;
  # The verifier cannot inherit the writer's environment through sudo.
  # Use the same public loader and private IBM search path as postdata-role.
  verifier = pkgs.writeScript "postdata-verifier" (
    builtins.replaceStrings
      [ "@loader@" "@libraries@" ]
      [ pkgs.stdenv.cc.bintools.dynamicLinker libraryPath ]
      (builtins.readFile ./verifier.sh)
  );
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
      POSTDATA_WITH_MAINTENANCE_LOCK = withMaintenanceLock;
      POSTDATA_LOADER = pkgs.stdenv.cc.bintools.dynamicLinker;
      POSTDATA_LIBRARIES = libraryPath;
    };
    text = builtins.readFile ./role.sh;
  };
}
