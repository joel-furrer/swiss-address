{
  imports = [ ./administration.nix ];
  # Only on a separate empty target. The host must supply backupSet and timestamp.
  services.swiss-address.recovery.enable = true;
}
