{
  imports = [ ./import.nix ];
  # The host must pin importer.expectedSha256 for each approved edition.
  services.swiss-address.importer.calendar = "Sun *-*-* 02:00:00";
}
