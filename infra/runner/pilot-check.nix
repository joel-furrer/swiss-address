# Evaluate from a checkout. Only tracked flake sources and this module enter the store.
{
  project ? builtins.getFlake ("git+file://" + toString ../..),
  repositoryCheck ? project.packages.x86_64-linux.repository-check,
}:
let
  system = "x86_64-linux";
  pkgs = project.inputs.nixpkgs.legacyPackages.${system};
  fixture = {
    forgejoUrl = "https://forgejo.example.invalid";
    runnerUuid = "00000000-0000-4000-8000-000000000001";
    launcherImage = "localhost/swiss-address-launcher@sha256:${
      builtins.concatStringsSep "" (builtins.genList (_: "0") 64)
    }";
    publicCaFile = pkgs.runCommand "pilot-check-issuer.pem" { } ''
      ${pkgs.openssl}/bin/openssl x509 -in ${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt -out "$out"
    '';
    inherit repositoryCheck;
  };
  guestModule = import ./guest.nix fixture;
  guest = project.inputs.nixpkgs.lib.nixosSystem {
    inherit system;
    modules = [
      guestModule
      {
        # Evaluation fixture only. The installed guest supplies its own disk layout.
        boot.loader.grub.devices = [ "nodev" ];
        fileSystems."/".device = "/dev/disk/by-label/pilot-check";
        fileSystems."/".fsType = "ext4";
        system.stateVersion = "26.05";
      }
    ];
  };
  inherit (guest) config;
  runner = config.systemd.services.swiss-address-runner;
in
assert runner.wantedBy == [ ];
assert runner.serviceConfig.Restart == "on-success";
assert runner.serviceConfig.SuccessExitStatus == [ 2 ];
assert !config.systemd.sockets.podman.enable;
assert !config.nix.settings.substitute && config.nix.settings.substituters == [ ];
assert config.nix.settings.trusted-users == [ "root" ];
assert config.nix.settings.sandbox && !config.nix.settings.sandbox-fallback;
assert config.users.users.ci-job.uid == 190999;
{
  inherit (config.system.build) toplevel;
  smoke = import ./offline-smoke.nix { inherit pkgs guestModule; };
  image = config.system.build.swissRunnerImage;
  unit = config.systemd.units."swiss-address-runner.service".unit;
  runnerPackage = pkgs.forgejo-runner;
}
