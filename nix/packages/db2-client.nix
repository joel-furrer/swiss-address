# Exposed only as a callPackage function. No unfree package in public enumeration.
{
  lib,
  stdenv,
  callPackage,
  python3,
  patchelf,
  libxcrypt-legacy,
  linux-pam,
  libxml2_13,
  libaio,
  krb5,
  acceptLicense ? false,
}:
assert lib.assertMsg acceptLicense
  "Authorize private extraction and ELF relocation under the applicable IBM terms first.";
stdenv.mkDerivation {
  pname = "ibm-db2-reader-candidate";
  version = "12.1.5.0";
  src = callPackage ./db2-client-media.nix {
    inherit acceptLicense;
    hash = "sha256-QiEm8h12zz2ScXmBknZE4xYQH7RIC0/GdpSnmtUO5SY=";
  };
  preferLocalBuild = true;
  allowSubstitutes = false;
  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;
  # Preserve signed GSKit objects, notices and the vendor's relative layout.
  dontFixup = true;
  nativeBuildInputs = [
    python3
    patchelf
  ];
  installPhase = ''
    python3 -I ${./db2-client-layout.py} "$src" "$out"
    runtime="$out/lib64:$out/lib64/icc:${
      lib.makeLibraryPath [
        libxcrypt-legacy
        linux-pam
        libxml2_13
        libaio
        krb5
        stdenv.cc.cc.lib
      ]
    }"
    find "$out/lib64" "$out/security64/plugin/IBM/client" -maxdepth 1 -type f -name '*.so*' -print0 > objects
    test -s objects
    while IFS= read -r -d "" object; do
      patchelf --set-rpath "$runtime" "$object"
    done < objects
  '';
  meta = {
    description = "Unqualified private IBM Data Server Client reader layout";
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    hydraPlatforms = [ ];
  };
}
