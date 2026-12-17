# Private input for qualification. The hash must come from the verified vendor archive.
{
  lib,
  requireFile,
  hash,
  acceptLicense ? false,
}:
assert lib.assertMsg acceptLicense
  "Review the IBM media terms and authorize local store use first.";
assert lib.assertMsg (
  builtins.match "sha256-[A-Za-z0-9+/]{43}=" hash != null
) "Supply a SHA-256 SRI hash for the verified IBM archive.";
requireFile {
  name = "v12.1.5_linuxx64_client.tar.gz";
  inherit hash;
  message = "Import the authorized full IBM Data Server Client archive with nix-store --add-fixed sha256. See docs/guide/db2-client.md.";
  allowSubstitutes = false;
  meta = {
    description = "Operator-supplied IBM Data Server Client 12.1.5.0 media for private qualification";
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    hydraPlatforms = [ ];
  };
}
